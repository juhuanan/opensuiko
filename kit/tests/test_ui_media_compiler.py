#!/usr/bin/env python3
"""Independent, disc-backed parity for isolated native UI/media candidates."""
import argparse
import hashlib
import io
import json
from pathlib import Path
import struct
import sys
from tempfile import TemporaryDirectory
import wave

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))
import str_decode


def sha(data):
    return hashlib.sha256(data).hexdigest()


def read_json(path):
    return json.loads(path.read_text())


def image_equal(root, row, expected):
    with Image.open(root / row["image"]) as image:
        assert image.mode == "RGBA" and image.size == expected.size, row
        assert image.tobytes() == expected.tobytes(), row


def check_ui(root):
    import export_opening_scene as oracle
    import system_glyphs
    from war_text import SUBST

    class Atlas:
        def __init__(self):
            self.images = []

        def add(self, image):
            self.images.append(image.copy())
            return len(self.images) - 1

    atlas = Atlas()
    glyphs, window, _ = oracle.dialogue_font_art(atlas)
    native = read_json(root / "ui-contribution.json")
    assert len(native["glyphs"]) == len(glyphs) == 73
    assert len(native["window"]) == len(window) == 9
    for actual, expected, code in zip(native["glyphs"], glyphs, (c for c, s in SUBST.items() if len(s) == 1)):
        assert (actual["code"], actual["character"], actual["advance"]) == (code, expected["character"], expected["advance"])
        if expected["rect"] is None:
            assert actual["image"] is None and actual["source_uv"] is None and code == 0x10
        else:
            image_equal(root, actual, atlas.images[expected["rect"]])
            i = code - 17
            if i < 62:
                assert actual["source_uv"] == [128 + 8 * (i & 15), 12 * (i >> 4)]
            else:
                i += 26
                assert actual["source_uv"] == [128 + 8 * (i & 15), (12 * (i >> 4) - 128) & 255]
    main = oracle.maindec.body()
    off = 0x80171F20 - oracle.maindec.MBASE
    for i, (actual, expected) in enumerate(zip(native["window"], window)):
        assert actual["role"] == expected["role"]
        assert actual["source_uv"] == list(main[off + i * 2:off + i * 2 + 2])
        image_equal(root, actual, atlas.images[expected["rect"]])
    source = read_json(root / "ui-source.json")
    uploads = system_glyphs.sources()
    assert len(source["uploads"]) == len(uploads) == 4
    for actual, expected in zip(source["uploads"], uploads):
        assert list(actual["rect"].values()) == list(expected["rect"])
        assert all(actual[k] == expected[k] for k in ("role", "va", "file_offset", "size", "sha256"))
    words = struct.unpack("<128H", uploads[3]["payload"])
    assert source["cluts"] == [list(words[i:i + 16]) for i in range(0, 128, 16)]
    supported = {row["character"] for row in native["glyphs"]}
    packet = read_json(ROOT / "game/assets/campaign/opening/field_events.json")
    dialogue = [room.get("dialogue") or {} for room in packet["rooms"]]
    required = {
        char
        for room in dialogue
        for text in room.get("texts", ())
        for token in text["tokens"]
        if token["kind"] == "glyph"
        for char in token["text"]
    }
    assert required <= supported, sorted(required - supported)
    print("UI parity: 73 glyph records, 9 window pieces, 4 ordered uploads, field-dialogue coverage")


def portrait_pixels(plane, pal):
    from psx_vram import rgb555_to_rgb888

    image = Image.new("RGBA", (64, 64))
    image.putdata([(*rgb555_to_rgb888(pal[i]), 255 if pal[i] else 0) for i in plane])
    return image


def check_portraits(root):
    import area_scene as scene
    import compose_canonical_art as oracle
    from export_opening_scene import portrait_payload
    from export_opening_field_package import AREA_ENTRIES

    native = read_json(root / "portrait-contribution.json")
    assert native["opening_missing"] == 119

    def check(row, code, name, path, raw, origin, offsets, room):
        plane, pal, length = portrait_payload(raw, *offsets)
        assert row["image_code"] == code and row["id"] == f"portrait_{code:03}_{name}"
        assert (row["room"], row["image_offset"], row["palette_offset"], row["compressed_bytes"]) == (room, *offsets, length)
        assert row["source"]["path"] == path
        assert all(row["source"][k] == origin[k] for k in ("lba", "size"))
        assert (row["width"], row["height"]) == (64, 64)
        assert row["plane_sha256"] == sha(plane) and row["palette_sha256"] == sha(struct.pack("<256H", *pal))
        image_equal(root, row, portrait_pixels(plane, pal))

    def play(row, code, name, source):
        path = "DATA/04_PLAY/" + source
        raw, origin = oracle.disc_source(path)
        check(row, code, name, path, raw, origin, struct.unpack_from("<II", raw, 44), None)

    def bindings(raw, room):
        section = scene.section_off(raw, scene.room_record(raw, room)["section"])
        return scene.character_bindings(raw, section)

    def pointers(raw, binding):
        record = binding["record"]
        return scene.ptr_at(raw, record + 4), scene.ptr_at(raw, record + 8)

    play(native["canonical"][0], 8, "hero", "SHU.BIN")
    seen = {8}
    last_path = None
    for path, _, room, _, _ in AREA_ENTRIES:
        if path != last_path:
            raw, origin = oracle.disc_source(path)
            last_path = path
        for code, bind in sorted(bindings(raw, room).items()):
            if code in seen or code not in oracle.OPENING_PORTRAIT_CODES:
                continue
            offsets = pointers(raw, bind)
            if all(offsets):
                check(native["canonical"][len(seen)], code, oracle.PORTRAIT_NAMES[code], path, raw, origin, offsets, room)
                seen.add(code)
    assert len(seen) == len(native["canonical"]) == 36

    play(native["opening"][0], 8, "hero", "SHU.BIN")
    path = "DATA/01_AREA.A/VAA.BIN"
    raw, origin = oracle.disc_source(path)
    for row, code in zip(native["opening"][1:], (110, 111, 112), strict=True):
        check(row, code, oracle.PORTRAIT_NAMES[code], path, raw, origin, pointers(raw, bindings(raw, 2)[code]), 2)
    krin, giovanni, juppo = native["crossing"]
    play(krin, 15, "krin", "CRI.BIN")
    play(juppo, 39, "juppo", "JUP.BIN")
    path = "DATA/02_AREA.B/VB3.BIN"
    raw, origin = oracle.disc_source(path)
    check(giovanni, 44, "giovanni", path, raw, origin, pointers(raw, bindings(raw, 0)[44]), 0)
    print("portrait parity: 36 canonical, 4 opening plus explicit missing 119, 3 crossing")


def check_faces(root):
    import face_portraits as oracle
    import war_graphics as war

    native = read_json(root / "face-contribution.json")["faces"]
    names = oracle.character_names()
    reference = war.load(oracle.REFERENCE_WAR)
    for row, face in zip(native, oracle.portraits(), strict=True):
        assert row["face_index"] == face["index"] == face["war_plane"]
        assert row["character_name"] == names[face["index"]]
        assert row["quadrant"] == face["cell"] and row["clut_offset"] == face["clut_off"]
        assert row["source"]["path"] == face["face_file"] and row["source"]["lba"] == face["lba"]
        assert row["source"]["size"] == face["file_size"] == row["compressed_bytes"] + 4
        palette = reference[face["clut_off"]:face["clut_off"] + 512]
        assert row["plane_sha256"] == face["sha256"] and row["palette_sha256"] == sha(palette)
        expected = portrait_pixels(face["indices"], struct.unpack("<256H", palette))
        assert expected.convert("RGB").tobytes() == oracle.render(face, reference).tobytes()
        image_equal(root, row, expected)
    assert len(native) == 108
    print("FACE parity: 108 portraits and MAIN names")


def check_ending(root):
    # Source projection of the retained ending exporter
    # (1909e881:kit/tools/campaign/w10_p06.py).
    from disc import extract
    from war_text import decode

    current = read_json(ROOT / "game/assets/campaign/final/endings.json")
    native = read_json(root / "ending-source.json")
    source = current["source"]
    assert source["file"] == native["source"]["path"]
    assert native["source"]["lba"] == source["lba"] and native["source"]["size"] == source["size"]
    raw = extract(source["lba"], source["size"])
    assert native["source_sha256"] == source["sha256"] == sha(raw)
    order, controls = raw[0x28E4:0x28E4 + 108], raw[0x626C8:0x626C8 + 108]
    assert native["source_order_sha256"] == current["source_order_sha256"] == sha(order)
    assert native["entries"] == [dict(character_id=i, control=c) for i, c in zip(order, controls, strict=True)]
    assert native["entries"] == [{k: r[k] for k in ("character_id", "control")} for r in current["entries"]]
    for name, expected in {
        "effect_table": list(struct.unpack_from("<113I", raw, 0x62504)),
        "death_effects": list(struct.unpack_from("<16I", raw, 0x624CC)),
        "special_table0": list(raw[0x624F0:0x624F0 + 113 * 4:4]),
        "special_table1": list(raw[0x624F1:0x624F1 + 113 * 4:4]),
    }.items():
        assert native[name] == current[name] == expected
    message = native["bounded_ending"]
    at = native["effect_table"][0] - 0x80010000
    text, used = decode(raw, at)
    assert message == {key: current["bounded_ending"][key] for key in message}
    assert (message["message_offset"], message["message_bytes"], message["text"], message["message_sha256"]) == (
        at, used, text, sha(raw[at:at + used])
    )
    print("ending parity: 108 entries, effect and selector tables, 1 bounded Hero message")


def check_str(root, iso_root):
    disc, _ = str_decode._open_disc()
    with disc:
        expected = str_decode.movie_manifest(disc)["movies"]
        streams = (
            str_decode.extract_raw(disc, 24, 1135),
            str_decode.extract_raw(disc, 1456, 16489),
            str_decode.extract_open15mx_av(disc)[0],
        )
    for row, stream in zip(expected, streams, strict=True):
        movie = row["id"]
        assert (root / f"{movie}.str").read_bytes() == stream
        evidence = read_json(root / f"{movie}-source.json")
        assert evidence["sha256"] == sha(stream)
        assert evidence["source"] == row["disc_path"] and evidence["lba"] == row["lba_start"]
        assert evidence["sector_count"] == row["sector_count"]
        inv = evidence["inventory"]
        assert inv["video_sectors"] == row["video_sectors"] and inv["xa_sectors"] == row["xa_sectors"]
        assert inv["last_frame"]["id"] == row["frames"]
        if movie == "attract" and iso_root:
            for name in ("attract.str", "attract-source.json"):
                assert (root / name).read_bytes() == (iso_root / name).read_bytes()
    print("STR parity: 3 byte-identical reconstructed streams")


def frames(path):
    with path.open("rb") as file:
        magic, width, height, fps, count = struct.unpack("<4sHHHI", file.read(14))
        assert magic == b"SJV1" and (width, height, fps) == (320, 240, 15)
        entries = list(struct.iter_unpack("<II", file.read(count * 8)))
        assert len(entries) == count
        for offset, size in entries:
            assert file.tell() == offset and size > 0
            data = file.read(size)
            assert len(data) == size
            with Image.open(io.BytesIO(data)) as image:
                assert image.size == (width, height)
                yield image.convert("RGBA").tobytes()
        assert file.read(1) == b""


def check_movies(root):
    from check_journey_package import check_movies as check_candidate

    errors = []
    check_candidate(root, errors)
    assert not errors, errors
    with TemporaryDirectory(prefix="suiko-movie-oracle-") as temp:
        reference = Path(temp)
        expected = str_decode.export_runtime_videos(reference)
        native = read_json(root / "video/movies.json")
        for a, b in zip(native["movies"], expected["movies"], strict=True):
            for kind in ("video", "audio"):
                zig = root / a[f"{kind}_path"]
                py = reference / Path(b[f"{kind}_path"]).name
                assert sha(zig.read_bytes()) == a[f"{kind}_sha256"]
                assert sha(py.read_bytes()) == b[f"{kind}_sha256"]
                if kind == "video":
                    count = 0
                    for lhs, rhs in zip(frames(zig), frames(py), strict=True):
                        assert lhs == rhs
                        count += 1
                    assert count == a["frames"]
                else:
                    with wave.open(str(zig)) as lhs, wave.open(str(py)) as rhs:
                        assert lhs.getparams() == rhs.getparams()
                        assert (lhs.getnchannels(), lhs.getsampwidth(), lhs.getframerate()) == (2, 2, 37800)
                        assert lhs.readframes(lhs.getnframes()) == rhs.readframes(rhs.getnframes())
                a[f"{kind}_sha256"] = b[f"{kind}_sha256"]
        assert native == expected
    print("movie parity: all SJV1 frames, WAV sample frames, manifest and routing")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for option in ("ui", "portraits", "faces", "str", "iso-attract", "movies", "ending"):
        ap.add_argument("--" + option, type=Path)
    args = ap.parse_args()
    if args.ui:
        check_ui(args.ui)
    if args.portraits:
        check_portraits(args.portraits)
    if args.faces:
        check_faces(args.faces)
    if args.str:
        check_str(args.str, args.iso_attract)
    if args.movies:
        check_movies(args.movies)
    if args.ending:
        check_ending(args.ending)


if __name__ == "__main__":
    main()
