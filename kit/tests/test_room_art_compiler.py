#!/usr/bin/env python3
"""Independent Python parity gate for the native P4 room art & shared atlas compiler."""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))

import export_opening_scene as eos  # noqa: E402


def rgba_bytes(path: Path) -> tuple[tuple[int, int], bytes]:
    with Image.open(path) as im:
        rgba = im.convert("RGBA")
        return rgba.size, rgba.tobytes()


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <native-room-art-dir>", file=sys.stderr)
        return 2

    native_dir = Path(sys.argv[1]).resolve()
    canonical_dir = (ROOT / "kit/work/build/canonical").resolve()
    py_art_path = (ROOT / "kit/work/build/opening/canonical_field_art.json").resolve()
    if not canonical_dir.is_dir() or not py_art_path.is_file():
        print("ERROR: canonical Python baseline is missing; run make canonical-assets first", file=sys.stderr)
        return 1

    # 1. Compare all 594 field/*.png files (exact set, dimensions, RGBA pixels)
    native_fields = {p.name: p for p in sorted((native_dir / "field").glob("*.png"))}
    py_fields = {p.name: p for p in sorted((canonical_dir / "field").glob("*.png"))}
    assert set(native_fields) == set(py_fields), (
        f"field PNG set differs: missing={sorted(set(py_fields) - set(native_fields))}, "
        f"extra={sorted(set(native_fields) - set(py_fields))}"
    )
    assert len(native_fields) == 594, f"expected 594 field PNGs, got {len(native_fields)}"
    for name in sorted(native_fields):
        nsize, npx = rgba_bytes(native_fields[name])
        psize, ppx = rgba_bytes(py_fields[name])
        assert nsize == psize, f"field/{name}: size {nsize} != {psize}"
        assert npx == ppx, f"field/{name}: RGBA pixel mismatch"
    print(f"ok   field/*.png: {len(native_fields)}/{len(native_fields)} RGBA-identical")

    # 2. Compare travel/crossing.png and travel/crossing.json
    nc_size, nc_px = rgba_bytes(native_dir / "travel/crossing.png")
    pc_size, pc_px = rgba_bytes(canonical_dir / "travel/crossing.png")
    assert nc_size == pc_size and nc_px == pc_px, "travel/crossing.png RGBA mismatch"
    nc_json = json.loads((native_dir / "travel/crossing.json").read_text())
    pc_json = json.loads((canonical_dir / "travel/crossing.json").read_text())
    assert nc_json["atlas_sha256"] == hashlib.sha256((native_dir / "travel/crossing.png").read_bytes()).hexdigest()
    nc_json["atlas_sha256"] = pc_json["atlas_sha256"]
    assert nc_json == pc_json, "travel/crossing.json mismatch"
    print("ok   travel/crossing.png + travel/crossing.json parity")

    # 3. Compare fresh export_opening_scene.py opening region + ui.json + shared atlas.png
    with tempfile.TemporaryDirectory(prefix="suikoden-room-art-oracle-") as tmp:
        tmp_path = Path(tmp)
        py_open_dir = tmp_path / "opening"
        py_open = eos.export(py_open_dir)
        open_size, open_px = rgba_bytes(py_open_dir / "atlas.png")
        nat_atlas_img = Image.open(native_dir / "atlas.png").convert("RGBA")
        py_atlas_img = Image.open(canonical_dir / "atlas.png").convert("RGBA")
        assert nat_atlas_img.size == py_atlas_img.size == (4096, 3572)

        # Opening band (0..4096, 0..open_h) matches fresh export_opening_scene.py
        assert nat_atlas_img.crop((0, 0, open_size[0], open_size[1])).tobytes() == open_px, (
            "opening band of atlas.png disagrees with fresh export_opening_scene.py"
        )
        # World A band (2816, 1908, 4096, 2868) matches canonical/atlas.png
        assert (
            nat_atlas_img.crop((2816, 1908, 4096, 2868)).tobytes()
            == py_atlas_img.crop((2816, 1908, 4096, 2868)).tobytes()
        ), "World A crop in atlas.png disagrees with canonical/atlas.png"
        # Canonical portrait + NPC clip regions match canonical/atlas.png
        for box in ((1664, 2869, 4096, 3572), (2240, 1940, 2816, 2804)):
            assert nat_atlas_img.crop(box).tobytes() == py_atlas_img.crop(box).tobytes(), (
                f"atlas.png region {box} disagrees with canonical/atlas.png"
            )
        print("ok   atlas.png: opening band, World A crop, and canonical portrait/clip bands RGBA-identical")

        # ui.json matches fresh export_opening_scene glyphs + window
        nat_ui = json.loads((native_dir / "ui.json").read_text())
        assert nat_ui == {
            "schema": "suikoden-ui-font/1",
            "glyphs": py_open["glyphs"],
            "window": py_open["window"],
        }, "ui.json disagrees with fresh export_opening_scene.py"
        print(f"ok   ui.json: {len(nat_ui['glyphs'])} glyphs + {len(nat_ui['window'])} window pieces identical")

        # 4. Compare room.json (596 rooms, world_entries, initial_world_entry, player_clips)
        nat_room = json.loads((native_dir / "room.json").read_text())
        py_room = json.loads((canonical_dir / "room.json").read_text())
        for key in (
            "schema",
            "atlas",
            "cell_size",
            "start_room",
            "start_x",
            "start_y",
            "step_ticks",
            "interaction_offsets",
            "world_entries",
            "initial_world_entry",
        ):
            assert nat_room[key] == py_room[key], f"room.json[{key}] mismatch"
        assert nat_room["player_clips"] == py_open["player_clips"], "room.json player_clips mismatch"
        assert len(nat_room["rooms"]) == len(py_room["rooms"]) == 596
        for idx, (nr, pr) in enumerate(zip(nat_room["rooms"], py_room["rooms"], strict=True)):
            assert nr == pr, f"room.json rooms[{idx}] ({nr.get('id')} vs {pr.get('id')}) mismatch"
        print(f"ok   room.json: {len(nat_room['rooms'])}/596 rooms + 136 world_entries identical")

        # 5. Compare canonical_field_art.json (portraits + character_clips)
        nat_art = json.loads((native_dir / "canonical_field_art.json").read_text())
        py_art = json.loads(py_art_path.read_text())
        assert nat_art["portraits"] == py_art["portraits"], "canonical_field_art.json portraits mismatch"
        assert nat_art["character_clips"] == py_art["character_clips"], "canonical_field_art.json character_clips mismatch"
        print(
            f"ok   canonical_field_art.json: {len(nat_art['portraits'])}/36 portraits + "
            f"{len(nat_art['character_clips'])}/1163 character clips identical"
        )

        # 6. End-to-end native P4 -> P3 handoff: compile field_events.json from native room_art output
        sfx_dst = native_dir / "audio/sfx"
        sfx_src = canonical_dir / "audio/sfx/battle_sfx.json"
        if sfx_src.is_file():
            sfx_dst.mkdir(parents=True, exist_ok=True)
            shutil.copy2(sfx_src, sfx_dst / "battle_sfx.json")
        ref_dir = tmp_path / "py_ref_art"
        ref_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(py_art_path, ref_dir / "canonical_field_art.json")
        shutil.copy2(canonical_dir / "room.json", ref_dir / "room.json")
        if sfx_src.is_file():
            (ref_dir / "audio/sfx").mkdir(parents=True, exist_ok=True)
            shutil.copy2(sfx_src, ref_dir / "audio/sfx/battle_sfx.json")

        out_events = tmp_path / "field_events_native.json"
        ref_events = tmp_path / "field_events_py_art.json"
        zig_cache = os.environ.get("ZIG_LOCAL_CACHE_DIR", str(ROOT / "game/.zig-cache"))
        subprocess.run(
            [
                "make", "-s", "build",
                f"ZIG_LOCAL_CACHE_DIR={zig_cache}",
                f"ZIG_BUILD_ARGS=compile-field -- --field {out_events} {native_dir / 'canonical_field_art.json'}",
            ],
            cwd=ROOT,
            check=True,
        )
        subprocess.run(
            [
                "make", "-s", "build",
                f"ZIG_LOCAL_CACHE_DIR={zig_cache}",
                f"ZIG_BUILD_ARGS=compile-field -- --field {ref_events} {ref_dir / 'canonical_field_art.json'}",
            ],
            cwd=ROOT,
            check=True,
        )
        assert out_events.read_bytes() == ref_events.read_bytes(), (
            "native P4 -> P3 field_events.json handoff disagrees between Zig room-art and Python canonical_field_art"
        )
        subprocess.run(
            [sys.executable, str(ROOT / "kit/tests/test_field_compiler.py"), str(out_events)],
            cwd=ROOT,
            check=True,
        )
        print("ok   native P4 -> P3 handoff: field_events.json byte-identical to Python-fed compile-field and passes test_field_compiler.py")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
