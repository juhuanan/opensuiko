"""Check the isolated native world layer against an existing upstream package.

Validates decoded pixels and metadata, then checks a private merged package.
Upstream files are never modified. This is a verification tool, not P5.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))

from check_journey_package import check
from world_compiler_reference import full_admission_reference


def load(path):
    return json.loads(path.read_text())


def check_layer(layer, upstream, journey):
    package = layer / "package"
    expected_images = {"atlas.png", "travel/crossing.png"} | {
        f"field/world_{letter}.png" for letter in "bcdefghkz"
    }
    expected_files = expected_images | {"room.json", "journey.json", "travel/crossing.json"}
    assert {p.relative_to(package).as_posix() for p in package.rglob("*") if p.is_file()} == expected_files
    for path in sorted(expected_images):
        with Image.open(package / path) as native, Image.open(upstream / path) as python:
            assert native.size == python.size, path
            assert native.convert("RGBA").tobytes() == python.convert("RGBA").tobytes(), path
    assert load(package / "room.json") == load(upstream / "room.json")
    expected_journey = full_admission_reference(
        upstream / "room.json", upstream / "battle/trial.json", upstream / "battle/provenance.json",
        upstream / "journey.json",
    )
    assert load(package / "journey.json") == expected_journey
    crossing = load(package / "travel/crossing.json")
    native_digest = hashlib.sha256((package / "travel/crossing.png").read_bytes()).hexdigest()
    assert crossing["atlas_sha256"] == load(layer / "crossing-provenance.json")["atlas_sha256"] == native_digest
    oracle = load(upstream / "travel/crossing.json")
    oracle["atlas_sha256"] = native_digest
    assert crossing == oracle
    for path in ("viki.json", "mirror.json", "water.json", "scripted_routes.zig"):
        assert (layer / "builtins/travel" / path).read_bytes() == (ROOT / "game/assets/travel" / path).read_bytes(), path

    def link_or_copy(source, target):
        try:
            return os.link(source, target)
        except OSError:
            return shutil.copy2(source, target)

    # Use the upstream volume so large unchanged media can be hard-linked.
    with tempfile.TemporaryDirectory(prefix="world-package-check-", dir=upstream.parent) as tmp:
        candidate = Path(tmp) / "candidate"
        shutil.copytree(upstream, candidate, copy_function=link_or_copy)
        for path in expected_files:
            target = candidate / path
            target.unlink(missing_ok=True)
            shutil.copy2(package / path, target)
        errors = check(candidate, canonical=True)
        if errors:
            raise ValueError("\n".join(errors))
        native = subprocess.run(
            [journey, "--check-content", candidate], text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT
        )
        if native.returncode:
            raise ValueError(native.stdout)
    print("Native world layer matches Python; both merged-package validators passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("layer", type=Path)
    parser.add_argument("upstream", type=Path)
    parser.add_argument("journey", type=Path, help="Built Journey executable (headless validator only)")
    args = parser.parse_args()
    check_layer(args.layer.resolve(), args.upstream.resolve(), args.journey.resolve())
