#!/usr/bin/env python3
"""Independent Python full-parity gate for Phase 2B (complete battle/unites.json)."""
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
        print(f"Usage: {sys.argv[0]} <native-battle-unites-dir>", file=sys.stderr)
        return 2

    native_dir = Path(sys.argv[1]).resolve()
    canon_path = (ROOT / "kit/work/build/canonical/battle/unites.json").resolve()
    if not canon_path.is_file():
        print("ERROR: canonical battle/unites.json missing; run make canonical-assets first", file=sys.stderr)
        return 1

    nat = json.loads((native_dir / "unites.json").read_text())
    can = json.loads(canon_path.read_text())
    diffs: list[str] = []

    cmp_obj(nat, can, "root", diffs)

    if diffs:
        print(f"FAIL {len(diffs)}+ mismatches (first {len(diffs)}):", file=sys.stderr)
        for d in diffs:
            print(f"  - {d}", file=sys.stderr)
        return 1

    print(
        f"ok   unites.json: {nat['schema']}, {len(nat['programs']['programs'])} programs, "
        f"{len(nat['animations']['resources'])} resources, {len(nat['unites'])} unites, "
        f"{len(nat['physical'])} physical, {len(nat['counter']['enemies'])} counter.enemies, "
        f"{len(nat['enemy_area_magic'])} area_magic, {len(nat['enemy_regional'])} regional exact 100% match"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
