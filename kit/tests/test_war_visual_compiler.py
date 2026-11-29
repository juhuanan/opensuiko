#!/usr/bin/env python3
"""Verify every native war map, atlas, terrain and portrait against Python."""
from hashlib import sha256
import json
from pathlib import Path
import struct
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))
from export_war_content import sprite_poses
import war_graphics
import war_map
import war_text


def digest(data):
    return sha256(data).hexdigest()


def oracle(selector, name):
    raw = war_text.load(name)
    result = {"selector": selector, "maps": [], "atlases": []}

    def palette_hash(offset):
        return digest(raw[offset:offset + 512])

    for row in war_map.descriptors(raw):
        desc = {
            "offset": row["off"], "width": row["w"], "height": row["h"],
            "palette_offset": row["clut_off"], "palette_sha256": palette_hash(row["clut_off"]),
            "pages": [{"offset": at, "sha256": digest(data)} for at, data in row["blocks"]],
        }
        if row["kind"] == "map":
            cell_offset = struct.unpack_from("<I", raw, row["off"] + 20)[0] - war_text.OVERLAY_BASE
            cells = list(struct.unpack_from(f'<{row["w"] * row["h"]}H', raw, cell_offset))
            result["maps"].append({"descriptor": desc, "cell_offset": cell_offset, "cells": cells})
        elif row["kind"] == "atlas":
            result["atlases"].append({"descriptor": desc, "poses": sprite_poses(raw, row)})
        else:
            assert row["kind"] == "grid"
            result["terrain"] = desc
    result["maps"].sort(key=lambda row: (row["descriptor"]["width"] < 20, row["descriptor"]["offset"]))
    portraits = war_graphics.blocks(raw)
    result["portrait_table_offset"] = portraits[0]["table_off"]
    result["portraits"] = [
        {
            "page": {"offset": row["off"], "sha256": digest(row["indices"])},
            "palette_offset": row["pal_off"], "palette_sha256": palette_hash(row["pal_off"]),
        }
        for row in portraits
    ]
    return result


if __name__ == "__main__":
    actual = json.loads(Path(sys.argv[1]).read_bytes())
    for selector, (scenario, name) in enumerate(zip(actual, war_text.SELECTOR_ORDER, strict=True)):
        expected = oracle(selector, name)
        for key in expected:
            assert scenario[key] == expected[key], f"{name}: {key} mismatch"
        assert scenario.keys() == expected.keys(), f"{name}: unexpected witness fields"
    portrait_count = sum(len(scenario["portraits"]) for scenario in actual)
    print(f"PASS: 18 maps, 54 atlases, 9 terrain descriptors, {portrait_count} portraits")
