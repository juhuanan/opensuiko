#!/usr/bin/env python3
"""Compare native battle inspection against freshly decoded Python producers."""

import hashlib
import json
import struct
import sys
from dataclasses import asdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import battle_bin
import export_battle_sprite_sections as sprites
from journey_battle import script_at


def digest(data):
    return hashlib.sha256(data).hexdigest()


def u32s(data, offset, count):
    return list(struct.unpack_from(f"<{count}I", data, offset))


def layout(data, header_offset, offsets, base=0):
    e, f, c, flags, slot, palette = struct.unpack_from("<2H4B", data, header_offset)
    tables = [
        None if off is None else {
            "offset": off,
            "entries": [ptr - base for ptr in u32s(data, off, count)],
        }
        for off, count in zip(offsets, (c, flags & 63, e, f), strict=True)
    ]
    return {
        "header": {
            "section_offset": header_offset,
            "e_count": e, "f_count": f, "c_count": c, "d_flags": flags,
            "slot_base": slot, "palette_base": palette,
            "pointer_values": u32s(data, header_offset + 8, 4),
        },
        "tables": tables,
    }


def blob(offset, length, sha):
    return {"source_offset": offset, "compressed_length": length, "sha256": sha}


def check_battle(actual):
    sections, atlases, errors, data = battle_bin.parse()
    assert not errors, errors
    lba, size = battle_bin.battle_bin_lba()
    assert len(sections) == 8 and len(atlases) == 13
    expected_sections = [
        {
            "layout": layout(
                data, row["header_offset"], [row["tables"][n] for n in "cdef"], battle_bin.LOAD_BASE
            ),
            "palettes": [
                {"index": i, "source_offset": off, "words": list(struct.unpack_from("<32H", data, off))}
                for i, off in enumerate(row["palette_offsets"])
            ],
        }
        for row in sections
    ]
    for row, sec in zip(sections, expected_sections, strict=True):
        assert sec["layout"]["tables"][0]["entries"] == row["atlas_offsets"]
    assert actual == {
        "source": {"file": battle_bin.DISC_PATH, "lba": lba, "size": size, "sha256": digest(data)},
        "sections": expected_sections,
        "blobs": [blob(a["offset"], a["compressed_len"], digest(a["atlas"])) for a in atlases],
    }, "BATTLE.BIN inventory mismatch"


def play_reference(row):
    data, source = sprites.source("/" + row["resource"])
    assert source["sha256"] == row["resource_sha256"]
    header_offset, = u32s(data, 36, 1)
    script_table, = u32s(data, 32, 1)
    axis_aligned = False
    try:
        sec = sprites.decode_section(data, header_offset, parse_scripts=True)
    except sprites.SectionError as exc:
        if exc.code != "unavailable_adjacent_page":
            raise
        axis_aligned = True
        sec = sprites.decode_section(data, header_offset, parse_scripts=True, axis_aligned_packet=True)

    if row["id"] == "valeria":
        # Independently parse the two contiguous streams with the connected
        # battle reader, which stops at opcode 36 and exposes its operand.
        slot_13, = u32s(data, script_table + 13 * 4, 1)
        first = script_at(data, slot_13)
        assert first[-1] == (36, (4,))
        assert struct.unpack_from("<2h", data, 0x16E) == (36, 4)
        slot_4, = u32s(data, script_table + 4 * 4, 1)
        tail = script_at(data, slot_4)
        trail = tuple(args[0] for op, args in first + tail if op == 4)
        assert trail[-3:] == (10, 11, 12)
        assert sec.scripts[13] == trail
        assert all(13 in sec.animations[i].used_by_scripts for i in (10, 11, 12))

    def piece_record(piece):
        fields = asdict(piece)
        fields["edges"] = list(fields.pop("edge_samples"))
        assert fields.pop("outside_samples") == 0
        assert fields.pop("cross_page_samples") == len(fields["edges"])
        return fields

    expected = {
        "id": row["id"],
        "source": source,
        "layout": layout(data, header_offset, [sec.table_offsets[n] for n in "cdef"]),
        "footprint": "axis_aligned_exclusive" if axis_aligned else "inclusive",
        "pages": [
            {"index": p.index, "slot": p.slot, "vram_x_words": p.vram_x_words, "vram_y": p.vram_y,
             "blob": blob(p.source_offset, p.comp_len, p.raw_sha256)}
            for p in sec.pages
        ],
        "palettes": [
            {"index": p.index, "source_offset": p.source_offset, "words": list(p.words)}
            for p in sec.palettes
        ],
        "poses": [
            {"index": p.index, "source_offset": p.source_offset,
             "header_width": p.header_width, "header_height": p.header_height,
             "anchor_x": p.anchor_x, "anchor_y": p.anchor_y, "width": p.image.width, "height": p.image.height,
             "pieces": [piece_record(piece) for piece in p.pieces], "rgba_sha256": digest(p.image.tobytes())}
            for p in sec.poses
        ],
        "animations": [
            {"index": a.index, "source_offset": a.source_offset, "ticks_total": a.ticks_total,
             "flags": data[a.source_offset + 1], "draw_capacity": data[a.source_offset + 2],
             "reserved": data[a.source_offset + 3],
             "pairs": [{"pose": p, "ticks": t} for p, t in a.pairs], "missing_poses": list(a.missing_poses)}
            for a in sec.animations
        ],
        "script_table": script_table or None,
        "script_inspection": {
            "resolved": [
                {"index": i, "source_offset": u32s(data, script_table + 4 * i, 1)[0], "animations": list(refs)}
                for i, refs in sec.scripts.items()
            ],
        },
    }
    return expected


def check_tail_guards():
    data = struct.pack("<3I12h", 12, 26, 0, 4, -1, 36, 1, 4, 99, 0, 4, 10, 0, 0, 0)
    assert sprites._resolve_script_animations(data, 0, None) == {0: (-1, 10), 1: (10,)}
    for slot, target, code in (
        (0, 26, "script_cycle"),
        (-1, 26, "invalid_script_tail_target"),
        (2, 26, "invalid_script_tail_target"),
        (1, 35, "invalid_script_tail_target"),
    ):
        invalid = bytearray(data)
        struct.pack_into("<I", invalid, 4, target)
        struct.pack_into("<h", invalid, 18, slot)
        try:
            sprites._resolve_script_animations(invalid, 0, None)
        except sprites.SectionError as exc:
            assert exc.code == code, exc
        else:
            raise AssertionError(f"expected {code}")


def main(path):
    check_tail_guards()
    catalogue, catalogue_sha, _ = sprites._load_catalogue(sprites.DEFAULT_CATALOGUE)
    report = json.loads(path.read_text())
    assert report["schema"] == "suikoden-battle-sections/2"
    assert report["catalogue_sha256"] == catalogue_sha
    check_battle(report["battle_bin"])
    fallback, crossings = set(), 0
    poses, animations, unresolved = 0, 0, 0
    for actual, row in zip(report["characters"], sorted(catalogue["characters"], key=lambda r: r["id"]), strict=True):
        expected = play_reference(row)
        assert actual.keys() == expected.keys(), row["id"]
        for key in expected:
            assert actual[key] == expected[key], f"{row['id']}: {key} differs"
        if actual["footprint"] == "axis_aligned_exclusive":
            fallback.add(row["id"])
        crossings += sum(bool(piece["edges"]) for p in actual["poses"] for piece in p["pieces"])
        poses += len(actual["poses"])
        animations += len(actual["animations"])
        unresolved += sum(bool(a["missing_poses"]) for a in actual["animations"])
    assert fallback == {"humphrey", "blackman", "kirke", "lester", "sonya"}
    assert crossings == 6
    print(f"battle compiler parity: 78/78 party sections, {poses} poses, {animations} animations "
          f"({unresolved} with missing poses), 8 BATTLE.BIN sections, 13 unique blobs")
    print("party script inspection: 78/78 tables; Valeria script 13 resolves its tail to slot 4")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
