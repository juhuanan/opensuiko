#!/usr/bin/env python3
"""Standalone, static Zig/Python BATTLE.BIN and spell entry-pixel parity gate."""
import argparse
from hashlib import sha256
from itertools import zip_longest
import os
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))

import battle_bin
import disc
import maindec
import spell_scene_source
from spell_effect_entries import entry_image
from spell_effect_sweep import build as effect_sweep, entries


def reference_rows():
    sections, atlases, errors, raw = battle_bin.parse()
    if errors:
        raise AssertionError(errors)
    lba, size = battle_bin.battle_bin_lba()
    yield f"source {battle_bin.DISC_PATH} {lba} {size} {sha256(raw).hexdigest()}"

    by_offset = {atlas["offset"]: atlas for atlas in atlases}
    bank_offset = sections[1]["atlas_offsets"][9]
    bank = by_offset[bank_offset]["atlas"]
    yield f"bank {bank_offset}"
    for section in sections:
        index = section["index"]
        tables = section["tables"]
        flags = int(section["d_flags"], 16)
        offset = section["header_offset"]
        yield (f"section {index} {offset} {flags} {raw[offset + 6]} {raw[offset + 7]} "
               f"{tables['c']} {tables['d'] or 0} {tables['e']} {tables['f']}")
        for offset in section["atlas_offsets"]:
            page = by_offset[offset]
            yield f"page {offset} {page['compressed_len']} {sha256(page['atlas']).hexdigest()}"
        for offset in section["palette_offsets"]:
            yield f"palette {offset} {raw[offset:offset + 64].hex()}"
        pieces, animations = entries(dict(section, _data=raw))
        for piece in pieces:
            offset, header = piece["source_offset"], piece["header"]
            yield f"piece {offset} {bytes(header).hex()}"
            for i, entry in enumerate(piece["entries"]):
                yield f"entry {offset + 8 + 8 * i} {bytes(entry).hex()}"
                if index:
                    page = by_offset[section["atlas_offsets"][entry[2]]]["atlas"]
                    crop = entry_image(page, bank, entry)
                    dx, dy = entry[0] - header[4], entry[1] - header[5]
                    yield f"crop {dx} {dy} {crop.width} {crop.height} {sha256(crop.tobytes()).hexdigest()}"
        for animation in animations:
            frames = (f"{frame['piece'].removeprefix('piece_')}:{frame['ticks']}" for frame in animation["frames"])
            offset = animation["source_offset"]
            yield " ".join([f"animation {offset} {raw[offset:offset + 4].hex()}", *frames])
    callbacks = spell_scene_source.catalogue()
    effects = {effect["name"]: effect for effect in effect_sweep()["effects"]}
    yield f"main MAIN.EXE {maindec.EXE_LBA} {maindec.EXE_SIZE} {sha256(maindec.body()).hexdigest()}"
    for spell in callbacks["spells"]:
        effect = effects[spell["name"]]
        preparation = "".join(f" {addr:x}" for addr in spell["preparation"])
        yield (f"spell {spell['id'].removeprefix('spell_')} {spell['initializer']:x} "
               f"{spell['updater']:x} {effect['section']}{preparation}")
        for binding in sorted(effect["graphics_bindings"] + effect["screen_wave_bindings"], key=lambda row: row["site"]):
            key, name = ("animation", "animation") if "animation" in binding else ("piece", "wave")
            value = binding[key]
            yield f"binding {binding['site']:x} {binding['section']} {name} {value if isinstance(value, int) else 'unknown'}"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("discs", nargs="*", help="Images to compare; defaults to Python disc resolution")
    args = parser.parse_args()
    subprocess.run(["make", "-s", "prepare"], cwd=ROOT, check=True)
    build = ["make", "-s", "build"]
    standalone = "--build-file ./spell-parity.build.zig"
    subprocess.run([*build, f"ZIG_BUILD_ARGS={standalone} test"], cwd=ROOT, check=True)
    for requested in args.discs or [None]:
        # maindec caches the body; reset so both geometry paths re-read it.
        maindec._MBODY = None
        path, _, _ = disc.resolve(requested)
        path = Path(path).resolve()
        os.environ["SUIKODEN_DISC"] = str(path)
        # Pass the path through the environment so spaces or shell metacharacters
        # from the disc filename never become command text.
        result = subprocess.run(
            [*build, f'ZIG_BUILD_ARGS={standalone} probe -- "$$SUIKODEN_DISC"'],
            cwd=ROOT, text=True, check=True, stdout=subprocess.PIPE,
        )
        counts = {}
        for number, (expected, got) in enumerate(zip_longest(reference_rows(), result.stdout.splitlines()), 1):
            if expected != got:
                raise AssertionError(f"{path.name}, row {number}:\nPython: {expected}\nZig:    {got}")
            kind = expected.split(" ", 1)[0]
            counts[kind] = counts.get(kind, 0) + 1
        print(f"{path.name}: {counts['section']} sections, {counts['piece']} pieces, "
              f"{counts['entry']} entries, {counts['animation']} animations, {counts['crop']} RGBA crops, "
              f"{counts['spell']} spell setup chains, {counts['binding']} constructor bindings agree")


if __name__ == "__main__":
    main()
