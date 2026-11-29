#!/usr/bin/env python3
"""Independent full-package Python parity gate for the native canonical audio compiler.

Validates a native canonical audio tree with the Python validators directly, then
regenerates every canonical audio artifact from the disc via the Python producers
(opening, battle, defeat, region BGM + authored jukebox tracks, and window SFX)
into a temporary directory and asserts exact file-set and byte-for-byte parity.
"""
import difflib
import hashlib
import json
from pathlib import Path
import shutil
import sys
import tempfile
import wave

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit" / "tools"))

import compose_canonical_art  # noqa: E402
import export_battle_audio  # noqa: E402
import export_battle_sfx  # noqa: E402
import export_defeat_audio  # noqa: E402
import export_opening_audio  # noqa: E402
import export_region_bgm  # noqa: E402

OPENING_FILES = ("audio.json", "palace.wav", "audience.wav")
AUTHORED_TRACK_IDS = frozenset({"track_17", "track_21", "track_23"})
EXPECTED_BGM_COUNT = 23


def first_diff_offset(a: bytes, b: bytes) -> int:
    for i, (ba, bb) in enumerate(zip(a, b)):
        if ba != bb:
            return i
    return min(len(a), len(b))


def describe_mismatch(rel: Path, expected: bytes, actual: bytes) -> str:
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
            f"canonical audio mismatch: {rel} "
            f"(native {len(actual)} vs python {len(expected)} bytes)\n{excerpt}"
        )
    offset = first_diff_offset(expected, actual)
    return (
        f"canonical audio mismatch: {rel} "
        f"(native {len(actual)} bytes sha256={hashlib.sha256(actual).hexdigest()[:16]} "
        f"vs python {len(expected)} bytes sha256={hashlib.sha256(expected).hexdigest()[:16]}; "
        f"first diff at byte {offset})"
    )


def collect_files(root: Path) -> set[Path]:
    return {p.relative_to(root) for p in root.rglob("*") if p.is_file()}


def check_wav_header(wav_path: Path, sample_rate: int, frames: int, label: str) -> None:
    if wav_path.is_symlink() or not wav_path.is_file():
        raise SystemExit(f"{label}: missing or symlink WAV {wav_path}")
    size = wav_path.stat().st_size
    if size != 44 + frames * 4:
        raise SystemExit(
            f"{label}: WAV size {size} != expected {44 + frames * 4}"
        )
    try:
        with wave.open(str(wav_path), "rb") as wav:
            params = (
                wav.getnchannels(),
                wav.getsampwidth(),
                wav.getframerate(),
                wav.getnframes(),
                wav.getcomptype(),
            )
    except (wave.Error, EOFError, OSError) as error:
        raise SystemExit(f"{label}: invalid WAV {wav_path}: {error}") from error
    if params != (2, 2, sample_rate, frames, "NONE"):
        raise SystemExit(
            f"{label}: WAV metadata {params} != (2, 2, {sample_rate}, {frames}, 'NONE')"
        )


def validate_native(native_dir: Path) -> None:
    # 1. Opening audio (`audio.json`, `palace.wav`, `audience.wav`)
    audio_manifest = native_dir / "audio.json"
    if not audio_manifest.is_file():
        raise SystemExit(f"missing opening audio manifest: {audio_manifest}")
    opening = json.loads(audio_manifest.read_text())
    if opening.get("schema") != "suikoden-opening-audio/1" or not isinstance(
        opening.get("tracks"), list
    ):
        raise SystemExit("invalid opening audio.json schema")
    opening_ids = [t.get("id") for t in opening["tracks"]]
    if opening_ids != ["palace", "audience"]:
        raise SystemExit(f"unexpected opening track list: {opening_ids}")
    for track in opening["tracks"]:
        tid = track["id"]
        if track.get("path") != f"{tid}.wav":
            raise SystemExit(f"opening track {tid}: unexpected path {track.get('path')!r}")
        if any(
            type(track.get(k)) is not int
            for k in ("sample_rate", "frames", "loop_start_frame", "volume")
        ):
            raise SystemExit(f"opening track {tid}: non-integer dimensions")
        if not (
            0 <= track["loop_start_frame"] < track["frames"]
            and 0 <= track["volume"] <= 127
        ):
            raise SystemExit(f"opening track {tid}: out-of-range loop/volume")
        wav_path = native_dir / track["path"]
        if not wav_path.resolve().is_relative_to(native_dir):
            raise SystemExit(f"opening track {tid}: path escapes audio root")
        check_wav_header(wav_path, track["sample_rate"], track["frames"], f"opening {tid}")

    # 2. Battle audio (`battle.json`, `battle.wav`, `boss.wav`, `victory.wav`)
    export_battle_audio.validate(
        native_dir, json.loads((native_dir / "battle.json").read_text())
    )

    # 3. Defeat audio (`defeat.json`, `defeat.wav`)
    export_defeat_audio.validate(
        native_dir, json.loads((native_dir / "defeat.json").read_text())
    )

    # 4. Window SFX (`sfx/battle_sfx.json`, `sfx/0501.wav`)
    sfx_dir = native_dir / "sfx"
    sfx_packet = json.loads((sfx_dir / "battle_sfx.json").read_text())
    export_battle_sfx.validate(sfx_dir, sfx_packet)
    if [cue["id"] for cue in sfx_packet["cues"]] != [0x501]:
        raise SystemExit(
            f"unexpected canonical window SFX cues: {[cue['id'] for cue in sfx_packet['cues']]}"
        )

    # 5. Region BGM (`region_bgm.json` + all 23 `bgm/track_*.wav`, authored 17/21/23)
    bgm_manifest = native_dir / "region_bgm.json"
    bgm = json.loads(bgm_manifest.read_text())
    if (
        bgm.get("schema") != "suikoden-region-bgm/1"
        or not isinstance(bgm.get("tracks"), list)
        or not isinstance(bgm.get("rooms"), list)
        or len(bgm["tracks"]) != EXPECTED_BGM_COUNT
    ):
        raise SystemExit(
            f"invalid region_bgm.json schema or track count ({len(bgm.get('tracks', []))})"
        )
    track_ids = set()
    authored_seen = set()
    for track in bgm["tracks"]:
        tid = track.get("id")
        rel = track.get("path")
        if not isinstance(tid, str) or not tid or not isinstance(rel, str) or not rel:
            raise SystemExit(f"region BGM track missing id/path: {track!r}")
        if tid in track_ids:
            raise SystemExit(f"duplicate region BGM track id: {tid}")
        track_ids.add(tid)
        wav_path = native_dir / rel
        if not wav_path.resolve().is_relative_to(native_dir):
            raise SystemExit(f"region BGM track {tid}: path escapes audio root")
        check_wav_header(wav_path, track["sample_rate"], track["frames"], f"region BGM {tid}")
        authored = track.get("authored")
        if authored is not None:
            if authored.get("renderer") != "jukebox_music/1":
                raise SystemExit(f"region BGM authored track {tid}: unexpected renderer")
            digest = hashlib.sha256(wav_path.read_bytes()).hexdigest()
            if digest != authored.get("sha256"):
                raise SystemExit(
                    f"region BGM authored track {tid}: sha256 mismatch "
                    f"({digest} != {authored.get('sha256')})"
                )
            authored_seen.add(tid)
    if authored_seen != AUTHORED_TRACK_IDS:
        raise SystemExit(
            f"region BGM authored tracks mismatch: {sorted(authored_seen)} "
            f"!= {sorted(AUTHORED_TRACK_IDS)}"
        )
    jukebox = bgm.get("jukebox")
    if (
        not isinstance(jukebox, list)
        or len(jukebox) != 16
        or len(set(jukebox)) != 16
        or any(tid not in track_ids for tid in jukebox)
    ):
        raise SystemExit("region BGM jukebox must reference 16 distinct known tracks")
    for entry in bgm["rooms"]:
        if entry.get("track") not in track_ids:
            raise SystemExit(
                f"region BGM room {entry.get('room')!r} references unknown track "
                f"{entry.get('track')!r}"
            )


def build_python_reference(scratch: Path) -> Path:
    opening_stage = scratch / "opening"
    export_opening_audio.export(opening_stage)

    ref_root = scratch / "canonical"
    ref_audio = ref_root / "audio"
    ref_audio.mkdir(parents=True, exist_ok=True)
    for name in OPENING_FILES:
        shutil.copyfile(opening_stage / name, ref_audio / name)

    export_battle_audio.export(ref_audio)
    export_defeat_audio.export(ref_audio)
    export_region_bgm.export(ref_audio)
    compose_canonical_art.compose_window_audio(ref_root)
    return ref_audio


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} <native_canonical_audio_dir>")
    native_dir = Path(sys.argv[1]).resolve()
    if not native_dir.is_dir():
        raise SystemExit(f"native canonical audio directory not found: {native_dir}")

    validate_native(native_dir)

    with tempfile.TemporaryDirectory(prefix="suiko-canonical-audio-oracle-") as tmp:
        ref_audio = build_python_reference(Path(tmp))
        expected_files = collect_files(ref_audio)
        actual_files = collect_files(native_dir)

        if actual_files != expected_files:
            missing = sorted(str(p) for p in expected_files - actual_files)
            extra = sorted(str(p) for p in actual_files - expected_files)
            raise SystemExit(
                f"canonical audio file-set mismatch: missing={missing} extra={extra}"
            )

        for rel in sorted(expected_files):
            expected_bytes = (ref_audio / rel).read_bytes()
            actual_bytes = (native_dir / rel).read_bytes()
            if actual_bytes != expected_bytes:
                raise SystemExit(describe_mismatch(rel, expected_bytes, actual_bytes))

    print(
        f"canonical audio compiler PASS: {len(expected_files)} files "
        f"validated and byte-identical to Python reference"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
