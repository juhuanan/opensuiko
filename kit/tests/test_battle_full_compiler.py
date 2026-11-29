#!/usr/bin/env python3
"""Parity & runtime validation gate for native `--battle-full` output (Phase 2B-3)."""
import json
from pathlib import Path
import shutil
import subprocess
import sys

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))
import check_journey_package

CANONICAL_BATTLE = ROOT / "kit/work/build/canonical/battle"
CANONICAL_ROOT = ROOT / "kit/work/build/canonical"
SCRATCH_ROOT = ROOT / "kit/work/scratch/check-battle-full"


def crop_bytes(img: Image.Image, pose: dict) -> bytes:
    r = pose["rect"]
    return img.crop((r["x"], r["y"], r["x"] + r["w"], r["y"] + r["h"])).tobytes()


def compare_pose(zig_pose: dict, can_pose: dict, zig_img: Image.Image, can_img: Image.Image, label: str) -> None:
    if (zig_pose["anchor_x"], zig_pose["anchor_y"]) != (can_pose["anchor_x"], can_pose["anchor_y"]):
        raise AssertionError(f"{label}: anchor mismatch {zig_pose} != {can_pose}")
    if (zig_pose["rect"]["w"], zig_pose["rect"]["h"]) != (can_pose["rect"]["w"], can_pose["rect"]["h"]):
        raise AssertionError(f"{label}: size mismatch {zig_pose['rect']} != {can_pose['rect']}")
    zb = crop_bytes(zig_img, zig_pose)
    cb = crop_bytes(can_img, can_pose)
    if zb != cb:
        raise AssertionError(f"{label}: pixel mismatch at {zig_pose['rect']} vs {can_pose['rect']}")


def strip_rects_and_compare(zval, cval, zig_img: Image.Image, can_img: Image.Image, path: str) -> None:
    if isinstance(zval, dict) and isinstance(cval, dict):
        if "rect" in zval and "anchor_x" in zval and "anchor_y" in zval:
            compare_pose(zval, cval, zig_img, can_img, path)
            return
        if set(zval.keys()) != set(cval.keys()):
            raise AssertionError(f"{path}: key mismatch {sorted(zval)} != {sorted(cval)}")
        for k in zval:
            strip_rects_and_compare(zval[k], cval[k], zig_img, can_img, f"{path}.{k}")
    elif isinstance(zval, list) and isinstance(cval, list):
        if len(zval) != len(cval):
            raise AssertionError(f"{path}: len mismatch {len(zval)} != {len(cval)}")
        for i, (zi, ci) in enumerate(zip(zval, cval)):
            strip_rects_and_compare(zi, ci, zig_img, can_img, f"{path}[{i}]")
    elif isinstance(zval, (int, float)) and isinstance(cval, (int, float)) and not isinstance(zval, bool):
        if abs(zval - cval) > 1e-9:
            raise AssertionError(f"{path}: numeric mismatch {zval} != {cval}")
    elif zval != cval:
        raise AssertionError(f"{path}: value mismatch {zval!r} != {cval!r}")


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit(f"Usage: {sys.argv[0]} <zig-battle-full-dir>")
    out_dir = Path(sys.argv[1]).resolve()
    required = ("trial.json", "unites.json", "actors.png", "floor.png", "ground.png", "spells.json", "spell_effects.png", "provenance.json")
    for name in required:
        if not (out_dir / name).is_file():
            raise AssertionError(f"missing {out_dir / name}")

    z_prov = json.loads((out_dir / "provenance.json").read_text())
    c_prov = json.loads((CANONICAL_BATTLE / "provenance.json").read_text())
    if z_prov["disc_encounters"]["room_groups"] != c_prov["disc_encounters"]["room_groups"]:
        raise AssertionError("provenance.json disc_encounters.room_groups differs from canonical")

    # 1. Exact binary/pixel parity on floor.png, ground.png, and unites.json
    for png_name in ("floor.png", "ground.png"):
        with Image.open(out_dir / png_name) as zi, Image.open(CANONICAL_BATTLE / png_name) as ci:
            zi_rgba, ci_rgba = zi.convert("RGBA"), ci.convert("RGBA")
            if zi_rgba.size != ci_rgba.size or zi_rgba.tobytes() != ci_rgba.tobytes():
                raise AssertionError(f"{png_name} differs from canonical")

    zig_unites = json.loads((out_dir / "unites.json").read_text())
    can_unites = json.loads((CANONICAL_BATTLE / "unites.json").read_text())
    if zig_unites != can_unites:
        raise AssertionError("unites.json differs from canonical")

    # 2. Validate compacted actors.png bounds and compare complete trial.json
    with Image.open(out_dir / "actors.png") as zf, Image.open(CANONICAL_BATTLE / "actors.png") as cf:
        z_actors = zf.convert("RGBA")
        c_actors = cf.convert("RGBA")

    if z_actors.width > 4096 or z_actors.height > 4096:
        raise AssertionError(f"actors.png exceeds 4096x4096: {z_actors.size}")

    z_trial = json.loads((out_dir / "trial.json").read_text())
    c_trial = json.loads((CANONICAL_BATTLE / "trial.json").read_text())

    for k in c_trial:
        if k == "unite_graphics":
            continue
        strip_rects_and_compare(z_trial.get(k), c_trial[k], z_actors, c_actors, k)

    z_ug = z_trial["unite_graphics"]
    c_ug = c_trial["unite_graphics"]
    if len(z_ug) != len(c_ug):
        raise AssertionError(f"unite_graphics count {len(z_ug)} != {len(c_ug)}")
    z_map = {(g["id"], g.get("record")): g for g in z_ug}
    c_map = {(g["id"], g.get("record")): g for g in c_ug}
    if set(z_map) != set(c_map):
        raise AssertionError(
            f"unite_graphics key diff: extra={sorted(set(z_map) - set(c_map), key=str)} "
            f"missing={sorted(set(c_map) - set(z_map), key=str)}"
        )
    for key in sorted(c_map, key=lambda x: (str(x[0]), -1 if x[1] is None else x[1])):
        zp_map = {p["id"]: p for p in z_map[key]["poses"]}
        cp_map = {p["id"]: p for p in c_map[key]["poses"]}
        if set(zp_map) != set(cp_map):
            raise AssertionError(
                f"unite_graphics[{key}] pose IDs differ: extra={sorted(set(zp_map) - set(cp_map))} "
                f"missing={sorted(set(cp_map) - set(zp_map))}"
            )
        for pid in sorted(cp_map):
            strip_rects_and_compare(zp_map[pid], cp_map[pid], z_actors, c_actors, f"ug[{key}].pose[{pid}]")

    # 2b. Validate Phase 2C-1 spell assets (`spell_effects.png` and non-program keys of `spells.json`)
    with Image.open(out_dir / "spell_effects.png") as zs_im, Image.open(CANONICAL_BATTLE / "spell_effects.png") as cs_im:
        zs_rgba, cs_rgba = zs_im.convert("RGBA"), cs_im.convert("RGBA")
        if zs_rgba.size != cs_rgba.size or zs_rgba.tobytes() != cs_rgba.tobytes():
            raise AssertionError(f"spell_effects.png differs from canonical ({zs_rgba.size} != {cs_rgba.size})")

    z_spells = json.loads((out_dir / "spells.json").read_text())
    c_spells = json.loads((CANONICAL_BATTLE / "spells.json").read_text())
    if set(z_spells.keys()) != set(c_spells.keys()):
        raise AssertionError(f"spells.json key mismatch: {sorted(z_spells)} != {sorted(c_spells)}")
    for k in (
        "schema",
        "atlas",
        "entries",
        "pieces",
        "needle_burst",
        "enemy_magic_art",
        "status_icons",
        "status_anchors",
        "unite_impacts",
        "unite_reactions",
        "unite_scenes",
        "physical_white_poses",
        "hurt_poses",
        "spells",
    ):
        if z_spells[k] != c_spells[k]:
            raise AssertionError(f"spells.json[{k!r}] differs from canonical")

    # 3. Validate scratch canonical package with Zig battle outputs replaced in-place
    if SCRATCH_ROOT.exists():
        shutil.rmtree(SCRATCH_ROOT)
    shutil.copytree(CANONICAL_ROOT, SCRATCH_ROOT)
    for name in required:
        shutil.copyfile(out_dir / name, SCRATCH_ROOT / "battle" / name)

    errs = check_journey_package.check(SCRATCH_ROOT, canonical=True)
    if errs:
        raise AssertionError("check_journey_package failed: " + "; ".join(errs))

    journey_bin = ROOT / "game/zig-out/bin/suikoden-journey"
    if not journey_bin.is_file():
        raise AssertionError(f"missing {journey_bin} (run `make build ZIG_BUILD_ARGS=build-journey`)")
    subprocess.run([str(journey_bin), "--check-content", str(SCRATCH_ROOT)], check=True)

    scene_party = sum(1 for p in z_trial["party"] if p.get("unite_scenes"))
    print(
        f"ok   battle-full: {z_trial['schema']}, {len(z_trial['party'])} party ({scene_party} unite_scenes), "
        f"{len(z_trial['enemies'])} enemies, {len(z_trial['encounters'])} encounters, "
        f"{len(z_trial['battlefields'])} battlefields, {len(z_ug)} unite_graphics, "
        f"actors.png={z_actors.width}x{z_actors.height} exact match"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
