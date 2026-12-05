#!/usr/bin/env bash
set -Eeuo pipefail

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
FIXTURE="$(mktemp -d /tmp/pi-auth-test.XXXXXX)"
trap 'rm -rf -- "$FIXTURE"' EXIT
trap 'printf "Auth test failed at line %s\n" "$LINENO" >&2' ERR
export AUTH_TEST_ROOT="$FIXTURE"
export AUTH_TEST_LOG="${FIXTURE}/docker.log"
export AUTH_TEST_ENV_LOG="${FIXTURE}/compose-env.log"
export TERM=xterm-256color
unset PI_AUTH_VOLUME PI_AUTH_MIGRATE_FROM BUILD COMPOSE_FILE SERVICE
mkdir -p "${FIXTURE}/bin" "${FIXTURE}/volumes" "${FIXTURE}/code with spaces"

# No Docker daemon, network, host volumes, or real credentials are used.
cat > "${FIXTURE}/bin/docker" <<'MOCK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf -v command_line '%q ' "$@"
printf '%s\n' "${command_line% }" >> "$AUTH_TEST_LOG"
case "$1 $2" in
	'volume create')
		[[ "${AUTH_TEST_CREATE_FAIL:-0}" != 1 ]] || exit 1
		mkdir -p "${AUTH_TEST_ROOT}/volumes/$3"
		printf '%s\n' "$3"
		;;
	'volume inspect') [[ -d "${AUTH_TEST_ROOT}/volumes/$3" ]] ;;
	'compose -f')
		[[ "$4" == -p ]]
		printf 'DOCKER_GID=%s CODE_DIR=%s HOST_WORKSPACE_PATH=%s\\n' "$DOCKER_GID" "$CODE_DIR" "$HOST_WORKSPACE_PATH" >> "$AUTH_TEST_ENV_LOG"
		shift 5
		case "$1" in
			config)
				[[ "$2" == --environment ]]
				printf 'GITHUB_TOKEN=dummy-env-secret\nPI_AUTH_VOLUME=%s\n' "${PI_AUTH_VOLUME:-${AUTH_TEST_ENV_VOLUME:-}}"
				;;
			up) [[ "${AUTH_TEST_UP_FAIL:-0}" != 1 ]] ;;
			images) printf 'test-image-id\n' ;;
			exec) ;;
			*) exit 91 ;;
		esac
		;;
	'run --rm')
		[[ "$3" == -i && "$4" == --network && "$5" == none ]]
		[[ "$6" == --mount && "$7" == type=volume,source=*,target=/pi-auth-source,readonly ]]
		[[ "$8" == --mount && "$9" == type=volume,source=*,target=/home/dev/.pi/agent/auth ]]
		[[ "${10}" == --entrypoint && "${11}" == node && "${12}" == test-image-id ]]
		[[ "${13}" == --input-type=module && "${14}" == - ]]
		source_volume="${7#type=volume,source=}"
		source_volume="${source_volume%%,*}"
		target_volume="${9#type=volume,source=}"
		target_volume="${target_volume%%,*}"
		exec node --input-type=module - "${AUTH_TEST_ROOT}/volumes/${source_volume}" "${AUTH_TEST_ROOT}/volumes/${target_volume}"
		;;
	*) exit 92 ;;
esac
MOCK
chmod +x "${FIXTURE}/bin/docker"
export PATH="${FIXTURE}/bin:${PATH}"
export DOCKER_SOCKET="${FIXTURE}/docker.sock"
python3 - "$DOCKER_SOCKET" <<'PY'
import socket, sys
sock = socket.socket(socket.AF_UNIX)
sock.bind(sys.argv[1])
sock.close()
PY

launch(){
	(cd "$REPO_DIR" && bash run_container.sh "${FIXTURE}/code with spaces" "$@") > "${FIXTURE}/launcher.log" 2>&1
}
seed(){
	mkdir -p "${FIXTURE}/volumes/$1"
	printf '{"test-provider":{"type":"api_key","key":"dummy-%s-secret"}}\n' "$1" > "${FIXTURE}/volumes/$1/auth.json"
}
assert_no_exec(){
	! grep -q ' exec ' "$AUTH_TEST_LOG"
}

# Fresh start, then a second project: one shared volume, distinct Compose projects.
launch first
[[ -d "${FIXTURE}/volumes/linux-quick-setup-pi-auth" ]]
grep -q -- '-p first up -d$' "$AUTH_TEST_LOG"
grep -q -- '-p first exec dev bash -l$' "$AUTH_TEST_LOG"
! grep -q '^run ' "$AUTH_TEST_LOG"
seed linux-quick-setup-pi-auth
launch second
[[ "$(grep -c '^volume create linux-quick-setup-pi-auth$' "$AUTH_TEST_LOG")" -eq 2 ]]
grep -q -- '-p second up -d$' "$AUTH_TEST_LOG"

# Automatically migrate this project's old login; keep the old volume untouched.
rm "${FIXTURE}/volumes/linux-quick-setup-pi-auth/auth.json"
seed legacy_pi-auth
cp "${FIXTURE}/volumes/legacy_pi-auth/auth.json" "${FIXTURE}/previous.json"
launch legacy
cmp "${FIXTURE}/previous.json" "${FIXTURE}/volumes/linux-quick-setup-pi-auth/auth.json"
cmp "${FIXTURE}/previous.json" "${FIXTURE}/volumes/legacy_pi-auth/auth.json"
[[ "$(stat -c %a "${FIXTURE}/volumes/linux-quick-setup-pi-auth/auth.json")" == 600 ]]
# Re-running with another login must not overwrite shared credentials.
seed another_pi-auth
launch another
cmp "${FIXTURE}/previous.json" "${FIXTURE}/volumes/linux-quick-setup-pi-auth/auth.json"
! grep -q 'dummy-.*-secret' "${FIXTURE}/launcher.log"

# Old direct-Compose default is the fallback when this project has no old volume.
rm "${FIXTURE}/volumes/linux-quick-setup-pi-auth/auth.json"
seed linux-quick-setup_pi-auth
launch new-project
cmp "${FIXTURE}/volumes/linux-quick-setup_pi-auth/auth.json" "${FIXTURE}/volumes/linux-quick-setup-pi-auth/auth.json"

# Custom volumes are isolated by default, including values resolved from .env.
: > "$AUTH_TEST_LOG"
PI_AUTH_VOLUME=work-auth launch legacy
[[ -d "${FIXTURE}/volumes/work-auth" && ! -e "${FIXTURE}/volumes/work-auth/auth.json" ]]
! grep -q '^run ' "$AUTH_TEST_LOG"
AUTH_TEST_ENV_VOLUME=dotenv-auth launch legacy
[[ -d "${FIXTURE}/volumes/dotenv-auth" && ! -e "${FIXTURE}/volumes/dotenv-auth/auth.json" ]]
# Explicit source allows migrating a different project into a custom destination.
PI_AUTH_VOLUME=work-auth PI_AUTH_MIGRATE_FROM=another_pi-auth launch new-work
cmp "${FIXTURE}/volumes/another_pi-auth/auth.json" "${FIXTURE}/volumes/work-auth/auth.json"
: > "$AUTH_TEST_LOG"
PI_AUTH_VOLUME=another_pi-auth PI_AUTH_MIGRATE_FROM=another_pi-auth launch reuse-old
! grep -q '^run ' "$AUTH_TEST_LOG"
PI_AUTH_MIGRATE_FROM=none launch legacy
! grep -q '^run ' "$AUTH_TEST_LOG"

# Launcher derives socket GID and forwards the canonical workspace path.
[[ "$(stat -c '%g' "$DOCKER_SOCKET")" =~ ^[0-9]+$ ]]
grep -q "DOCKER_GID=$(stat -c '%g' "$DOCKER_SOCKET") CODE_DIR=${FIXTURE}/code with spaces HOST_WORKSPACE_PATH=${FIXTURE}/code with spaces" "$AUTH_TEST_ENV_LOG"

# Socket preflight rejects missing/non-sockets and stat failures before Compose.
: > "$AUTH_TEST_LOG"
if DOCKER_SOCKET="${FIXTURE}/missing.sock" launch no-socket; then exit 1; fi
[[ ! -s "$AUTH_TEST_LOG" ]]
printf 'not a socket' > "${FIXTURE}/regular-file"
if DOCKER_SOCKET="${FIXTURE}/regular-file" launch regular-file; then exit 1; fi
[[ ! -s "$AUTH_TEST_LOG" ]]
mkdir -p "${FIXTURE}/stat-bin"
cat > "${FIXTURE}/stat-bin/stat" <<'MOCK'
#!/usr/bin/env bash
exit 1
MOCK
chmod +x "${FIXTURE}/stat-bin/stat"
if PATH="${FIXTURE}/stat-bin:${PATH}" launch stat-failure; then exit 1; fi
[[ ! -s "$AUTH_TEST_LOG" ]]
cat > "${FIXTURE}/stat-bin/stat" <<'MOCK'
#!/usr/bin/env bash
printf 'not-numeric\\n'
MOCK
chmod +x "${FIXTURE}/stat-bin/stat"
if PATH="${FIXTURE}/stat-bin:${PATH}" launch nonnumeric-gid; then exit 1; fi
[[ ! -s "$AUTH_TEST_LOG" ]]
# A socket symlink must use the target's GID (-L), not the link's metadata.
ln -s "$DOCKER_SOCKET" "${FIXTURE}/docker-link.sock"
cat > "${FIXTURE}/stat-bin/stat" <<'MOCK'
#!/usr/bin/env bash
[[ "$1" == -Lc ]]
printf '43210\n'
MOCK
chmod +x "${FIXTURE}/stat-bin/stat"
: > "$AUTH_TEST_LOG"
: > "$AUTH_TEST_ENV_LOG"
PATH="${FIXTURE}/stat-bin:${PATH}" DOCKER_SOCKET="${FIXTURE}/docker-link.sock" launch symlink-socket
grep -q '^DOCKER_GID=43210 ' "$AUTH_TEST_ENV_LOG"

# Fail closed on invalid/missing sources, invalid names and Docker failures.
: > "$AUTH_TEST_LOG"
if PI_AUTH_MIGRATE_FROM=missing launch invalid-source; then exit 1; fi
! grep -q ' up ' "$AUTH_TEST_LOG"
assert_no_exec
: > "$AUTH_TEST_LOG"
if PI_AUTH_VOLUME=bad/path launch invalid-name; then exit 1; fi
! grep -q '^volume create' "$AUTH_TEST_LOG"
assert_no_exec
: > "$AUTH_TEST_LOG"
if AUTH_TEST_CREATE_FAIL=1 launch docker-failure; then exit 1; fi
! grep -q ' up ' "$AUTH_TEST_LOG"
assert_no_exec
: > "$AUTH_TEST_LOG"
if AUTH_TEST_UP_FAIL=1 launch up-failure; then exit 1; fi
assert_no_exec

# Existing launcher behavior: build, normalized names, argv and Kitty TERM.
: > "$AUTH_TEST_LOG"
BUILD=1 TERM=xterm-kitty PI_AUTH_MIGRATE_FROM=none launch 'My.App' printf '%s' 'two words'
read -r checksum _ <<< "$(printf '%s' 'My.App' | cksum)"
grep -q -- "-p my_app-${checksum} up -d --build" "$AUTH_TEST_LOG"
grep -Fq 'exec -e TERM=xterm-256color dev printf %s two\ words' "$AUTH_TEST_LOG"

# Exercise the migration directly with temporary dummy credentials.
MIGRATOR="${REPO_DIR}/docker/migrate-pi-auth.mjs"
mkdir -p "${FIXTURE}/source" "${FIXTURE}/target"
migrate(){ node "$MIGRATOR" "${FIXTURE}/source" "${FIXTURE}/target" > "${FIXTURE}/migration.log" 2>&1; }
migrate # Missing old auth is fine.
[[ ! -e "${FIXTURE}/target/auth.json" ]]
printf '{}\n' > "${FIXTURE}/source/auth.json"
migrate # No saved logins: don't occupy the shared file.
[[ ! -e "${FIXTURE}/target/auth.json" ]]
for invalid in '{dummy-parse-secret' '[]' 'null' '"dummy-json-secret"'; do
	printf '%s\n' "$invalid" > "${FIXTURE}/source/auth.json"
	if migrate; then exit 1; fi
	[[ ! -e "${FIXTURE}/target/auth.json" ]]
	! grep -q 'dummy-.*-secret' "${FIXTURE}/migration.log"
done
rm "${FIXTURE}/source/auth.json"
ln -s "${FIXTURE}/previous.json" "${FIXTURE}/source/auth.json"
if migrate; then exit 1; fi # Do not follow a symlink out of the old volume.
rm "${FIXTURE}/source/auth.json"
cp "${FIXTURE}/previous.json" "${FIXTURE}/source/auth.json"
ln -s missing "${FIXTURE}/target/auth.json"
migrate
[[ "$(readlink "${FIXTURE}/target/auth.json")" == missing ]]
rm "${FIXTURE}/target/auth.json"

# Concurrent first-time migrations publish one complete file, never fragments.
pids=()
for _ in {1..8}; do
	node "$MIGRATOR" "${FIXTURE}/source" "${FIXTURE}/target" > /dev/null 2>&1 &
	pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
cmp "${FIXTURE}/previous.json" "${FIXTURE}/target/auth.json"
[[ "$(stat -c %a "${FIXTURE}/target/auth.json")" == 600 ]]
[[ -z "$(find "${FIXTURE}/target" -name '.pi-auth-migrate-*' -print)" ]]
printf '{}\n' > "${FIXTURE}/target/auth.json"
migrate # Even an explicitly empty destination must not be overwritten.
[[ "$(< "${FIXTURE}/target/auth.json")" == '{}' ]]

# Migration failure must not enter an interactive shell or alter the source.
mkdir -p "${FIXTURE}/volumes/broken-old"
printf '{dummy-broken-secret' > "${FIXTURE}/volumes/broken-old/auth.json"
: > "$AUTH_TEST_LOG"
if PI_AUTH_VOLUME=broken-new PI_AUTH_MIGRATE_FROM=broken-old launch broken; then exit 1; fi
assert_no_exec
[[ ! -e "${FIXTURE}/volumes/broken-new/auth.json" ]]
! grep -q 'dummy-.*-secret' "${FIXTURE}/launcher.log"

# Static guards for the Compose contract. Real Docker verification is separate.
node --input-type=module - "${REPO_DIR}/docker-compose.yaml" <<'NODE'
import assert from 'node:assert/strict';
import fs from 'node:fs';
const yaml = fs.readFileSync(process.argv[2], 'utf8');
const volumes = yaml.split('\nvolumes:\n')[1].split('\n# Only used')[0];
assert.match(volumes, /^  pi-sessions:\n  pi-state:\n  pi-auth:\n/);
assert.match(volumes, /name: \$\{PI_AUTH_VOLUME:-linux-quick-setup-pi-auth\}/);
assert.match(volumes, /external: true/);
assert.match(yaml, /HOST_WORKSPACE_PATH: \$\{HOST_WORKSPACE_PATH:\?Set HOST_WORKSPACE_PATH/);
assert.match(yaml, /source: \$\{DOCKER_SOCKET:-\/var\/run\/docker\.sock\}/);
assert.match(yaml, /- \$\{CODE_DIR:-\.\}:\/workspace/);
for (const [name, directory] of [['pi-auth', 'auth'], ['pi-sessions', 'sessions'], ['pi-state', 'state']]) {
  assert.ok(yaml.includes(`- ${name}:/home/dev/.pi/agent/${directory}`));
}
NODE
printf 'Shared Pi auth and launcher checks passed.\n'
