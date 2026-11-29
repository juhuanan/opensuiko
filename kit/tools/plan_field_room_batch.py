#!/usr/bin/env python3
"""List unqualified field rooms that match an already-proven native template.

This is a read-only batch-planning aid, not a producer or an admission gate.
Candidates still need source review and the full Python/native parity test.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[2]
PACKET = ROOT / "game/assets/campaign/opening/field_events.json"
FIELD = ROOT / "game/src/compiler/field.zig"

TRANSITION = ("room_transition",)
SERVICE = ("service", "end_stream")
DIALOGUE_SERVICE = (
    "open_box",
    "wait_boxes",
    "text",
    "wait_for_accept",
    "close_box",
    "wait_boxes",
    "wait_event_flags_low2",
    "service",
    "end_stream",
)
KINDS = ("transition", "service_transition", "dialogue_service_transition")


def command_tags(program: dict) -> tuple[str, ...]:
    return tuple(command["kind"] for command in program["commands"])


def classify(binding: dict) -> str | None:
    programs = binding["content"]["programs"]
    if len(programs) == 1 and command_tags(programs[0]) == TRANSITION:
        return "transition"
    if len(programs) != 2:
        return None
    ordinary = [program for program in programs if program["trigger"] == "none"]
    interaction = [program for program in programs if program["trigger"] == "interaction"]
    if len(ordinary) != 1 or len(interaction) != 1 or command_tags(ordinary[0]) != TRANSITION:
        return None
    tags = command_tags(interaction[0])
    if tags == SERVICE:
        return "service_transition"
    if tags == DIALOGUE_SERVICE:
        return "dialogue_service_transition"
    return None


def candidate(binding: dict, kind: str) -> dict | None:
    source = binding["population"]["source"]
    prefix = Path(source["file"]).stem.lower()
    programs = binding["content"]["programs"]
    transition = next(program for program in programs if program["trigger"] == "none")
    destination = next(
        command["destination"]
        for command in transition["commands"]
        if command["kind"] == "room_transition"
    )
    match = re.fullmatch(rf"{re.escape(prefix)}_room_(\d+)", destination)
    if match is None:
        return None
    interaction = next((program for program in programs if program["trigger"] == "interaction"), None)
    return {
        "room": binding["room"],
        "kind": kind,
        "file": source["file"],
        "number": source["room"],
        "lba": source["lba"],
        "size": source["size"],
        "sha256": source["sha256"],
        "entities": sorted(program["entity"] for program in programs),
        "service_entity": interaction["entity"] if interaction else 255,
        "transition_room": int(match.group(1)),
        "destination": destination,
        "actors": len(binding["actors"]),
        "texts": len(binding["content"]["texts"]),
    }


def native_room_ids() -> set[str]:
    source = FIELD.read_text(encoding="utf-8")
    block = source.split("const room_specs = [_]RoomSpec{", 1)[1].split("\n};", 1)[0]
    return set(re.findall(r'\.id = "([a-z0-9_]+)"', block))


def zig_spec(row: dict) -> str:
    kind = {
        "transition": "transition",
        "service_transition": "conversation_transition",
        "dialogue_service_transition": "transition_conversation",
    }[row["kind"]]
    fields = [
        f'.file = "{row["file"]}"',
        f'.number = {row["number"]}',
        f'.id = "{row["room"]}"',
        f".kind = .{kind}",
    ]
    if row["kind"] == "transition":
        fields.append(f'.qualified_entity = {row["entities"][0]}')
    else:
        entities = ", ".join(str(entity) for entity in row["entities"])
        fields.append(f".qualified_entities = &.{{ {entities} }}")
        fields.append(f'.service_entity = {row["service_entity"]}')
    fields.extend(
        (
            f'.transition_room = {row["transition_room"]}',
            f'.transition_destination = "{row["destination"]}"',
        )
    )
    return "    .{ " + ", ".join(fields) + " },"


def oracle_lines(row: dict) -> tuple[str, str]:
    filename = "/" + Path(row["file"]).name
    room = f'        ("{filename}", {row["number"]}, "{row["room"]}"),'
    dependency = f'        "{row["room"]}": ("{filename}", {row["transition_room"]}, "{row["destination"]}"),'
    return room, dependency


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kind", choices=("all", *KINDS), default="all")
    parser.add_argument("--limit", type=int, default=20)
    args = parser.parse_args()
    if args.limit < 1:
        parser.error("--limit must be positive")

    packet = json.loads(PACKET.read_text(encoding="utf-8"))
    native = native_room_ids()
    rows = []
    for binding in packet["rooms"]:
        if binding["room"] in native:
            continue
        kind = classify(binding)
        if kind is None or (args.kind != "all" and kind != args.kind):
            continue
        row = candidate(binding, kind)
        if row is not None:
            rows.append(row)

    counts = Counter(row["kind"] for row in rows)
    print("Template candidates only; source review and byte parity remain mandatory.")
    print("Counts: " + ", ".join(f"{kind}={counts[kind]}" for kind in KINDS))
    for row in rows[: args.limit]:
        room_line, dependency_line = oracle_lines(row)
        print(
            f'\n{row["room"]}: {row["kind"]}, source={row["file"]} '
            f'LBA={row["lba"]} size={row["size"]} sha256={row["sha256"]}'
        )
        print(zig_spec(row))
        print(room_line)
        print(dependency_line)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
