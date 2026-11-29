#!/usr/bin/env python3
"""Compare the complete native war text input to package assembly with Python."""
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))
from export_war_rules import attack_rows
import war_text


def oracle(name):
    raw = war_text.load(name)
    return {
        "roster": [{"offset": off, "name": team} for off, team in war_text.roster(raw)],
        "quotes": [{"offset": off, "text": text} for off, text in war_text.leader_quotes(raw)],
        "attacks": attack_rows(raw),
        "ui": [{"offset": off, "text": text} for off, text in war_text.ui_strings(raw)],
        "script": [{"offset": off, "text": text} for off, text in war_text.script_strings(raw)],
    }


if __name__ == "__main__":
    actual = json.loads(Path(sys.argv[1]).read_bytes())
    for scenario, name in zip(actual, war_text.SELECTOR_ORDER, strict=True):
        expected = oracle(name)
        for key in expected:
            assert scenario[key] == expected[key], f"{name}: {key} mismatch"
        assert scenario.keys() == expected.keys(), f"{name}: unexpected witness fields"
    counts = {key: sum(len(scenario[key]) for scenario in actual) for key in actual[0]}
    print(f"PASS: {counts['roster']} roster names, {counts['quotes']} quotes, {counts['attacks']} attacks, "
          f"{counts['ui']} UI strings, {counts['script']} script runs")
