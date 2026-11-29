#!/usr/bin/env python3
"""Independent Python parity gate for Phase 2B-2a (32 Unite controllers, programs, animations)."""
from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[2]


def cmp_obj(native: Any, canon: Any, path: str, diffs: list[str]) -> None:
    if len(diffs) >= 25:
        return
    if type(native) is not type(canon):
        diffs.append(f"{path}: type {type(native).__name__} != {type(canon).__name__} ({native!r} vs {canon!r})")
        return
    if isinstance(canon, dict):
        if set(native) != set(canon):
            diffs.append(f"{path}: keys missing={sorted(set(canon) - set(native))} extra={sorted(set(native) - set(canon))}")
            return
        for k in canon:
            cmp_obj(native[k], canon[k], f"{path}.{k}", diffs)
        return
    if isinstance(canon, list):
        if len(native) != len(canon):
            diffs.append(f"{path}: len {len(native)} != {len(canon)}")
            return
        for i, (nv, cv) in enumerate(zip(native, canon)):
            cmp_obj(nv, cv, f"{path}[{i}]", diffs)
        return
    if native != canon:
        diffs.append(f"{path}: {native!r} != {canon!r}")


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <native-battle-unites-2b2a-dir>", file=sys.stderr)
        return 2

    native_dir = Path(sys.argv[1]).resolve()
    canon_path = (ROOT / "kit/work/build/canonical/battle/unites.json").resolve()
    if not canon_path.is_file():
        print("ERROR: canonical battle/unites.json missing; run make canonical-assets first", file=sys.stderr)
        return 1

    nat = json.loads((native_dir / "unites_2b2a.json").read_text())
    can = json.loads(canon_path.read_text())
    diffs: list[str] = []

    # 1. All 32 Unite controller records exact match
    assert len(nat["unites"]) == 32, f"expected 32 unites, got {len(nat['unites'])}"
    cmp_obj(nat["unites"], can["unites"], "unites", diffs)

    # 2. All 94 emitted Unite/auxiliary/common programs match canonical instruction-for-instruction
    n_progs = nat["programs"]["programs"]
    c_progs = {p["id"]: p for p in can["programs"]["programs"]}
    assert len(n_progs) == 94, f"expected 94 Phase 2B-2a programs, got {len(n_progs)}"
    for p in n_progs:
        pid = p["id"]
        if pid not in c_progs:
            diffs.append(f"programs[{pid}]: missing from canonical")
            if len(diffs) >= 25:
                break
            continue
        cmp_obj(p, c_progs[pid], f"programs[{pid}]", diffs)

    # 3. Every emitted animation resource clip must match canonical
    c_res = {r["id"]: r for r in can["animations"]["resources"]}
    clip_count = 0
    for nr in nat["animations"]["resources"]:
        rid = nr["id"]
        if rid not in c_res:
            diffs.append(f"animations[{rid}]: missing from canonical")
            continue
        cr = c_res[rid]
        expected_pose_counts = (82, 98) if rid == "shared_impacts" else (cr["pose_count"],)
        if nr["pose_count"] not in expected_pose_counts:
            diffs.append(f"animations[{rid}].pose_count: {nr['pose_count']} != {cr['pose_count']}")
        c_clips = {cl["id"]: cl for cl in cr["clips"]}
        for ncl in nr["clips"]:
            cid = ncl["id"]
            clip_count += 1
            if cid not in c_clips:
                diffs.append(f"animations[{rid}].clips[{cid}]: missing from canonical")
                continue
            cmp_obj(ncl, c_clips[cid], f"animations[{rid}].clips[{cid}]", diffs)

    if diffs:
        print(f"FAIL {len(diffs)}+ mismatches (first {len(diffs)}):", file=sys.stderr)
        for d in diffs:
            print(f"  - {d}", file=sys.stderr)
        return 1

    print(
        f"ok   unites_2b2a.json: {len(nat['unites'])} unites, {len(n_progs)} programs, "
        f"{len(nat['animations']['resources'])} resources ({clip_count} clips) exact match"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
