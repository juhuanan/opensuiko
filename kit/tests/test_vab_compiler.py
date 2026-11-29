#!/usr/bin/env python3
"""Independent Python oracle for the native VAB/VAG compiler.

Regenerates the version-6 bank extents and PCM from the disc, then compares
every mono WAV byte-for-byte with game/src/compiler/vab.zig's output.
"""
import io
import json
import struct
import sys
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TOOLS = ROOT / "kit" / "tools"
sys.path.insert(0, str(TOOLS))
sys.path.insert(0, str(TOOLS / "seq"))

import disc  # noqa: E402
from render_seq import decode_adpcm  # noqa: E402
from vag_extract import split_vb  # noqa: E402

BANKS = (
    ("orch", "DATA/00_INIT/ORCH.VA", "DATA/00_INIT/ORCH.VB"),
    ("hnk1", "DATA/03_SHIRO/HNK1.VA", "DATA/03_SHIRO/HNK1.VB"),
    ("hnk2", "DATA/03_SHIRO/HNK2.VA", "DATA/03_SHIRO/HNK2.VB"),
)


def wav_bytes(samples):
    stream = io.BytesIO()
    with wave.open(stream, "wb") as output:
        output.setnchannels(1)
        output.setsampwidth(2)
        output.setframerate(44100)
        output.writeframes(struct.pack("<%dh" % len(samples), *samples))
    return stream.getvalue()


def main():
    native = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "kit/work/build/vab-zig"
    catalog = json.loads((ROOT / "kit/data/catalogs/extracted/iso_files.json").read_text())
    rows = {row["path"]: row for row in catalog if not row.get("dir")}
    checked = 0
    samples = 0
    for bank, va_path, vb_path in BANKS:
        va_row, vb_row = rows[va_path], rows[vb_path]
        va = disc.extract(va_row["lba"], va_row["size"])
        vb = disc.extract(vb_row["lba"], vb_row["size"])
        extents = split_vb(va, vb)
        for index, blocks in enumerate(extents):
            pcm = decode_adpcm(b"".join(blocks))[0]
            expected = wav_bytes(pcm)
            relative = Path("samples") / bank / ("sample%02d.wav" % index)
            actual = (native / relative).read_bytes()
            if actual != expected:
                raise SystemExit("VAB mismatch: %s (%d vs %d bytes)" % (relative, len(actual), len(expected)))
            checked += 1
            samples += len(pcm)
    print("VAB compiler PASS: %d VAGs, %d PCM samples, every WAV byte-identical" % (checked, samples))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
