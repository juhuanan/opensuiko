#!/usr/bin/env python3
"""Check the headless content diagnostic and its exit status."""
from __future__ import annotations

import shutil
import os
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BINARY = ROOT / "game/zig-out/bin/suikoden-journey"
CANONICAL = ROOT / "kit/work/build/canonical"


def run(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(BINARY), "--check-content", str(root)], text=True, capture_output=True)


def main() -> int:
    if not BINARY.is_file() or not CANONICAL.is_dir():
        print("SKIP: build-journey and canonical-assets are required")
        return 0
    failures = 0

    def expect(name: str, root: Path, code: int, needle: str) -> None:
        nonlocal failures
        result = run(root)
        ok = result.returncode == code and needle in result.stderr
        print(("ok   " if ok else "FAIL ") + name)
        if not ok:
            failures += 1
            print(f"  exit={result.returncode} stderr={result.stderr!r}")

    expect("canonical package loads", CANONICAL, 0, "is a loadable content package")

    scratch = ROOT / "kit/work/scratch"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="suikoden-diag-", dir=scratch) as temp:
        work = Path(temp) / "package"
        def link_or_copy(src: str, dst: str) -> None:
            try:
                os.link(src, dst)
            except OSError:
                shutil.copy2(src, dst)

        shutil.copytree(CANONICAL, work, copy_function=link_or_copy)
        (work / "room.zon").unlink()
        expect("missing room.zon", work, 1, "room.zon: FileNotFound")
        link_or_copy(CANONICAL / "room.zon", work / "room.zon")

        (work / "journey.zon").unlink()
        (work / "journey.zon").write_text(".{ .schema = ", encoding="utf-8")
        expect("corrupt journey.zon", work, 1, "journey.zon: ParseZon")
        (work / "journey.zon").unlink()
        link_or_copy(CANONICAL / "journey.zon", work / "journey.zon")

        (work / "new_game.zon").unlink()
        expect("missing New Game seed", work, 1, "new_game.zon: FileNotFound")
        link_or_copy(CANONICAL / "new_game.zon", work / "new_game.zon")

        catalogue = work / "party/catalogue.zon"
        catalogue.unlink()
        expect("missing party catalogue", work, 1, "party/catalogue.zon: MissingPartyCatalogue")
        catalogue.write_bytes((CANONICAL / "party/catalogue.zon").read_bytes() + b"\n")
        expect("unbound party catalogue", work, 1, "party/ownership_bindings.zon: PartyCatalogueDigestMismatch")

    print(f"{6 - failures} passed, {failures} failed")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
