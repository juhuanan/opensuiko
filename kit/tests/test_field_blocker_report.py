#!/usr/bin/env python3
"""Report diagnostics must stay distinct from admission and source leads."""
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import field_blocker_report as report


class FieldBlockerReport(unittest.TestCase):
    def test_trace_keeps_witness_separate_from_rejected_entity(self):
        traces = report.read_trace([
            "field-blocker\troom\tgraph\tqualify_entity\tunqualified_actor_position\t3\t12\tnull\t2\t",
            "field-blocker\troom\tfallback\tterminal_entity\tentity\t0\t9\tnull\tnull\t",
        ])
        stop = traces["room"]["graph"]
        self.assertEqual((stop["entity"], stop["related_entity"]), (3, 2))
        with self.assertRaises(ValueError):
            report.read_trace([
                "field-blocker\troom\tgraph\tqualify_entity\trejected\tnull\tnull\tnull\tnull\t",
            ] * 2)

    def test_report_ranks_actual_failure_not_reference_or_static_opcode(self):
        def binding(room, commands):
            return {
                "room": room,
                "population": {"source": {"file": "TEST.BIN", "room": 0}},
                "content": {"programs": [{"id": "test", "entity": 0,
                                          "commands": [{"kind": c} for c in commands]}]},
            }

        rooms = [binding("scene", ["choice", "battle"]), binding("return", ["room_transition"])]
        native = report.packet_bytes({"schema": "test/1", "rooms": []})
        reference = {"schema": "test/1", "rooms": rooms}
        trace = {
            "scene": {"graph": {"phase": "qualify_entity", "result": "unrecognized_initializer",
                                 "entity": 0, "offset": 0, "opcode": 0x30},
                      "fallback": {"phase": "terminal_entity", "result": "entity"}},
            "return": {"graph": {"phase": "qualify_instruction", "result": "same_room_destination",
                                  "entity": 0, "offset": 5, "opcode": 3},
                       "fallback": {"phase": "terminal_entity", "result": "script"}},
        }

        def source(room, _):
            # Stop reasons come from the supplied native trace, not from the
            # scan or command names. The source probe only adds evidence.
            data = bytes.fromhex("30 42 11 31 fd 03 00 04 05 fd")
            return data, [{"index": 0, "id": 0, "flags": 16 if room == "scene" else 0,
                           "x_half": 0, "y_half": 0, "stream_offsets": (None, None, 0)}]

        actual = report.build_report(native, reference, trace, source)
        first, second = actual["ranking"]
        self.assertEqual(first["title"], "Initializer not admitted: 30 42/11 31 FD")
        self.assertEqual(first["choice_rooms"], ["scene"])
        self.assertEqual(second["kind"], "same-room destination")
        self.assertEqual(actual["rooms"][1]["native"]["graph"]["warp"]["half_cells"], [4, 5])
        self.assertNotIn("battle", first["title"])
        markdown = report.markdown(actual)
        self.assertIn(f'#blocker-{first["id"]}', markdown)
        self.assertIn("not a second confirmed failure", markdown)

    def test_known_continuation_does_not_imply_callback_lowering(self):
        row = {"source": {"file": "AREA1.BIN"}, "native": {"graph": {
            "phase": "qualify_callback", "result": "callback_effect_not_lowered", "callback_target": 0x80010400,
        }}}
        self.assertEqual(report.blocker(row)[:2], (
            "callback effect", "Callback AREA1.BIN 0x80010400 has no lowering",
        ))
        row["native"]["graph"].update(phase="qualify_graph", result="UnresolvedFieldCallback")
        self.assertEqual(report.blocker(row)[0], "callback research")
        row["native"]["graph"]["callback"] = {"operands": 0}
        self.assertEqual(report.blocker(row)[0], "callback decoder")


if __name__ == "__main__":
    unittest.main()
