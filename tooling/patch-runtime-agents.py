#!/usr/bin/env python3
"""Overlay the multi-backend agent bridge into dsh-go's packaged runtime.

The runtime rootfs comes from the matching official APK.  Only the bridge plugin
is replaced (its node_modules stay); the normalized rootfs archive and manifest
hashes are then regenerated so the app accepts the runtime it starts.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

EPOCH = 1767225600  # 2026-01-01T00:00:00Z, as in runtime/lib/rtbuild.py


def main() -> None:
    assets = Path(sys.argv[1] if len(sys.argv) > 1 else "runtime/out/arm64-v8a/assets/runtime")
    archive = assets / "rootfs-arm64-v8a.tar.xz"
    if not archive.is_file():
        raise SystemExit(f"missing runtime archive: {archive}")
    work = Path("/tmp/rootfs-agents")
    if work.exists():
        shutil.rmtree(work)
    work.mkdir(parents=True)
    with tarfile.open(archive, "r:xz") as tf:
        tf.extractall(work, filter="data")

    manifest_path0 = assets / "manifest.json"
    manifest0 = json.loads(manifest_path0.read_text(encoding="utf-8"))
    version0 = str(manifest0.get("runtimeVersion", ""))
    base_version = re.sub(r"-agents\d+$", "", version0)
    new_version = base_version + "-agents6"
    info_path = work / "etc/dsh-app/runtime.json"
    if info_path.is_file():
        info = json.loads(info_path.read_text(encoding="utf-8"))
        info["runtimeVersion"] = new_version
        info_path.write_text(json.dumps(info, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"[agent-bridge] runtimeVersion -> {new_version}")

    bridge = work / "opt/dsh-go/dsh-go-bridge"
    src = Path("runtime/bridge/dsh-go-bridge")
    if not (src / "lib/agents/routes.js").is_file():
        raise SystemExit("agent bridge source is missing; is this the multi-agent branch?")
    if not bridge.is_dir():
        raise SystemExit(f"bridge not found in rootfs: {bridge}")
    # Keep the installed node_modules (pdfjs-dist is already locked there).
    for child in list(bridge.iterdir()):
        if child.name == "node_modules":
            continue
        if child.is_dir() and not child.is_symlink():
            shutil.rmtree(child)
        else:
            child.unlink()
    for child in src.iterdir():
        if child.name == "node_modules":
            continue
        dst = bridge / child.name
        if child.is_dir() and not child.is_symlink():
            shutil.copytree(child, dst, symlinks=True)
        else:
            shutil.copy2(child, dst, follow_symlinks=False)
    print(f"[agent-bridge] replaced {bridge} from {src}")

    entries = []
    for root, dirs, files in os.walk(work):
        dirs.sort()
        files.sort()
        for name in dirs + files:
            path = Path(root) / name
            entries.append(path)
    entries.sort(key=lambda p: p.relative_to(work).as_posix().split("/"))

    tar_path = Path("/tmp/rootfs-agents.tar")
    counts = {"dir": 0, "file": 0, "symlink": 0}
    file_bytes = 0
    with tarfile.open(tar_path, "w", format=tarfile.GNU_FORMAT) as out:
        for path in entries:
            rel = path.relative_to(work).as_posix()
            st = path.lstat()
            ti = tarfile.TarInfo(rel)
            ti.uid = ti.gid = 0
            ti.uname = ti.gname = "root"
            ti.mtime = EPOCH
            ti.mode = st.st_mode & 0o7777
            if path.is_symlink():
                counts["symlink"] += 1
                ti.type = tarfile.SYMTYPE
                ti.linkname = os.readlink(path)
                out.addfile(ti)
            elif path.is_dir():
                counts["dir"] += 1
                ti.type = tarfile.DIRTYPE
                out.addfile(ti)
            elif path.is_file():
                counts["file"] += 1
                ti.size = st.st_size
                file_bytes += st.st_size
                with path.open("rb") as body:
                    out.addfile(ti, body)
            else:
                raise SystemExit(f"unsupported rootfs entry: {rel}")

    tar_bytes = tar_path.stat().st_size
    tar_sha = hashlib.sha256(tar_path.read_bytes()).hexdigest()
    with archive.open("wb") as sink:
        subprocess.run(["xz", "-T4", "-6", "-c", str(tar_path)], stdout=sink, check=True)
    rootfs_sha = hashlib.sha256(archive.read_bytes()).hexdigest()
    rootfs_bytes = archive.stat().st_size

    manifest_path = assets / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    manifest.update({
        "runtimeVersion": new_version,
        "rootfsSha256": rootfs_sha,
        "rootfsBytes": rootfs_bytes,
        "tarSha256": tar_sha,
        "tarBytes": tar_bytes,
        "uncompressedBytes": file_bytes,
        "entries": counts,
    })
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print("[agent-bridge] manifest updated:",
          f"rootfs={rootfs_bytes} B {rootfs_sha[:12]}, tar={tar_bytes} B {tar_sha[:12]}, files={counts['file']}")


if __name__ == "__main__":
    main()
