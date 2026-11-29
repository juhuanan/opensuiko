#!/usr/bin/env python3
"""Independent Python parity oracle for the native battle SFX compiler.

Regenerates a rich battle SFX cue vector (common, bank-dependent, stream-restore,
Dwarves' Trail slot-2, and timed cues) from the disc via export_battle_sfx.export(),
validates the native output with export_battle_sfx.validate(), and compares the
manifest and every WAV byte-for-byte.
"""
import difflib
import hashlib
import json
from pathlib import Path
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit" / "tools"))

import export_battle_sfx  # noqa: E402

CUES = (0x501, 0x505, 0x50C, 0x51A, 0x51B, 0x52A, 0x572, 0x813, 0x819)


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
            f"battle SFX mismatch: {rel} "
            f"(native {len(actual)} vs python {len(expected)} bytes)\n{excerpt}"
        )
    offset = first_diff_offset(expected, actual)
    return (
        f"battle SFX mismatch: {rel} "
        f"(native {len(actual)} bytes sha256={hashlib.sha256(actual).hexdigest()[:16]} "
        f"vs python {len(expected)} bytes sha256={hashlib.sha256(expected).hexdigest()[:16]}; "
        f"first diff at byte {offset})"
    )


def collect_files(root: Path) -> set[Path]:
    return {p.relative_to(root) for p in root.rglob("*") if p.is_file()}


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} <native_sfx_dir>")
    native_dir = Path(sys.argv[1]).resolve()
    if not native_dir.is_dir():
        raise SystemExit(f"native battle SFX directory not found: {native_dir}")

    manifest_path = native_dir / "battle_sfx.json"
    if not manifest_path.is_file():
        raise SystemExit(f"missing native manifest: {manifest_path}")
    native_packet = json.loads(manifest_path.read_text())
    export_battle_sfx.validate(native_dir, native_packet)

    actors = {
        "programs": {
            "programs": [
                {"instructions": [{"command": {"sound": cue}} for cue in CUES]}
            ]
        }
    }
    with tempfile.TemporaryDirectory(prefix="suiko-battle-sfx-oracle-") as tmp:
        ref_dir = Path(tmp)
        ref_packet = export_battle_sfx.export(actors, ref_dir)

        expected_files = collect_files(ref_dir)
        actual_files = collect_files(native_dir)
        manifest_listed = {Path("battle_sfx.json")} | {
            Path(cue["path"]) for cue in ref_packet["cues"]
        }
        if expected_files != manifest_listed:
            raise SystemExit(
                f"internal oracle file-set mismatch: {sorted(map(str, expected_files))} "
                f"!= {sorted(map(str, manifest_listed))}"
            )
        if actual_files != expected_files:
            missing = sorted(str(p) for p in expected_files - actual_files)
            extra = sorted(str(p) for p in actual_files - expected_files)
            raise SystemExit(
                f"battle SFX file-set mismatch: missing={missing} extra={extra}"
            )

        for rel in sorted(expected_files):
            expected_bytes = (ref_dir / rel).read_bytes()
            actual_bytes = (native_dir / rel).read_bytes()
            if actual_bytes != expected_bytes:
                raise SystemExit(describe_mismatch(rel, expected_bytes, actual_bytes))

    print(
        f"battle SFX compiler PASS: {len(native_packet['cues'])} cues "
        f"({len(native_packet['unsupported'])} unsupported), "
        f"manifest and all WAVs byte-identical"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
