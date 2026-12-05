# AGENTS.md

## Purpose
- This repository bootstraps a Linux developer machine, with emphasis on Neovim setup.
- The codebase is mostly Bash scripts and Neovim Lua config (no package manager project layout).
- Treat this file as operational guidance for coding agents working in this repo.

## Repository Map
- `install_things.sh`: main installer flow (Neovim download/install + config linking).
- `install_pi.sh`: installs Pi and clones/updates the pi-config-sync repo at `~/.pi/agent` (no credentials for a public repo, token for a private one); Pi installs the packages declared in its settings.json on first run. It calls `install_pi_learn.sh --if-present` for local learning-extension dependencies.
- `install_pi_learn.sh`: installs the synced learning toolkit's locked npm dependencies without lifecycle scripts or a Puppeteer browser download; optional `--system-deps` installs Chromium, librsvg2-bin, and fonts on Debian/Ubuntu. `PI_CODING_AGENT_DIR` selects the config root. Teaching is explicit-only (`/skill:learn-teach`); config code/tests/skills are in the separate Pi config repo, not this repo. The main agent directly researches and renders visuals; no subagent or task-mode framework is required.
- `remove_pi.sh`: teardown for Pi config and installs (the synced config remains on the remote).
- `remove_things.sh`: teardown for Neovim config/data.
- `Dockerfile` / `.dockerignore`: reusable image that ships the pinned Neovim + Pi environment plus a `/linux-quick-setup` git checkout for in-container editing.
- `docker/entrypoint.sh`: container entrypoint; pull-only refresh of the baked Pi config and the `/linux-quick-setup` checkout (fast-forward, else reset to the remote) then exec. `PI_SYNC_REHYDRATE=0` and `LQS_SYNC_REHYDRATE=0` disable one refresh each, `PI_SYNC_BRANCH`/`LQS_SYNC_BRANCH` pick the branch (both default `main`), and `PI_SYNC_FETCH_TIMEOUT` bounds both fetches.
- `docker/setup-git-auth.sh`: in-container helper that stores GitHub HTTPS credentials (`~/.git-credentials`) and the commit identity so pushes from `/linux-quick-setup` work.
- `docker/migrate-pi-auth.mjs`: launcher-fed Node helper run inside the service image; validates and atomically copies a previous volume's `auth.json` into shared auth without overwriting an existing file or logging credentials. The old volume is mounted read-only.
- `docker-compose.yaml`: brings up the image with the code mounted at `/workspace`, the conventional rootful host Docker socket bound for Docker CLI/buildx access (no in-container daemon), per-project Pi sessions/state, and shared provider auth in the external `linux-quick-setup-pi-auth` volume (`PI_AUTH_VOLUME` overrides the name). For GUI windows it forwards `DISPLAY`, mounts `/tmp/.X11-unix` read-only, and forces Qt's `xcb` backend (XWayland on Wayland hosts). The Dockerfile includes common OpenCV/Qt runtime libraries, not OpenCV itself; README.md documents host packages, `xhost +local:`, and an `imshow` smoke test.
- `run_container.sh`: launcher for the Compose service; accepts `[path] [container-name] [command...]` (not `CODE_DIR`/`CONTAINER_NAME` env inputs), defaults the name to the normalized path basename (default path: Compose file directory), uses a separate Compose project and sessions/state per name but shares provider auth, creates the external auth volume automatically (honoring Compose's `.env`), migrates the current project's old auth volume or the old direct-Compose default without overwriting shared credentials (`PI_AUTH_MIGRATE_FROM` selects a source or `none`; custom auth volumes do not auto-migrate), starts it detached (`docker compose up -d`, `BUILD=1` adds `--build`) and opens a shell with `docker compose exec dev`. Different names coexist; the same name reattaches. Kitty's TERM is mapped to xterm-256color for exec; other terminals are unchanged. The container survives a lost connection and `Ctrl+P` reaches it (exec bypasses docker's detach-key proxy).
- `.github/workflows/build-image.yml`: manual workflow that builds and publishes the image to GHCR.
- `docs/plans/**`: implementation plans and progress logs.
- `utils.sh`: shared Bash helpers (array/string/file helpers, logging, parsing).
- `back_bone.sh`: terminal, color, menu, prompt, and print/log framework.
- `neovim/init.lua`: Neovim entrypoint; maps `<C-w>` in terminal mode to leave the pi split's terminal buffer.
- `neovim/lua/gly_custom/**`: custom Neovim modules and plugin specs.
- `neovim/lua/gly_custom/plugins/pi.lua`: pins `carderne/pi-nvim` to `v0.2.5`, disables its default `<leader>p` maps, and owns the `<leader>k*` keymaps.
- `neovim/lua/gly_custom/pi_terminal.lua`: `<leader>kk` mirror split — resolves the **interactive TUI** tmux pane whose `pane_current_path` matches Neovim's `:pwd` (directory-only, tmux panes only, headless Pi panes ignored via tmux `alternate_on`/pane title; an ambiguous directory or one without a pi pane is reported, never guessed), groups a private `pi-mirror-<pane id>` session with that pane's session, attaches it with `-f ignore-size`, hides/restores it, and removes the mirror session on `TermClose`; mirror sessions are named per pi pane and matched by tmux window/pane id (not `0.0` indices) so two Neovim instances in different directories mirror their own pi; the pure `is_pi_terminal()` name predicate matches the attach command's terminal buffer.
- `neovim/lua/gly_custom/pi_prompt.lua`: stacked reference/prompt float (`<leader>kh`, `<leader>ka`) that sends relative `@path` references instead of inlined content, with pure `compose()` / `next_context()` helpers and a reference pane that flags unsaved or missing files; `deliver()` always sends over the pi-nvim socket to the tmux-hosted pi, so a questionnaire is raised in that one process. The whole Neovim + pi integration (files, routing, keymaps, socket prerequisite) is documented in `README.md`.
- `tmux/.tmux.conf`: tmux config, symlinked to `~/.tmux.conf` by `install_things.sh`; the tmux binary itself is installed by the `Dockerfile`.

## Rule Files (Cursor/Copilot)
- Checked paths:
  - `.cursor/rules/`
  - `.cursorrules`
  - `.github/copilot-instructions.md`
- Current status: none of these files exist in this repository.
- If they are added later, treat them as higher-priority local policy than this file.

## Environment Assumptions
- OS target: Linux.
- Shell target: Bash.
- Main Neovim version target in installer: `v0.11.1`.
- Scripts may depend on tools like `sudo`, `wget`, `tar`, `tree`, `tput`, and `curl`.
- The Docker image targets glibc Debian-based images on `amd64` only (no Alpine/musl, no arm64); `debian:bookworm-slim` is the default and only built/verified variant, while `BASE_IMAGE` can re-base onto other glibc images (unverified).
- tmux is installed in the image only, from a pinned static build (`TMUX_VERSION`, currently `3.6b` — not 3.7.x, whose session-sorting rework broke `choose-tree`/`C-b w` whenever a session group exists, e.g. the pi mirror; fixed upstream in 3.8); the shipped `tmux/.tmux.conf` needs tmux 3.5+ (bookworm's apt tmux is 3.3a), and `install_things.sh` symlinks that config on hosts too.
- The image sets `LANG=C.UTF-8` (Compose pins the same value). tmux only treats a client as UTF-8 when `TMUX` is set or the locale contains `UTF-8`; with a non-UTF-8 locale it replaces rounded box corners and Nerd Font icons with `_`.
- Docker's CLI escape proxy holds a lone `Ctrl+P` (default detach sequence `ctrl-p,ctrl-q`) before it reaches the container, so `Ctrl+P` looks dead when the container's own stdio is attached (`docker compose up` without `-d`, `docker run -it`, `docker attach`) — Pi's `app.model.cycleForward`, readline history. `docker compose exec` (what `run_container.sh` uses) is not affected; for attached sessions set `detachKeys` in the docker CLI config or pass `--detach-keys='ctrl-^,ctrl-^'`.
- nvim-tree / nvim-web-devicons icons are Nerd Font Private Use Area glyphs, so the machine running the terminal needs **Hack Nerd Font** installed and selected; the image cannot supply fonts. An icon shown as `_` is the locale issue above, tofu boxes mean the font is missing.
- Pi extension versions are pinned in the config repo's `~/.pi/agent/settings.json`; the image seeds `~/.pi/agent/npm` from it read-only, and the container resets to the remote config when histories diverge.
- The image's non-root `dev` user has passwordless `sudo` (`/etc/sudoers.d/dev`) for runtime package installs; those are ephemeral, and the reproducible path is to rebuild the image.
- Shared auth assumes the same `dev` UID/GID across images. `docker compose down -v` preserves the external auth volume but deletes project sessions/state. Stop Pi before migrating OAuth credentials; recreate old containers before resuming them. Pi 1.0.0's `auth.json` symlink leaves its lock container-local, so concurrent cross-container token updates can race; this repo does not patch Pi's locking.

## Build, Lint, and Test Commands

### Build / Run (project-equivalent)
- There is no compile/build pipeline.
- Use script execution as the build/run workflow:
  - Full setup: `bash install_things.sh`
  - Pi setup only: `bash install_pi.sh`
  - Learning renderers (existing synced config): `bash install_pi_learn.sh`
  - Learning renderers + Debian/Ubuntu system packages: `bash install_pi_learn.sh --system-deps`
  - Teardown: `bash remove_things.sh`
  - Pi teardown: `bash remove_pi.sh`
  - Docker image build (the default config repo is public; no token needed):
    - `docker buildx build --build-arg PI_SYNC_REF=main -t linux-quick-setup:latest .`
  - Docker image run (mount the code repo at `/workspace`; add `-e GITHUB_TOKEN` only for a private config repo):
    - `docker run --rm -it -v "$PWD:/workspace" linux-quick-setup:latest`
  - Launcher (starts the Compose service detached, then `docker compose exec dev bash -l`, so the container survives a lost connection and `Ctrl+P` arrives intact):
    - `bash run_container.sh`
    - `bash run_container.sh /projects/app '' nvim`
    - `bash run_container.sh /projects/app myapp`
    - `BUILD=1 bash run_container.sh`
    - `PI_AUTH_VOLUME=work-pi-auth bash run_container.sh /projects/work` (separate account)
    - `PI_AUTH_MIGRATE_FROM=oldproject_pi-auth bash run_container.sh /projects/app` (copy an old login only if shared auth does not exist)
  - In-container repo for editing/pushing (nvim config symlinks point here):
    - `/linux-quick-setup` (git checkout; run `setup-git-auth` or set `GIT_USER_NAME`/`GIT_USER_EMAIL` and `GITHUB_TOKEN` to commit and push)
  - Docker Compose (build + interactive shell; add `-e GITHUB_TOKEN` only for a private config repo):
    - Before direct Compose `up`/`run`/`pull`, use the checked `DOCKER_GID`, `CODE_DIR`, and `HOST_WORKSPACE_PATH` setup in README.md, then create the external auth volume once using the selected `PI_AUTH_VOLUME` (including `.env` overrides; launcher does this automatically).
    - `docker compose up --build`
  - Docker Compose one-off command:
    - `docker compose run --rm dev nvim` (after the same direct-Compose setup)
  - Publish the image (manual CI in GitHub Actions; no repository secrets):
    - GitHub → Actions → "Build and publish image" → Run workflow, or `gh workflow run build-image.yml -f tag=latest -f pi_sync_ref=main`
  - Pull the published image (public GHCR package; make it public once in the package settings):
    - `docker pull ghcr.io/glyochi/linux-quick-setup:latest`
  - Use the published image with Compose:
    - `docker compose pull && docker compose up --no-build`

### Lint / Static Checks
- Bash syntax check (all scripts):
  - `bash -n back_bone.sh utils.sh install_things.sh install_pi.sh install_pi_learn.sh remove_pi.sh remove_things.sh run_container.sh docker/entrypoint.sh docker/setup-git-auth.sh tests/install_pi_learn.sh tests/run_container.sh`
- Node syntax check (migration helper):
  - `node --check docker/migrate-pi-auth.mjs`
- Bash syntax check (single script):
  - `bash -n utils.sh`
- ShellCheck (all scripts, when installed):
  - `shellcheck back_bone.sh utils.sh install_things.sh install_pi.sh install_pi_learn.sh remove_pi.sh remove_things.sh run_container.sh docker/entrypoint.sh docker/setup-git-auth.sh tests/install_pi_learn.sh tests/run_container.sh`
- ShellCheck (single script):
  - `shellcheck install_things.sh`
- Lua parse smoke check (single file):
  - `nvim --headless '+lua dofile("neovim/lua/gly_custom/plugins/mason.lua")' +qa`
- Lua parse smoke check (pi modules):
  - `nvim --headless '+lua dofile("neovim/lua/gly_custom/pi_terminal.lua")' +qa`
  - `nvim --headless '+lua dofile("neovim/lua/gly_custom/pi_prompt.lua")' +qa`
- Lua integration smoke check (entrypoint):
  - `nvim --headless '+lua dofile("neovim/init.lua")' +qa`
- Dockerfile static check:
  - `docker buildx build --check -f Dockerfile .`

### Test Status
- There is no unified automated test suite in this setup repo. Minimum verification is syntax/lint plus targeted runtime/script checks.
- Focused installer smoke: `bash tests/install_pi_learn.sh` (mocks npm/apt/sudo; no network or host package changes). This is the complete single-file Bash test; the Docker build runs it.
- Shared auth/launcher smoke: `bash tests/run_container.sh` (Bash + Node + Python 3 for a temporary Unix socket fixture, mocks Docker; no daemon, network, real volumes or credentials). Covers socket preflight/GID/workspace forwarding, source selection, `.env`/shell overrides, separate-account isolation, no-overwrite/atomic migration, failures and existing launcher flags. This focused test is manual, not a Docker build gate. Real-Docker verification: launch two disposable projects with a test `PI_AUTH_VOLUME`, confirm identical auth mount names and distinct sessions/state mounts via `docker inspect --format '{{json .Mounts}}' <container>`, then `docker compose -p <test-project> down -v` and verify `docker volume inspect <test-auth-volume>` still succeeds. Do not use real credentials in smoke tests.
- The toolkit uses the shared `learn` prefix: `/learn-*` commands, `/skill:learn-*` skills, and `learn_*` extension tools. Visual tools are registered directly in the main agent; old helper definitions and mode source are under the config repo's `retired/`, outside discovery. Naming and historical-log/mode compatibility are covered by the config-repo suite.
- Full active Pi-config suite (SDK/local fixtures, no external model/API calls or Git sync): `bash ~/.pi/agent/tests/check.sh`; include real SVG/Mermaid rendering with `PI_LEARN_RENDER_SMOKE=1 bash ~/.pi/agent/tests/check.sh`. Exact single policy test: `node --experimental-strip-types --test ~/.pi/agent/extensions/permissions/tests/lib.test.ts`. Config tests live in its root `tests/` and active extension `tests/` directories; retired tests are excluded. This full config runner is manual; the Docker build gate remains the learning/render suite below.
- The synced Pi config also has a local retained-helper extension at `~/.pi/agent/extensions/agents/` (not the upstream subagent packages). It keeps three levels total, four active children, 32 retained conversations, live steering/native persistence, and one queued writer including main. Writers require explicitly prepared clean-base worktrees; there is no allocator, integration/cleanup service, approval forwarding, or teaching delegation. `/agents help [command]` provides described help/completion and eligible path selectors; `/agents spawn [role]`/the viewer separate existing conversations from new roles. First manual parent/web initialization is requested through main, never a fabricated tool context. See its `BEHAVIOR.md` for the concise maintainer contract, `README.md` for operation/recovery, and `settings.json` for roles/limits. The same full active config runner above includes its pure and real-SDK fixture tests (no external model/API calls or real credentials).
  - Focused agent suite: `node --experimental-strip-types --test ~/.pi/agent/extensions/agents/tests/*.test.mjs`
  - Exact single-file agent integration test: `node --experimental-strip-types --test ~/.pi/agent/extensions/agents/tests/integration.test.mjs`
  - Exact single-file command/completion UX test: `node --experimental-strip-types --test ~/.pi/agent/extensions/agents/tests/commands.test.mjs`
  - Exact single-file task-form/editor test: `node --experimental-strip-types --test ~/.pi/agent/extensions/agents/tests/prompt.test.mjs` (Fresh/Fork toggling, paste/editing, configured external-editor round trips and stale/cancel handling).
- The separate synced Pi config has native `node:test` learning tests under `~/.pi/agent/extensions/learn/tests/` (Node.js 22.19+ and npm-installed Pi required; no model/API calls):
  - Full unit/runtime suite: `npm test --prefix ~/.pi/agent/extensions/learn`
  - Include real renderers: `PI_LEARN_RENDER_SMOKE=1 npm test --prefix ~/.pi/agent/extensions/learn`
  - One file: `cd ~/.pi/agent/extensions/learn && node --experimental-strip-types --test tests/quiz.test.mjs`
  - One named test: `cd ~/.pi/agent/extensions/learn && node --experimental-strip-types --test --test-name-pattern='cancel never' tests/quiz.test.mjs`
  - The Dockerfile runs the full render-enabled suite when the synced tests are present; this is also its manual image-publishing CI entrypoint. Older config refs skip the optional toolkit.

### Running a Single Test (important for agents)
- Since no test runner exists, treat a "single test" as one focused validation:
  - One Bash file syntax check: `bash -n <file>.sh`
  - One Bash file lint check: `shellcheck <file>.sh`
  - One Lua module load check: `nvim --headless '+lua dofile("<path>.lua")' +qa`
  - One behavior check by running only the changed script.
- Examples:
  - `bash -n install_things.sh`
  - `shellcheck utils.sh`
  - `nvim --headless '+lua dofile("neovim/lua/gly_custom/remap.lua")' +qa`

## Verification Workflow for Agents
- Bash-only changes:
  1. Run `bash -n` on touched Bash files.
  2. Run `shellcheck` on touched Bash files if available.
  3. Execute the smallest relevant script path for runtime confidence.
- Lua-only changes:
  1. Run headless `dofile` on each touched Lua file.
  2. Run headless `dofile("neovim/init.lua")` integration smoke check.
- Mixed Bash + Lua changes: run both workflows.
- Docker changes:
  1. `docker buildx build --check -f Dockerfile .`
  2. `bash -n docker/entrypoint.sh`
  3. `docker buildx build -t linux-quick-setup:test .` then `docker run --rm linux-quick-setup:test nvim --version` and `docker run --rm linux-quick-setup:test tmux -V`.
  4. For a config ref containing the learning toolkit, its build gate runs render-enabled tests. Runtime repeat: `docker run --rm -e PI_LEARN_RENDER_SMOKE=1 linux-quick-setup:test npm test --prefix /home/dev/.pi/agent/extensions/learn`.

## Bash Style Guidelines

### Shebang, safety, and sourcing
- Use `#!/usr/bin/env bash` for executable Bash scripts.
- Use `set -Eeuo pipefail` in executable scripts (match existing pattern).
- Source shared helpers near file top (`. utils.sh` or `. back_bone.sh`).
- Keep sourcing order deterministic when there are dependencies between helpers.

### Imports / file organization
- Keep script-level constants near top (for example `CURRENT_DIR`, `TMP_DIR`).
- Group related logic blocks and leave blank lines between top-level functions.
- Avoid broad file reorganization unless explicitly requested.

### Formatting and structure
- Follow existing indentation style in touched files (tab-heavy in current scripts).
- Keep function declaration style consistent within a file (`name(){}` vs `name() {}`).
- Avoid unrelated reformatting and whitespace churn.

### Quoting and expansions
- Quote variable expansions by default (`"$var"`, `"${array[@]}"`).
- Use braces in mixed strings (`"${HOME}/.config"`).
- Leave expansions unquoted only when intentional word-splitting is required.

### Arrays and return conventions
- This repo uses global return slots: `RETURN_0`, `RETURN_1`, etc.
- When adding helper functions, clear return slots first when needed.
- Return arrays using `RETURN_0=("${arr[@]}")` to match repository conventions.
- Preserve and restore `IFS` in parsing helpers that modify it.

### Naming conventions
- Functions and local variables: `snake_case`.
- Constants/environment-like values: uppercase (`TMP_DIR`, `TARGET_NEOVIM_VERSION`).
- Prefer descriptive names over abbreviations except short loop indices.

### Error handling and command execution
- For hard failures, use `print_error`/`log_error` with actionable context, then `exit 1`.
- Check external command failures and provide clear remediation hints.
- Prefer idempotent operations (`mkdir -p`, safe relinking).
- Be explicit and careful around destructive operations (`rm -r`, `sudo rm -fr`).

## Lua / Neovim Style Guidelines

### Module layout and imports
- Keep `neovim/init.lua` small and focused on requiring local modules.
- Plugin specs should live in `neovim/lua/gly_custom/plugins/*.lua` and return tables.
- Use `local x = require("...")` for reused modules; inline `require` for one-off usage.
- Use `pcall(require, ...)` when dependency absence is acceptable.

### Formatting and readability
- Keep Lua tables and option blocks consistently formatted and easy to scan.
- Preserve existing style in touched files; avoid broad rewrites.
- Keep comments short and only when they clarify non-obvious behavior.

### Types, diagnostics, and naming
- Lua here is dynamically typed; type annotations are optional.
- Use EmmyLua annotations only when they materially improve diagnostics.
- Respect `.luarc.json` expectations (LuaJIT runtime and global `vim`).
- Use `snake_case` for local variables/functions unless API conventions dictate otherwise.

### Lua error handling
- Startup-critical paths should fail clearly with visible messaging.
- Optional features should degrade gracefully without breaking startup.

## Agent Change-Scope and Safety Rules
- Keep changes minimal and tightly scoped to the request.
- Do not rename files or do broad refactors without explicit instruction.
- Do not remove user-authored comments unless they are wrong or obsolete.
- Never commit secrets, tokens, machine-specific credentials, or local paths.

## Documentation Maintenance Rules
- If you add or change run/lint/test commands, update this file in the same change.
- If a real test framework is introduced (for example Bats), document:
  - full test command,
  - exact single-test command,
  - test directory conventions,
  - expected CI command/entrypoint.

## Known Gaps
- CI exists only to publish the Docker image (`.github/workflows/build-image.yml`, manual trigger). Its build gate covers the learning installer and, when present in the synced config, learning runtime/render tests; other Bash/Lua scripts have no CI.
- No standardized formatter config for Bash/Lua is present.
- No unified repository-wide test suite exists; the learning integration and shared-auth launcher have the focused checks documented above.
