#!/usr/bin/env python3
"""Compare the native ZON projection with fresh Python source decodes."""

import json
from pathlib import Path
import sys

KIT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(KIT / "tools"))
import area_encounter_tables as tables
import battle_placement
import disc
from export_common import canonical, identified, sha256


def reference():
    catalog = json.loads((KIT / "data/catalogs/extracted/iso_files.json").read_bytes())
    areas, sources = [], []
    for region in "abcdefghz":
        suffix = f"/{region.upper()}_DATA.BIN"
        row, = (row for row in catalog if not row["dir"] and row["path"].endswith(suffix))
        data = disc.extract(row["lba"], row["size"])
        placement = battle_placement.area_encounters(data)
        *_, directory, selectors = tables.chain(data)
        roster, = tables.sections_for(data)
        assert roster["table_offset"] == battle_placement.pointer(data, directory - tables.BASE + 0x0C, tables.BASE)
        count, _, records = tables.encounter_structs(data, selectors, roster["count"])
        assert placement["selectors_offset"] == selectors - tables.BASE
        assert len(placement["encounters"]) == count
        encounters = []
        for encounter, record in zip(placement["encounters"], records, strict=True):
            assert encounter["index"] == record["index"] + 1
            assert encounter["descriptor_offset"] == record["off"]
            assert encounter["roster"] == record["roster"]
            slots = [None] * 6
            for slot in encounter["slots"]:
                slots[slot["slot"]] = {
                    "enemy_id": slot["enemy_id"],
                    "world": dict(zip("xyz", slot["world"], strict=True)),
                }
            encounters.append({"selector": encounter["index"], "slots": slots})
        areas.append({"region": region, "encounters": encounters})
        sources.append({
            "region": region,
            "file": row["path"],
            "lba": row["lba"],
            "size": row["size"],
            "sha256": sha256(data),
            "selectors_offset": placement["selectors_offset"],
        })
    return {
        "content": identified({"schema": "suikoden-world-encounters/1", "areas": areas}),
        "decoder": "suikoden-world-encounter-placement/1",
        "sources": sources,
    }


def main():
    expected = reference()
    actual = Path(sys.argv[1]).read_bytes()
    expected_bytes = canonical(expected)
    if actual != expected_bytes:
        offset = next(
            (i for i, (a, b) in enumerate(zip(actual, expected_bytes)) if a != b),
            min(len(actual), len(expected_bytes)),
        )
        raise SystemExit(
            f"Encounter parity mismatch at byte {offset}: "
            f"native {actual[offset:offset + 80]!r}; Python {expected_bytes[offset:offset + 80]!r}"
        )
    encounters = [row for area in expected["content"]["areas"] for row in area["encounters"]]
    assert len(encounters) == 90
    occupied = sum(slot is not None for encounter in encounters for slot in encounter["slots"])
    print(f"Encounter parity passed: 9 sources, {len(encounters)} selectors, {occupied} spawns, {len(actual)} bytes")


if __name__ == "__main__":
    main()
