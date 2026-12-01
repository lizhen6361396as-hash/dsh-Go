/**
 * The Pi payload must pack to the same bytes on any builder.
 *
 * v26 build 46141209905 failed the digest gate with every tree check green: 17641 entries, 16150
 * files, 1483 directories, 8 symlinks, the same unpacked byte total, the same entry symlink — and an
 * archive of 26284110 bytes / f0bb0b84… instead of the pinned 26282567 bytes / 33ef3224….
 *
 * The cause was the builder's umask. `npm ci` creates the tree with `0666 & ~umask`, `tar` writes
 * `st_mode` into every header, and the pin was measured on a host with umask 0077 (0600/0700) while a
 * GitHub runner has 0022 (0644/0755). Repacking the pinned tree with only the modes changed produced
 * exactly the CI digest, byte for byte, with all 17641 entries' content identical.
 *
 * These tests hold the two halves of the fix: the packer forces the modes, and the manifest pins the
 * content so "the counts agree" can never again stand in for "the content is the same".
 */
import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {
  MODE_POLICY, PAYLOAD_ENTRIES, manifestDiff, normalizeModes, packTree, treeManifest,
} from "../pi/pi-pack.mjs";

const sha256 = (buffer) => createHash("sha256").update(buffer).digest("hex");

/** A tree shaped like the payload: two root files, a package, an executable and a bin symlink. */
function installLike(root, umask) {
  const dirMode = 0o777 & ~umask;
  const fileMode = 0o666 & ~umask;
  const execMode = 0o777 & ~umask;
  fs.rmSync(root, { recursive: true, force: true });
  const make = (relative) => {
    fs.mkdirSync(path.dirname(path.join(root, relative)), { recursive: true });
    fs.chmodSync(path.dirname(path.join(root, relative)), dirMode);
  };
  for (const relative of ["package.json", "package-lock.json"]) {
    make(relative, fileMode);
    fs.writeFileSync(path.join(root, relative), `{"name":"fixture","entry":"${relative}"}\n`, { mode: fileMode });
    fs.chmodSync(path.join(root, relative), fileMode);
  }
  make("node_modules/pkg/index.js", fileMode);
  fs.writeFileSync(path.join(root, "node_modules/pkg/index.js"), "#!/usr/bin/env node\nconsole.log(1);\n", { mode: execMode });
  fs.chmodSync(path.join(root, "node_modules/pkg/index.js"), execMode);
  make("node_modules/pkg/data.json", fileMode);
  fs.writeFileSync(path.join(root, "node_modules/pkg/data.json"), '{"ok":true}\n', { mode: fileMode });
  fs.chmodSync(path.join(root, "node_modules/pkg/data.json"), fileMode);
  make("node_modules/.bin/pkg", fileMode);
  fs.symlinkSync("../pkg/index.js", path.join(root, "node_modules/.bin/pkg"));
  // npm leaves every directory at 0777 & ~umask; the deepest one is created last.
  fs.mkdirSync(path.join(root, "node_modules/pkg/nested"), { recursive: true });
  fs.chmodSync(path.join(root, "node_modules/pkg/nested"), dirMode);
  fs.chmodSync(path.join(root, "node_modules/pkg"), dirMode);
  fs.chmodSync(path.join(root, "node_modules/.bin"), dirMode);
  fs.chmodSync(path.join(root, "node_modules"), dirMode);
  fs.chmodSync(root, dirMode);
}

function fixture(t, name) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), `pi-asset-${name}-`));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return root;
}

test("an unnormalized tree packs differently under umask 0022 and 0077", (t) => {
  const base = fixture(t, "umask");
  const ci = path.join(base, "ci");
  const phone = path.join(base, "phone");
  installLike(ci, 0o022);
  installLike(phone, 0o077);

  // The regression, exactly: same entries, same bytes, different tar headers.
  const a = packTree(ci, path.join(base, "ci.tar.gz"), PAYLOAD_ENTRIES);
  const b = packTree(phone, path.join(base, "phone.tar.gz"), PAYLOAD_ENTRIES);
  assert.notEqual(a.sha256, b.sha256, "the umask must not be able to hide behind the digest");
  const ca = treeManifest(ci, PAYLOAD_ENTRIES);
  const cb = treeManifest(phone, PAYLOAD_ENTRIES);
  assert.equal(ca.contentSha256, cb.contentSha256, "the content is identical; only the modes differ");
  assert.notEqual(ca.sha256, cb.sha256, "the manifest still records the mode difference");
  assert.deepEqual(
    { files: ca.files, dirs: ca.dirs, symlinks: ca.symlinks, unpacked: ca.unpacked },
    { files: cb.files, dirs: cb.dirs, symlinks: cb.symlinks, unpacked: cb.unpacked },
    "and every aggregate count agrees, which is why counts never proved anything",
  );
});

test("normalized modes make the payload digest independent of the builder umask", (t) => {
  const base = fixture(t, "normalized");
  const ci = path.join(base, "ci");
  const phone = path.join(base, "phone");
  installLike(ci, 0o022);
  installLike(phone, 0o077);

  assert.ok(normalizeModes(ci) > 0, "a 0022 tree needs normalizing");
  assert.equal(normalizeModes(phone), 0, "a 0077 tree already matches the policy");

  const a = packTree(ci, path.join(base, "ci.tar.gz"), PAYLOAD_ENTRIES);
  const b = packTree(phone, path.join(base, "phone.tar.gz"), PAYLOAD_ENTRIES);
  assert.equal(a.sha256, b.sha256, "the same tree must pack to the same archive on any builder");
  assert.equal(a.bytes, b.bytes);
  assert.equal(treeManifest(ci, PAYLOAD_ENTRIES).sha256, treeManifest(phone, PAYLOAD_ENTRIES).sha256);
});

test("normalizeModes applies the policy, keeps executability and is idempotent", (t) => {
  const root = fixture(t, "policy");
  installLike(root, 0o022);
  normalizeModes(root);
  const mode = (relative) => fs.lstatSync(path.join(root, relative)).mode & 0o7777;

  assert.equal(mode("node_modules"), MODE_POLICY.dir);
  assert.equal(mode("node_modules/pkg/nested"), MODE_POLICY.dir);
  assert.equal(mode("package.json"), MODE_POLICY.file);
  assert.equal(mode("node_modules/pkg/data.json"), MODE_POLICY.file);
  assert.equal(mode("node_modules/pkg/index.js"), MODE_POLICY.executable);
  assert.equal(mode("node_modules/pkg/index.js") & 0o100, 0o100, "the executable bit survives");
  assert.equal(normalizeModes(root), 0, "a second pass changes nothing");
});

test("a content change with identical sizes still fails the manifest gate", (t) => {
  const base = fixture(t, "content");
  const a = path.join(base, "a");
  const b = path.join(base, "b");
  installLike(a, 0o022);
  installLike(b, 0o022);
  // Same path, same length, different bytes: counts and the unpacked byte total agree.
  fs.writeFileSync(path.join(b, "node_modules/pkg/data.json"), '{"ok":fals}\n');

  const ma = treeManifest(a, PAYLOAD_ENTRIES);
  const mb = treeManifest(b, PAYLOAD_ENTRIES);
  assert.equal(ma.unpacked, mb.unpacked, "the byte total is unchanged");
  assert.equal(ma.files, mb.files);
  assert.notEqual(ma.contentSha256, mb.contentSha256, "but the content digest is not");
  assert.notEqual(ma.sha256, mb.sha256);

  const diff = manifestDiff(ma.text, mb.text);
  assert.equal(diff.missing, 1);
  assert.equal(diff.added, 1);
  assert.match(diff.text, /node_modules\/pkg\/data\.json/);
});

test("the manifest is a pure function of the tree, not of walk order or mtimes", (t) => {
  const base = fixture(t, "stable");
  const root = path.join(base, "tree");
  installLike(root, 0o022);
  normalizeModes(root);
  const first = treeManifest(root, PAYLOAD_ENTRIES);

  // Touch every mtime; tar is pinned to --mtime=@0, and the manifest must not care either.
  const stamp = new Date("2001-02-03T04:05:06Z");
  const stack = [...PAYLOAD_ENTRIES];
  while (stack.length > 0) {
    const relative = stack.pop();
    const full = path.join(root, relative);
    const stat = fs.lstatSync(full);
    if (stat.isSymbolicLink()) continue;
    fs.utimesSync(full, stamp, stamp);
    if (stat.isDirectory()) for (const name of fs.readdirSync(full)) stack.push(path.join(relative, name));
  }
  const second = treeManifest(root, PAYLOAD_ENTRIES);
  assert.equal(second.sha256, first.sha256);
  assert.deepEqual(second.lines, first.lines);
  assert.equal(sha256(Buffer.from(first.text)), first.sha256,
    "the recorded digest is the digest of the recorded text");
});
