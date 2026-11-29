#!/usr/bin/env python3
"""Independent Python parity gate for Phase 2B-1 (physical, counter, ranged, party_melee actor IR)."""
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
        print(f"Usage: {sys.argv[0]} <native-battle-actors-2b1-dir>", file=sys.stderr)
        return 2

    native_dir = Path(sys.argv[1]).resolve()
    canon_path = (ROOT / "kit/work/build/canonical/battle/unites.json").resolve()
    if not canon_path.is_file():
        print("ERROR: canonical battle/unites.json missing; run make canonical-assets first", file=sys.stderr)
        return 1

    nat = json.loads((native_dir / "unites_2b1.json").read_text())
    can = json.loads(canon_path.read_text())
    diffs: list[str] = []

    # 1. Physical techniques (6/6 exact)
    cmp_obj(nat["physical"], can["physical"], "physical", diffs)

    # 2. Counter party + base structures (exact)
    nc, cc = nat["counter"], can["counter"]
    cmp_obj(nc["defenders"], cc["defenders"], "counter.defenders", diffs)
    cmp_obj(nc["parries"]["attackers"], cc["parries"]["attackers"], "counter.parries.attackers", diffs)
    cmp_obj(nc["melee"]["party_reactions"], cc["melee"]["party_reactions"], "counter.melee.party_reactions", diffs)
    cmp_obj(nc["cover"], cc["cover"], "counter.cover", diffs)
    cmp_obj(nc["cooperation"], cc["cooperation"], "counter.cooperation", diffs)
    cmp_obj(nc["ranged"]["attackers"], cc["ranged"]["attackers"], "counter.ranged.attackers", diffs)
    cmp_obj(nc["ranged"]["critical_camera"], cc["ranged"]["critical_camera"], "counter.ranged.critical_camera", diffs)
    cmp_obj(nc["party_melee"]["attackers"], cc["party_melee"]["attackers"], "counter.party_melee.attackers", diffs)
    cmp_obj(nc["party_melee"]["critical_camera"], cc["party_melee"]["critical_camera"], "counter.party_melee.critical_camera", diffs)

    # 3. Counter enemy prefixes & dodges (Phase 2B-1 enemies before Phase 2B-2 special enemy additions)
    assert len(nc["enemies"]) == 21, f"expected 21 Phase 2B-1 enemies, got {len(nc['enemies'])}"
    cmp_obj(nc["enemies"], cc["enemies"][:21], "counter.enemies[0..21]", diffs)
    cmp_obj(nc["parries"]["defenders"], cc["parries"]["defenders"][:2], "counter.parries.defenders[0..2]", diffs)

    can_melee_by_id = {row["id"]: row for row in cc["melee"]["enemies"]}
    assert len(nc["melee"]["enemies"]) == 19, f"expected 19 Phase 2B-1 melee.enemies, got {len(nc['melee']['enemies'])}"
    for i, row in enumerate(nc["melee"]["enemies"]):
        assert row["id"] in can_melee_by_id, f"unexpected melee enemy {row['id']}"
        cmp_obj(row, can_melee_by_id[row["id"]], f"counter.melee.enemies[{row['id']}]", diffs)

    can_r_dodges = {row["id"]: row for row in cc["ranged"]["dodges"]}
    assert len(nc["ranged"]["dodges"]) == 10, f"expected 10 Phase 2B-1 ranged.dodges, got {len(nc['ranged']['dodges'])}"
    for row in nc["ranged"]["dodges"]:
        assert row["id"] in can_r_dodges, f"unexpected ranged dodge {row['id']}"
        cmp_obj(row, can_r_dodges[row["id"]], f"counter.ranged.dodges[{row['id']}]", diffs)

    can_m_dodges = {row["id"]: row for row in cc["party_melee"]["dodges"]}
    assert len(nc["party_melee"]["dodges"]) == 15, f"expected 15 Phase 2B-1 party_melee.dodges, got {len(nc['party_melee']['dodges'])}"
    for row in nc["party_melee"]["dodges"]:
        assert row["id"] in can_m_dodges, f"unexpected party_melee dodge {row['id']}"
        cmp_obj(row, can_m_dodges[row["id"]], f"counter.party_melee.dodges[{row['id']}]", diffs)

    # 4. Every emitted program must match canonical instruction-for-instruction
    n_progs = nat["programs"]["programs"]
    c_progs = {p["id"]: p for p in can["programs"]["programs"]}
    assert len(n_progs) >= 850, f"expected >= 850 Phase 2B-1 programs, got {len(n_progs)}"
    for p in n_progs:
        pid = p["id"]
        if pid not in c_progs:
            diffs.append(f"programs[{pid}]: missing from canonical")
            if len(diffs) >= 25:
                break
            continue
        cmp_obj(p, c_progs[pid], f"programs[{pid}]", diffs)

    # 5. Every emitted animation resource clip must match canonical
    c_res = {r["id"]: r for r in can["animations"]["resources"]}
    clip_count = 0
    for nr in nat["animations"]["resources"]:
        rid = nr["id"]
        if rid not in c_res:
            diffs.append(f"animations[{rid}]: missing from canonical")
            continue
        cr = c_res[rid]
        if nr["pose_count"] != cr["pose_count"]:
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
        f"ok   unites_2b1.json: 6 physical, {len(nc['defenders'])} defenders, "
        f"{len(nc['enemies'])} enemies, {len(nc['ranged']['attackers'])} ranged, "
        f"{len(nc['party_melee']['attackers'])} party_melee, "
        f"{len(n_progs)} programs, {len(nat['animations']['resources'])} resources ({clip_count} clips) exact match"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
