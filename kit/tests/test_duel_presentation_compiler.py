#!/usr/bin/env python3
"""Compare a native duel candidate against independent Python disc decodes."""
import hashlib
import json
from pathlib import Path
import sys

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'kit/tools'))
from check_journey_package import check_duel_presentation
from export_duel_presentation import export
from export_duels import extract


def verify(native, repeat, reference):
    reference.mkdir()
    rules = reference / 'duels.json'
    expected_rules = (json.dumps(extract(), indent=2, ensure_ascii=False) + '\n').encode()
    rules.write_bytes(expected_rules)
    expected = export(reference / 'duel', rules)
    assert (native / 'duels.json').read_bytes() == expected_rules

    for relative in ('duels.json', 'duel/presentation.json', 'duel/atlas.png'):
        assert (native / relative).read_bytes() == (repeat / relative).read_bytes(), relative
    errors = []
    check_duel_presentation(native, errors)
    assert not errors, errors
    actual = json.loads((native / 'duel/presentation.json').read_bytes())
    with Image.open(native / 'duel/atlas.png') as atlas, Image.open(reference / 'duel/atlas.png') as oracle:
        assert atlas.mode == oracle.mode == 'RGBA'
        assert atlas.size == oracle.size
        assert atlas.tobytes() == oracle.tobytes(), 'atlas RGBA differs from Python'
    # Compression is not part of the art contract. Validate each packet's
    # digest independently; compare everything else without normalization.
    for root, packet in ((native, actual), (reference, expected)):
        digest = hashlib.sha256((root / 'duel/atlas.png').read_bytes()).hexdigest()
        assert packet.pop('atlas_sha256') == digest
    assert actual == expected, 'presentation scenes differ from Python'
    print('PASS: duel rules bytes, all presentation scenes and atlas RGBA, package hashes, native determinism')


if __name__ == '__main__':
    verify(*map(Path, sys.argv[1:]))
