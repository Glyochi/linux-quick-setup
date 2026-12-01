// Run by the launcher inside the service image, with the old volume read-only.
// Only publish a complete auth.json when the destination does not already exist.
import fs from "node:fs";
import path from "node:path";

const log = (message) => console.error(`[pi-auth] ${message}`);

function migrate(source_dir, target_dir) {
	const source = path.join(source_dir, "auth.json");
	const target = path.join(target_dir, "auth.json");
	try {
		fs.lstatSync(target); // Includes dangling symlinks: never replace user data.
		log("Shared auth already exists; leaving it unchanged.");
		return;
	} catch (error) {
		if (error.code !== "ENOENT") throw error;
	}

	try {
		if (!fs.lstatSync(source).isFile()) {
			throw new Error("Previous auth.json must be a regular file.");
		}
	} catch (error) {
		if (error.code !== "ENOENT") throw error;
		log("Previous volume has no auth.json; run /login in Pi once.");
		return;
	}
	const content = fs.readFileSync(source, "utf8");
	let credentials;
	try {
		credentials = JSON.parse(content.replace(/^\uFEFF/, ""));
	} catch {
		// JSON parser errors can include credential text. Never print them.
		throw new Error("Previous auth.json is not valid JSON; nothing was copied.");
	}
	if (!credentials || typeof credentials !== "object" || Array.isArray(credentials)) {
		throw new Error("Previous auth.json must contain an object; nothing was copied.");
	}
	if (Object.keys(credentials).length === 0) {
		log("Previous auth.json has no saved logins; run /login in Pi once.");
		return;
	}

	// Same filesystem: link() publishes atomically and fails if another launcher
	// or Pi process has already created auth.json. No partial file or overwrite.
	const staging_dir = fs.mkdtempSync(path.join(target_dir, ".pi-auth-migrate-"));
	try {
		const staged = path.join(staging_dir, "auth.json");
		fs.writeFileSync(staged, content, { flag: "wx", mode: 0o600 });
		try {
			fs.linkSync(staged, target);
			log("Migrated previous login to shared auth; old volume left unchanged.");
		} catch (error) {
			if (error.code !== "EEXIST") throw error;
			log("Shared auth was created concurrently; leaving it unchanged.");
		}
	} finally {
		fs.rmSync(staging_dir, { recursive: true, force: true });
	}
}

try {
	const [source_dir, target_dir] = process.argv.slice(2);
	if (!source_dir || !target_dir) throw new Error("Expected source and destination directories.");
	migrate(source_dir, target_dir);
} catch (error) {
	// Filesystem error codes are useful without exposing file contents.
	log(error.code ? `Migration failed (${error.code}); check volume permissions.` : error.message);
	process.exitCode = 1;
}
