#!/usr/bin/env python3
"""Focused tests for the read-only field-room batch planner."""
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))

import plan_field_room_batch as planner  # noqa: E402


def program(entity, trigger, tags):
    return {
        "entity": entity,
        "trigger": trigger,
        "commands": [{"kind": tag, "destination": "va1_room_0"} for tag in tags],
    }


def binding(programs, destination="va1_room_0"):
    for item in programs:
        for command in item["commands"]:
            if command["kind"] == "room_transition":
                command["destination"] = destination
    return {
        "room": "va1_room_2",
        "population": {
            "source": {
                "file": "DATA/01_AREA.A/VA1.BIN",
                "room": 2,
                "lba": 50475,
                "size": 452536,
                "sha256": "0" * 64,
            }
        },
        "content": {"programs": programs, "texts": []},
        "actors": [],
    }


class PlannerTests(unittest.TestCase):
    def test_classifies_the_three_proven_templates(self):
        self.assertEqual("transition", planner.classify(binding([program(0, "none", planner.TRANSITION)])))
        self.assertEqual(
            "service_transition",
            planner.classify(binding([program(0, "none", planner.TRANSITION), program(2, "interaction", planner.SERVICE)])),
        )
        self.assertEqual(
            "dialogue_service_transition",
            planner.classify(
                binding([program(0, "none", planner.TRANSITION), program(2, "interaction", planner.DIALOGUE_SERVICE)])
            ),
        )

    def test_candidate_emits_native_and_oracle_fields(self):
        row = planner.candidate(
            binding([program(0, "none", planner.TRANSITION), program(2, "interaction", planner.DIALOGUE_SERVICE)]),
            "dialogue_service_transition",
        )
        self.assertIsNotNone(row)
        self.assertEqual([0, 2], row["entities"])
        self.assertEqual(2, row["service_entity"])
        self.assertEqual(0, row["transition_room"])
        self.assertIn(".kind = .transition_conversation", planner.zig_spec(row))
        room, dependency = planner.oracle_lines(row)
        self.assertIn('("/VA1.BIN", 2, "va1_room_2")', room)
        self.assertIn('("/VA1.BIN", 0, "va1_room_0")', dependency)

    def test_candidate_rejects_cross_area_destination(self):
        row = planner.candidate(
            binding([program(0, "none", planner.TRANSITION)], destination="vac_room_0"),
            "transition",
        )
        self.assertIsNone(row)


if __name__ == "__main__":
    unittest.main()
