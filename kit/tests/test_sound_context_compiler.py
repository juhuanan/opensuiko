#!/usr/bin/env python3
"""Independent Python parity oracle for the native battle sound-context compiler.

Regenerates the static regional/point sound-context JSON from MAIN.EXE on the
disc via battle_sound_context.build() and compares it byte-for-byte against
the native compiler output.
"""
import difflib
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit" / "tools"))

import battle_sound_context  # noqa: E402


def format_diff(expected_bytes: bytes, actual_bytes: bytes, label: str) -> str:
    expected_text = expected_bytes.decode("utf-8", errors="replace").splitlines(keepends=True)
    actual_text = actual_bytes.decode("utf-8", errors="replace").splitlines(keepends=True)
    diff = list(
        difflib.unified_diff(
            expected_text,
            actual_text,
            fromfile=f"python/{label}",
            tofile=f"native/{label}",
            n=2,
        )
    )
    excerpt = "".join(diff[:40])
    if len(diff) > 40:
        excerpt += f"... ({len(diff) - 40} more diff lines)\n"
    return (
        f"sound context mismatch: {label} "
        f"(native {len(actual_bytes)} bytes vs python {len(expected_bytes)} bytes)\n{excerpt}"
    )


def main() -> int:
    if len(sys.argv) != 2:
        raise SystemExit(f"usage: {sys.argv[0]} <native_sound_context.json>")
    native_path = Path(sys.argv[1])
    if not native_path.is_file():
        raise SystemExit(f"native sound context file not found: {native_path}")

    expected = (json.dumps(battle_sound_context.build(), indent=2) + "\n").encode()
    actual = native_path.read_bytes()
    if actual != expected:
        raise SystemExit(format_diff(expected, actual, native_path.name))

    print(
        f"sound context compiler PASS: {len(actual)} bytes "
        f"byte-identical to battle_sound_context.py"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
