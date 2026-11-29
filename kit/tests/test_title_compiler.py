#!/usr/bin/env python3
"""Regenerate title resources from disc with the permanent Python producer."""
import hashlib
import json
from pathlib import Path
import struct
import sys
from tempfile import TemporaryDirectory

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import export_title_screen as oracle


def sha(data):
    return hashlib.sha256(data).hexdigest()


def check(native_root, reference_root):
    native_dir = native_root / "title"
    expected_names = {p.name for p in reference_root.iterdir()}
    assert {p.name for p in native_dir.iterdir()} == expected_names
    actual = json.loads((native_dir / "title.json").read_text())
    expected = json.loads((reference_root / "title.json").read_text())
    for key, row in expected.items():
        if not isinstance(row, dict):
            continue
        name = Path(row["path"]).name
        py = reference_root / name
        zig = native_dir / name
        assert sha(py.read_bytes()) == row["sha256"], name
        assert sha(zig.read_bytes()) == actual[key]["sha256"], name
        if name.endswith(".png"):
            with Image.open(py) as a, Image.open(zig) as b:
                assert a.mode == b.mode == "RGBA" and a.size == b.size, name
                assert a.tobytes() == b.tobytes(), name
            actual[key]["sha256"] = row["sha256"]
        else:
            assert py.read_bytes() == zig.read_bytes(), name
    assert actual == expected

    source = json.loads((native_root / "title-source.json").read_text())
    exe = oracle.extract(oracle.SLUS_LBA, oracle.SLUS_SIZE)
    assert (source["source"], source["lba"], source["size"], source["sha256"]) == (
        "SLUS_002.92", oracle.SLUS_LBA, oracle.SLUS_SIZE, sha(exe)
    )
    body = exe[oracle.SLUS_TEXT_OFFSET:]
    pages = (
        0x8006C2FC, 0x8006DBEC, 0x8006FB10, 0x800709F8, 0x80072A38, 0x800756D8,
        0x80054988, 0x800552F4, 0x80055C00, 0x80057C94, 0x80059F3C, 0x8005C020, 0x80042A38,
        0x800495F0, 0x8004B458, 0x8004D25C, 0x8004E5D8, 0x8004FC6C, 0x80051A40,
        0x800475DC, 0x80048964,
    )
    assert source["planes"] == [
        {
            "address": address,
            "compressed_bytes": 4 + struct.unpack_from("<I", body, address - oracle.SLUS_BASE)[0],
            "indices_sha256": sha(oracle._decode_page(body, address)),
        }
        for address in pages
    ]
    palettes = (0x800707F8, 0x8005DCCC, 0x8005FCCC, 0x80042528, 0x80052988, 0x80047488)
    assert source["palettes"] == [
        {
            "address": address,
            "source_words": list(struct.unpack_from(
                f"<{32 if address == 0x80047488 else 256}H", body, address - oracle.SLUS_BASE
            )),
        }
        for address in palettes
    ]
    for i, frame in enumerate(source["push_frames"]):
        page, v, ticks = struct.unpack_from("<HHH", body, 0x80042530 - oracle.SLUS_BASE + i * 6)
        assert frame == {
            "page": "push_" + {448: "l", 512: "r"}[page] + ("t" if v < 128 else "b"),
            "rect": {"x": 0, "y": v % 128, "w": 128, "h": 32},
            "ticks": ticks, "flip_x": False,
        }
    for i, frame in enumerate(source["hero_frames"]):
        frame_id, ticks = struct.unpack_from("<BB", body, 0x80047598 - oracle.SLUS_BASE + i * 2)
        ptr, = struct.unpack_from("<I", body, 0x8004756C - oracle.SLUS_BASE + frame_id * 4)
        _, _, page, uv, w, h, _, flags = struct.unpack_from("<8B", body, ptr + 8 - oracle.SLUS_BASE)
        assert frame == {
            "page": ("hero_left", "hero_right")[page],
            "rect": {"x": (uv & 15) * 8, "y": (uv >> 4) * 8, "w": w + 1, "h": h + 1},
            "ticks": ticks, "flip_x": bool(flags & 2),
        }
    assert len(source["push_frames"]) == 16 and len(source["hero_frames"]) == 8


def main():
    native = Path(sys.argv[1])
    with TemporaryDirectory(prefix="suiko-title-oracle-") as tmp:
        reference = Path(tmp)
        oracle.export(reference)
        check(native, reference)
    if len(sys.argv) == 3:
        repeat = Path(sys.argv[2])
        files = {p.relative_to(native) for p in native.rglob("*") if p.is_file()}
        assert files == {p.relative_to(repeat) for p in repeat.rglob("*") if p.is_file()}
        for path in files:
            assert (native / path).read_bytes() == (repeat / path).read_bytes(), path
    print("title parity: 6 RGBA images, 1 WAV, 21 index planes, 6 palette reads, 24 frames, manifest and hashes")


if __name__ == "__main__":
    main()
