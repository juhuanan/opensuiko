#!/usr/bin/env python3
"""Independent Python parity oracle for the native dice & field audio compiler.

Regenerates the fixed-dice audio bundle via export_dice_audio.export() (without
touching tracked kit/data/reports/dice_audio.json) and, when a second directory
is provided, regenerates the canonical suikoden-field-audio/6 bundle (7 .8
streams + founding CD-XA stream without requiring ffmpeg) and verifies exact
file-set and byte-for-byte parity.
"""
import difflib
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import wave

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit" / "tools"))

from dot8_audio import resources  # noqa: E402
import export_battle_sfx  # noqa: E402
import export_defeat_audio  # noqa: E402
import export_dice_audio  # noqa: E402

DICE_FILES = (
    Path("dice.json"),
    Path("dice_provenance.json"),
    Path("area_b.wav"),
    Path("dice.wav"),
    Path("sfx/battle_sfx.json"),
    Path("sfx/0501.wav"),
    Path("sfx/052a.wav"),
    Path("sfx/05a1.wav"),
)

FIELD_STREAMS_BEFORE_XA = (
    ("area_b", 12),
    ("ruins", 14),
    ("lakeshore", 57),
    ("headquarters", 3),
)

FIELD_STREAMS_AFTER_XA = (
    ("infiltration", 61),
    ("mansion", 13),
    ("wheel", 45),
)

FOUNDING_XA_BINDING = {
    "lba": 183804,
    "source_bytes": 97632256,
    "file_number": 1,
    "channel": 0,
}


def first_diff_offset(a: bytes, b: bytes) -> int:
    for i, (ba, bb) in enumerate(zip(a, b)):
        if ba != bb:
            return i
    return min(len(a), len(b))


def describe_mismatch(section: str, rel: Path, expected: bytes, actual: bytes) -> str:
    if rel.suffix == ".json":
        diff = list(
            difflib.unified_diff(
                expected.decode("utf-8", errors="replace").splitlines(keepends=True),
                actual.decode("utf-8", errors="replace").splitlines(keepends=True),
                fromfile=f"python/{rel}",
                tofile=f"native/{rel}",
                n=2,
            )
        )
        excerpt = "".join(diff[:40])
        if len(diff) > 40:
            excerpt += f"... ({len(diff) - 40} more diff lines)\n"
        return (
            f"{section} mismatch: {rel} "
            f"(native {len(actual)} vs python {len(expected)} bytes)\n{excerpt}"
        )
    offset = first_diff_offset(expected, actual)
    return (
        f"{section} mismatch: {rel} "
        f"(native {len(actual)} bytes sha256={hashlib.sha256(actual).hexdigest()[:16]} "
        f"vs python {len(expected)} bytes sha256={hashlib.sha256(expected).hexdigest()[:16]}; "
        f"first diff at byte {offset})"
    )


def collect_files(root: Path) -> set[Path]:
    return {p.relative_to(root) for p in root.rglob("*") if p.is_file()}


def verify_dice(native_dice: Path, scratch: Path) -> int:
    if not native_dice.is_dir():
        raise SystemExit(f"native dice audio directory not found: {native_dice}")

    sfx_dir = native_dice / "sfx"
    sfx_manifest = sfx_dir / "battle_sfx.json"
    if not sfx_manifest.is_file():
        raise SystemExit(f"missing native dice SFX manifest: {sfx_manifest}")
    export_battle_sfx.validate(sfx_dir, json.loads(sfx_manifest.read_text()))

    ref_dice = scratch / "dice"
    saved_report = export_dice_audio.REPORT
    export_dice_audio.REPORT = scratch / "_dice_audio_report.json"
    try:
        export_dice_audio.export(ref_dice)
    finally:
        export_dice_audio.REPORT = saved_report

    expected_files = collect_files(ref_dice)
    if expected_files != set(DICE_FILES):
        raise SystemExit(
            f"unexpected Python dice reference file set: "
            f"{sorted(map(str, expected_files))} != {sorted(map(str, DICE_FILES))}"
        )
    actual_files = collect_files(native_dice)
    if actual_files != expected_files:
        missing = sorted(str(p) for p in expected_files - actual_files)
        extra = sorted(str(p) for p in actual_files - expected_files)
        raise SystemExit(
            f"dice audio file-set mismatch: missing={missing} extra={extra}"
        )

    for rel in DICE_FILES:
        expected_bytes = (ref_dice / rel).read_bytes()
        actual_bytes = (native_dice / rel).read_bytes()
        if actual_bytes != expected_bytes:
            raise SystemExit(describe_mismatch("dice audio", rel, expected_bytes, actual_bytes))

    return len(DICE_FILES)


def export_field_reference(ref_field: Path) -> set[Path]:
    ref_field.mkdir(parents=True, exist_ok=True)
    records = {row["index"]: row for row in resources()}
    tracks = []

    for name, index in FIELD_STREAMS_BEFORE_XA:
        track, _ = export_dice_audio.export_verified_resource(ref_field, name, records[index])
        tracks.append(track)

    pcm, sectors, _ = export_defeat_audio.decode_channel(FOUNDING_XA_BINDING)
    if sectors != list(range(0, 18377, 8)) or len(pcm) != 2298 * 2016 * 4:
        raise SystemExit("founding CD-XA channel extent changed")
    founding_path = ref_field / "founding.wav"
    with wave.open(str(founding_path), "wb") as wav:
        wav.setparams((2, 2, 37800, len(pcm) // 4, "NONE", "not compressed"))
        wav.writeframes(pcm)
    tracks.append(
        {
            "id": "founding",
            "path": "founding.wav",
            "sample_rate": 37800,
            "frames": len(pcm) // 4,
            "volume": 127,
            "loop_start_frame": 0,
            "restart_after_ticks": 7249,
            "sha256": hashlib.sha256(founding_path.read_bytes()).hexdigest(),
        }
    )

    for name, index in FIELD_STREAMS_AFTER_XA:
        track, _ = export_dice_audio.export_verified_resource(ref_field, name, records[index])
        tracks.append(track)

    manifest = {"schema": "suikoden-field-audio/6", "tracks": tracks}
    (ref_field / "field.json").write_text(json.dumps(manifest, indent=2) + "\n")
    return {Path("field.json")} | {Path(track["path"]) for track in tracks}


def verify_field(native_field: Path, scratch: Path) -> int:
    if not native_field.is_dir():
        raise SystemExit(f"native field audio directory not found: {native_field}")

    ref_field = scratch / "field"
    expected_files = export_field_reference(ref_field)
    actual_files = collect_files(native_field)
    if actual_files != expected_files:
        missing = sorted(str(p) for p in expected_files - actual_files)
        extra = sorted(str(p) for p in actual_files - expected_files)
        raise SystemExit(
            f"field audio file-set mismatch: missing={missing} extra={extra}"
        )

    for rel in sorted(expected_files):
        expected_bytes = (ref_field / rel).read_bytes()
        actual_bytes = (native_field / rel).read_bytes()
        if actual_bytes != expected_bytes:
            raise SystemExit(describe_mismatch("field audio", rel, expected_bytes, actual_bytes))

    return len(expected_files)


def main() -> int:
    if len(sys.argv) not in (2, 3):
        raise SystemExit(
            f"usage: {sys.argv[0]} <native_dice_dir> [<native_field_dir>]"
        )
    native_dice = Path(sys.argv[1]).resolve()
    native_field = Path(sys.argv[2]).resolve() if len(sys.argv) == 3 else None

    with tempfile.TemporaryDirectory(prefix="suiko-dice-audio-oracle-") as tmp:
        scratch = Path(tmp)
        dice_count = verify_dice(native_dice, scratch)
        if native_field is not None:
            field_count = verify_field(native_field, scratch)
            print(
                f"dice & field audio compiler PASS: {dice_count} dice files + "
                f"{field_count} field files (field.json + 8 WAVs) byte-identical"
            )
        else:
            print(
                f"dice audio compiler PASS: {dice_count} files "
                f"(manifests, provenance, streams, SFX) validated and byte-identical"
            )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
