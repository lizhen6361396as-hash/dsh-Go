#!/bin/bash
# Build the Android runtime for DSH 0.2.2-rc.5 explicitly, without moving the default.
#
# `build-runtime.sh` keeps `DSH_VERSION=0.2.2-rc.1` as its default (OHOS measure.sh and every
# other caller inherit it), so the rc.5 runtime is opt-in through this wrapper. It refuses to
# start unless the rc.5 inputs are really there and the upgrade identity still matches the
# installed rc.1 rootfs; both are cheap, offline checks.
#
#   runtime/tools/build-android-rc5.sh            # both ABIs, layered (base+engine)
#   runtime/tools/build-android-rc5.sh arm64-v8a  # one ABI
#
# Requires the same host tools build-runtime.sh needs (curl, xz, python3, npm). This script does
# not touch the live environment; it only stages archives under RUNTIME_OUT.
set -euo pipefail

HERE="$(CDPATH= cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DSH_VERSION=0.2.2-rc.5
CACHE_VERSION=0.2.2-rc.1        # the identity an in-place upgrade must match
PY=(python3 -I "$HERE/lib/rtbuild.py")

log() { printf '\033[1;34m[rc5]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[rc5] error:\033[0m %s\n' "$*" >&2; exit 1; }

[[ -f "$HERE/locks/dsh-$DSH_VERSION/package-lock.json" ]] \
  || die "missing runtime/locks/dsh-$DSH_VERSION (run build-runtime.sh once for this version to pin it)"

log "checking the upgrade identity against the installed $CACHE_VERSION rootfs"
python3 -I "$HERE/tools/rc5-android-identity.py" --dsh-version "$DSH_VERSION" --other-version "$CACHE_VERSION" \
  || die "upgrade identity check failed: an in-place engine upgrade would be refused"

log "checking that every Android patch of $DSH_VERSION is pinned or retired"
python3 -I - "$HERE" "$DSH_VERSION" <<'PYEOF' || die "patch pins for $DSH_VERSION are incomplete"
import importlib.util, json, os, sys
runtime, version = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location("rtbuild", os.path.join(runtime, "lib/rtbuild.py"))
rt = importlib.util.module_from_spec(spec); spec.loader.exec_module(rt)
patches = os.path.join(runtime, "patches")
pins = json.load(open(os.path.join(patches, "pins.json")))
names, _ = rt.select_dsh_patches(pins, patches, "android")
retired, retired_files = rt.dsh_retirements(pins, patches, names, version)
missing = []
for name in names:
    if name in retired:
        continue
    want = pins["patches"].get(name, {}).get(version, {})
    paths = [rel for rel, _ in rt.retarget(
        rt.parse_unified_diff(open(rt.patch_file(patches, name, version), encoding="utf-8").read()),
        rt.dsh_path_map(pins, patches, names, version).get(name, {}))]
    unpinned = [rel for rel in paths if rel not in want and rel not in retired_files.get(name, {})]
    if unpinned:
        missing.append("%s: %s" % (name, ", ".join(unpinned)))
print("android patches: %d selected, %d retired for %s, %d without pins"
      % (len(names), len(retired), version, len(missing)), file=sys.stderr)
for row in missing[:20]:
    print("  " + row, file=sys.stderr)
sys.exit(1 if missing else 0)
PYEOF

log "building DSH $DSH_VERSION for android (layered: base + engine)"
DSH_VERSION="$DSH_VERSION" \
RUNTIME_LAYERS=1 \
RUNTIME_OUT="${RUNTIME_OUT:-$HERE/out-rc5}" \
  "$HERE/build-runtime.sh" "$@"

log "done: ${RUNTIME_OUT:-$HERE/out-rc5}  (dshVersion $DSH_VERSION, layered archives)"
log "install path check: manifest.upgrade.baseId must equal the field the installed rootfs has"
python3 -I - "${RUNTIME_OUT:-$HERE/out-rc5}" <<'PYEOF'
import json, os, sys
out = sys.argv[1]
index = os.path.join(out, "manifest.json")
if not os.path.isfile(index):
    sys.exit("no manifest index at " + index)
data = json.load(open(index))
for abi, row in sorted(data.get("abis", {}).items()):
    upgrade = row.get("upgrade") or {}
    print("%-10s runtimeVersion=%s dshVersion=%s baseId=%s"
          % (abi, row.get("runtimeVersion"), row.get("dshVersion"), upgrade.get("baseId")))
PYEOF
