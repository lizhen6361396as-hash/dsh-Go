# Pi Coding Agent 1.7.0 — private CI asset + guest staging

The app runs Pi from `opt/dsh-go/pi` inside the guest rootfs (`PiProcess.TRIED[0]`). That tree is
not part of the runtime archive and `ResetKeep` does not keep it, so **a fresh install or a
「重置运行环境」 leaves the guest without Pi** and every start fails with `pi_not_installed`. Until
now the tree only existed because it had been installed by hand.

This directory fixes that without any network on the phone:

| piece | what it does |
|---|---|
| `runtime/locks/pi-1.7.0/` | the pinned inputs: `package.json`, `package-lock.json`, `pin.json` (every digest), and the license texts a package does not ship |
| `runtime/pi/build-pi-asset.mjs` | build-time only: verifies the pins, installs the production tree with `npm ci`, checks its shape, packs a deterministic `tar.gz`, collects notices, writes `assets/pi/` |
| `app/.../pi/PiProvision.kt` | the staging decision: stage only when the guest has no Pi, never overwrite, never touch `/root`, never stage during an engine upgrade |
| `app/.../pi/PiPayloadTar.kt` | a strict `tar.gz` reader (`java.nio.file` only, so it is testable on a plain JVM) |
| `app/.../pi/PiProcess.kt` | one call before the executable is resolved |

Nothing here downloads anything at runtime, reads a credential, touches a model configuration,
rebuilds the runtime, or changes what the runtime reports about itself.

## 1. Trust chain

1. `package-lock.json` is pinned by sha256 (`pin.json.lock.lockfileSha256`), and every entry carries
   the registry `integrity` of the exact tarball, so `npm ci` cannot substitute a package.
2. The official `@earendil-works/pi-coding-agent` tarball is downloaded separately and checked
   against the recorded byte count, sha512 and sha1 — belt and braces around step 1.

   | | |
   |---|---|
   | version | 1.7.0 (MIT, Copyright (c) 2026 Earendil Inc.) |
   | bytes | 8 016 090 |
   | sha512 | `opRelA1oqV/o+cByICMYU87oiHuICeCkghHMqsZsDwDz9F6qo8HFhoH4J/wZkr6tBeFor7ryOSwEmpZsusYrbA==` |
   | sha1 | `c7eacb2e8f8a187587fb60cf340d9edf26a6565e` |
   | upstream | `github.com/earendil-works/pi`, tag `v1.7.0` |

3. The installed tree is checked against the pin: entry point and its symlink target, every locked
   package at its locked version, file/dir/symlink counts, unpacked bytes, longest path, and a
   **normalized per-entry manifest** — one line per entry, `<kind> <mode> <file sha256 | -> <path>`
   (symlinks: `<kind> <mode> <target> <path>`), sorted by path bytes — pinned as
   `tree.manifestSha256`, with `tree.contentSha256` covering the same lines without the mode column.
   Counts, byte totals and path lengths are *not* a content identity: a tree-wide permission change
   keeps all of them and still changes the archive.
4. The packed payload is checked against `pin.json.payload.sha256`
   (`33ef3224…b56171e92d`, 26 282 567 bytes). A different digest fails the build;
   `PI_PAYLOAD_DIGEST_ALLOW=<sha>` accepts a new one deliberately.

   `tar` writes `st_mode` into every header, so the digest also covers file modes, and modes come
   from two places outside this repo: `npm ci` masks by the builder's umask, and the two root files
   are copied out of the git checkout. The packer therefore sets `process.umask(0o077)` and then
   forces `MODE_POLICY` (`0700` dir, `0600` file, `0700` for entries npm shipped executable) on the
   tree before packing — the policy reproduces the recorded payload, so the digest does not move
   with the builder. It writes the manifest of exactly what it packed to
   `runtime/out/<abi>/pi-tree-manifest.txt` — deliberately *outside* `assets/`, which gradle packs
   into the APK wholesale — so a failing build on another machine can be diffed entry by entry
   without shipping the 26 MB archive.
5. Licenses are collected and gated (see §5).

**The payload is byte-identical to the tree the v4 APK already ran.** `npm ci --omit=dev
--ignore-scripts` from this lockfile reproduced all 16 156 paths of the hand-installed
`/opt/dsh-go/pi` byte for byte (content *and* mode, zero differences), and packing both trees with
the builder's flags gave the same sha256. That is what makes this asset a packaging change rather
than a new dependency.

## 2. ARM64 / native-dependency audit (the question asked first)

| package | native content | verdict |
|---|---|---|
| `@earendil-works/pi-tui` 1.7.0 | `native/linux/prebuilds/linux-arm64/linux-platform-x11.node` — ELF64, `e_machine 0xB7` (AArch64), 67 040 bytes | compatible, and **not loaded** by this app: `getNativeClipboard()` returns early unless `process.platform === "linux" && process.env.DISPLAY` (`dist/native-platform.js:29-41`), and `PiWire.guestCommand` runs the child under `env -i` with no `DISPLAY` |
| `@silvia-odwyer/photon-node` 0.3.4 | `photon_rs_bg.wasm` (`\0asm`) | architecture-independent (WASM) |
| `quickjs-wasi` 3.6.2 | `quickjs.wasm` + `extensions/*.so`, all `\0asm` (WASI modules, not ELF) | architecture-independent |
| everything else (117 packages) | no `.node`, no ELF | pure JS |
| install scripts | only `protobufjs@7.6.6` has one (`scripts/postinstall.js`), and it only prints a version-scheme warning | `--ignore-scripts` is safe; nothing is built or fetched during install |

No `os`/`cpu`-gated dependency exists in the lockfile, so the same payload serves the `arm64` and
`x64` flavors. Pi runs on the runtime's own Node (`opt/node/bin/node`, 24.22.1 ≥ the package's
`>=22.19.0`); the payload carries no interpreter.

## 3. Runtime behaviour

`PiProcess.start()` calls `PiProvisioner.ensure(rootfs, AssetPiPayloadSource(context.assets))`
before resolving the executable. The decision table, in order:

| condition | outcome | effect |
|---|---|---|
| rootfs missing, or `opt/node/bin/node` missing | `NO_RUNTIME` | nothing; the start then fails as it did before |
| a Pi tree exists at `opt/dsh-go/pi` **or** `tmp/pi-phone` | `PRESENT` | nothing — a hand install is never replaced |
| `engine.upgrade` exists next to the rootfs | `UPGRADE_PENDING` | nothing — that transaction owns `opt/dsh-go` |
| this APK has no `assets/pi/manifest.json` | `NO_ASSET` | nothing — a build without the asset behaves exactly like v4 |
| payload present and guest empty | `STAGED` | extract to `opt/dsh-go/.pi-stage-<nanotime>`, verify digest + entry, `rename` to `opt/dsh-go/pi`, write provenance |
| anything wrong (digest, entry, archive shape, manifest) | `FAILED` | staging directory removed; the start fails with the reason appended to `pi_not_installed` |

Why this covers "fresh and reset" without touching either transaction:

- a fresh install extracts the runtime archive, which has no `opt/dsh-go/pi` → the next start stages;
- a reset retires the whole rootfs and restores only `ResetKeep` paths (`root/.dsh/dsh-go`,
  `root/.dsh/skills`, `root/.agents/skills`, `root/.dsh/profiles`, `root/.dsh/cordis.patch.yml`,
  `root/.dsh/.env`) → the next start stages;
- an **engine upgrade replaces `opt/dsh-go` wholesale** (`ENGINE_PATHS` in `EngineUpgrade.kt`), so
  Pi disappears on every runtime upgrade too → the next start stages again. That self-healing is
  the reason staging lives at the start rather than in the install/reset completion path: it is one
  call site, it cannot race the install transaction, and it repairs every way the tree can vanish.

Preserved, by construction:

- **`/root` is never written.** Pi's models and credentials (`/root/.pi/...`, `HOME=/root` in
  `PiWire.guestCommand`) are untouched; a test pins this with a `.pi/models.json` and
  `auth.json` fixture.
- **Runtime provenance is never written.** `rootfs.version`, `engine.upgrade`, `engine.done` are
  read (the journal only to refuse) and left as they are; staging adds a directory the runtime
  manifest never describes. A test asserts both markers are unchanged after a staging.
- **No secret is read.** The provisioner opens exactly two things: `assets/pi/manifest.json` and
  `assets/pi/<payload>`.
- **No network at boot.** The payload is inside the APK; `noCompress` already covers `gz`
  (`build.gradle.kts:139-141`), so the asset is stored, not re-compressed.

Provenance written into the staged tree (`opt/dsh-go/pi/.dsh-app-provision.json`):
`{schema, name, version, license, payloadSha256, payloadBytes, stagedAtMs}`. `PiProvisioner.describe`
turns it into `installed 1.7.0` vs `installed (not by this app)` for the engine page.

## 4. Verification actually run (this phone, no APK built, nothing installed)

Build + gates, on the pinned inputs:

```
node runtime/pi/build-pi-asset.mjs --out <tmp> --abi arm64-v8a
  → inputs pinned: @earendil-works/pi-coding-agent@1.7.0, 123 lock entries, 3 license texts
  → official tarball: sha512, sha1 and byte count match the pin
  → tree: 16148 files, 1482 dirs, 8 symlinks, 124146226 bytes, longest path 125
  → payload: 26282567 bytes sha256 33ef32247a92a2c71fa0dbf132d682b7b293502ebd96aa4b05a83ab56171e92d
  → licenses: 103 bundled license files copied, 3 pinned texts
node runtime/pi/build-pi-asset.mjs --abi arm64-v8a --check   → payload matches the pin
```
Two independent runs (two `npm ci` installs) produced the same digest, and packing the
hand-installed `/opt/dsh-go/pi` with the same flags produced the same digest again.

JVM tests (19, all passing) — `app/android/app/src/test/kotlin/.../pi/PiProvisionTest.kt`, synthetic
archives built in the test, no device and no asset needed:

```
java org.junit.runner.JUnitCore io.github.ccch1mneyyy.dsh_app.pi.PiProvisionTest
  → OK (19 tests)
```
They pin: staging into an empty guest; provenance contents; idempotent second call; hand install
preserved; `/root` untouched; `engine.upgrade` refusal; missing payload; missing runtime node;
uninstalled runtime; digest mismatch; `../` traversal; symlink escape; absolute symlink; hardlink;
missing entry point; six malformed manifests; GNU long names; directory entries with trailing
slashes; `describe()`.

Real payload, staged by the same code on the JVM (`runtime/pi/proof/RealPayloadProof.kt`):

```
outcome: STAGED (5339 ms) · earendil-works/pi-coding-agent 1.7.0 · 16150 files
entry: exists=true symlink=true target=../@earendil-works/pi-coding-agent/dist/bundle/cli.js
describe: installed 1.7.0
guest home kept: {"model":"kept"}
rootfs.version kept: r15-dsh0.2.2-rc.1
staged node_modules == /opt/dsh-go/pi/node_modules: true (17638 paths)
second call: PRESENT · already installed
hand install: PRESENT · already installed · kept=hand installed
PROOF OK
```
5.3 s for 26 MB / 16 150 files on this phone is the cost of one start after a fresh install or a
reset; every later start is `PRESENT` and costs a single `exists()`.

## 5. Notices

`build-pi-asset.mjs` writes `assets/pi/NOTICES.txt` (582 lines) and copies the 103 license files the
packages ship into `assets/pi/licenses/`. Three texts are pinned in `runtime/locks/pi-1.7.0/licenses/`
because the packages do not ship them, and their sha256 is verified at build time:

- `earendil-mit.txt` — MIT, Copyright (c) 2026 Earendil Inc., from the upstream `v1.7.0` tag, covering
  all eight `@earendil-works/*` packages (their tarballs carry no LICENSE file; MIT requires the
  notice to travel with the copy);
- `aws-apache-2.0.txt` — Apache-2.0, covering `@aws-sdk/credential-provider-http`,
  `-login` and `nested-clients`;
- `standard-webhooks-mit.txt` — MIT, Copyright (c) 2023 Svix, from `libraries/LICENSE` at the pinned
  commit, covering `standardwebhooks`: the repository root publishes Apache-2.0 (the specification) and
  `libraries/LICENSE` publishes MIT (the libraries, including the npm package's source directory), so the
  declared MIT is backed by a published text. Both texts ship.
- `data-uri-to-buffer-mit.txt` — MIT, Copyright (c) 2014 Nathan Rajlich, from
  `TooTallNate/proxy-agents/packages/data-uri-to-buffer/LICENSE`; the package's original repository is now
  a stub pointing at that directory.
- `proxy-agents-mit.txt` — MIT, Copyright (c) 2013 Nathan Rajlich, from
  `…/packages/http-proxy-agent/LICENSE`; `packages/negotiate` is the monorepo's only package without its
  own LICENSE, and this text is byte-identical to `node_modules/http-proxy-agent/LICENSE` in the payload.

No package in the payload is left without a licence text.

## 6. CI wiring (not applied here — this worktree has no push)

The asset must be built **before** gradle, into the same `runtime/out/<abi>/assets` tree the build
already consumes. In `.github/workflows/apk.yml`, between 「取出官方运行时」 and 「编译」:

```yaml
      - name: 生成 Pi 私有资源（1.7.0）
        working-directory: src
        run: |
          set -euo pipefail
          node runtime/pi/build-pi-asset.mjs --abi arm64-v8a
          node runtime/pi/build-pi-asset.mjs --abi arm64-v8a --check
          du -sh runtime/out/arm64-v8a/assets/pi
```

and extend the Kotlin gate (currently `--tests '*PiWireGuestCommandTest*'`, lines ~293-300) to
`--tests '*PiWireGuestCommandTest*' --tests '*PiProvisionTest*'`, with the "produced no result"
grep widened the same way. The build needs network for the registry — the runner has it; the phone
does not, and never will for this.

If the step is missing, the APK simply has no `assets/pi`, the app reports `NO_ASSET`, and Pi
behaves exactly as it does today. That is the intended failure mode.

## 7. Open items for the parent

1. **+26.3 MB per APK** (arm64 flavor; the same payload serves the x64 flavor). Stored uncompressed
   in the APK (`noCompress` already lists `gz`). Nothing else in the build grows.
2. **Not device-verified.** No APK was built, pushed or installed here. What is proven is that the
   payload is byte-identical to the tree the installed v4 APK already runs, and that the staging
   code produces that tree from it on a plain JVM.
3. **Notices gap** (§5): two MIT-declared packages without a published text.
4. **One call site, one behaviour change**: `PiProcess.start()` now may spend ~5 s staging before it
   spawns, and `status()` carries an extra `provision` key. Dart ignores unknown keys; if the engine
   page should show it, that is a separate Flutter change.
5. **Rollback**: revert the commit. The app falls back to `NO_ASSET` and v4 behaviour; a staged tree
   stays in the guest until the next reset (it is not removed by the app).

## 8. Reproducing everything here

```bash
node runtime/pi/build-pi-asset.mjs --out /tmp/pi-asset --abi arm64-v8a
node runtime/pi/build-pi-asset.mjs --out /tmp/pi-asset --abi arm64-v8a --check

# JVM tests (needs a Kotlin 1.9+ compiler, a JDK 17, an android stub jar and JUnit 4)
kotlinc -cp android-all.jar:junit.jar -d /tmp/kout \
  app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/pi/{PiProvision,PiPayloadTar,PiProtocol}.kt \
  app/android/app/src/test/kotlin/io/github/ccch1mneyyy/dsh_app/pi/PiProvisionTest.kt
java -cp /tmp/kout:kotlin-stdlib.jar:android-all.jar:junit.jar org.junit.runner.JUnitCore \
  io.github.ccch1mneyyy.dsh_app.pi.PiProvisionTest

# the real payload through the same code
kotlinc -cp android-all.jar:/tmp/kout -d /tmp/proofout runtime/pi/proof/RealPayloadProof.kt
java -cp /tmp/proofout:/tmp/kout:kotlin-stdlib.jar:android-all.jar RealPayloadProofKt \
  /tmp/pi-asset/arm64-v8a/assets/pi /opt/dsh-go/pi
```
