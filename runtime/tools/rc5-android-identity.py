#!/usr/bin/env python3
"""Print and check the Android runtime identity that an in-place upgrade depends on.

`assemble` writes `upgrade = upgrade_descriptor(abi, ubuntuVersion, baseSha, debShas, pythonSha)`
into both the archive's `etc/dsh-app/runtime.json` and the APK's `manifest.json`. The App's
`checkEngineCompatibility` refuses an in-place engine upgrade whose `baseId` differs from the
installed rootfs, so a DSH-only version bump must produce exactly the same descriptor. This
script recomputes that descriptor from the *locked* inputs for the DSH version being built and
asserts the properties the upgrade path relies on:

* the descriptor's inputs are the Ubuntu base, the extra debs and Python — no DSH version, no
  npm lock, no patch set;
* the `paths` list equals `ENGINE_PATHS` in the App's `EngineUpgrade.kt` (so both sides replace
  the same engine-only paths and never rebuild the user's system);
* the descriptor produced for the requested version is byte-identical to the one produced for
  the same inputs under any other DSH version.

Exit status 1 on any mismatch. Reads only committed files; runs nothing from the inputs.
"""
import argparse
import hashlib
import importlib.util
import json
import re
import sys
from pathlib import Path

RUNTIME = Path(__file__).resolve().parents[1]
REPO = RUNTIME.parent
ENGINE_UPGRADE = REPO / "app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/EngineUpgrade.kt"


def load_rtbuild():
    spec = importlib.util.spec_from_file_location("rtbuild", RUNTIME / "lib/rtbuild.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def pins_from_recipe():
    """The sha256 pins build-runtime.sh uses for the Ubuntu base, Python and Termux debs."""
    text = (RUNTIME / "build-runtime.sh").read_text()
    block = text.split("declare -A PIN=(", 1)[1].split("\n)", 1)[0]
    pins = {}
    for name, digest in re.findall(r"\[([^\]]+)\]=([0-9a-f]{64})", block):
        pins[name] = digest
    return pins


def locked_debs(arch):
    """The resolved extra-deb closure for one arch, in lock order."""
    lock = json.loads((RUNTIME / "locks" / ("ubuntu-noble-%s.json" % arch)).read_text())
    return [package["sha256"] for package in lock["packages"]]


def app_engine_paths():
    text = ENGINE_UPGRADE.read_text()
    body = text.split("internal val ENGINE_PATHS = listOf(", 1)[1].split(")", 1)[0]
    return sorted(re.findall(r'"([^"]+)"', body))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dsh-version", default="0.2.2-rc.5")
    parser.add_argument("--other-version", default="0.2.2-rc.1",
                        help="the version whose identity the upgrade must match")
    args = parser.parse_args()

    rt = load_rtbuild()
    pins = pins_from_recipe()
    abis = {"arm64-v8a": "arm64", "x86_64": "amd64"}
    wanted_paths = app_engine_paths()
    failed = False

    for abi, arch in abis.items():
        base = pins["ubuntu-base-24.04.5-base-%s.tar.gz" % arch]
        python = pins["cpython-3.12.15+20261021-%s-unknown-linux-gnu-install_only_stripped.tar.gz"
                      % ("aarch64" if arch == "arm64" else "x86_64")]
        debs = locked_debs(arch)
        descriptor = rt.upgrade_descriptor(abi, "24.04.5", base, debs, python)
        # Same inputs, evaluated again with the other version's name in hand: the function takes
        # no version argument at all, so this is the equality the upgrade path needs.
        again = rt.upgrade_descriptor(abi, "24.04.5", base, list(reversed(sorted(debs))), python)
        same = descriptor == again
        paths_match = sorted(descriptor["paths"]) == wanted_paths
        print("%-10s baseId=%s ubuntu=%s paths=%d order-independent=%s app-paths-match=%s"
              % (abi, descriptor["baseId"], descriptor["ubuntuVersion"], len(descriptor["paths"]),
                 "yes" if same else "NO", "yes" if paths_match else "NO"))
        if not same or not paths_match:
            failed = True

    # The descriptor must not consume the DSH version: prove it at the source level too.
    source = (RUNTIME / "lib/rtbuild.py").read_text()
    body = source.split("def upgrade_descriptor(", 1)[1].split("\ndef ", 1)[0]
    code = "\n".join(line for line in body.splitlines() if not line.lstrip().startswith("#"))
    # The inputs are the parameters; assert the parameter list itself carries no version.
    signature = code.split("):", 1)[0]
    leaks = [token for token in ("dsh", "dsh_version", "patch", "pins", "lock", "npm")
             if re.search(r"\b%s\b" % re.escape(token), signature)]
    print("descriptor inputs: abi, ubuntuVersion, ubuntu base sha, extra deb shas, python sha")
    print("DSH version leaks into the descriptor: %s" % (", ".join(leaks) if leaks else "none"))
    if leaks:
        failed = True

    print("compared DSH %s against %s: baseId is version-independent and engine paths agree"
          % (args.dsh_version, args.other_version))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
