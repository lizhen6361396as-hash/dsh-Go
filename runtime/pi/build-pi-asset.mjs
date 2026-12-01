#!/usr/bin/env node
/**
 * Builds the Pi Coding Agent payload that the app stages into the guest on a fresh or reset
 * runtime, and writes it as a private CI asset next to the APK's other assets.
 *
 *   node runtime/pi/build-pi-asset.mjs                 # build into runtime/out/<abi>/assets/pi
 *   node runtime/pi/build-pi-asset.mjs --out /tmp/pi   # stage somewhere else (never packaged)
 *   node runtime/pi/build-pi-asset.mjs --abi arm64-v8a # one ABI only
 *   node runtime/pi/build-pi-asset.mjs --check         # verify pins and an existing payload only
 *
 * Nothing here runs on the phone. The phone never downloads Pi: it extracts the asset this
 * script produced (see PiProvision.kt). Network is needed at build time only, for the registry.
 *
 * Trust chain, in order:
 *   1. runtime/locks/pi-1.7.0/package-lock.json is pinned by sha256; every entry carries the
 *      registry `integrity` of the exact tarball, so `npm ci` cannot substitute a package.
 *   2. the official pi-coding-agent tarball is downloaded separately and checked against the
 *      sha512/sha1/byte count recorded in pin.json (belt and braces around step 1).
 *   3. the installed tree is checked against the pin: entry point, per-package versions, file and
 *      symlink counts, unpacked bytes, longest path, and a normalized per-entry manifest
 *      (path, kind, mode, file sha256, symlink target) that pins the content itself — aggregate
 *      counts are not a content identity, because a whole-tree mode change keeps every count.
 *   4. the packed payload is checked against the pinned sha256. A different digest fails the
 *      build; PI_PAYLOAD_DIGEST_ALLOW=<sha256> accepts a new one deliberately.
 *   5. licenses are collected and gated: a package with no bundled text and no pinned text fails
 *      the build unless pin.json lists it under licenses.declaredOnly with a reason.
 */
import { createHash } from "node:crypto";
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import {
  MODE_POLICY, PAYLOAD_ENTRIES, normalizeModes, packTree, treeManifest,
} from "./pi-pack.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO = path.resolve(HERE, "..", "..");
const LOCK_DIR = path.join(REPO, "runtime", "locks", "pi-1.7.0");
const CACHE = path.join(REPO, "runtime", ".cache", "pi");

const args = process.argv.slice(2);
const flag = (name, fallback = undefined) => {
  const at = args.indexOf(name);
  if (at < 0) return fallback;
  const value = args[at + 1];
  if (value === undefined || value.startsWith("--")) throw new Error(`${name} needs a value`);
  return value;
};
const has = (name) => args.includes(name);

const OUT = path.resolve(flag("--out", path.join(REPO, "runtime", "out")));
const ABIS = flag("--abi", "arm64-v8a,x86_64").split(",").map((s) => s.trim()).filter(Boolean);
const CHECK_ONLY = has("--check");

const sha256 = (buffer) => createHash("sha256").update(buffer).digest("hex");
const sha512Base64 = (buffer) => createHash("sha512").update(buffer).digest("base64");
const sha1 = (buffer) => createHash("sha1").update(buffer).digest("hex");
const fileSha256 = (file) => sha256(fs.readFileSync(file));
const bytes = (n) => `${n} bytes`;

function fail(message) {
  console.error(`build-pi-asset: ${message}`);
  process.exit(1);
}

function log(message) {
  console.log(`[pi-asset] ${message}`);
}

// npm creates the tree with `0666 & ~umask` / `0777 & ~umask`, so the builder's umask decides the
// permission bits tar writes into every header. The pin was measured with umask 0077; a stock CI
// runner has 0022, and the same 17641 entries then pack to a different digest (+1543 bytes) with
// every count, size and file byte unchanged. Fix the umask here so `npm ci` cannot leak it, and let
// normalizeModes() (below) make the archive independent of it either way.
process.umask(0o077);

const pin = JSON.parse(fs.readFileSync(path.join(LOCK_DIR, "pin.json"), "utf8"));

// ── 1. the committed inputs ─────────────────────────────────────────────────────────────────

function verifyInputs() {
  const packageJson = path.join(LOCK_DIR, "package.json");
  const lockfile = path.join(LOCK_DIR, "package-lock.json");
  for (const [file, expected, label] of [
    [packageJson, pin.lock.packageJsonSha256, "package.json"],
    [lockfile, pin.lock.lockfileSha256, "package-lock.json"],
  ]) {
    const actual = fileSha256(file);
    if (actual !== expected) fail(`${label} sha256 ${actual} != pinned ${expected}`);
  }
  const lock = JSON.parse(fs.readFileSync(lockfile, "utf8"));
  if (lock.lockfileVersion !== pin.lock.lockfileVersion) {
    fail(`lockfileVersion ${lock.lockfileVersion} != pinned ${pin.lock.lockfileVersion}`);
  }
  const entries = Object.keys(lock.packages).filter((key) => key !== "");
  if (entries.length !== pin.lock.packages) fail(`${entries.length} lock entries != pinned ${pin.lock.packages}`);
  const root = lock.packages[""];
  const wanted = root?.dependencies?.[pin.package.name];
  if (wanted !== pin.package.version) fail(`lockfile pins ${wanted}, not ${pin.package.version}`);
  for (const [name, text] of Object.entries(pin.licenses.texts)) {
    const file = path.join(LOCK_DIR, "licenses", name);
    if (!fs.existsSync(file)) fail(`missing pinned license text ${name}`);
    const actual = fileSha256(file);
    if (actual !== text.sha256) fail(`license ${name} sha256 ${actual} != pinned ${text.sha256}`);
  }
  log(`inputs pinned: ${pin.package.name}@${pin.package.version}, ${entries.length} lock entries, ` +
    `${Object.keys(pin.licenses.texts).length} license texts`);
  return { lock, entries };
}

// ── 2. the official tarball ─────────────────────────────────────────────────────────────────

async function verifyTarball(registry) {
  fs.mkdirSync(CACHE, { recursive: true });
  const cached = path.join(CACHE, `pi-coding-agent-${pin.package.version}.tgz`);
  let buffer = null;
  if (fs.existsSync(cached) && sha1(fs.readFileSync(cached)) === pin.tarball.sha1) {
    buffer = fs.readFileSync(cached);
    log(`official tarball: cache hit (${bytes(buffer.length)})`);
  } else {
    const url = registry
      ? `${registry.replace(/\/$/, "")}/@earendil-works/pi-coding-agent/-/pi-coding-agent-${pin.package.version}.tgz`
      : pin.tarball.url;
    const response = await fetch(url);
    if (!response.ok) fail(`tarball download failed: HTTP ${response.status} from ${url}`);
    buffer = Buffer.from(await response.arrayBuffer());
    fs.writeFileSync(cached, buffer);
    log(`official tarball: downloaded ${bytes(buffer.length)} from ${url}`);
  }
  if (buffer.length !== pin.tarball.bytes) fail(`tarball ${buffer.length} bytes != pinned ${pin.tarball.bytes}`);
  if (sha512Base64(buffer) !== pin.tarball.sha512) fail("tarball sha512 does not match the pin");
  if (sha1(buffer) !== pin.tarball.sha1) fail("tarball sha1 does not match the pin");
  log("official tarball: sha512, sha1 and byte count match the pin");
}

// ── 3. the production install tree ──────────────────────────────────────────────────────────

function installTree(registry) {
  const work = fs.mkdtempSync(path.join(os.tmpdir(), "pi-payload-"));
  fs.copyFileSync(path.join(LOCK_DIR, "package.json"), path.join(work, "package.json"));
  fs.copyFileSync(path.join(LOCK_DIR, "package-lock.json"), path.join(work, "package-lock.json"));
  const env = {
    ...process.env,
    npm_config_audit: "false",
    npm_config_fund: "false",
    npm_config_progress: "false",
    npm_config_update_notifier: "false",
    npm_config_ignore_scripts: "true",
  };
  if (registry) env.npm_config_registry = registry;
  try {
    execFileSync("npm", ["ci", "--omit=dev", "--ignore-scripts", "--no-audit", "--no-fund", "--loglevel=error"], {
      cwd: work, env, stdio: ["ignore", "inherit", "inherit"],
    });
  } catch (error) {
    fs.rmSync(work, { recursive: true, force: true });
    fail(`npm ci failed: ${error.message}`);
  }
  log(`installed production tree in ${work}`);
  return work;
}

/** Every path under [root], following nothing: symlinks are entries, not targets. */
function walk(root) {
  const out = [];
  const stack = [root];
  while (stack.length > 0) {
    const dir = stack.pop();
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      const relative = path.relative(root, full);
      const stat = fs.lstatSync(full);
      if (stat.isSymbolicLink()) out.push({ relative, kind: "symlink", target: fs.readlinkSync(full) });
      else if (stat.isDirectory()) {
        out.push({ relative, kind: "dir" });
        stack.push(full);
      } else if (stat.isFile()) out.push({ relative, kind: "file", bytes: stat.size });
      else out.push({ relative, kind: "other" });
    }
  }
  return out;
}

function verifyTree(work, lock) {
  const entries = walk(path.join(work, "node_modules"));
  const files = entries.filter((e) => e.kind === "file");
  const dirs = entries.filter((e) => e.kind === "dir");
  const links = entries.filter((e) => e.kind === "symlink");
  const other = entries.filter((e) => e.kind === "other");
  if (other.length > 0) fail(`unexpected non-file entries: ${other.map((e) => e.relative).slice(0, 5).join(", ")}`);
  if (files.length !== pin.tree.files) fail(`${files.length} files != pinned ${pin.tree.files}`);
  if (dirs.length !== pin.tree.dirs) fail(`${dirs.length} dirs != pinned ${pin.tree.dirs}`);
  if (links.length !== pin.tree.symlinks) fail(`${links.length} symlinks != pinned ${pin.tree.symlinks}`);

  const entry = path.join(work, pin.tree.entry);
  if (!fs.existsSync(entry)) fail(`entry point ${pin.tree.entry} is missing`);
  const target = fs.readlinkSync(entry);
  if (target !== pin.tree.entryTarget) fail(`entry symlink -> ${target} != pinned ${pin.tree.entryTarget}`);

  // Every locked package is installed at exactly its locked version.
  for (const [key, meta] of Object.entries(lock.packages)) {
    if (key === "" || meta.link) continue;
    const manifest = path.join(work, key, "package.json");
    if (!fs.existsSync(manifest)) fail(`locked package ${key} is not installed`);
    const installed = JSON.parse(fs.readFileSync(manifest, "utf8"));
    if (installed.version !== meta.version) fail(`${key} installed ${installed.version} != locked ${meta.version}`);
  }

  const unpacked = files.reduce((sum, e) => sum + e.bytes, 0);
  const longest = entries.reduce((max, e) => Math.max(max, e.relative.length), 0);
  // Both were recorded in the pin and never checked, so a tree that had the right shape but the
  // wrong bytes or the wrong deepest path still passed.
  if (unpacked !== pin.tree.unpackedFileBytes) {
    fail(`unpacked file bytes ${unpacked} != pinned ${pin.tree.unpackedFileBytes}`);
  }
  if (longest !== pin.tree.maxPathLength) fail(`longest path ${longest} != pinned ${pin.tree.maxPathLength}`);
  log(`tree: ${files.length} files, ${dirs.length} dirs, ${links.length} symlinks, ` +
    `${bytes(unpacked)}, longest path ${longest}`);
  return { files, dirs, links, unpacked, longest };
}

// ── 3b. the content identity of that tree ───────────────────────────────────────────────────

/**
 * Normalizes the modes and returns the manifest of exactly the entries that get packed. The gate is
 * on the manifest, not on the counts: `pin.tree.manifestSha256` covers path, kind, mode, file sha256
 * and symlink target, and `pin.tree.contentSha256` covers the same lines without the mode column, so
 * a failure says which of the two drifted instead of only that a digest is wrong.
 */
function verifyManifest(work) {
  const changed = normalizeModes(work);
  const tree = treeManifest(work, PAYLOAD_ENTRIES);
  log(`manifest: ${tree.lines.length} entries (${tree.files} files, ${tree.dirs} dirs, ` +
    `${tree.symlinks} symlinks), modes normalized on ${changed} entries, sha256 ${tree.sha256}`);
  if (pin.tree.contentSha256 && tree.contentSha256 !== pin.tree.contentSha256) {
    fail(`tree content sha256 ${tree.contentSha256} != pinned ${pin.tree.contentSha256}: ` +
      `the payload content itself changed (paths, bytes or symlink targets), not just its packing`);
  }
  if (pin.tree.manifestSha256 && tree.sha256 !== pin.tree.manifestSha256) {
    fail(`tree manifest sha256 ${tree.sha256} != pinned ${pin.tree.manifestSha256}: the content is ` +
      `the same but the recorded modes are not (mode policy ${JSON.stringify(MODE_POLICY)})`);
  }
  return tree;
}

// ── 4. the deterministic payload ────────────────────────────────────────────────────────────

function pack(work, target) {
  const packed = packTree(work, target, PAYLOAD_ENTRIES);
  const digest = packed.sha256;
  log(`payload: ${bytes(packed.bytes)} sha256 ${digest}`);
  const allow = process.env.PI_PAYLOAD_DIGEST_ALLOW;
  if (digest !== pin.payload.sha256 && digest !== allow) {
    fail(`payload sha256 ${digest} != pinned ${pin.payload.sha256}; ` +
      `if this change is intended, re-record pin.json payload.{bytes,sha256} ` +
      `(or pass PI_PAYLOAD_DIGEST_ALLOW=${digest} for a one-off run)`);
  }
  if (digest !== pin.payload.sha256) log(`payload: accepted ${digest} through PI_PAYLOAD_DIGEST_ALLOW`);
  return { bytes: packed.bytes, sha256: digest };
}

// ── 5. licenses ─────────────────────────────────────────────────────────────────────────────

const LICENSE_FILE = /^(licen[cs]e|copying|notice)(\.|-|$)/i;

function inventory(work) {
  const root = path.join(work, "node_modules");
  const out = [];
  const stack = [""];
  while (stack.length > 0) {
    const dir = stack.pop();
    for (const entry of fs.readdirSync(path.join(root, dir), { withFileTypes: true })) {
      if (!entry.isDirectory()) continue;
      const relative = dir ? path.join(dir, entry.name) : entry.name;
      if (entry.name.startsWith("@")) {
        stack.push(relative);
        continue;
      }
      const manifestPath = path.join(root, relative, "package.json");
      if (!fs.existsSync(manifestPath)) continue;
      const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
      const files = fs.readdirSync(path.join(root, relative)).filter((name) => LICENSE_FILE.test(name));
      out.push({
        name: manifest.name ?? relative,
        version: manifest.version ?? "?",
        spdx: manifest.license ?? (Array.isArray(manifest.licenses) ? manifest.licenses.map((l) => l.type).join(" OR ") : "UNKNOWN"),
        dir: path.join(root, relative),
        files: files.sort(),
      });
    }
  }
  return out.sort((a, b) => a.name.localeCompare(b.name));
}

function notices(packages) {
  const pinnedFor = new Map();
  for (const [file, meta] of Object.entries(pin.licenses.texts)) {
    for (const name of meta.covers) pinnedFor.set(name, file);
  }
  const gaps = [];
  const lines = [];
  lines.push(`Third-party notices for the bundled Pi Coding Agent payload`);
  lines.push(`===========================================================`);
  lines.push("");
  lines.push(`${pin.package.name} ${pin.package.version} — ${pin.package.license} (${pin.package.licenseHolder})`);
  lines.push(`Upstream: ${pin.package.upstream} (tag ${pin.package.upstreamTag})`);
  lines.push(`Payload sha256: ${pin.payload.sha256}`);
  lines.push("");
  lines.push(`Bundled verbatim from the npm production install of runtime/locks/pi-1.7.0/package-lock.json.`);
  lines.push(`License texts that a package does not ship are reproduced below from the pinned copy in`);
  lines.push(`runtime/locks/pi-1.7.0/licenses/, verified by sha256 at build time.`);
  lines.push("");
  lines.push(`Inventory (${packages.length} packages)`);
  lines.push("-".repeat(72));
  for (const p of packages) {
    const pinned = pinnedFor.get(p.name);
    const source = p.files.length > 0 ? `bundled:${p.files.join(",")}`
      : pinned ? `pinned:${pinned}`
      : pin.licenses.declaredOnly[p.name] ? `declared-only:${pin.licenses.declaredOnly[p.name].spdx}`
      : "MISSING";
    if (source === "MISSING") gaps.push(`${p.name}@${p.version}`);
    lines.push(`${p.name}@${p.version}  ${p.spdx}  ${source}`);
  }
  if (gaps.length > 0) {
    fail(`no license text for ${gaps.join(", ")}; add a pinned text under pin.json licenses.texts ` +
      `or record it under licenses.declaredOnly with a reason`);
  }
  for (const [file, meta] of Object.entries(pin.licenses.texts)) {
    lines.push("");
    lines.push("=".repeat(72));
    lines.push(`${meta.spdx} — ${meta.source}`);
    lines.push(`covers: ${meta.covers.join(", ")}`);
    if (meta.why) lines.push(`why: ${meta.why}`);
    lines.push("=".repeat(72));
    lines.push("");
    lines.push(fs.readFileSync(path.join(LOCK_DIR, "licenses", file), "utf8").trimEnd());
  }
  const declared = Object.entries(pin.licenses.declaredOnly);
  if (declared.length > 0) {
    lines.push("");
    lines.push("=".repeat(72));
    lines.push("Declared license identifiers without a published license text");
    lines.push("=".repeat(72));
    for (const [name, meta] of declared) {
      lines.push(`${name}@${meta.version} — declared ${meta.spdx} — ${meta.repository}`);
      lines.push(`  ${meta.why}`);
    }
  }
  lines.push("");
  return lines.join("\n");
}

function writeBundledLicenses(work, packages, target) {
  fs.mkdirSync(target, { recursive: true });
  let copied = 0;
  for (const p of packages) {
    for (const file of p.files) {
      const safe = `${p.name.replace(/^@/, "").replace(/\//g, "__")}@${p.version}`;
      const dest = path.join(target, safe, file);
      fs.mkdirSync(path.dirname(dest), { recursive: true });
      fs.copyFileSync(path.join(p.dir, file), dest);
      copied += 1;
    }
  }
  log(`licenses: ${copied} bundled license files copied, ${Object.keys(pin.licenses.texts).length} pinned texts`);
}

// ── main ────────────────────────────────────────────────────────────────────────────────────

const { lock } = verifyInputs();
const registry = flag("--registry", process.env.PI_REGISTRY || "");
await verifyTarball(registry);

if (CHECK_ONLY) {
  for (const abi of ABIS) {
    const dir = path.join(OUT, abi, "assets", "pi");
    const asset = path.join(dir, pin.payload.asset);
    if (!fs.existsSync(asset)) fail(`--check: ${asset} is missing`);
    const digest = fileSha256(asset);
    if (digest !== pin.payload.sha256) fail(`--check: ${asset} sha256 ${digest} != pinned ${pin.payload.sha256}`);
    const manifest = JSON.parse(fs.readFileSync(path.join(dir, "manifest.json"), "utf8"));
    if (manifest.payload?.sha256 !== digest) fail(`--check: manifest.json of ${abi} does not describe the payload`);
    // The manifest of the tree that was packed travels with the payload, so a later run — or another
    // machine — can tell a content change from a packing change without the 26 MB archive.
    const recorded = path.join(OUT, abi, "pi-tree-manifest.txt");
    if (fs.existsSync(recorded)) {
      const actual = fileSha256(recorded);
      if (pin.tree.manifestSha256 && actual !== pin.tree.manifestSha256) {
        fail(`--check: ${recorded} sha256 ${actual} != pinned ${pin.tree.manifestSha256}`);
      }
      if (manifest.tree?.manifestSha256 && manifest.tree.manifestSha256 !== actual) {
        fail(`--check: ${abi} manifest.json does not describe ${path.basename(recorded)}`);
      }
    }
    log(`--check: ${abi} payload matches the pin (${digest})`);
  }
  process.exit(0);
}

const work = installTree(registry);
let tree;
let packages;
let treeIdentity;
try {
  tree = verifyTree(work, lock);
  treeIdentity = verifyManifest(work);
  packages = inventory(work);
} catch (error) {
  fs.rmSync(work, { recursive: true, force: true });
  throw error;
}

const manifest = {
  schema: 1,
  name: pin.package.name,
  version: pin.package.version,
  license: pin.package.license,
  licenseHolder: pin.package.licenseHolder,
  guestPath: pin.tree.guestPath,
  entry: pin.tree.entry,
  nodeEngine: pin.package.nodeEngine,
  payload: { asset: pin.payload.asset, format: pin.payload.format, bytes: pin.payload.bytes, sha256: pin.payload.sha256 },
  tree: {
    files: tree.files.length,
    dirs: tree.dirs.length,
    symlinks: tree.links.length,
    unpackedBytes: tree.unpacked,
    maxPathLength: tree.longest,
    manifestSha256: treeIdentity.sha256,
    contentSha256: treeIdentity.contentSha256,
    modePolicy: MODE_POLICY,
  },
  source: {
    tarballSha512: pin.tarball.sha512,
    tarballSha1: pin.tarball.sha1,
    lockfileSha256: pin.lock.lockfileSha256,
  },
  notices: "NOTICES.txt",
};
const noticesText = notices(packages);

for (const abi of ABIS) {
  const target = path.join(OUT, abi, "assets", "pi");
  fs.rmSync(target, { recursive: true, force: true });
  fs.mkdirSync(target, { recursive: true });
  const asset = path.join(target, pin.payload.asset);
  const packed = pack(work, asset);
  manifest.payload = { ...manifest.payload, ...packed };
  fs.writeFileSync(path.join(target, "manifest.json"), `${JSON.stringify(manifest, null, 2)}\n`);
  fs.writeFileSync(path.join(target, "NOTICES.txt"), noticesText);
  // Deliberately outside assets/: gradle packs that whole directory into the APK, and this file is
  // build evidence, not payload.
  fs.writeFileSync(path.join(OUT, abi, "pi-tree-manifest.txt"), treeIdentity.text);
  writeBundledLicenses(work, packages, path.join(target, "licenses"));
  log(`wrote ${path.relative(REPO, target)}`);
}

fs.rmSync(work, { recursive: true, force: true });
log(`done: ${manifest.name}@${manifest.version}, payload ${bytes(manifest.payload.bytes)} ` +
  `sha256 ${manifest.payload.sha256}, ${manifest.tree.files} files`);
