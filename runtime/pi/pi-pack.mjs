/**
 * Deterministic packing for the Pi payload.
 *
 * Everything that decides the identity of `pi-1.7.0-arm64.tar.gz` lives here: the permission
 * policy of the tree, the tar/gzip invocation, and the normalized per-entry manifest. The build
 * script (`build-pi-asset.mjs`) and the reproducibility test (`runtime/tests/pi-asset-*.test.mjs`)
 * both call this module, so what the test proves is exactly what the build does.
 *
 * Why modes are part of the identity: `tar` writes `st_mode` into every header, and the tree comes
 * from `npm ci`, which applies the builder's umask (`0644 & ~umask`). The pin was measured on a host
 * with umask 0077, so the pinned archive records 0600/0700; a GitHub runner has umask 0022 and
 * records 0644/0755. Same 17641 entries, same file bytes, different tar headers, different digest:
 * 26282567 bytes / 33ef3224… on the measuring host versus 26284110 bytes / f0bb0b84… on the runner.
 * Nothing in the pin caught that, because counts and sizes are identical. So the packer sets the
 * modes itself instead of inheriting them, and the manifest below records them explicitly.
 *
 * The policy reproduces the recorded payload. It is deliberately *not* 0644/0755: choosing that
 * would change the archive digest and therefore re-pin the payload identity that the guest records
 * when it stages the tree — a change with no content behind it. If a future payload should be
 * world-readable, change MODE_POLICY and re-record `payload.{bytes,sha256}` and
 * `tree.{manifestSha256,contentSha256}` together, with the manifest diff as the evidence.
 */
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

/** Permission policy applied to every packed entry, independent of the builder's umask. */
export const MODE_POLICY = Object.freeze({
  dir: 0o700,
  file: 0o600,
  /** A file npm shipped executable keeps an execute bit; it just loses the umask's group/other. */
  executable: 0o700,
});

/** The entries the payload carries, in the order tar receives them (order only affects reading). */
export const PAYLOAD_ENTRIES = Object.freeze(["package.json", "package-lock.json", "node_modules"]);

/**
 * The exact tar invocation recorded in `pin.json.payload.pack`. `-n` keeps the gzip header free of
 * a name and a timestamp, so the digest depends on the archive content alone.
 */
export const TAR_ARGS = Object.freeze([
  "--sort=name", "--format=gnu", "--owner=0", "--group=0", "--numeric-owner", "--mtime=@0",
  "--use-compress-program=gzip -9n",
]);

const sha256 = (buffer) => createHash("sha256").update(buffer).digest("hex");

/**
 * Walks [root]/[entry] for each entry, following nothing: a symlink is an entry, not a target.
 * Returns entries sorted by path bytes, so two walks of the same tree agree regardless of the
 * order the filesystem hands them out.
 */
export function walkTree(root, entries = PAYLOAD_ENTRIES) {
  const out = [];
  const stack = entries.map((entry) => entry).reverse();
  while (stack.length > 0) {
    const relative = stack.pop();
    const full = path.join(root, relative);
    const stat = fs.lstatSync(full);
    if (stat.isSymbolicLink()) {
      out.push({ relative, kind: "symlink", mode: stat.mode & 0o7777, target: fs.readlinkSync(full) });
    } else if (stat.isDirectory()) {
      out.push({ relative, kind: "dir", mode: stat.mode & 0o7777 });
      for (const name of fs.readdirSync(full)) stack.push(path.join(relative, name));
    } else if (stat.isFile()) {
      out.push({ relative, kind: "file", mode: stat.mode & 0o7777, bytes: stat.size });
    } else {
      out.push({ relative, kind: "other", mode: stat.mode & 0o7777 });
    }
  }
  out.sort((a, b) => Buffer.compare(Buffer.from(a.relative), Buffer.from(b.relative)));
  return out;
}

/**
 * Applies MODE_POLICY to every packed entry, in place. Idempotent. Returns the number of entries
 * whose mode actually changed, which is the number the builder's umask would otherwise have leaked
 * into the archive (0 on a host that already runs with umask 0077, 17633 on a stock CI runner).
 */
export function normalizeModes(root, entries = PAYLOAD_ENTRIES) {
  let changed = 0;
  for (const entry of walkTree(root, entries)) {
    if (entry.kind === "symlink") continue; // lchmod is a no-op on Linux; tar records 0777 either way.
    if (entry.kind === "other") continue; // rejected by the build before this runs.
    const wanted = entry.kind === "dir" ? MODE_POLICY.dir
      : (entry.mode & 0o111) !== 0 ? MODE_POLICY.executable
      : MODE_POLICY.file;
    if (entry.mode !== wanted) {
      fs.chmodSync(path.join(root, entry.relative), wanted);
      changed += 1;
    }
  }
  return changed;
}

/**
 * The normalized per-entry manifest: one line per entry, `<kind> <mode> <payload> <path>`, where
 * payload is the file's sha256, `-` for a directory, and the link target for a symlink. Sorted by
 * path bytes, so the manifest is a pure function of the tree.
 *
 * Two digests come out of it, and they answer different questions:
 *   - contentSha256: the same lines with the mode column dropped. Equal digests mean every path has
 *     the same kind, the same bytes and the same symlink target — the payload is the same content,
 *     whatever the archive digest says.
 *   - sha256: the lines as written, modes included. This is the payload identity in full; a tar
 *     header difference shows up here and nowhere else.
 * Comparing aggregate counts (files/dirs/symlinks/bytes) proves neither, which is how the v26 build
 * passed every tree check and still packed a different archive.
 */
export function treeManifest(root, entries = PAYLOAD_ENTRIES) {
  const walked = walkTree(root, entries);
  const lines = [];
  const contentLines = [];
  let files = 0;
  let dirs = 0;
  let symlinks = 0;
  let unpacked = 0;
  let longest = 0;
  for (const entry of walked) {
    const mode = entry.mode.toString(8).padStart(4, "0");
    longest = Math.max(longest, entry.relative.length);
    if (entry.kind === "file") {
      files += 1;
      unpacked += entry.bytes;
      const digest = sha256(fs.readFileSync(path.join(root, entry.relative)));
      lines.push(`f ${mode} ${digest} ${entry.relative}`);
      contentLines.push(`f ${digest} ${entry.relative}`);
    } else if (entry.kind === "dir") {
      dirs += 1;
      lines.push(`d ${mode} - ${entry.relative}`);
      contentLines.push(`d - ${entry.relative}`);
    } else if (entry.kind === "symlink") {
      symlinks += 1;
      lines.push(`l ${mode} ${entry.target} ${entry.relative}`);
      contentLines.push(`l ${entry.target} ${entry.relative}`);
    } else {
      throw new Error(`unexpected non-file entry ${entry.relative}`);
    }
  }
  return {
    lines,
    text: `${lines.join("\n")}\n`,
    sha256: sha256(Buffer.from(`${lines.join("\n")}\n`)),
    contentSha256: sha256(Buffer.from(`${contentLines.join("\n")}\n`)),
    files,
    dirs,
    symlinks,
    unpacked,
    longest,
  };
}

/** Packs [cwd] into [target] with the pinned tar invocation. Returns the archive's identity. */
export function packTree(cwd, target, entries = PAYLOAD_ENTRIES) {
  fs.mkdirSync(path.dirname(target), { recursive: true });
  execFileSync("tar", [...TAR_ARGS, "-cf", target, ...entries], {
    cwd, stdio: ["ignore", "inherit", "inherit"],
  });
  const buffer = fs.readFileSync(target);
  return { bytes: buffer.length, sha256: sha256(buffer) };
}

/**
 * A compact, reviewable difference between two manifests, for the failure message: the first
 * [limit] lines that are missing from, or added to, [actual] relative to [expected].
 */
export function manifestDiff(expectedText, actualText, limit = 10) {
  const expected = new Set(expectedText.split("\n").filter(Boolean));
  const actual = new Set(actualText.split("\n").filter(Boolean));
  const missing = [...expected].filter((line) => !actual.has(line));
  const added = [...actual].filter((line) => !expected.has(line));
  const shown = [
    ...missing.slice(0, limit).map((line) => `- ${line}`),
    ...added.slice(0, limit).map((line) => `+ ${line}`),
  ];
  return {
    missing: missing.length,
    added: added.length,
    text: shown.length === 0 ? "(no line differs)" : shown.join("\n"),
  };
}
