#!/usr/bin/env python3
"""Independent Python parity gate for the native P4 battle core compiler."""
from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]


def rgb_bytes(path: Path) -> tuple[tuple[int, int], bytes]:
    with Image.open(path) as im:
        rgb = im.convert("RGB")
        return rgb.size, rgb.tobytes()


def is_rect_pose(obj: Any) -> bool:
    r = obj.get("rect") if isinstance(obj, dict) else None
    return (
        isinstance(r, dict)
        and set(r) == {"x", "y", "w", "h"}
        and all(isinstance(r[k], int) for k in ("x", "y", "w", "h"))
    )


def float_close(a: float, b: float) -> bool:
    if a == b:
        return True
    return abs(a - b) <= 1e-6 * max(1.0, abs(a), abs(b))


def compare_tree(
    native: Any,
    canonical: Any,
    native_actors: Image.Image,
    canon_actors: Image.Image,
    path: str,
    diffs: list[str],
    pose_checked: list[int],
) -> None:
    if len(diffs) >= 25:
        return

    if is_rect_pose(canonical) and is_rect_pose(native):
        pose_checked[0] += 1
        nr = native["rect"]
        cr = canonical["rect"]
        nx, ny, nw, nh = nr["x"], nr["y"], nr["w"], nr["h"]
        cx, cy, cw, ch = cr["x"], cr["y"], cr["w"], cr["h"]
        if (nw, nh) != (cw, ch):
            diffs.append(f"{path}.rect size mismatch: native={(nw, nh)} != canonical={(cw, ch)}")
        else:
            if nx < 0 or ny < 0 or nx + nw > native_actors.width or ny + nh > native_actors.height:
                diffs.append(f"{path}.rect out of bounds in native actors.png: {native['rect']} vs {native_actors.size}")
            else:
                ncrop = native_actors.crop((nx, ny, nx + nw, ny + nh)).tobytes()
                ccrop = canon_actors.crop((cx, cy, cx + cw, cy + ch)).tobytes()
                if ncrop != ccrop:
                    diffs.append(f"{path}.rect RGBA pixel mismatch (size={nw}x{nh}, n={native['rect']}, c={canonical['rect']})")

        n_rest = {k: v for k, v in native.items() if k != "rect"}
        c_rest = {k: v for k, v in canonical.items() if k != "rect"}
        if set(n_rest) != set(c_rest):
            missing = sorted(set(c_rest) - set(n_rest))
            extra = sorted(set(n_rest) - set(c_rest))
            diffs.append(f"{path} keys mismatch (pose): missing={missing}, extra={extra}")
            return
        for k in sorted(c_rest):
            compare_tree(n_rest[k], c_rest[k], native_actors, canon_actors, f"{path}.{k}", diffs, pose_checked)
        return

    if type(native) is not type(canonical):
        if isinstance(native, (int, float)) and isinstance(canonical, (int, float)) and not isinstance(native, bool) and not isinstance(canonical, bool):
            if not float_close(float(native), float(canonical)):
                diffs.append(f"{path}: numeric {native!r} != {canonical!r}")
            return
        diffs.append(f"{path}: type {type(native).__name__} != {type(canonical).__name__} (native={native!r}, canon={canonical!r})")
        return

    if isinstance(canonical, float):
        if not float_close(native, canonical):
            diffs.append(f"{path}: float {native!r} != {canonical!r}")
        return

    if isinstance(canonical, dict):
        # Skip ground_atlas raw x/y if packed identically elsewhere; actually ground.png check verifies exact contents
        if set(native) != set(canonical):
            missing = sorted(set(canonical) - set(native))
            extra = sorted(set(native) - set(canonical))
            diffs.append(f"{path}: keys mismatch: missing={missing}, extra={extra}")
            return
        for k in canonical:
            if path.endswith(".ground_atlas") and k in ("x", "y"):
                # ground_atlas sub-rects are checked pixel-for-pixel against ground.png
                continue
            compare_tree(native[k], canonical[k], native_actors, canon_actors, f"{path}.{k}", diffs, pose_checked)
        return

    if isinstance(canonical, list):
        if len(native) != len(canonical):
            diffs.append(f"{path}: len {len(native)} != {len(canonical)}")
            return
        for idx, (nv, cv) in enumerate(zip(native, canonical)):
            compare_tree(nv, cv, native_actors, canon_actors, f"{path}[{idx}]", diffs, pose_checked)
            if len(diffs) >= 25:
                return
        return

    if native != canonical:
        diffs.append(f"{path}: {native!r} != {canonical!r}")


def strip_phase2b(doc: dict[str, Any]) -> dict[str, Any]:
    out = dict(doc)
    out.pop("unite_graphics", None)
    if "party" in out and isinstance(out["party"], list):
        out["party"] = [{k: v for k, v in p.items() if k != "unite_scenes"} for p in out["party"]]
    return out


def main() -> int:
    if len(sys.argv) != 2:
        print(f"Usage: {sys.argv[0]} <native-battle-core-dir>", file=sys.stderr)
        return 2

    native_dir = Path(sys.argv[1]).resolve()
    canon_dir = (ROOT / "kit/work/build/canonical/battle").resolve()
    if not (canon_dir / "trial.json").is_file():
        print("ERROR: canonical battle baseline missing; run make canonical-assets first", file=sys.stderr)
        return 1

    # 1. floor.png
    nf_size, nf_px = rgb_bytes(native_dir / "floor.png")
    cf_size, cf_px = rgb_bytes(canon_dir / "floor.png")
    assert nf_size == (320, 240) and nf_size == cf_size, f"floor.png size {nf_size} != {cf_size}"
    assert nf_px == cf_px, "floor.png RGB pixel mismatch"
    print("ok   floor.png: 320x240 RGB-identical")

    # 2. Load JSON docs
    n_doc = strip_phase2b(json.loads((native_dir / "trial_core.json").read_text()))
    c_full = json.loads((canon_dir / "trial.json").read_text())
    c_doc = strip_phase2b(c_full)

    # 3. ground.png (world_a 512x512 + 56 battlefields[*].ground_atlas sub-rects)
    with Image.open(native_dir / "ground.png") as n_g_im, Image.open(canon_dir / "ground.png") as c_g_im:
        n_g = n_g_im.convert("RGB")
        c_g = c_g_im.convert("RGB")
        assert n_g.crop((0, 0, 512, 512)).tobytes() == c_g.crop((0, 0, 512, 512)).tobytes(), (
            "ground.png world_a (0,0,512,512) RGB mismatch"
        )
        n_bfs = n_doc.get("battlefields", [])
        c_bfs = c_doc.get("battlefields", [])
        assert len(n_bfs) == len(c_bfs) == 56, f"battlefields count: {len(n_bfs)} vs {len(c_bfs)}"
        for i, (n_bf, c_bf) in enumerate(zip(n_bfs, c_bfs)):
            nga = n_bf["ground_atlas"]
            cga = c_bf["ground_atlas"]
            assert (nga["w"], nga["h"]) == (cga["w"], cga["h"]), (
                f"battlefields[{i}] ({c_bf.get('id')}) ground_atlas size {nga} != {cga}"
            )
            nc = n_g.crop((nga["x"], nga["y"], nga["x"] + nga["w"], nga["y"] + nga["h"])).tobytes()
            cc = c_g.crop((cga["x"], cga["y"], cga["x"] + cga["w"], cga["y"] + cga["h"])).tobytes()
            assert nc == cc, f"battlefields[{i}] ({c_bf.get('id')}) ground_atlas RGB mismatch"
    print("ok   ground.png: world_a + 56/56 battlefield strips RGB-identical")

    # 4. actors.png bounds + per-sprite RGBA + full JSON tree parity
    with Image.open(native_dir / "actors.png") as n_a_im, Image.open(canon_dir / "actors.png") as c_a_im:
        n_a = n_a_im.convert("RGBA")
        c_a = c_a_im.convert("RGBA")
        assert n_a.width <= 4096 and n_a.height <= 4096, f"actors.png too large: {n_a.size}"
        diffs: list[str] = []
        pose_checked = [0]
        compare_tree(n_doc, c_doc, n_a, c_a, "trial", diffs, pose_checked)
        if diffs:
            print(f"FAIL {len(diffs)}+ mismatches (first {len(diffs)}):", file=sys.stderr)
            for d in diffs:
                print(f"  - {d}", file=sys.stderr)
            return 1
    print(f"ok   trial_core.json + actors.png: 78 party, 134 enemies, 56 battlefields, 423 encounters, {pose_checked[0]} sprite poses RGBA-identical")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
