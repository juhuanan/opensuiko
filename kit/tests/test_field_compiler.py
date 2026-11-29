#!/usr/bin/env python3
"""Independent Python oracle for the native P3 field-event packet pilot."""
import json
import re
import sys
from collections import defaultdict
from functools import cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit" / "tools"))

import export_opening_field_package as field  # noqa: E402
from event_script_reachability import callback_cursor, loader_file_slots  # noqa: E402
from maindec import mword  # noqa: E402

WARP_PREDICATE = re.compile(
    rb"(?:[\x01\x02\x0b\x0c]..|[\x07\x08].[\x01-\xff]|\x04[\x00-\x03]|\x14\xff[\x01-\x04]){1,19}\x06",
    re.DOTALL,
)
CROSS_WARP = re.compile(rb"\x03\xfc(.)(.)(.)(.)\xfd", re.DOTALL)
LOCAL_WARP = re.compile(
    rb"(?:\x11\x80(?:\x00\x41\x64|\x00\x0a\x01|\x00\x0e\x0a[\x02\x05]|\x02(?:\x42\x16)?\x0e\x0a\x05|[\x00-\x03])"
    rb"|\x42\x19|\x41(?:\x06\x41\x12|\x07\x41[\x54\x60]|\xae\x0a\x0a"
    rb"|[\x07\x2c-\x2e\x30\x33-\x35\x3e\x40\x51\x54\x60\x64\x67\x68\x75]))?"
    rb"\x03([\x00-\xf9])(.)(.)\xfd", re.DOTALL,
)
WARP_REQUESTS = {
    0x06: 0x14, 0x07: 0x15, 0x12: 0x82, 0x2C: 0x405, 0x2D: 0x406, 0x2E: 0x407, 0x30: 0x409, 0x33: 0x40C,
    0x34: 0x40D, 0x35: 0x40E, 0x40: 0x419, 0x51: 0x42A,
    0x54: 0x42D, 0x60: 0x439, 0x64: 0x43D, 0x67: 0x440,
    0x3E: 0x417, 0x68: 0x441, 0x75: 0x508, 0xAE: 0x547,
}
CHEST_SCRIPT = re.compile(
    rb"(?:\x09(..))?\x41\x74\x49(.)\x49\xff\x02\x0c\x46\x0a\x05"
    rb"\x2f\x82\xfc\x43\x08\x00\xfd\xfc\xfd", re.DOTALL,
)
MONEY_CHEST_SCRIPT = re.compile(rb"\x09(..)\x41\x74\x4c\x03(...)\x02\x0c\x46\xfd", re.DOTALL)
LINEAR_DIALOGUE = rb"(?:[\x0b\x17].(?:\x12..)?(?:\x04..|\x1c...)\x02[\x0c\x18])+"
LINEAR_TALK = re.compile(LINEAR_DIALOGUE + rb"\x46?\xfd", re.DOTALL)
LINEAR_SERVICE = re.compile(rb"(?:(?:" + LINEAR_DIALOGUE + rb")?\x46?|\x11\x00\x02\x0a[\x01-\xff])"
                            rb"\x43[\x02-\x05].\xfd", re.DOTALL)
TERMINAL_CROSS = re.compile(rb"(?:\x09.[\x01-\xff]\x41\x18(?:\x41\x06)?\x42\x14"
                            rb"|(?:\x41\x06)?(?:\x41\x18(?=\x42\x14))?(?:\x42\x14)?)"
                            rb"\x03\xfc(.)(.)(.)(.)\xfd", re.DOTALL)
TERMINAL_WORLD = re.compile(rb"(?:(?:\x09.[\x01-\xff]){0,4}|\x41\x30)"
                            rb"\x03(\xff|\xfe..)\xfd", re.DOTALL)
TERMINAL_POINT = re.compile(rb"(\x11\x80\x00\x0e\x0a\x05)?\x03\xfa(.)(.)(.)[\x00-\xfd]{2}\xfd", re.DOTALL)


def local_warp_kind(warp):
    prefix = warp[0][:-5]
    return "delayed_exit" if len(prefix) >= 4 and prefix[-2] == 0x0A else "exit"


def scene_initializer_signature(data, entities, entity, width, height):
    """Independently qualify the bounded actor/camera/flag initializer family."""
    classifier, event, start = entity["stream_offsets"]
    if (entity["flags"] != 16 or any(entity[key] for key in ("id", "x_half", "y_half"))
            or classifier is not None or event is None or start is None or data[start] != 0x30):
        return None
    box = re.match(rb"\x0b(..)\x0c(..)\x06", data[event:event + 7], re.DOTALL)
    if (box and box[1][0] <= box[1][1] < width and box[2][0] <= box[2][1] < height
            and re.fullmatch(rb"\x30\x11\x80[\x00-\x03]\x31\xfd", data[start:start + 6])):
        assert [mword(0x80171B98 + 4 * i) for i in range(4)] == [1, 3, 0, 2]
        return box[0][:-1], set()
    guard = re.compile(rb"((?:[\x07\x08].[\x01-\xff]){0,8})\x06", re.DOTALL).match(data, event)
    if not guard:
        return None
    if data.startswith(b"\x30\x42\x11\x31\xfd", start):
        assert (mword(0x800C1B04), mword(0x80141B0C), mword(0x80141B14)) == (0x80141AF8, 0x34420002, 0xA06201B6)
        return guard[1], set()
    order = field.actor_allocation_order(entities)
    actors = set()
    cursor = start + 1
    count = 0
    parks_actor = False
    while count < 61:
        if re.match(rb"\x31(?:\x09.[\x01-\xff])?\xfd", data[cursor:cursor + 5], re.DOTALL):
            return (guard[1], actors) if count and (not parks_actor or actors) else None
        count += 1
        if row := re.compile(rb"[\x09\x29].[\x01-\xff]", re.DOTALL).match(data, cursor):
            cursor = row.end()
        elif row := re.compile(rb"\x11\x80[\x00-\x03]").match(data, cursor):
            cursor = row.end()
        elif row := re.compile(rb"\x3a([\x00-\x3f])").match(data, cursor):
            slot = row[1][0]
            if slot >= len(order):
                return None
            actor = order[slot]
            constructor = entities[actor]
            if (not constructor["id"] or constructor["flags"] & ~3
                    or data[constructor["stream_offsets"][0]] != 6):
                return None
            actors.discard(actor)
            cursor = row.end()
            count += 1
        elif row := re.compile(rb"\x11([\x00-\x3f])[\x00-\x03]").match(data, cursor):
            if row[1][0] >= len(order) or order[row[1][0]] not in actors:
                return None
            cursor = row.end()
        elif row := re.compile(rb"\x07([\x00-\x3f])\x00([\x00-\x01])").match(data, cursor):
            slot = row[1][0]
            if (slot >= len(order) or order[slot] not in actors
                    or row[2][0] != ((entities[order[slot]]["flags"] >> 2) & 1)):
                return None
            cursor = row.end()
        elif row := re.compile(rb"\x26(.)(.)", re.DOTALL).match(data, cursor):
            if row[1][0] >= width or row[2][0] >= height:
                return None
            cursor = row.end()
        elif row := re.compile(rb"\x07(.)\x01(.)\x07\1\x02(.)", re.DOTALL).match(data, cursor):
            slot, x, y = (group[0] for group in row.groups())
            cursor = row.end()
            if slot == 0x80:
                camera_park = x < width and y == 250 and data.startswith(b"\x26\x00\x00\x31\xfd", cursor)
                if (x, y) != (255, 255) and (x >= width or y >= height) and not camera_park:
                    return None
                continue
            parked = (x, y) == (254, 254)
            parks_actor |= parked
            if slot >= min(64, len(order)) or (not parked and (x >= width or y >= height)):
                return None
            actor = order[slot]
            constructor = entities[actor]
            ax, ay = constructor["x_half"], constructor["y_half"]
            cls = constructor["stream_offsets"][0]
            classifier = re.compile(rb"((?:[\x07\x08].[\x01-\xff]){0,8})\x06", re.DOTALL).match(data, cls)
            covered = classifier is not None and all(
                classifier[1][j:j + 3] in [guard[1][k:k + 3] for k in range(0, len(guard[1]), 3)]
                for j in range(0, len(classifier[1]), 3)
            )
            if (actor in actors or not constructor["id"] or constructor["flags"] & ~7
                    or not (0 < ax < width and 0 < ay < height or min(ax, ay) >= 254)
                    or (not parked and not covered)):
                return None
            if not parked:
                actors.add(actor)
            count += 1  # The ordinary actor writes each axis separately.
            if data[cursor:cursor + 2] == bytes((0x11, slot)):
                if cursor + 2 >= len(data) or data[cursor + 2] > 3 or not covered:
                    return None
                cursor += 3
                count += 1
        else:
            return None
    return None


def kobold_village_source(data, entities):
    from field_blocker_report import scan_entry

    assert len(entities) == 36
    slots = [i for i, e in enumerate(entities) if e["flags"] & 0x101 and e["stream_offsets"][0] is not None]
    initializers = {
        6: ("06", "30 42 11 31 fd"),
        8: ("08 10 01 07 0f 40 06", "30 07 00 01 18 07 00 02 19 11 00 01 11 80 03 31 fd"),
        28: ("08 11 10 07 11 04 06", "30 07 06 04 03 16 1b 07 07 04 03 00 18 "
             "07 08 04 03 14 16 07 09 04 03 16 1e 07 0a 04 03 14 20 07 0b 04 02 22 1b "
             "07 0c 04 02 24 17 07 0d 04 02 25 1f 11 80 03 31 fd"),
    }
    for index, (predicate, script) in initializers.items():
        e = entities[index]
        cls, guard, action = e["stream_offsets"]
        assert cls is None and e["flags"] == 16
        assert data.startswith(bytes.fromhex(predicate), guard)
        assert data.startswith(bytes.fromhex(script), action)
    assert slots[0] == 7 and entities[slots[0]]["id"] == 14
    assert slots[6:14] == list(range(15, 23))
    assert {entities[i]["id"] for i in slots[6:14]} == {121}
    assert [mword(0x80171B98 + i * 4) for i in (1, 3)] == [3, 2]
    assert (mword(0x800C1B04), mword(0x80141B0C), mword(0x80141B14)) == (0x80141AF8, 0x34420002, 0xA06201B6)

    def rows(index):
        result, stops = scan_entry(data, entities[index]["stream_offsets"][2])
        assert not stops
        return result

    assert [(row["opcode"], row["operands"]) for row in rows(10) if row["opcode"] in (0x45, 0x4B, 0x2F, 0x47)] == [
        (0x45, "15"), (0x4B, "00 15 16"), (0x2F, "82 fc"), (0x47, "ff 00"),
    ]
    authored_source = rows(15)
    assert [(row["opcode"], row["operands"]) for row in authored_source[-6:]] == [
        (0x4B, "02 0e 02"), (0x4A, "00 0e"), (9, "11 04"), (9, "11 08"), (0x47, "01"), (0xFD, ""),
    ]
    war = mword(0x8016F258)
    assert (mword(war), mword(war + 4)) == (620504, 181681)  # WAR_KUWA.BIN
    assert [(rows(i)[-1]["opcode"], rows(i)[-1]["operands"]) for i in (0, 1, 2, 3, 4, 7)] == [
        (3, "05 2c 12"), (3, "fb 02 3b 26"), (3, "0b 17 1b"),
        (3, "0c 17 1b"), (3, "0d 17 1b"), (3, "06 1b 19"),
    ]


def check_kobold_village_binding(binding):
    population = binding["population"]["entities"]
    programs = {p["entity"]: p for p in binding["content"]["programs"]}
    assert list(programs) == [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 15, 17, 33, 34, 35]
    assert binding["content"]["tracks"] == []
    assert population[28]["trigger"] == "initialization" and population[28]["event"]["status"] == "source_only"
    assert [a["entity"] for a in binding["actors"]] == [7, 33, 34, 35]
    assert programs[1]["commands"] == [{"kind": "room_transition", "destination": "world_c", "x": 552, "y": 368}]
    assert [programs[i]["commands"][0]["updates"] for i in (2, 3, 4)] == [10] * 3
    assert programs[6]["commands"] == [
        {"kind": "continue_tick"}, {"kind": "story_or", "flag": {"id": "scenario_0038", "mask": 2}},
        {"kind": "yield_tick"}, {"kind": "end_stream"},
    ]
    assert programs[7]["commands"][-2] == {"kind": "align_hero", "x": 216, "y": 200,
                                           "wait": {"kind": "alignment", "id": "alignment"}}
    assert programs[8]["commands"] == [
        {"kind": "continue_tick"},
        {"kind": "place_actor", "x": 192, "actor": "vb6_room_6_actor_07_014"},
        {"kind": "place_actor", "y": 200, "actor": "vb6_room_6_actor_07_014"},
        {"kind": "actor_transition", "transition": 3, "actor": "vb6_room_6_actor_07_014"},
        {"kind": "actor_transition", "actor": "hero", "transition": 2},
        {"kind": "yield_tick"}, {"kind": "end_stream"},
    ]
    council = programs[10]["commands"]
    assert [c for c in council if c["kind"] in ("recruit_toggle", "party_load", "advance_character", "battle")] == [
        {"kind": "recruit_toggle", "index": 21}, {"kind": "party_load", "character": "humphrey"},
        {"kind": "advance_character", "character": "humphrey", "level_advances": 22},
        {"kind": "battle", "battle": "war:pannu_yakuta", "defeat_ends_run": True},
    ]
    branch = next(c for c in council if c["kind"] == "branch_choice")
    assert council[branch["target"]]["kind"] == "label"
    jump = next(c for c in council if c["kind"] == "jump")
    assert branch["target"] < jump["target"] and council[jump["target"]]["kind"] == "label"
    assert [c["kind"] for c in council[jump["target"] + 1:]] == [
        "wait_event_flags_low2", "fade_out", "delay", "battle", "end_stream",
    ]
    recap = programs[15]["commands"]
    assert recap[0]["actor"] == "hero" and recap[-3:] == [
        {"kind": "recruit_mark_loaded", "index": 14},
        {"kind": "story_or", "flag": {"id": "scenario_0017", "mask": 12}},
        {"kind": "end_stream"},
    ]
    assert not {"choice", "battle"}.intersection(c["kind"] for c in recap)


def seika_school_source(data, section, entities):
    """Independently trace the school guards, menu arms, and formation."""
    from battle_placement import directory_encounters, scripted_directory
    from field_blocker_report import scan_entry

    assert len(entities) == 27
    guards = {
        11: "07 0a 80 08 0b 01 06", 13: "07 0b 01 08 0b 02 06",
        15: "05 07 0b 02 08 0b 04 06", 16: "0c 00 17 05 07 0b 04 08 0b 08 06",
        18: "05 07 0b 04 08 0b 08 06", 19: "05 07 0b 08 06",
    }
    for index, raw in guards.items():
        assert data.startswith(bytes.fromhex(raw), entities[index]["stream_offsets"][1])
    for initializer, event in ((12, 13), (14, 15), (17, 11)):
        assert entities[initializer]["flags"] == 16
        assert data[entities[initializer]["stream_offsets"][2]] == 0x30
        guard = entities[initializer]["stream_offsets"][1]
        assert data[guard:guard + 7] == bytes.fromhex(guards[event].removeprefix("05 "))
    for index, menus, branches in (
        (11, [0x20F66, 0x21014], [(0x20F6B, [0x20F6E, 0x20F93])]),
        (15, [0x211AA, 0x211EC], [(0x211AF, [0x211B2, 0x211C1]), (0x211F1, [0x211F4, 0x21217])]),
        (16, [0x212DB], [(0x212E0, [0x212E3, 0x212F1])]),
        (18, [0x213C4], [(0x213C9, [0x213CC, 0x213D8])]),
        (23, [0x21460], [(0x21465, [0x21469, 0x21476, 0x21484])]),
    ):
        rows, stops = scan_entry(data, entities[index]["stream_offsets"][2])
        assert not stops
        assert sorted(row["offset"] for row in rows if row["opcode"] == 5) == menus
        assert sorted(row["offset"] for row in rows if row["opcode"] == 0x2F) == [pc for pc, _ in branches]
        for pc, (first, *others) in branches:
            assert data[pc + 1] == 0x80 | (1 + len(others))
            assert first == pc + 2 + len(others)
            assert all(data[target] == label for target, label in zip(others, data[pc + 2:first], strict=True))
    assert data[0x2103D:0x21045] == bytes.fromhex("09 0b 01 41 07 47 00 fd")
    directory = scripted_directory(data, section, data[0x21043], 0x80010000)
    assert directory == 0x3A2F8
    _, (formation,) = directory_encounters(data, directory, 0x80010000)
    assert (formation["descriptor_offset"], formation["roster"]) == (0x3A2D8, [1, 1, 2, 0, 0, 0])
    for write, toggle in ((0x2129E, 0x212B4), (0x21392, 0x213A6), (0x21444, 0x21449)):
        assert data[write:write + 3] == b"\x09\x0b\x08"
        assert data[toggle:toggle + 3] == b"\x45\x1b\xfd"
    assert data[0x214A7:0x214A9] == b"\x45\x3c"
    return guards


def check_seika_school_binding(binding, guards):
    programs = {p["entity"]: p for p in binding["content"]["programs"]}
    assert list(programs) == [*range(12), 13, 15, 16, 18, 19, 23, 26]
    assert not binding["content"]["tracks"]
    population = binding["population"]["entities"]
    assert [i for i, e in enumerate(population) if e["event"]["status"] == "source_only"] == [12, 14, 17, 20, 21, 22, 24, 25]
    for index, raw in guards.items():
        pairs = bytes.fromhex(raw)[-7:-1] if index != 19 else bytes.fromhex(raw)[1:-1]
        assert programs[index]["conditions"] == [
            {"kind": "story_mask_set" if op == 7 else "story_mask_clear",
             "flag": {"id": f"scenario_{byte:04d}", "mask": mask}}
            for op, byte, mask in zip(pairs[::3], pairs[1::3], pairs[2::3], strict=True)
        ]
    for i in (15, 16, 18, 19):
        assert programs[i]["owner_actors"] == ["vb1_room_5_actor_10_027"]
    assert programs[16]["selection"] == [{"kind": "hero_y_inclusive", "min": 0, "max": 23}]
    assert all(not programs[i]["selection"] for i in (15, 18, 19))

    def effects(index, *choices):
        """Follow the projected branch slots; collect effects only on this arm."""
        commands = programs[index]["commands"]
        choices = iter(choices)
        result = []
        pc = 0
        for _ in commands:
            c = commands[pc]
            pc += 1
            match c["kind"]:
                case "choice":
                    selected = next(choices)
                    assert 0 <= selected < c["options"]
                case "branch_choice":
                    if selected:
                        pc = c["targets"][selected - 1] if "targets" in c else c["target"]
                    assert commands[pc]["kind"] == "label"
                case "jump":
                    pc = c["target"]
                    assert commands[pc]["kind"] == "label"
                case "story_or" | "battle" | "recruit_toggle":
                    result.append(c)
                case "end_stream":
                    assert next(choices, None) is None
                    return result
        raise AssertionError(f"Seika school e{index} did not terminate")

    def mark(mask):
        return {"kind": "story_or", "flag": {"id": "scenario_0011", "mask": mask}}

    for first in (0, 1):
        for second in (0, 1):
            assert effects(11, first, second) == [mark(1), {"kind": "battle", "battle": "vb1_school", "defeat_ends_run": True}]
    assert effects(13) == [mark(2)]
    mathiu = [mark(8), {"kind": "recruit_toggle", "index": 27}]
    for first in (0, 1):
        assert effects(15, first, 0) == [mark(4)]
        assert effects(15, first, 1) == [mark(4), *mathiu]
    for index in (16, 18):
        assert not effects(index, 0)
        assert effects(index, 1) == mathiu
    assert not effects(19)
    assert all(effects(23, arm) == [{"kind": "recruit_toggle", "index": 60}] for arm in range(3))


def teo_duel_source(data, entities, number, file_slots):
    """Read initializer guards, reachable branches and loader targets independently."""
    import struct

    from field_blocker_report import scan_entry

    initializers = (
        ("08 21 80 06", "30 07 06 01 17 07 06 02 18 07 80 01 ff 07 80 02 ff 11 80 01 26 04 0a 41 59 31 fd"),
        ("07 21 80 07 22 01 06", "30 3a 02 07 07 01 39 07 07 02 18 07 01 01 30 07 01 02 18 "
         "07 04 01 2d 07 04 02 15 07 05 01 2d 07 05 02 1b 26 21 08 31 fd"),
        ("07 21 80 07 22 02 06", "30 3a 02 07 08 01 39 07 08 02 18 07 01 01 30 07 01 02 18 "
         "07 04 01 2d 07 04 02 15 07 05 01 2d 07 05 02 1b 26 21 08 31 fd"),
    ) if number == 0 else (
        ("08 22 04 06", "30 07 07 01 31 07 07 02 19 07 80 01 ff 07 80 02 ff 26 12 0c 41 4f 31 fd"),
        ("07 22 04 06", "30 3a 80 3a 07 3a 00 07 08 01 25 07 08 02 19 26 12 0c 41 4c 31 fd"),
    )
    assert len(entities) == (22 if number == 0 else 13)
    graphs = []
    for i, (guard, pump) in enumerate(initializers):
        init, ordinary = entities[2 * i:2 * i + 2]
        cls, selection, start = init["stream_offsets"]
        assert cls is None and (init["flags"], ordinary["flags"]) == (16, 0)
        assert data.startswith(bytes.fromhex(guard), selection)
        assert data.startswith(bytes.fromhex(pump), start)
        assert ordinary["stream_offsets"][1] == selection
        rows, stops = scan_entry(data, ordinary["stream_offsets"][2])
        assert not stops
        graphs.append(rows)

    # Resolve 43/80 import -> wrapper -> MAIN group-zero record, without
    # inferring the duel identity from the selector number alone.
    u32 = lambda offset: struct.unpack_from("<I", data, offset)[0]
    root = u32(0) - 0x80010000
    table = u32(root + 16) - 0x80010000
    wrapper = u32(table + 4 * (3 + number)) - 0x80010000
    assert u32(wrapper + 0x30) == (0x8C440010 + 4 * number)
    assert u32(wrapper + 0x3C) == 0x0040F809  # call shared file loader
    module = mword(mword(0x8016B358) + 16 + 4 * number)
    assert mword(module + 4) == (161871, 162008)[number]
    assert [(r["offset"], r["operands"]) for r in graphs[0] if r["opcode"] == 0x43] == (
        [(0xC1BB, "80 03")] if number == 0 else [(0xC5FD, "80 04"), (0xC615, "80 04")])
    if number == 0:
        assert data[0xC080] == 0xF9
        assert [(r["offset"], r["operands"]) for r in graphs[0] if r["opcode"] in (0x2F, 0x2D)] == [
            (0xC099, "82 fc"), (0xC0BE, "82 fb"), (0xC0E3, "82 fa"), (0xC0F4, "f9")]
        assert [graphs[2][i]["operands"] for i in (-3, -2)] == ["02 06", "fe 06"]
    else:
        assert [(r["offset"], r["operands"]) for r in graphs[1] if r["opcode"] == 0x3D] == [
            (0xC70C, "00 08 25 19")]
        assert callback_cursor(data, 0xC70C) == {"target": 0x800134C8, "operands": 3}
        assert data[0xC728:0xC72A] == b"\x42\x0f"
        assert (mword(0x800C1AFC), mword(0x80141AD0), mword(0x80141AD8), mword(0x80141AE0)) == (
            0x80141AC4, 0x94620018, 0x24420001, 0xA4620018)
        assert data[0xC74C:0xC758] == bytes.fromhex("45 30 4b 00 30 1c 45 31 4b 00 31 1c")

    warp = "fd 03 00 20 11" if number == 0 else "fd 00 00 11 2a"
    assert all(r[-1]["opcode"] == 3 and r[-1]["operands"] == warp for r in graphs[1:])
    delta = bytes.fromhex(warp)[1]
    bases = mword(0x801716D8).to_bytes(4, "little")
    return [(next(Path(row["file"]).stem.lower() + "_room_0" for row in file_slots
                  if row["region"] == 1 and row["index"] == base + delta), base + delta)
            for base in bases[1:3]]


def check_teo_duel_binding(binding, routes):
    rematch = binding["room"] == "vb7d_room_1"
    launch, *aftermath = binding["content"]["programs"]
    assert [p["entity"] for p in (launch, *aftermath)] == ([1, 3] if rematch else [1, 3, 5])
    population = binding["population"]["entities"]
    for p in (launch, *aftermath):
        init = population[p["entity"] - 1]
        assert init["trigger"] == "initialization" and init["event"]["status"] == "source_only"
        assert init["event_selection"]["terms"] == p["conditions"]
    assert not binding["content"]["tracks"]
    commands = launch["commands"]
    assert [c["options"] for c in commands if c["kind"] == "choice"] == ([2] if rematch else [2, 2, 2])
    for i, c in enumerate(commands):
        if c["kind"] == "branch_choice":
            assert commands[i + 1]["kind"] == commands[c["target"]]["kind"] == "label"
        if c["kind"] == "jump":
            assert not rematch and c["target"] < i and commands[c["target"]]["kind"] == "label"
    assert sum(c["kind"] == "jump" for c in commands) == (0 if rematch else 1)
    fights = [c for c in commands if c["kind"] == "battle"]
    assert fights == [{"kind": "battle", "battle": "duel:shu_teo" if rematch else "duel:pahn_teo",
                       "defeat_ends_run": rematch}] * (2 if rematch else 1)
    for p in aftermath:
        commands = p["commands"]
        branch = next(c for c in commands if c["kind"] == "branch_castle_tier")
        assert [(commands[i]["destination"], commands[i]["world_point"]) for i in branch["targets"]] == routes + routes[-1:]
    commands = aftermath[-1]["commands"]
    if rematch:
        assert commands[-12:-5] == [
            {"kind": "wait_boxes"},
            {"kind": "recruit_toggle", "index": 48}, {"kind": "party_load", "character": "alen"},
            {"kind": "advance_character", "character": "alen", "level_advances": 28},
            {"kind": "recruit_toggle", "index": 49}, {"kind": "party_load", "character": "grenseal"},
            {"kind": "advance_character", "character": "grenseal", "level_advances": 28},
        ]
        assert sum(c["kind"] == "soul_eater_advance" for c in commands[:-12]) == 1
    else:
        assert commands[-6] == {"kind": "party_leave", "character": "pahn", "value": 1}


def discovered_room_reference(art, explicit_ids, reference=None):
    """Discover bounded exits, dialogue and chest programs before canonical lowering."""
    candidates = []
    signatures = {}

    source = cache(field.source)
    file_slots = loader_file_slots()[1]
    assert all(mword(0x80171C2C + 2 * (key & ~1)) >> (16 * (key & 1)) & 0xffff == value
               for key, value in WARP_REQUESTS.items())

    @cache
    def grid(filename, number):
        data, _ = source(filename)
        record = field.scene.room_record(data, number)
        section = field.scene.section_off(data, record["section"])
        return field.area_room_walkable_grid(data, section, filename, number)

    @cache
    def world_data():
        from area_data_select import area_table
        regions = {row["index"]: "world_" + Path(row["path"]).name.removesuffix("_DATA.BIN").lower()
                   for row in area_table() if row["path"]}
        package = json.loads((ROOT / "kit/work/build/canonical/room.json").read_text())
        grids = {(r["id"], 0): (r["width"] // 8, r["height"] // 8, r["walkable"])
                 for r in package["rooms"] if r["id"].startswith("world_")}
        return regions, grids

    def elevator_arms(data, entity):
        classifier, predicate, action = entity["stream_offsets"]
        if entity["id"] or entity["flags"] or classifier is not None or predicate is None or action is None:
            return None
        if not re.match(rb"\x10\x5c(?:[\x07\x08].[\x01-\xff]){0,2}\x06", data[predicate:predicate + 9], re.DOTALL):
            return None
        header = re.match(
            rb"\x42\x1b\x11\x80\x02\x17\x80\x12\x01\x08\x1c\x01..\x05\x00([\x02\x04])\x01\x18",
            data[action:action + 19], re.DOTALL,
        )
        if not header:
            return None
        count = header[1][0]
        switch = action + header.end()
        labels = b"\xfb\xfa\xf9"[:count - 1]
        if not data.startswith(bytes((0x2f, 0x80 | count)) + labels, switch):
            return None
        expected = switch + 1 + count
        arms = []
        targets = field.switch_2f_targets(data, switch)
        if set(targets) != set(range(count)):
            return None
        for mode, offset in sorted(targets.items()):
            if offset != expected or (mode and data[offset] != labels[mode - 1]):
                return None
            warp_start = offset + bool(mode)
            warp = CROSS_WARP.match(data, warp_start)
            if not warp:
                return None
            arms.append(tuple(group[0] for group in warp.groups()))
            expected = warp.end()
        return arms

    def local_choice(data, entity):
        classifier, predicate, action = entity["stream_offsets"]
        if predicate is None or action is None or not data.startswith(b"\x05\x06", predicate):
            return None
        text_ref = rb"(?:\x04\x01.|\x1c\x01..)"
        if entity["flags"] == 3 and entity["id"] and classifier is not None and data[classifier] == 6:
            greeting = rb"(?:\x04\x00.|\x1c\x00..)"
            match = re.compile(
                rb"\x0b\x00" + greeting + rb"\x02\x0c\x17\x80" + text_ref + rb"\x05\x00\x02\x01\x18",
                re.DOTALL,
            ).match(data, action)
            if not match or not data.startswith(b"\x2f\x82\xfc", match.end()):
                return None
            try:
                arms = field.switch_2f_targets(data, match.end())
            except ValueError:
                return None
            return ("fade_choice",) if (
                data[arms[0]:arms[1]] == b"\x24\x4c\x02\xff\x25\xfd" and data.startswith(b"\xfc\xfd", arms[1])
            ) else None
        if entity["id"] or entity["flags"] != 2 or classifier is not None:
            return None
        header = re.compile(
            rb"\x17[\x00\x01\x80]" + text_ref + rb"\x02\x18(\x46?)"
            rb"\x17\x80\x12\x01\x08" + text_ref + rb"\x05\x00\x03\x01\x18\x46",
            re.DOTALL,
        ).match(data, action)
        if not header or not data.startswith(b"\x2f\x83\xfc\xfb", header.end()):
            return None
        try:
            arms = field.switch_2f_targets(data, header.end())
        except ValueError:
            return None
        if not re.fullmatch(rb"\x43\x06[\x00-\x04]\xfd", data[arms[0]:arms[1]]):
            return None
        if data[arms[1]:arms[2]] != b"\xfc\xfd":
            return None
        save = re.match(rb"\xfb(\x46?)\x43\x07\xff\xfd", data[arms[2]:])
        return ("inn", bool(header[1]), bool(save[1])) if save else None

    def recruit_offer(data, e):
        classifier, predicate, action = e["stream_offsets"]
        if not e["x_half"] or not e["y_half"] or None in (classifier, predicate, action):
            return False
        if classifier + 2 >= len(data) or data[classifier] != 0x11:
            return False
        cid = data[classifier + 1]
        if cid not in (69, 70, 80, 89, 95) or (e["flags"], e["id"]) != ((2, 0) if cid == 70 else (3, cid)):
            return False
        cls = b"\x07\x13\x08\x06" if cid == 80 else b"\x06"
        event = {70: b"\x11\x46", 80: b"\x0e\x0e"}.get(cid, b"")
        if not data.startswith(cls, classifier + 2) or not re.match(
            event + bytes((0x14, 0xff, 2 if cid == 80 else 1)) + rb"(?:\x10[\x00-\x6b])?\x05\x06",
            data[predicate:predicate + 9],
        ):
            return False
        lines = rb"(?:" + recruit_line(cid) + rb"){1,3}"
        timing = rb"\x46?(?:\x0a[\x00-\xf7])?"
        option = rb"(?:\x04\x01.|\x1c\x01..)"
        match = re.compile(
            lines + timing + rb"\x17\x80\x12\x01\x08" + option + rb"\x05\x00\x02\x01\x18", re.DOTALL,
        ).match(data, action)
        if not match or not data.startswith(b"\x2f\x82\xfc", match.end()):
            return False
        try:
            arm = field.switch_2f_targets(data, match.end())
        except ValueError:
            return False
        speaker = re.escape(bytes((cid,)))
        join = {69: rb"(?:\x4b\x00\x45[\x00-\x63])?", 70: rb"\x4b\x00\x46[\x00-\x63]",
                80: rb"\x4b\x02\x50\x05"}.get(cid, b"")
        tail = rb"\x42\x15" if cid == 70 else rb"\x32[\x00\x01](?:[\x00-\x04][\x01-\xf7]){1,4}\x05\x33\x3a[\x00\x01]"
        service = rb"\x46\x43\x03." if cid == 70 else b""
        accepted = (
            timing + lines + timing + rb"\x41\x96\x0a\x03\x00\x00\x0a\x0a\x0c\x02\x12\x00" + speaker
            + rb"(?:\x04\x00.|\x1c\x00..)\x02\x01\x00\x46\x45" + speaker + join
            + tail + rb"\xfd"
        )
        return cid if (re.fullmatch(accepted, data[arm[0]:arm[1]], re.DOTALL) and re.compile(
            rb"\xfc" + timing + lines + service + rb"\xfd", re.DOTALL,
        ).match(data, arm[1])) else False

    def recruit_line(cid):
        speaker = rb"[\x0e\x50]" if cid == 80 else re.escape(bytes((cid,)))
        return rb"\x0b[\x00\x01\x80]\x12\x00" + speaker + rb"(?:\x04\x00.|\x1c\x00..)\x02\x0c"

    def shared_shop_offer(data, entity):
        classifier, event, action = entity["stream_offsets"]
        if event is None or action is None or not data.startswith(b"\x0b\x00\x12\x00", action) or len(data) - action < 5:
            return None
        cid = data[action + 4]
        line = recruit_line(cid)
        pred = lambda pattern: data.startswith(pattern, event)
        if cid in (72, 87):
            guard = b"\x14\xff\x02\x0e\x46\x0e\x45\x0e\x05\x05\x06" if cid == 72 else b"\x14\xff\x03\x17\xac\x05\x06"
            primary = (entity["id"], entity["flags"]) == (cid, 3) and classifier is not None and data.startswith(bytes((0x11, cid, 6)), classifier) and pred(guard)
            secondary = cid == 72 and (entity["id"], entity["flags"]) == (cid, 1) and classifier is None and not (entity["x_half"] or entity["y_half"]) and pred(b"\x05\x06")
        elif cid in (96, 99, 104) and entity["id"] == 0 and entity["flags"] == 2 and classifier is None:
            guard = bytes((0x11, cid, 0x14, 0xff, 3 if cid == 99 else 2))
            primary = pred(guard + (b"\x17\x9a" if cid == 96 else b"") + b"\x05\x06")
            secondary = cid != 96 and pred(bytes((0x11, cid, 5, 6)))
        else:
            return None
        if not primary and not secondary:
            return None
        option = rb"(?:\x04\x01.|\x1c\x01..)"
        box = rb"\x17\x80\x12\x01\x08" + option
        preamble = line + box + rb"\x05\x00\x01\x01\x18\x46" if cid == 96 else b""
        header = re.compile(preamble + line + box + rb"\x05\x00\x02\x01\x18\x46", re.DOTALL).match(data, action)
        if not header or not data.startswith(b"\x2f\x82\xfc", header.end()):
            return None
        try:
            arms = field.switch_2f_targets(data, header.end())
        except ValueError:
            return None
        timing = rb"\x46?(?:\x0a[\x00-\xf7])?"
        tail = timing + line + timing
        if primary:
            speaker = re.escape(bytes((cid,)))
            if cid == 87:
                tail += rb"\x49\xfd\xac"
            tail += (rb"\x41\x96\x00\x00\x0a\x0a\x0c\x02\x12\x00" + speaker
                     + rb"(?:\x04\x00.|\x1c\x00..)\x02\x01\x00\x46\x45" + speaker)
            tail += {
                72: rb"\x4b\x00\x48[\x00-\x63]\x32\x00\x01\x0a\x02\x0c\x05\x33\x3a\x00",
                87: rb"\x24\x3a\x00\x25",
            }.get(cid, rb"\x0a\x05\x03\x00([\x00-\xf7])([\x00-\xf7])")
        accept = re.fullmatch(tail + rb"\x2e\xfb", data[arms[0]:arms[1]], re.DOTALL)
        if not accept:
            return None
        decline = (timing if cid == 96 else b"") + (line if cid != 72 else b"") + rb"\x46?"
        decline += {87: b"", 96: rb"\x49\xfd\x9a\x4c\x00\x01"}.get(cid, rb"\x43[\x02-\x05].")
        call = re.compile(rb"\xfc" + decline + rb"\xfb\xfd", re.DOTALL).match(data, arms[1])
        if not call or data.index(0xfb, arms[1]) != call.end() - 2:
            return None
        return cid, primary, tuple(part[0] for part in accept.groups()) or None

    def shared_shop_companion(data, entity, cid):
        classifier, event, action = entity["stream_offsets"]
        if event is None or action is None:
            return None
        flags, char = entity["flags"], entity["id"]
        if flags == 2 and char == 0 and classifier is None:
            if data.startswith(bytes((0x11, cid, 5, 6)), event):
                greeting = recruit_line(cid) + rb"\x46" if cid == 96 else b""
                if re.compile(greeting + rb"\x43[\x02-\x05].\xfd", re.DOTALL).match(data, action):
                    return "service" if greeting else "standalone_service"
            if data.startswith(bytes((0x10, cid, 5, 6)), event) and re.compile(
                rb"\x17[\x00\x01](?:\x04\x01.|\x1c\x01..)\x02\x18\x46\x43[\x02-\x05].\xfd", re.DOTALL,
            ).match(data, action):
                return "service"
        if cid == 72 and flags == 7 and char == 125 and classifier is not None and data[classifier] == 6 and data.startswith(b"\x05\x06", event):
            if re.compile(rb"\x0b\x01(?:\x04\x00.|\x1c\x00..)\x02\x0c\xfd", re.DOTALL).match(data, action):
                return "dialogue"
        if cid == 87 and data.startswith(b"\x05\x06", event):
            if (flags == 1 and char == 87 and classifier is None and not (entity["x_half"] or entity["y_half"])
                    and re.compile(recruit_line(cid) + rb"\xfd", re.DOTALL).match(data, action)):
                return "recruit_reply"
            if (flags == 3 and char == 129 and classifier is not None and data[classifier] == 6
                    and re.fullmatch(rb"\x43[\x02-\x05].\xfd", data[action:action + 4], re.DOTALL)):
                return "standalone_service"
        if cid != 72 and flags == 3 and classifier is not None and data.startswith(b"\x05\x06", event) and data[action] == 0xfd:
            if char == cid and data.startswith(bytes((0x11, cid, 6)), classifier):
                return "resident"
            if char in (119, 146) and data.startswith(bytes((0x10, cid, 6)), classifier):
                return "replacement"
        return None

    @cache
    def region_paths():
        from area_data_select import area_table
        return {row["index"]: row["path"] for row in area_table()}

    def boat_room_signature(data, entities, filename, number, section):
        programs = {}
        menu_seen = False
        exit_count = 0
        stages = []
        for e in entities:
            classifier, event, action = e["stream_offsets"]
            if classifier is not None or event is None or action is None or e["id"]:
                return None
            flags = e["flags"]
            if flags == 0x10 and not (e["x_half"] or e["y_half"]):
                predicate = re.match(rb"([\x07\x08])(.)([\x01-\xff])\x06", data[event:event + 4], re.DOTALL)
                stage = re.match(rb"\x30\x0f(.)\x31\xfd", data[action:action + 5], re.DOTALL)
                if not predicate or not stage or stage[1][0] >= field.scene.u16(data, section + 0x24):
                    return None
                stages.append((*predicate.groups(), stage[1]))
                programs[e["index"]] = "stage"
                continue
            if flags not in (0, 2, 8):
                return None
            header = re.compile(
                rb"\x09.[\x01-\xff]\x42\x0c\x11\x80\x02\x17\x80\x12\x01\x08"
                rb"(?:\x04\x01.|\x1c\x01..)\x05\x00\x02\x01\x18\x46",
                re.DOTALL,
            ).match(data, action)
            if header and flags == 0 and not (e["x_half"] or e["y_half"]):
                if menu_seen or not data.startswith(b"\x2f\x82\xfc", header.end()):
                    return None
                selection = re.match(rb"\x0b(..)\x0c(..)\x04\x02\x06", data[event:event + 9], re.DOTALL)
                if not selection or any(lo > hi for lo, hi in selection.groups()):
                    return None
                try:
                    arms = field.switch_2f_targets(data, header.end())
                except ValueError:
                    return None
                accept = re.fullmatch(rb"\x42\x0c\x03\xfb(.)(.)(.)\xfd", data[arms[0]:arms[1]], re.DOTALL)
                if not accept or not data.startswith(b"\xfc\xfd", arms[1]):
                    return None
                path = region_paths().get(accept[1][0])
                if path is None or not path.endswith("/J_DATA.BIN"):
                    return None
                local_grid = grid(filename, number)
                if (selection[1][1] >= local_grid[0] or selection[2][1] >= local_grid[1]
                        or field.outside_box_walkable(local_grid, *map(list, selection.groups())) is None):
                    return None
                menu_seen = True
                programs[e["index"]] = "boat_choice"
                continue
            predicate = WARP_PREDICATE.match(data, event)
            warp = LOCAL_WARP.match(data, action)
            if not predicate or not warp:
                return None
            target = warp[1][0]
            if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                return None
            exit_count += 1
            programs[e["index"]] = local_warp_kind(warp)
        if (menu_seen and exit_count and len(stages) == 2 and stages[0][0] != stages[1][0]
                and stages[0][1:3] == stages[1][1:3] and stages[0][3] != stages[1][3]):
            return programs
        return None

    character_clips = json.loads(art.read_bytes())["character_clips"]

    def town_recruit_signature(data, entities, filename, number):
        """Independent shape check for the rehearsal, recruit and inherited replies."""
        from field_blocker_report import scan_entry
        result = {}
        rehearsal = recruit = 0
        target_room = None
        owner = None
        replies = 0
        parked = 0
        parking = 0
        for e in entities:
            i, cid = e["index"], e["id"]
            cls, event, entry = e["stream_offsets"]
            if entry is None or event is None:
                return None
            if data[entry] == 0xfd:
                continue
            guard = re.match(rb"\x07(.)[\x01-\xff]\x08\1([\x01-\xff])\x06", data[event:event + 7], re.DOTALL)
            if (guard and cls is not None and data.startswith(guard[0], cls) and e["flags"] == 3
                    and data.startswith(b"\x09" + guard[1] + guard[2] + b"\x4c\x02\x00\x0b", entry)):
                rows, stops = scan_entry(data, entry)
                if stops or any(row["opcode"] not in (2, 7, 9, 0x0a, 0x0b, 0x0c, 0x10, 0x11, 0x12, 0x1c,
                                                       0x24, 0x25, 0x32, 0x33, 0x41, 0x46, 0x4c, 0xfd) for row in rows):
                    return None
                if sum(row["opcode"] == 0x32 for row in rows) < 2:
                    return None
                rehearsal += 1
                result[i] = "graph_town_rehearsal"
                continue
            if cls is not None and 0 < cid < 108 and e["flags"] == 3 and data.startswith(bytes((0x11, cid, 6)), cls):
                rows, stops = scan_entry(data, entry)
                tail = bytes((0x45, cid, 0x4b, 0, cid))
                if stops or len(rows) < 6 or not re.fullmatch(re.escape(tail) + rb"[\x01-\xff]\x24\x3a[\x00-\x3f]\x25\xfd",
                                                            data[rows[-6]["offset"]:rows[-1]["offset"] + 1]):
                    return None
                owner = cid
                recruit += 1
                result[i] = "graph_town_recruit"
                continue
            if (owner == cid and e["flags"] == 1 and cls is None
                    and re.fullmatch(rb"(?:\x09..)?\x0b.\x12\x00" + re.escape(bytes((cid,))) + rb"\x1c\x00..\x02\x0c\xfd",
                                     data[entry:entry + (15 if data[entry] == 9 else 12)], re.DOTALL)):
                replies += 1
                result[i] = "graph_town_recruit_reply"
                continue
            if (e["flags"] == 3 and cid and cls is not None and data[cls] == 6 and min(e["x_half"], e["y_half"]) >= 254
                    and data.startswith(b"\x05\x06", event)
                    and (data.startswith(b"\x3d\x1b\x00\x0f\x3d\x1b\x0f\x01\xfd", entry)
                         or data.startswith(b"\x3d\x1b\x0f\x00\xfd", entry))):
                parked += 1
                continue
            if (owner is not None and e["flags"] == 16 and cls is None
                    and data.startswith(bytes((0x11, owner)), event)
                    and (pump := re.fullmatch(rb"\x30\x07(.)\x01\xfe\x07\1\x02\xfe\x31\xfd", data[entry:entry + 11], re.DOTALL))):
                order = field.actor_allocation_order(entities)
                if pump[1][0] >= len(order) or entities[order[pump[1][0]]]["id"] != owner:
                    return None
                parking += 1
                continue
            warp = re.fullmatch(rb"\x03([\x00-\x7f])..\xfd", data[entry:entry + 5], re.DOTALL)
            if e["flags"] == 0 and cid == 0 and cls is None and WARP_PREDICATE.match(data, event) and warp and target_room is None:
                target_room = warp[1][0]
                if target_room == number or target_room not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target_room)[2]:
                    return None
                result[i] = "exit"
                continue
            return None
        if (rehearsal, recruit, replies, parked, parking) != (1, 1, 2, 2, 1) or target_room is None:
            return None
        dest = field.AREA_ROOM_ID[filename][target_room]
        return result, {dest: (filename, target_room, dest)}, False

    def audience_signature(data, entities, filename, number, width, height):
        from field_blocker_report import scan_entry
        programs = {}
        current_actor = None
        for e in entities:
            i, cid = e["index"], e["id"]
            cls, event, entry = e["stream_offsets"]
            if entry is None or event is None:
                return None
            if data[entry] == 0xfd:
                continue
            if (e["flags"] == 3 and cls is not None and cid and data[event] == 7
                    and re.match(rb"(?:\x41\x57)?\x09" + re.escape(data[event + 1:event + 2])
                                 + rb"[\x01-\xff]\x11[\x00-\x3f][\x00-\x03]\x10..\x11\x80\x00"
                                   rb"\x3b\x03\x08\x15\x11\x36\x33\x0b", data[entry:entry + 24], re.DOTALL)):
                rows, stops = scan_entry(data, entry)
                if stops or sum(r["opcode"] == 0x3b for r in rows) != sum(r["opcode"] == 0x38 for r in rows):
                    return None
                current_actor = cid
                programs[i] = "graph_audience"
                continue
            if (e["flags"] == 1 and cid == current_actor and cls is None and data.startswith(b"\x05\x06", event)
                    and (re.fullmatch(rb"\x11..\x10..\x11\x80.\x0b.\x1c\x00..\x02\x0c\xfd",
                                      data[entry:entry + 18], re.DOTALL)
                         or re.fullmatch(rb"\x17.\x12\x01.\x1c\x01..\x02\x18\x46\xfd",
                                         data[entry:entry + 13], re.DOTALL))):
                programs[i] = "graph_audience_reply"
                continue
            if min(e["x_half"], e["y_half"]) >= 254 and (
                e["flags"] == 3 and cid and data.startswith(bytes.fromhex("41 06 1f ff 23 41 06 1f ff 11 41 06 1f ff 02 fd"), entry)
                or e["flags"] == 2 and cid == 0 and data.startswith(bytes.fromhex("46 43 07 ff fd"), entry)
            ):
                continue
            if not (e["flags"] or cid) and cls is None:
                if WARP_PREDICATE.match(data, event) and (world := re.fullmatch(rb"\x03(\xfb...)\xfd", data[entry:entry + 6], re.DOTALL)):
                    if field.explicit_world_target(world[1], *world_data()) is None:
                        return None
                    programs[i] = "graph_audience_world"
                    continue
                if WARP_PREDICATE.match(data, event) and re.match(rb"\x00\x00\x03..\x03\x1c", data[entry:entry + 7], re.DOTALL):
                    rows, stops = scan_entry(data, entry)
                    warps = [bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3]
                    if stops or len(warps) != 1 or len(warps[0]) != 3 or sum(r["opcode"] == 5 for r in rows) != 1:
                        return None
                    target = warps[0][0]
                    if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                        return None
                    programs[i] = "graph_audience_choice"
                    continue
            if scene_initializer_signature(data, entities, e, width, height):
                programs[i] = ("graph_story_selector_initializer" if data.startswith(b"\x30\x42\x11\x31\xfd", entry)
                               else "graph_scene_initializer")
                continue
            return None
        if sorted(programs.values()) != sorted(["graph_audience"] * 2 + ["graph_audience_reply"] * 2
                                                + ["graph_audience_world"] * 3 + ["graph_audience_choice",
                                                 "graph_story_selector_initializer", "graph_scene_initializer"]):
            return None
        return programs, {}, True

    def performance_signature(data, entities, filename, number, width, height):
        from field_blocker_report import scan_entry
        programs, positions = {}, set()
        placed_cast = None
        for e in entities:
            if sig := scene_initializer_signature(data, entities, e, width, height):
                positions.update(sig[1])
                programs[e["index"]] = "graph_scene_initializer"
        for e in entities:
            idx, cid = e["index"], e["id"]
            if idx in programs:
                continue
            cls, event, start = e["stream_offsets"]
            if event is None or start is None:
                return None
            if cid and e["flags"] == 3:
                rows, stops = scan_entry(data, start)
                if stops:
                    return None
                opcodes = [r["opcode"] for r in rows]
                cast = any(r["opcode"] == 0x3b and r["operands"] == "03 08 02 04" for r in rows)
                if cast and cls is not None and idx in positions and 5 in opcodes and 0x2f in opcodes:
                    placed_cast = idx
                    programs[idx] = "graph_performance_choice"
                    continue
                if cast and cls is not None and e["x_half"] < width and e["y_half"] < height and re.match(
                        rb"\x10..\x11[\x00-\x3f][\x00-\x03]\x11\x80\x03\x3b\x03\x08\x02\x04\x36\x0b",
                        data[start:start + 16], re.DOTALL):
                    programs[idx] = "graph_performance_start"
                    continue
                if (cls is not None and e["x_half"] < width and e["y_half"] < height
                        and opcodes == [0x10, 0x11, 0x32, 0x33, 0x0b, 0x12, 0x1c, 2, 0x0c, 0xfd]):
                    programs[idx] = "graph_performance_align"
                    continue
                if (cls is None and data.startswith(b"\x05\x06", event)
                        and opcodes == [0x0b, 0x12, 4, 2, 0x0c, 0xfd]):
                    programs[idx] = "graph_performance_reply"
                    continue
                return None
            if e["flags"] == cid == 0 and cls is None and WARP_PREDICATE.match(data, event):
                warp = re.match(rb"\x03([\x00-\x7f])..\xfd", data[start:start + 5], re.DOTALL)
                if not warp:
                    return None
                target = warp[1][0]
                if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                    return None
                programs[idx] = "exit"
                continue
            return None
        if placed_cast is None or sorted(programs.values()) != sorted(
            ["graph_scene_initializer", "graph_performance_choice", "graph_performance_start",
             "graph_performance_align", "graph_performance_reply", "graph_performance_reply", "exit"]
        ):
            return None
        return programs, {}, True

    def reunion_signature(data, entities, filename, number, width, height):
        from field_blocker_report import scan_entry
        programs, staged = {}, set()
        for e in entities:
            if sig := scene_initializer_signature(data, entities, e, width, height):
                staged.update(sig[1])
                programs[e["index"]] = "graph_scene_initializer"
        if not staged:
            return None
        for e in entities:
            i = e["index"]
            if i in programs:
                continue
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            raw = data[start:]
            if raw[0] == 0xfd:
                continue
            if i in staged and e["flags"] == 3 and cls is not None and 0 < e["id"] < 256:
                cid = re.escape(bytes((e["id"],)))
                if re.match(rb"\x0b.\x12\x00" + cid + rb"\x04\x00.\x02\x0c\xfd", raw, re.DOTALL):
                    programs[i] = "graph_reunion_reply"
                    continue
            if e["flags"] == 3 and cls is not None and raw.startswith(b"\x42\x12\x10") and bytes.fromhex("20 02 20 01 20 06 20 6c 09 02 02 fd") in raw[:512]:
                programs[i] = "graph_reunion_depart"
                continue
            if e["flags"] or e["id"] or cls is not None:
                return None
            if WARP_PREDICATE.match(data, event) and (warp := re.match(rb"(\x24\x41\x25\x0a\x1e)?\x03([\x00-\x7f])..\xfd", raw, re.DOTALL)):
                target = warp[2][0]
                if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                    return None
                programs[i] = "graph_reunion_fade_exit" if warp[1] else "exit"
                continue
            rows, stops = scan_entry(data, start)
            ops = [row["opcode"] for row in sorted(rows, key=lambda row: row["offset"])]
            prize = bytes.fromhex("09 25 40 49 3e 49 fe 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd")
            if not stops and 0x2f in ops and prize in raw[:512] and ops.count(0x1f) == 4:
                programs[i] = "graph_reunion_prize"
            elif not stops and ops[-2:] == [0x2a, 3]:
                warp = bytes.fromhex(rows[-1]["operands"])
                if len(warp) != 3 or warp[0] == number or warp[0] not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, warp[0])[2]:
                    return None
                programs[i] = "graph_reunion_return"
            elif not stops and ops == [0x11, 0x0b, 0x12, 4, 2, 0x0c, 0x10, 0xfd]:
                programs[i] = "graph_reunion_align"
            else:
                return None
        if sorted(programs.values()) != sorted(
            ["exit"] * 2 + ["graph_reunion_reply"] * 4
            + ["graph_scene_initializer", "graph_reunion_depart", "graph_reunion_fade_exit",
               "graph_reunion_prize", "graph_reunion_return", "graph_reunion_align"]
        ):
            return None
        return programs, {}, True

    def harbor_signature(data, entities, filename, number, width, height, section):
        from field_blocker_report import scan_entry
        programs = {}
        staged = set()
        for e in entities:
            if sig := scene_initializer_signature(data, entities, e, width, height):
                staged.update(sig[1])
                programs[e["index"]] = "graph_scene_initializer"
        if not staged:
            return None
        source_only = 0
        for e in entities:
            i = e["index"]
            if i in programs:
                continue
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            raw = data[start:]
            if raw[0] == 0xfd:
                continue
            if e["flags"] == 16 and cls is None:
                if re.match(rb"\x30\x07\x80\x01.\x07\x80\x02.\x11\x80.\x26..\x07(.)\x01\xff\x07\1\x02\xff"
                            rb"(?:\x07(.)\x01.\x07\2\x02.){6}\x11..\x31\xfd", raw, re.DOTALL):
                    source_only += 1
                    continue
                stage = re.match(rb"\x30\x0f(.)\x31\xfd", raw, re.DOTALL)
                if stage is not None and stage[1][0] < field.scene.u16(data, section + 0x24):
                    programs[i] = "graph_stages"
                    continue
                return None
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            ops = [r["opcode"] for r in sorted(rows, key=lambda r: r["offset"])]
            if cls is not None and e["id"] and e["flags"] in (3, 7):
                if ops in ([0x0b, 0x12, 0x1c, 2, 0x0c, 0xfd], [0x0b, 0x12, 0x1c, 2, 0x0c, 0x46, 0xfd]):
                    if not (i in staged or 0 < e["x_half"] < width and 0 < e["y_half"] < height):
                        return None
                    programs[i] = "graph_harbor_reply"
                elif ops[-4:] == [0x33, 9, 0x43, 0xfd] and ops.count(0x4a) == 2:
                    programs[i] = "graph_harbor_briefing"
                else:
                    return None
                continue
            if e["flags"] or e["id"] or cls is not None:
                return None
            if ops == [3] and WARP_PREDICATE.match(data, event) and len((warp := bytes.fromhex(rows[0]["operands"]))) == 3:
                if warp[0] == number or warp[0] not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, warp[0])[2]:
                    return None
                programs[i] = "exit"
            elif ops == [9, 3] and len((warp := bytes.fromhex(rows[1]["operands"]))) == 6 and warp[0] == 0xfa:
                region, point, target = warp[1:4]
                files = {slot["file"] for slot in file_slots if (slot["region"], slot["index"]) == (region, point)}
                if len(files) != 1 or region not in world_data()[0]:
                    return None
                dest = "/" + Path(files.pop()).name
                if target not in field.AREA_ROOM_ID.get(dest, {}) or "1" not in grid(dest, target)[2]:
                    return None
                programs[i] = "graph_harbor_point"
            elif ops[-6:] == [0x24, 0x0a, 0x41, 3, 0xfd, 0xfd] or (
                    ops[-5:] == [0x42, 0x24, 0x0a, 0x41, 3] or ops[-6:] == [0x42, 0x24, 0x0a, 0x41, 3, 0xfd]):
                warp, = (bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3)
                dest = field.cross_area_room(filename, warp[1], warp[2], file_slots) if len(warp) == 5 and warp[0] == 0xfc else None
                if dest not in field.ROOM_TO_SRC or "1" not in grid(*field.ROOM_TO_SRC[dest])[2]:
                    return None
                programs[i] = "graph_harbor_return"
            elif ops.count(5) == ops.count(0x2f) == 1 and ops.count(0x40) == 2:
                warp, = (bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3)
                if len(warp) != 3 or warp[0] == number or warp[0] not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, warp[0])[2]:
                    return None
                programs[i] = "graph_harbor_choice"
            else:
                return None
        if source_only != 1 or sorted(programs.values()) != sorted(
            ["exit"] * 2 + ["graph_harbor_reply"] * 5 + ["graph_scene_initializer"] * 2
            + ["graph_harbor_return"] * 2 + ["graph_stages", "graph_harbor_briefing",
                                           "graph_harbor_point", "graph_harbor_choice"]
        ):
            return None
        return programs, {}, True

    def dock_signature(data, entities, filename, number, width, height, section):
        from field_blocker_report import scan_entry
        offer = None
        for e in entities:
            cls, event, start = e["stream_offsets"]
            if (cls is not None and event is not None and start is not None and e["id"] == 20
                    and e["flags"] == 3 and e["x_half"] == e["y_half"] == 255
                    and data.startswith(bytes.fromhex("07 e7 10 08 e7 20 05 06"), event)
                    and data.startswith(bytes.fromhex("10 12 2a 11 80 02"), start)):
                offer = e["index"]
                raw = data[start:start + 0xac]
                check = bytes.fromhex("2f 82 fc 3d 03 20 2f 02 f8 09 e7 20 09 c7 01 45 43 45 14 4a 00 20")
                if raw.count(check) != 1 or bytes.fromhex("42 0c 03 fb 09 64 4b") not in raw:
                    return None
                arms = field.switch_2f_targets(data, start + raw.index(check))
                if not data.startswith(bytes.fromhex("3d 03 20 2f 02 ff"), arms[1] + 1):
                    return None
                from hashlib import sha256
                imports = field.scene.ptr_at(data, field.scene.root(data) + 16)
                target = field.scene.ptr_at(data, imports + 13 * 4) if imports is not None else None
                if target is None or sha256(data[target:target + 0x18c]).hexdigest() not in {
                    "71e9c62e80b5ed9078353c9757d82494ab43182a38f8730d4d4c7bb7cc391fb2",
                    "9387fc74f9dcdc461e051f68758c9363b275e422fef6d443b2508150fcaa21dd",
                }:
                    return None
                break
        if offer is None:
            return None
        programs = {offer: "graph_dock_offer"}
        placed = set()
        source_only = 0
        for e in entities:
            idx = e["index"]
            cls, event, start = e["stream_offsets"]
            if event is None or start is None or idx == offer:
                continue
            if e["flags"] != 16:
                continue
            rows, stops = scan_entry(data, start)
            ops = [row["opcode"] for row in rows]
            if stops or ops[0] != 0x30 or ops[-2:] != [0x31, 0xfd]:
                return None
            if ops[1] == 0x40 or (ops[1:4] == [7, 7, 0x26] and rows[1]["operands"] == "80 01 ff"):
                source_only += 1
                continue
            if set(ops[1:-2]) == {0xf}:
                if any(int(row["operands"], 16) >= field.scene.u16(data, section + 0x24) for row in rows[1:-2]):
                    return None
                programs[idx] = "graph_stages"
            elif sig := scene_initializer_signature(data, entities, e, width, height):
                placed.update(sig[1])
                programs[idx] = "graph_scene_initializer"
            else:
                return None
        if offer not in placed or source_only not in (2, 3):
            return None
        for e in entities:
            i = e["index"]
            if i in programs or e["flags"] == 16:
                continue
            cls, event, start = e["stream_offsets"]
            if event is None or start is None:
                return None
            if data[start] == 0xfd:
                continue
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            opcodes = [r["opcode"] for r in rows]
            warp = [bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3]
            if not warp and e["flags"] in (3, 7) and cls is not None and opcodes in (
                [0xb, 0x12, 0x1c, 2, 0xc, 0xfd], [0xb, 0x12, 0x1c, 2, 0xc, 0x46, 0xfd],
            ):
                programs[i] = "graph_dock_reply"
                continue
            if len(warp) != 1:
                return None
            args = warp[0]
            if len(args) == 3 and args[0] < 128 and args[0] in field.AREA_ROOM_ID[filename]:
                if args[0] == number or "1" not in grid(filename, args[0])[2]:
                    return None
                programs[i] = "exit" if opcodes == [3] else "delayed_exit"
            elif args == bytes.fromhex("fb 09 64 4b") and 5 in opcodes and 0x2f in opcodes:
                programs[i] = "graph_dock_board"
            elif args == bytes.fromhex("fc 1a 05 ff ff") and opcodes[:3] == [0x41, 0x0a, 0x32]:
                programs[i] = "graph_dock_tier"
            elif len(args) == 5 and args[0] == 0xfc:
                dest = field.cross_area_room(filename, args[1], args[2], file_slots)
                if dest not in field.ROOM_TO_SRC or "1" not in grid(*field.ROOM_TO_SRC[dest])[2]:
                    return None
                programs[i] = "graph_dock_handoff"
            else:
                return None
        if sum(kind == "graph_dock_board" for kind in programs.values()) != 2:
            return None
        return programs, {}, True

    def manor_signature(data, entities, filename, number, width, height, section):
        from battle_placement import scripted_directory, directory_encounters
        from field_blocker_report import scan_entry

        programs, placed = {}, set()
        for e in entities:
            if sig := scene_initializer_signature(data, entities, e, width, height):
                placed.update(sig[1])
                programs[e["index"]] = "graph_scene_initializer"
        if len(placed) != 2:
            return None
        for e in entities:
            i = e["index"]
            if i in programs:
                continue
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            if data[start] == 0xfd:
                continue
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            ops = [r["opcode"] for r in rows]
            if cls is not None and i in placed and ops.count(0x4b) == 2:
                programs[i] = "graph_manor_growth"
            elif cls is None and e["flags"] == 3 and ops == [0xb, 0x12, 0x1c, 2, 0xc, 0xfd]:
                if e["id"]:
                    programs[i] = "graph_manor_reply"
            elif cls is not None and e["flags"] == 3 and ops.count(0x47) == 1 and 0x3b in ops:
                arg = int(next(r["operands"] for r in rows if r["opcode"] == 0x47), 16)
                directory = scripted_directory(data, section, arg, field.scene.RAM_BASE)
                if len(directory_encounters(data, directory, field.scene.RAM_BASE)[1]) != 1:
                    return None
                programs[i] = "graph_manor_battle"
            elif cls is not None and e["flags"] == 3 and 0x20 in ops and 0x2f in ops:
                programs[i] = "graph_manor_cast"
            elif cls is None and e["flags"] == e["id"] == 0 and ops == [9, 0x45, 0x4b, 0xfd]:
                programs[i] = "graph_manor_join"
            elif cls is None and e["flags"] == e["id"] == 0 and ops == [3] and WARP_PREDICATE.match(data, event):
                target = bytes.fromhex(rows[0]["operands"])[0]
                if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                    return None
                programs[i] = "exit"
            else:
                return None
        if sorted(programs.values()) != sorted(
            ["graph_scene_initializer"] * 2 + ["graph_manor_growth"] * 2
            + ["graph_manor_reply", "graph_manor_cast", "graph_manor_battle", "graph_manor_join", "exit"]
        ):
            return None
        return programs, {}, True

    def palace_library_signature(data, entities, filename, number, width, height):
        from field_blocker_report import scan_entry

        library = False
        for e in entities:
            _, _, pc = e["stream_offsets"]
            if e["flags"] != 2 or e["id"] or pc is None:
                continue
            rows, stops = scan_entry(data, pc)
            if not stops and any(r["opcode"] == 0x50 and r["operands"] == "01 54" for r in rows):
                library = True
                break
        if not library:
            return None
        programs, targets = {}, {}
        for e in entities:
            i = e["index"]
            cls, event, pc = e["stream_offsets"]
            if event is None or pc is None:
                return None
            rows, stops = scan_entry(data, pc)
            if stops:
                return None
            if e["flags"] == 3 and min(e["x_half"], e["y_half"]) >= 254 and re.match(
                    rb"\x0b.\x12\x00.\x1c\x00..\x02\x0c\xfd", data[pc:pc + 12], re.DOTALL):
                continue
            ops = [r["opcode"] for r in rows]
            if 3 in ops:
                requests = [bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3]
                if len(requests) != 1 or len(requests[0]) != 3 or not WARP_PREDICATE.match(data, event):
                    return None
                dest = requests[0][0]
                if dest == number or dest not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, dest)[2]:
                    return None
                room = field.AREA_ROOM_ID[filename][dest]
                targets[room] = (filename, dest, room)
                programs[i] = "graph_palace_exit"
            elif 0x50 in ops:
                if not any(r["opcode"] == 0x50 and r["operands"] == "01 54" for r in rows):
                    return None
                programs[i] = "graph_palace_item"
            elif 5 in ops:
                if 0x2f not in ops:
                    return None
                programs[i] = "graph_palace_choice"
            elif 0x1c in ops or 4 in ops:
                programs[i] = "graph_palace_dialogue"
            else:
                return None
        if sum(kind == "graph_palace_exit" for kind in programs.values()) != 3:
            return None
        return programs, targets, True

    def mansion_signature(data, entities, filename, number, width, height):
        from field_blocker_report import scan_entry
        from field_scenery import room_templates

        departed = [e for e in entities if e["id"] == 108 and e["flags"] == 3
                    and min(e["x_half"], e["y_half"]) >= 254 and e["stream_offsets"][2] is not None
                    and data.startswith(bytes.fromhex("07 00 01 23 07 00 02 10 06 01 00 02 0e"), e["stream_offsets"][2])]
        if len(departed) != 1 or room_templates(data, number) != (0, 1):
            return None
        programs = {}
        scenery = reloads = 0
        for e in entities:
            i = e["index"]
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            ops = [r["opcode"] for r in rows]
            if ops == [0xfd]:
                continue
            if e["flags"] == 16 and cls is None and ops[0] == 0x30 and 0x31 in ops and 7 in ops:
                first_pump = ops[:ops.index(0x31)]
                if any(op not in (7, 9, 0xf, 0x11, 0x30, 0x3a, 0x3e) for op in first_pump):
                    return None
                scenery += first_pump.count(0x3e) == 2
                programs[i] = "graph_scene_initializer"
            elif 3 in ops:
                warps = [bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3]
                if len(warps) != 1 or len(warps[0]) != 3 or warps[0][0] not in field.AREA_ROOM_ID[filename]:
                    return None
                target, x, y = warps[0]
                if "1" not in grid(filename, target)[2]:
                    return None
                if target == number and ops.count(5) > 1 and 0x2f in ops:
                    if not data.startswith(bytes((0x10, x, y)), start):
                        return None
                    reloads += 1
                    programs[i] = "graph_mansion_reload"
                else:
                    programs[i] = "graph_mansion_arrival"
            elif 0x3c in ops or 0x20 in ops:
                programs[i] = "graph_mansion_party"
            elif 0x43 in ops:
                if not any(r["opcode"] == 0x43 and r["operands"] == "07 ff" for r in rows):
                    return None
                programs[i] = "graph_mansion_save"
            elif 5 in ops:
                if 0x2f not in ops:
                    return None
                programs[i] = "graph_mansion_choice"
            elif 0x1c in ops or 4 in ops:
                programs[i] = "graph_mansion_dialogue"
            elif ops == [0x29, 0xfd]:
                programs[i] = "graph_mansion_reset"
            else:
                return None
        if scenery != 2 or reloads != 1:
            return None
        return programs, {}, True

    def night_inn_signature(data, entities, filename, number):
        from field_blocker_report import scan_entry

        anchor = [e for e in entities if e["id"] == 109 and e["x_half"] == e["y_half"] == 254 and e["flags"] == 3
                  and e["stream_offsets"][0] is not None and e["stream_offsets"][2] is not None
                  and data.startswith(bytes.fromhex("10 26 23 11 80 03 11 00 01 09 09 04"), e["stream_offsets"][2])]
        if len(anchor) != 1:
            return None
        programs = {}
        for e in entities:
            i = e["index"]
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            if data[start] == 0xfd or cls is None and e["id"] == 109:
                continue
            ops = [r["opcode"] for r in rows]
            if e == anchor[0] and ops.count(5) == ops.count(0x2f) == 4:
                programs[i] = "graph_night_choice"
            elif e["flags"] == 3 and e["id"] in (1, 2, 35) and min(e["x_half"], e["y_half"]) == 254 and ops == [0xb, 0x12, 0x1c, 2, 0xc, 0xfd]:
                programs[i] = "graph_night_reply"
            elif ops == [3] and e["flags"] == 0 and WARP_PREDICATE.match(data, event):
                target = bytes.fromhex(rows[0]["operands"])[0]
                if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                    return None
                programs[i] = "exit"
            elif any(r["opcode"] == 0x4c and r["operands"] == "02 ff" for r in rows) and ops.count(0x30) == 2:
                programs[i] = "graph_night_recovery"
            elif any(r["opcode"] == 0x43 and r["operands"] == "07 ff" for r in rows) and 0x2f in ops:
                programs[i] = "graph_night_service"
            elif e["flags"] == 0 and 0x1c in ops and ops[-1] == 0xfd:
                programs[i] = "graph_night_dialogue"
            else:
                return None
        if sorted(programs.values()) != sorted(["graph_night_choice", "exit"] + ["graph_night_reply"] * 3
                                               + ["graph_night_recovery"] * 2 + ["graph_night_service"] * 3
                                               + ["graph_night_dialogue"] * 3):
            return None
        return programs, {}, True

    def sarady_tea_signature(data, entities, filename, number):
        from field_blocker_report import scan_entry

        if (filename, number) != ("/VA8.BIN", 10):
            return None
        assert len(entities) == 15
        graph = {}
        for i, e in enumerate(entities):
            start = e["stream_offsets"][2]
            rows, stops = scan_entry(data, start)
            assert not stops, (i, stops)
            graph[i] = rows
        assert [len(graph[i]) for i in range(15)] == [5, 1, 27, 155, 20, 212, 62, 6, 6, 6, 6, 7, 7, 1, 19]
        assert graph[3][-1]["operands"] == "0a ff 1c" and graph[3][-1]["opcode"] == 3
        assert entities[4]["stream_offsets"][1] == entities[5]["stream_offsets"][1]
        assert data.startswith(b"\x0b\xff\xff\x0c\x1c\x1c\x08\x08\x08\x06", entities[5]["stream_offsets"][1])
        assert field.actor_allocation_order(entities) == list(range(7, 14))
        writes = {(r["opcode"], r["operands"]) for r in graph[5]}
        assert {(7, f"{slot:02x} {axis:02x} {value:02x}") for slot, (x, y) in
                enumerate([(5, 11), (17, 11), (17, 21), (5, 21), (31, 22), (36, 22)])
                for axis, value in ((1, x), (2, y))} <= writes
        assert [(r["opcode"], r["operands"]) for r in graph[6][-3:]] == [
            (0x4c, "02 ff"), (0x42, "11"), (3, "05 10 10")]
        assert [(r["opcode"], r["operands"]) for r in graph[14] if r["opcode"] == 0x43] == [
            (0x43, "06 00"), (0x43, "07 ff")]
        return {0: "graph_night_dialogue", 1: "exit", 3: "graph_night_choice",
                5: "graph_night_dialogue", 6: "graph_night_recovery",
                **dict.fromkeys(range(7, 13), "graph_night_reply"), 14: "graph_night_service"}, {}, True

    def manor_inn_signature(data, entities, filename, number):
        from field_blocker_report import scan_entry

        source_only_setup = 0
        programs = {}
        for e in entities:
            i = e["index"]
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            if data[start] == 0xfd:
                continue
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            ops = [r["opcode"] for r in rows]
            if e["flags"] == 16 and cls is None and data.startswith(bytes.fromhex("08 0d 40 07 0d 20 06"), event):
                if ops != [0x30, 7, 7, 0x34, 0x11, 0x11, 0x31, 0xfd]:
                    return None
                source_only_setup += 1
            elif e["flags"] == 3 and min(e["x_half"], e["y_half"]) >= 254 and ops == [0xb, 0x12, 0x1c, 2, 0xc, 0xfd]:
                if cls is None or not data.startswith(b"\x05\x06", event):
                    return None
            elif ops == [3] and e["flags"] == 0 and cls is None and WARP_PREDICATE.match(data, event):
                target = bytes.fromhex(rows[0]["operands"])[0]
                if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                    return None
                programs[i] = "exit"
            elif ops[-5:] == [0xa, 0x29, 0x29, 0x41, 3]:
                warp = bytes.fromhex(rows[-1]["operands"])
                if len(warp) != 3 or warp[0] != number or "1" not in grid(filename, number)[2]:
                    return None
                programs[i] = "graph_manor_inn_reload" if cls is not None else "graph_manor_inn_align"
            elif 0x2f in ops and 5 in ops:
                programs[i] = "graph_manor_inn_choice"
            elif 4 in ops or 0x1c in ops:
                programs[i] = "graph_manor_inn_dialogue"
            else:
                return None
        if source_only_setup != 1 or sorted(programs.values()) != sorted(
            ["exit", "graph_manor_inn_reload", "graph_manor_inn_align"]
            + ["graph_manor_inn_dialogue"] * 3 + ["graph_manor_inn_choice"] * 6
        ):
            return None
        return programs, {}, True

    def castle_campaign_signature(data, entities, filename, number):
        from field_blocker_report import scan_entry
        from event_script_reachability import callback_target
        from export_scripted_travel import northern_checkpoint_war_return
        import maindec

        count = len(entities)
        if number != 0 or count not in (26, 28, 130, 151):
            return None
        castle = count >= 130
        from_tier = count == 26
        anchor_index = 12 if castle else 6
        anchor = entities[anchor_index]["stream_offsets"][2]
        if anchor is None:
            return None
        if castle:
            travel = bytes.fromhex("fa 07 02 00 00 00")
        else:
            travel = bytes.fromhex("fd 00 00 10 2b" if from_tier else "fd 04 00 1f 19")
        if not any(r["opcode"] == 3 and bytes.fromhex(r["operands"]) == travel for r in scan_entry(data, anchor)[0]):
            return None

        def destination(region, point, room, x, y):
            matches = [s["file"] for s in file_slots if s["region"] == region and s["index"] == point]
            if len(matches) != 1:
                return None
            target = f"{Path(matches[0]).stem.lower()}_room_{room}"
            if target not in field.ROOM_TO_SRC:
                return None
            w, h, cells = dest_grid = grid(*field.ROOM_TO_SRC[target])
            if "1" not in cells:
                return None
            return target, field.nearest_walkable(dest_grid, w * 4 if x >= 254 else x * 8, h * 4 if y >= 254 else y * 8)

        if castle:
            if destination(*travel[1:]) != ("vh2_room_0", (0, 0)):
                return None
        else:
            bases = maindec.mword(0x801716D8).to_bytes(4, "little")
            if not all(destination(1, b + travel[1], *travel[2:]) for b in bases[1:3]):
                return None
            if not from_tier and destination(*northern_checkpoint_war_return()) != ("vd7_room_0", (264, 160)):
                return None

        # Source-only initializers in these two overlays are identified by
        # their source order and first-pump role, not by native membership.
        source_only = {
            130: {105, 108, 120, 121, 123},
            151: {115, 118, 121, 135, 141, 142, 144, 147, 148, 149},
        }.get(count, set())
        programs = {}
        cast_continuations = 0
        for entity in entities:
            index = entity["index"]
            _, guard, start = entity["stream_offsets"]
            if guard is None or start is None:
                return None
            if data[start] == 0xFD:
                continue
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            cast = castle and any(
                r["opcode"] == 0x3d
                and callback_target(data, r["offset"]) == (0x80014D6C if count == 130 else 0x800105B8)
                and data.startswith(bytes.fromhex("3d 05 28 1a 01"), r["offset"])
                and r["callback"]["operands"] == 6
                and any(next_row["offset"] == r["offset"] + 8 and next_row["opcode"] == 0x17 for next_row in rows)
                for r in rows
            )
            cast_continuations += int(cast)
            if index in source_only:
                if entity["flags"] != 16 or data[start] != 0x30 or not any(r["opcode"] == 0x31 for r in rows):
                    return None
                continue
            if index == anchor_index:
                programs[index] = "graph_castle_fa" if castle else "graph_tier_departure"
            elif cast:
                programs[index] = "graph_castle_cast_dialogue"
            elif entity["flags"] == 16:
                programs[index] = "graph_scene_initializer"
            else:
                programs[index] = "graph_castle_source"
        if cast_continuations != int(castle) or len(programs) != {26: 17, 28: 13, 130: 125, 151: 136}[count]:
            return None
        if castle:
            for offset, goal in enumerate(("rescue_briefing", "prison_orders", "rescue_party")):
                programs[count + offset] = f"graph_authored_{goal}"
        return programs, {}, True

    def scripted_travel_signature(data, entities, filename, number, width, height):
        from event_script_reachability import decode_stream
        from field_blocker_report import scan_entry

        if len(entities) not in (4, 27):
            return None
        routes = {}
        decoded = {}
        for e in entities:
            start = e["stream_offsets"][2]
            if start is None:
                return None
            for _, op, args, _ in decode_stream(data, start=start, max_insns=1):
                if op in (0x0a, 0x41):
                    rows, stops = scan_entry(data, start)
                    if not stops:
                        decoded[e["index"]] = rows
                        routes.update({e["index"]: bytes.fromhex(r["operands"]) for r in rows
                                       if r["opcode"] == 3 and r["operands"].startswith(("fa ", "fd "))})
        if len(routes) != 1:
            return None
        (index, warp), = routes.items()
        ops = {r["opcode"] for r in decoded[index]}
        programs = {}

        def check_destination(region, point, room):
            matches = [s["file"] for s in file_slots if s["region"] == region and s["index"] == point]
            if len(matches) != 1:
                return False
            target = f"{Path(matches[0]).stem.lower()}_room_{room}"
            return target in field.ROOM_TO_SRC and "1" in grid(*field.ROOM_TO_SRC[target])[2]

        if len(entities) == 4 and warp == bytes.fromhex("fd 03 02 ff ff") and {0x24, 0x42} <= ops:
            import maindec

            if not all(check_destination(1, base + warp[1], warp[2])
                       for base in maindec.mword(0x801716D8).to_bytes(4, "little")[1:3]):
                return None
            kind = "graph_tier_departure"
        elif len(entities) == 27 and warp == bytes.fromhex("fa 01 18 00 11 26") and {0x2f, 0x37, 0x38, 0x4b} <= ops:
            if not check_destination(*warp[1:4]):
                return None
            kind = "graph_muster_departure"
        else:
            return None
        programs[index] = kind

        for e in entities:
            i = e["index"]
            if i == index:
                continue
            start = e["stream_offsets"][2]
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            rows.sort(key=lambda r: r["offset"])
            ops = [r["opcode"] for r in rows]
            if ops == [0xfd] or (e["flags"] == 3 and min(e["x_half"], e["y_half"]) == 254
                                 and ops == [0x17, 0x12, 4, 2, 0x18, 0xfd]):
                continue
            if scene_initializer_signature(data, entities, e, width, height) or (
                e["flags"] == 16 and ops == [0x30, 7, 7, 0x26, 0x31, 0xfd]
                and data.startswith(bytes.fromhex("30 07 80 01 ff 07 80 02 ff 26 08 01 31 fd"), start)
            ):
                programs[i] = "graph_scene_initializer"
            elif kind == "graph_muster_departure" and ops == [0x30, 0x42, 0x31, 0xfd]:
                programs[i] = "graph_story_selector_initializer"
            elif ops == [9, 3] and rows[-1]["operands"] == "ff":
                programs[i] = "graph_terminal_world"
            elif any(r["opcode"] == 3 for r in rows):
                warp, = (bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3)
                if len(warp) != 3 or warp[0] == number or warp[0] not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, warp[0])[2]:
                    return None
                programs[i] = "exit" if ops == [3] else "graph_muster_local"
            elif ops[-4:] == [0x4a, 0x4a, 9, 0xfd] and kind == "graph_muster_departure":
                programs[i] = "graph_muster_local"
            elif ops[-1] == 0xfd and 4 in ops:
                programs[i] = "graph_muster_reply"
            else:
                return None
        if len(programs) != (2 if kind == "graph_tier_departure" else 17):
            return None
        return programs, {}, True

    def hideout_signature(data, entities, filename, number, width, height):
        from field_blocker_report import scan_entry

        if not any(e["flags"] == 0x203 and e["id"] == 202 and e["stream_offsets"][2] is not None
                   and data.startswith(bytes.fromhex("10 0e 40 11 80 03 3b"), e["stream_offsets"][2])
                   for e in entities):
            return None
        programs, staged = {}, set()
        for e in entities:
            if sig := scene_initializer_signature(data, entities, e, width, height):
                staged.update(sig[1])
                programs[e["index"]] = "graph_scene_initializer"
        source_only = set()
        for e in entities:
            i = e["index"]
            if i in programs:
                continue
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            rows.sort(key=lambda r: r["offset"])
            ops = [r["opcode"] for r in rows]
            if ops == [0xfd]:
                continue
            if e["flags"] == 16 and ops == [0x30, 7, 7, 7, 0x41, 0x31, 0xfd]:
                source_only.add("cue_initializer")
            elif e["flags"] == 3 and e["x_half"] == e["y_half"] == 254 and i not in staged:
                if 0x2f in ops and data.startswith(bytes.fromhex("0f 23 05 06"), event):
                    source_only.add(e["id"])
                elif e["id"] == 35 and ops == [0xb, 0x12, 0x1c, 2, 0xc, 0xfd]:
                    source_only.add("parked_reply")
                else:
                    return None
            elif ops in ([3], [0x41, 3]) and e["flags"] == 0:
                warp = bytes.fromhex(rows[-1]["operands"])
                if len(warp) != 3:
                    return None
                target = warp[0]
                if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                    return None
                programs[i] = "exit"
            elif ops[-2:] == [0x47, 0xfd] and e["id"] == 121:
                programs[i] = "graph_hideout_battle"
            elif ops[-2:] == [0x42, 3] and e["flags"] == 0x203 and e["id"] == 202:
                warp = bytes.fromhex(rows[-1]["operands"])
                if len(warp) != 3:
                    return None
                target = warp[0]
                if target == number or target not in field.AREA_ROOM_ID[filename] or "1" not in grid(filename, target)[2]:
                    return None
                programs[i] = "graph_hideout_departure"
            elif 0x2f in ops and 5 in ops:
                programs[i] = "graph_hideout_choice"
            elif any(r["opcode"] == 0x32 and r["operands"].startswith("80 ") for r in rows):
                programs[i] = "graph_hideout_track"
            elif (4 in ops or 0x1c in ops) and ops[-1] == 0xfd:
                programs[i] = "graph_hideout_reply"
            else:
                return None
        if source_only != {"cue_initializer", "parked_reply", 145, 200} or sorted(programs.values()) != sorted(
            ["exit"] * 3 + ["graph_scene_initializer"] * 4 + ["graph_hideout_battle"] * 5
            + ["graph_hideout_departure", "graph_hideout_track"] + ["graph_hideout_choice"] * 4
            + ["graph_hideout_reply"] * 16
        ):
            return None
        return programs, {}, True

    def hydra_signature(data, entities, filename, number, width, height):
        from field_blocker_report import scan_entry
        from export_scripted_travel import golden_hydra_battle_return

        entrance = bytes.fromhex("07 06 01 13 07 06 02 1d 3a 00 10 13 23")
        if not any(data.startswith(entrance, e["stream_offsets"][2]) for e in entities if e["stream_offsets"][2] is not None):
            return None
        programs, placed = {}, set()
        for e in entities:
            if sig := scene_initializer_signature(data, entities, e, width, height):
                placed.update(sig[1])
                programs[e["index"]] = "graph_scene_initializer"
        if len(placed) != 3:
            return None
        source_only = 0
        for e in entities:
            i = e["index"]
            if i in programs:
                continue
            cls, event, start = e["stream_offsets"]
            if start is None or event is None:
                return None
            rows, stops = scan_entry(data, start)
            if stops:
                return None
            ops = [r["opcode"] for r in rows]
            if ops == [0xfd]:
                continue
            if e["flags"] == 16:
                if ops not in ([0x30, 7, 7, 0x3a, 0x31, 0xfd], [0x30, 0x26, 7, 7, 7, 7, 0x3a, 7, 7, 7, 7, 0x4d, 0x31, 0xfd]):
                    return None
                source_only += 1
            elif e["flags"] == 3 and cls is not None and ops == [0x17, 0x12, 4, 2, 0x18, 0xfd]:
                if i in placed:
                    programs[i] = "graph_hydra_reply"
                elif min(e["x_half"], e["y_half"]) < 254:
                    return None
            elif 3 in ops:
                warp, = (bytes.fromhex(r["operands"]) for r in rows if r["opcode"] == 3)
                if warp == bytes.fromhex("fc 0c 00 1d 12") and data.startswith(entrance, start):
                    region, point, room, x, y = golden_hydra_battle_return()
                    if (region, point, room) != (11, 8, number) or field.nearest_walkable(grid(filename, room), x * 8, y * 8) is None:
                        return None
                    programs[i] = "graph_hydra_battle"
                elif len(warp) == 3 and warp[0] != number and warp[0] in field.AREA_ROOM_ID[filename] and "1" in grid(filename, warp[0])[2]:
                    programs[i] = "exit"
                else:
                    return None
            elif e["flags"] == e["id"] == 0 and cls is None and 9 in ops and ops[-1] == 0xfd:
                programs[i] = "graph_hydra_ordinary"
            else:
                return None
        if source_only != 2 or sum(kind == "graph_hydra_battle" for kind in programs.values()) != 1:
            return None
        return programs, {}, True

    def imperial_audience_signature(data, entities, filename, number):
        from field_blocker_report import scan_entry

        if (filename, number) != ("/VAA.BIN", 2):
            return None
        assert len(entities) == 26
        graphs = []
        for e in entities:
            rows, stops = scan_entry(data, e["stream_offsets"][2])
            assert not stops, (e["index"], stops)
            graphs.append([(row["opcode"], row["operands"]) for row in rows])
        assert [len(graph) for graph in graphs] == [
            2, 1, 1, 1, 1, 1, 5, 5, 5, 5, 1, 1, 1, 1, 5, 5, 7, 6, 12, 6, 10, 6, 201, 2, 10, 1,
        ]
        assert graphs[0][-1] == (3, "01 05 10")
        assert graphs[1][-1] == (3, "03 04 36")
        assert graphs[23] == [(0x41, "11"), (0xfd, "")]
        assert mword(0x80171C2C + 2 * 0x10) >> 16 == 0x0081
        assert graphs[24][1:-2] == [(0x3a, f"{n:02x}") for n in (0, 1, 2, 3, 9, 8, 7)]
        assert [(op, args) for op, args in graphs[22] if op in (5, 0x2f, 0x2e, 9)] == [
            (5, "00 02 01"), (0x2f, "82 fc"), (0x2e, "fb"), (9, "00 40"),
        ]
        assert all((6, "01 80 02 04") in graphs[i] for i in (20, 21))
        return {0: "exit", 1: "exit", 22: "graph_imperial_audience",
                **dict.fromkeys((6, 7, 8, 9, 14, 15, 16, 17, 18, 19, 20, 21),
                                "graph_imperial_audience_reply")}, {}, True

    def graph_dialogue_signature(data, entities, filename, number, width, height, room_id, section):
        if palace_audience := imperial_audience_signature(data, entities, filename, number):
            return palace_audience
        """Reference reachability over shared interactions and stage initializers."""
        if town := town_recruit_signature(data, entities, filename, number):
            return town
        if audience := audience_signature(data, entities, filename, number, width, height):
            return audience
        if performance := performance_signature(data, entities, filename, number, width, height):
            return performance
        if reunion := reunion_signature(data, entities, filename, number, width, height):
            return reunion
        if harbor := harbor_signature(data, entities, filename, number, width, height, section):
            return harbor
        if dock := dock_signature(data, entities, filename, number, width, height, section):
            return dock
        if manor := manor_signature(data, entities, filename, number, width, height, section):
            return manor
        if palace := palace_library_signature(data, entities, filename, number, width, height):
            return palace
        if mansion := mansion_signature(data, entities, filename, number, width, height):
            return mansion
        if night := night_inn_signature(data, entities, filename, number):
            return night
        if tea := sarady_tea_signature(data, entities, filename, number):
            return tea
        if manor_inn := manor_inn_signature(data, entities, filename, number):
            return manor_inn
        if hydra := hydra_signature(data, entities, filename, number, width, height):
            return hydra
        if hideout := hideout_signature(data, entities, filename, number, width, height):
            return hideout
        if travel := scripted_travel_signature(data, entities, filename, number, width, height):
            return travel
        if castle := castle_campaign_signature(data, entities, filename, number):
            return castle
        if len(entities) == 2:
            dice_guards = (
                rb"\x08(.[\x01-\xff])(\x0b..\x0c..\x06)",
                rb"\x07(.[\x01-\xff])\x10.\x08.[\x01-\xff](\x0b..\x0c..\x06)",
            )
            tails = []
            for round_number, (entity, predicate) in enumerate(zip(entities, dice_guards), 1):
                cls, event, start = entity["stream_offsets"]
                if (cls is not None or event is None or start is None
                        or any(entity[key] for key in ("id", "flags", "x_half", "y_half"))):
                    break
                guard = re.compile(predicate, re.DOTALL).match(data, event)
                script = re.compile(rb"\x3d.\x03\x02" + bytes((round_number,)) +
                                    rb"\x04\x3d.\x03([\x00-\x7f])(..)\xfd", re.DOTALL).match(data, start)
                setup, wait = callback_cursor(data, start), callback_cursor(data, start + 6)
                if (not guard or not script or not setup or not wait
                        or (setup["target"], setup["operands"]) != (0x80012258, 4)
                        or (wait["target"], wait["operands"]) != (0x8001243C, 0)):
                    break
                tails.append((guard.groups(), script.groups()))
            else:
                if tails[0] == tails[1]:
                    dest = tails[0][1][0][0]
                    if dest != number and dest in field.AREA_ROOM_ID[filename] and "1" in grid(filename, dest)[2]:
                        return {0: "graph_fixed_dice", 1: "graph_fixed_dice"}, {}, False

        programs, destinations = {}, {}
        has_inn = has_owner = has_stages = has_customization = has_teleport = False
        has_track = has_choice = has_ordinary = uses_motion = False
        has_join = has_reserve = has_inventory = False
        has_chests = has_fade_join = has_shop = False
        has_currency = has_save_point = False
        has_money_chest = False
        has_party_departure = has_story_clear_exit = False
        has_recovery = has_recovery_join = False
        has_count_join = False
        has_count_reward = False
        chest_recruits = set()
        has_story_callback = has_relocation_body = False
        has_fade_placement = False
        reset_masks = None
        has_reserve_growth = has_explicit_point = has_exit_initializer = False
        has_temporary = has_world_exit = False
        closed_inn = staged_warp = False
        departures, guarded_stages = set(), set()
        council_variants = set()
        hub_variants = set()
        deferred_initializers = set()
        count = field.scene.u16(data, section + 0x24)
        placement_owners = set()
        direct_exits = 0
        gate = None
        reset_pairs = {}
        reset_inits = set()
        has_retained_exit = has_fade_reserve = has_story_init = False
        initializer_rows = {}
        simple_initializers = True
        simple_programs = {}
        camera_pushes = 0
        terminal_travel = 0
        scene_initializers = {}
        positioned = {}
        for entity in entities:
            cls, event, start = entity["stream_offsets"]
            if (entity["flags"] == 0x10 and not (entity["id"] or entity["x_half"] or entity["y_half"])
                    and cls is None and event is not None and start is not None):
                initializer_rows[(data[event:event + 4], data[start:start + 10])] = start
        swaps = defaultdict(list)
        swap_pattern = rb"(\x30\x40\xfe(.)(.)(.)\x0f(.)\x31)"
        for entity in entities:
            cls, event, start = entity["stream_offsets"]
            if cls is not None or entity["id"] or entity["flags"] or event is None or start is None:
                continue
            active = re.match(rb"\x09(..)" + swap_pattern + rb"\x0b\x80\x1c\x00", data[start:start + 16], re.DOTALL)
            if active and data.startswith(b"\x08" + active[1], event) and WARP_PREDICATE.match(data, event):
                swaps[active[1], active[2]].append(start)
        for (guard, script), init in initializer_rows.items():
            swap = re.fullmatch(swap_pattern + rb"\xfd", script, re.DOTALL)
            if not swap or guard[0] != 7 or guard[3] != 6 or guard[2].bit_count() != 1:
                continue
            a, x, y, b = (part[0] for part in swap.groups()[1:])
            if a == b or max(a, b) >= count or x >= width or y >= height:
                continue
            matches = swaps.get((guard[1:3], swap[1]), [])
            if len(matches) != 1 or guard[1:3] in reset_pairs.values():
                reset_pairs.clear()
                reset_inits.clear()
                break
            reset_pairs[matches[0]] = guard[1:3]
            reset_inits.add(init)
        reset_flags = set(reset_pairs.values())
        if len({flag[0] for flag in reset_flags}) != 1 or len(reset_pairs) != sum(map(len, swaps.values())):
            reset_flags.clear()
            reset_pairs.clear()
            reset_inits.clear()
        for (guard, script), closed_pc in initializer_rows.items():
            if not re.fullmatch(rb"\x08.[\x01-\xff]\x06", guard, re.DOTALL):
                continue
            swap = re.fullmatch(rb"\x30\x40\xfe(.)(.)(.)\x0f(.)\x31\xfd", script, re.DOTALL)
            if not swap:
                continue
            a, x, y, b = (part[0] for part in swap.groups())
            if a == b or max(a, b) >= count or x >= width or y >= height:
                continue
            open_pc = initializer_rows.get((b"\x07" + guard[1:], bytes((0x30, 0x0f, a, 0x40, 0xfe, b, x, y, 0x31, 0xfd))))
            if open_pc is None:
                continue
            prefix = b"\x2f\x82\xfb\x09" + guard[1:3] + bytes((0x0f, a, 0x40, 0xfe, b, x, y, 0xfb, 0xfd))
            for entity in entities:
                cls, event, start = entity["stream_offsets"]
                if cls is not None or entity["flags"] or entity["id"] or start is None or event is None:
                    continue
                pos = data.find(prefix, start, start + 128)
                if data.startswith(guard[:3], event) and pos >= 0:
                    gate = pos + 6, closed_pc, open_pc
        relocation = None
        if len(initializer_rows) == 1:
            (guard, script), init_pc = next(iter(initializer_rows.items()))
            swap = re.fullmatch(rb"\x30(\x40\xfe(.)(..)\x0f.)\x31\xfd", script, re.DOTALL)
            if swap and re.fullmatch(rb"\x07.[\x01-\xff]\x06", guard, re.DOTALL):
                objects = field.scene.scenery_records(data, section)
                donor, hidden = swap[2][0], swap[1][-1]
                if donor != hidden and max(donor, hidden) < len(objects):
                    xy = tuple(swap[3])
                    positions = [(objects[i]["x_half"], objects[i]["y_half"]) for i in (donor, hidden)]
                    if positions[0] != xy == positions[1]:
                        relocation = init_pc, swap[1], guard[1:3]

        def relocation_body(pc):
            return (relocation and pc >= 6 and data[pc - 6:pc] == b"\x09" + relocation[2] + b"\x41\xf3\x30"
                    and data.startswith(relocation[1] + b"\x31", pc))

        def callback(index):
            table = field.scene.ptr_at(data, field.scene.root(data) + 16)
            return field.scene.ptr_at(data, table + 4 * index) if table is not None else None

        def ceremony_return(pc):
            return pc >= 6 and data.startswith(b"\x42\x14\x0a\x0f\x41\x08\x03\xfc", pc - 6)

        def counter_return(pc):
            return pc >= 7 and re.match(rb"\x09..\x41\x02\x42\x14\x03\xfc", data[pc - 7:pc + 2], re.DOTALL)

        def counter_callback(index):
            ptr = callback(index)
            if ptr is None:
                return False
            tail = bytes.fromhex("e00482a0980480ac0800e003ffff0224")
            short = re.fullmatch(
                rb"[\x05\x07]\x80\x02\x3c..\x42\x24\x94\x04\x82\xac[\x04-\x06]\x00\x02\x34",
                data[ptr:ptr + 16], re.DOTALL,
            )
            return (short and data.startswith(tail, ptr + 16)
                    or data.startswith(bytes.fromhex("1b80033c008063341c800c3cb4b48c8d"), ptr)
                    and data.startswith(bytes.fromhex("940482ac02000234") + tail, ptr + 0xd0))

        menus = {}
        for entity in entities:
            cls, event, start = entity["stream_offsets"]
            if cls is not None or event is None or start is None or entity["id"] or entity["flags"]:
                continue
            action = re.match(
                rb"\x11\x80\x00\x0b.\x12\x00(.)\x1c\x00..\x02\x0c(?:\x09(.)(.))?"
                rb"(\x17\x80\x12\x01\x08\x1c\x01..\x05\x00\x03\x01\x18\x46\x2f\x83\xfc\xfb"
                rb"\x43\xff\x07\xfd\xfc\xfd\xfb\x46\x43\x07\xff\xfd)",
                data[start:start + 48], re.DOTALL,
            )
            if not action:
                continue
            guard = re.match(rb"\x10" + re.escape(action[1]) + rb"\x0b..\x0c..", data[event:event + 8], re.DOTALL)
            gated = action[2] is not None
            suffix = b"\x08" + action[2] + action[3] + b"\x15\x08\x03\x06" if gated else b"\x03\x06"
            if guard and data.startswith(suffix, event + 8):
                if gated in menus:
                    return None
                menus[gated] = (entity["index"], guard[0], action[4])
        counter_room = True in menus
        if counter_room and (False not in menus or menus[True][1:] != menus[False][1:] or not counter_callback(7)):
            return None

        for e in entities:
            if reset_flags and e["stream_offsets"][2] in initializer_rows.values():
                continue
            if signature := scene_initializer_signature(data, entities, e, width, height):
                guard, actors = signature
                for index in actors:
                    if f'{room_id}_character_{entities[index]["id"]:03d}' not in character_clips:
                        return None
                    positioned[index] = guard + b"\x05\x06"
                scene_initializers[e["index"]] = signature

        # The parked-Hero camera scene is complete only with its paired
        # timer/flag/cross-area handoff and a resolved destination grid.
        if len(entities) == 2 and scene_initializers.keys() == {0}:
            init, transfer = entities
            _, _, init_pc = init["stream_offsets"]
            cls, event, start = transfer["stream_offsets"]
            if (not scene_initializers[0][1] and
                    re.match(rb"\x30\x07\x80\x01\xff\x07\x80\x02\xff\x26..\x31\xfd",
                             data[init_pc:init_pc + 14], re.DOTALL)
                    and cls is None and event is not None and start is not None
                    and not any(transfer[key] for key in ("id", "flags", "x_half", "y_half"))
                    and (tail := re.match(rb"\x0a([\x01-\xff])\x08\x00\x24\x0a\1\x09.(.)\x03\xfc(.)(.)..\xfd",
                                          data[start:start + 17], re.DOTALL))
                    and tail[2][0].bit_count() == 1):
                point, target = tail[3][0], tail[4][0]
                dest_id = field.cross_area_room(filename, point, target, file_slots)
                guard = scene_initializers[0][0]
                if guard and (guard != b"\x08" + tail[0][8:10] or data[init_pc + 11] != 0x24 // 2):
                    return None
                if dest_id in field.ROOM_TO_SRC:
                    dest_file, dest_num = field.ROOM_TO_SRC[dest_id]
                    w, h, cells = grid(dest_file, dest_num)
                    x, y = tail[0][14:16]
                    if (dest_num == target and "1" in cells and data.startswith(guard + b"\x06", event)
                            and (not guard or x < w and y < h and cells[y * w + x] == "1")):
                        if guard:
                            assert mword(0x80171860) == 0 and mword(0x80171870) == 0xffffffff
                            assert mword(0x8013cc94) == 0x000318c0 and mword(0x8013edbc) == 0x24e2fffe
                        return {0: "graph_scene_initializer",
                                1: "graph_panned_transfer" if guard else "graph_camera_transfer"}, {}, True

        for e in entities:
            cls, event, start = e["stream_offsets"]
            if event is None or start is None:
                return None
            if e["flags"] & 0x10:
                if e["flags"] != 0x10 or cls is not None or e["id"] or e["x_half"] or e["y_half"]:
                    return None
                try:
                    predicate, debug = field.decode_predicate(data, event, "event", coordinate_ranges=True)
                    predicate = field.normalize_event_predicate(predicate, debug)
                except ValueError:
                    return None
                if e["index"] in scene_initializers:
                    programs[e["index"]] = ("graph_story_selector_initializer"
                                            if data.startswith(b"\x30\x42\x11\x31\xfd", start)
                                            else "graph_scene_initializer")
                    continue
                if any(t["kind"] not in ("story_mask_set", "story_mask_clear", "recruit_absent", "recruit_present")
                       for t in predicate["terms"]):
                    return None
                if data[event] == 6 and data.startswith(b"\x30\x31\xfd", start):
                    continue  # No effects in the initializer's first pump.
                if (data[start:start + 5] == b"\x30\x42\x12\x31\xfd"
                        and re.fullmatch(rb"\x07.[\x01-\xff]\x06", data[event:event + 4], re.DOTALL)):
                    has_exit_initializer = True
                    simple_initializers = False
                    continue
                if gate and start in gate[1:]:
                    simple_initializers = False
                    continue
                if start in reset_inits:
                    simple_initializers = False
                    continue
                if (reset_flags and start in initializer_rows.values()
                        and re.fullmatch(rb"\x07.[\x01-\xff]\x06", data[event:event + 4], re.DOTALL)
                        and re.fullmatch(rb"\x30\x09.[\x01-\xff]\x31\xfd", data[start:start + 6], re.DOTALL)):
                    programs[e["index"]] = "graph_flag_initializer"
                    has_story_init = True
                    simple_initializers = False
                    continue
                if relocation and start == relocation[0]:
                    programs[e["index"]] = "graph_relocation_init"
                    has_stages = True
                    simple_initializers = False
                    continue
                if stages := re.compile(rb"\x30((?:\x0f[\x00-\xfe])+)\x31\xfd").match(data, start):
                    if any(i >= count for i in stages[1][1::2]):
                        return None
                    programs[e["index"]] = "graph_stages"
                    has_stages = True
                    if len(stages[1]) == 2 and data[event] == 0x11 and data[event + 2] == 6:
                        guarded_stages.add((data[event + 1], stages[1][1]))
                elif not (data[start:start + 1] == b"\x0f" and len(data) - start >= 3
                          and data[start + 1] < min(255, count) and data[start + 2] == 0xfd):
                    deferred = (
                        rb"\x30(?:\x07([\x00-\x3f])\x01\xfe\x07\1\x02\xfe){1,4}\x31\xfd",
                        rb"\x30\x07\x80\x01\xff\x07\x80\x02\xff\x26.."
                        rb"(?:\x07([\x00-\x3f])\x01.\x07\1\x02.\x11\1[\x00-\x03]){2}\x31\xfd",
                        rb"\x30\x07\x80\x01\xff\x07\x80\x02\xff"
                        rb"\x07([\x00-\x3f])\x01.\x07\1\x02.\x26..\x31\xfd",
                    )
                    order = field.actor_allocation_order(entities)
                    if (not any(re.match(pattern, data[start:start + 60], re.DOTALL) for pattern in deferred)
                            or any(args[0] >= len(order) for _, op, args, _ in field.decode_stream(data, start, 8)
                                   if op in (7, 0x11) and args[0] != 0x80)
                            or field.compile_actor_initializer(data, entities, e, predicate["terms"]) is not None):
                        return None
                    deferred_initializers.add(e["index"])
                    simple_initializers = False
                else:
                    simple_initializers = False
                continue
            if data[start] == 0xfd:
                continue
            index = e["index"]
            if not (e["flags"] or e["id"]) and cls is None and WARP_PREDICATE.match(data, event):
                guard = WARP_PREDICATE.match(data, event)[0][:-1]
                ranges = {}
                for term in re.finditer(rb"\x04.|[^\x04]..", guard, re.DOTALL):
                    op = term[0][0]
                    if op in (1, 2, 0x0b, 0x0c):
                        axis = "x" if op in (1, 0x0b) else "y"
                        lo, hi = term[0][1:]
                        lo, hi = lo + (op < 3), hi - (op < 3)
                        if lo > hi or axis in ranges:
                            return None
                        ranges[axis] = [lo, hi]
                if ranges and (cross := TERMINAL_CROSS.match(data, start)):
                    if b"\x41\x18" in cross[0][:-7]:
                        assert mword(0x80171C5C) & 0xffff == 0x00a0
                    point, target, _, _ = (b[0] for b in cross.groups())
                    dest = field.cross_area_room(filename, point, target, file_slots)
                    if dest not in field.ROOM_TO_SRC or dest == room_id:
                        return None
                    df, dr = field.ROOM_TO_SRC[dest]
                    w, h, _ = grid(filename, number)
                    rx, ry = [ranges.get(axis, [0, high]) for axis, high in (("x", w - 1), ("y", h - 1))]
                    if ("1" not in grid(df, dr)[2] or field.outside_box_walkable(
                            grid(filename, number), [rx[0], min(rx[1], w - 1)],
                            [ry[0], min(ry[1], h - 1)]) is None):
                        return None
                    programs[index] = "graph_terminal_cross"
                    terminal_travel += 1
                    continue
                if ranges and (world := TERMINAL_WORLD.match(data, start)):
                    regions, world_grids = world_data()
                    if world[1] == b"\xff":
                        if not any(slot["region"] in regions and slot.get("file", "").endswith(filename)
                                   for slot in file_slots):
                            return None
                    elif field.retained_world_return(world[1], regions, world_grids, filename, file_slots) is None:
                        return None
                    programs[index] = "graph_terminal_world"
                    terminal_travel += 1
                    continue
                if ranges and (point := TERMINAL_POINT.match(data, start)):
                    region, marker, target = (point[i][0] for i in (2, 3, 4))
                    files = {slot["file"] for slot in file_slots if slot["region"] == region and slot["index"] == marker}
                    if region not in world_data()[0] or len(files) != 1:
                        return None
                    df = "/" + Path(files.pop()).name
                    dest = field.AREA_ROOM_ID.get(df, {}).get(target)
                    if not dest or dest == room_id or "1" not in grid(df, target)[2]:
                        return None
                    programs[index] = "graph_terminal_delayed_point" if point[1] else "graph_terminal_point"
                    terminal_travel += 1
                    continue
            if (not e["id"] and e["flags"] in (0, 2, 8) and cls is None
                    and WARP_PREDICATE.match(data, event) and (warp := LOCAL_WARP.match(data, start))):
                target = warp[1][0]
                dest = field.AREA_ROOM_ID[filename].get(target)
                if target == number or not dest or "1" not in grid(filename, target)[2]:
                    return None
                destinations[dest] = (filename, target, dest)
                direct_exits += 1
                programs[index] = local_warp_kind(warp)
                continue
            if e["flags"] == 0x20 and not e["id"] and cls is not None:
                chest = CHEST_SCRIPT.match(data, start)
                money = MONEY_CHEST_SCRIPT.match(data, start)
                closed = data[cls:cls + 4]
                if (re.fullmatch(rb"\x08.[\x01-\xff]\x06", closed, re.DOTALL)
                        and data.startswith(closed[:3] + b"\x05\x06", event)
                        and 0 < e["x_half"] < width and 0 < e["y_half"] < height):
                    if chest and chest[1] in (None, closed[1:3]) and chest[2][0] in field.RUNTIME_ITEM_BINDINGS:
                        programs[index] = "chest"
                        has_chests = True
                        continue
                    if money and money[1] == closed[1:3] and any(money[2]) and mword(0x80171D14) & 0xffff == 0x0507:
                        programs[index] = "graph_money_chest"
                        has_money_chest = True
                        continue
            party_proxy = (counter_room and e["flags"] == 0x802 and not e["id"] and cls is not None
                           and re.match(rb"\x10(.)\x0f\1\x06", data[cls:cls + 5], re.DOTALL)
                           and data[event:event + 6] == data[cls:cls + 4] + b"\x05\x06")
            recruit_proxy = (e["flags"] == 0x802 and not e["id"] and cls is not None
                             and re.fullmatch(rb"\x10.\x06", data[cls:cls + 3], re.DOTALL)
                             and data[event:event + 4] == data[cls:cls + 2] + b"\x05\x06"
                             and re.fullmatch(rb"\x43\x80.\xfd", data[start:start + 4], re.DOTALL))
            flagged_actor = e["flags"] == 0x0403 and e["id"] != 0 and cls is not None
            if flagged_actor:
                assert tuple(mword(0x8012F298 + i * 4) for i in range(5)) == (
                    0x30420400, 0x10400003, 0x340500FF, 0x34620020, 0xA222FFFD)
            if e["flags"] not in (0, 1, 2, 3, 7) and not flagged_actor and not (counter_room and (party_proxy or e["flags"] == 0x23)) and not recruit_proxy:
                return None
            if counter_room and index == menus[False][0]:
                continue
            counter_menu = counter_room and index == menus[True][0]
            try:
                predicate, _ = field.decode_predicate(data, event, "event", coordinate_ranges=True)
            except ValueError:
                return None
            interaction = any(t["kind"] == "interaction" for t in predicate["terms"])
            if flagged_actor and interaction:
                return None
            if (not (interaction or e["flags"] or e["id"]) and cls is None
                    and (guard := re.fullmatch(rb"\x0b(..)\x0c(..)\x04[\x00-\x03]\x06",
                                               data[event:event + 9], re.DOTALL))
                    and all(lo <= hi for lo, hi in guard.groups())
                    and re.fullmatch(rb"\x11\x80[\x00-\x03]\x21[\x00-\x07].\xfd",
                                     data[start:start + 7], re.DOTALL)):
                from field_camera_push import request
                request(data[start + 4], data[start + 5])
                programs[index] = "graph_camera_push"
                camera_pushes += 1
                continue
            if reset_flags and not interaction and cls is None and not e["flags"] and not e["id"] and WARP_PREDICATE.match(data, event):
                retained = re.match(rb"((?:\x29..)+)\x03(\xfe..)\xfd", data[start:start + 29], re.DOTALL)
                if retained:
                    flags = [retained[1][p:p + 2] for p in range(1, len(retained[1]), 3)]
                    if len(flags) != len(reset_flags) or set(flags) != reset_flags or not field.retained_world_return(
                            retained[2], *world_data(), filename, file_slots):
                        return None
                    programs[index] = "graph_retained_exit"
                    has_retained_exit = True
                    continue
            swap_projection = range(start + 3, start + 12) if start in reset_pairs else range(0)
            story_clear_exit = (not interaction and not e["flags"] and not e["id"] and cls is None
                                and WARP_PREDICATE.match(data, event)
                                and re.fullmatch(rb"\x29.[\x01-\xff]\x03[\x00-\x7f]..\xfd", data[start:start + 8], re.DOTALL))
            has_story_clear_exit |= bool(story_clear_exit)
            story_choice = bool(relocation and not interaction and
                                data.startswith(b"\x00\x00\x03\x13\x14\x03", start))
            reset_exit = False
            if relocation and not interaction and not e["flags"] and not e["id"] and cls is None and WARP_PREDICATE.match(data, event):
                reset = re.match(rb"\x30((?:\x29.[\x01-\xff]){2,8})\x31\x03[\x00-\x7f]..\xfd",
                                 data[start:start + 31], re.DOTALL)
                if reset:
                    seen_masks = defaultdict(int)
                    for flag, mask in zip(reset[1][1::3], reset[1][2::3], strict=True):
                        if (seen_masks[flag] & mask or flag == relocation[2][0] and mask & relocation[2][1]):
                            return None
                        seen_masks[flag] |= mask
                    if reset_masks is not None and reset_masks != reset[1]:
                        return None
                    reset_masks = reset[1]
                    reset_exit = True
            if (interaction and e["flags"] == 2 and not e["id"] and cls is None
                    and 0 < e["x_half"] < width and 0 < e["y_half"] < height
                    and re.match(rb"\x46?\x43\x07\xff\xfd", data[start:start + 5])):
                simple_programs[index] = "graph_save_point"
                if data.startswith(b"\x05\x06", event) and data[start] == 0x46:
                    has_save_point = True
                # This terminal built-in has no branch or callback to qualify.
                programs[index] = "graph_save_point"
                continue
            point_exit = (not interaction and not e["flags"] and not e["id"] and cls is None
                          and re.fullmatch(rb"\x0b..\x0c..\x06", data[event:event + 7], re.DOTALL)
                          and re.fullmatch(rb"\x42\x11\x03\xfa(.....)\xfd", data[start:start + 10], re.DOTALL))
            coordinate_reply = (
                counter_room and not interaction and not e["flags"] and not e["id"] and cls is None
                and re.match(rb"\x10.\x0b..\x0c..\x03\x06", data[event:event + 10], re.DOTALL)
                and re.match(rb"\x11\x80\x00(?:\x11[\x00-\x3f][\x00-\x03])?\x0b.\x12\x00"
                             + re.escape(data[event + 1:event + 2])
                             + rb"\x1c\x00..\x02\x0c\x46\x43\xff.\xfd",
                             data[start:start + 22], re.DOTALL)
            )
            if (interaction and len(predicate["terms"]) == 1 and e["flags"] == 2 and not e["id"] and cls is None
                    and (warp := re.match(rb"\x0f(.)\x10(.)(.)\x41\x61\x03([\x00-\x7f])..\xfd",
                                          data[start:start + 12], re.DOTALL))
                    and warp[1][0] < min(255, field.scene.u16(data, section + 0x24))
                    and (warp[2][0], warp[3][0] + 1) == (e["x_half"], e["y_half"])):
                target = warp[4][0]
                dest = field.AREA_ROOM_ID[filename].get(target)
                if target == number or not dest or "1" not in grid(filename, target)[2]:
                    return None
                destinations[dest] = (filename, target, dest)
                programs[index] = "graph_staged_exit"
                direct_exits += 1
                staged_warp = True
                continue
            has_ordinary |= not interaction
            owner = None
            if interaction and field.inherits_actor(e):
                owners = field.interaction_actor_candidates(data, entities, index)
                if not owners or not e["id"]:
                    return None
                owner, = owners
                clip = f'{room_id}_character_{entities[owner]["id"]:03d}'
                if clip not in character_clips:
                    return None
                has_owner = True
            host = e if owner is None else entities[owner]
            if interaction and not (0 < host["x_half"] < width and 0 < host["y_half"] < height):
                guard = positioned.get(host["index"])
                staged = guard is not None and min(host["x_half"], host["y_half"]) >= 254
                if not staged and (owner not in placement_owners or (host["x_half"], host["y_half"]) != (255, 255)):
                    order = field.actor_allocation_order(entities)
                    if (owner is None and e["flags"] == 3 and 0 < e["id"] < 256 and index in order
                            and min(e["x_half"], e["y_half"]) >= 254 and data[start + 1] == order.index(index)):
                        cid = re.escape(bytes([e["id"]]))
                        if (re.fullmatch(rb"\x0b.\x12\x00" + cid + rb"\x1c\x00..\x02\x0c\xfd", data[start:start + 12], re.DOTALL)
                                or re.fullmatch(rb"\x17.\x12\x01" + cid + rb"\x04\x01.\x02\x18\xfd", data[start:start + 11], re.DOTALL)):
                            continue
                    return None
            if interaction:
                random_reply = (
                    e["flags"] in (1, 7) and 0 < e["id"] < 256
                    and re.fullmatch(rb"\x10[\x00-\x6b]\x15\x02\x05\x06", data[event:event + 6])
                    and re.fullmatch(rb"\x0b.\x12\x00" + re.escape(bytes((e["id"],))) +
                                     rb"\x1c\x00..\x02\x0c\xfd", data[start:start + 12], re.DOTALL)
                )
                if random_reply:
                    simple_programs[index] = "graph_random_reply"
                elif any(term["kind"] in ("unsupported", "party_absent") for term in predicate["terms"]):
                    pass  # Do not admit the linear stream by discarding its selector.
                elif LINEAR_TALK.match(data, start):
                    simple_programs[index] = "graph_dialogue"
                elif LINEAR_SERVICE.match(data, start):
                    simple_programs[index] = "graph_linear_service"
            recovery_menu = re.match(
                rb"(?:\x17\x80\x04\x01\x00\x02\x18\x46|\x0b\x02\x1c\x00\x00.\x02\x0c)"
                rb"\x17\x80\x12\x01\x08(\x04\x01.|\x1c\x01..)\x05\x00\x03\x01\x18\x46\x2f\x83\xfc\xfb"
                rb"(?=\xfd|\x46\x43\x07\xff\xfd|\x24\x4c\x02\x00|\x4c\x02\x00\x24)",
                data[start:start + 32], re.DOTALL) if interaction else None
            if recovery_menu:
                switch = start + recovery_menu.end() - 4
                arms = field.switch_2f_targets(data, switch)
                modes = []
                for i, target in arms.items():
                    body = target + (i != 0)
                    if data.startswith(b"\xfd", body):
                        modes.append("Leave")
                    elif data.startswith(b"\x46\x43\x07\xff\xfd", body):
                        modes.append("Save")
                    elif (data.startswith(b"\x24\x4c\x02\x00\x0a\x03\x25\xfd", body)
                          or data.startswith(b"\x4c\x02\x00\x24\x0a\x3c\x25\xfd", body)):
                        modes.append("Rest")
                    else:
                        return None
                if set(modes) != {"Rest", "Leave", "Save"}:
                    return None
                operand = recovery_menu[1]
                if operand[0] == 4:
                    table = field.scene.ptr_at(data, field.scene.room_record(data, number)["record_off"] + 12)
                else:
                    directory = field.scene.ptr_at(data, field.scene.ptr_at(data, 0) + 20)
                    table = field.scene.ptr_at(data, directory + 4 * operand[2])
                pointer = field.scene.ptr_at(data, table + 4 * operand[-1]) if table is not None else None
                if pointer is None:
                    return None
                tokens = field.decode_text_tokens(data, pointer, strip_for_choice=True)
                words = "".join(t["text"] if t["kind"] == "glyph" else "\n" if t["kind"] == "newline" else "\0" for t in tokens)
                expected = [mode if mode != "Leave" else ("Don't save" if i == 0 else "Don't rest")
                            for i, mode in enumerate(modes)]
                if words.splitlines() != expected:
                    return None
                programs[index] = "graph_recovery_menu"
                has_recovery = has_choice = True
                continue
            if interaction and owner is None and 0 < e["id"] < 256 and e["flags"] & 1:
                game = re.fullmatch(rb"\x0b.\x12\x00" + re.escape(bytes((e["id"],))) +
                                    rb"\x1c\x00..\x02\x0c\x46\x24\x47\xff([\x0b\x0f])\xfd",
                                    data[start:start + 17], re.DOTALL)
                if game:
                    programs[index] = "graph_cup_game" if game[1] == b"\x0b" else "graph_card_game"
                    hub_variants.add(index)
                    continue
            gift = False
            if not interaction and cls is not None and 0 < e["id"] < 256 and e["flags"] & 1:
                guard = re.fullmatch(rb"\x07..\x08(..)\x06", data[event:event + 7], re.DOTALL)
                gift = bool(guard and data.startswith(bytes((0x10, e["id"], 0x0f, e["id"], 6)), cls)
                            and re.fullmatch(
                                rb"\x0a\x0a\x0b.\x12\x00" + re.escape(bytes((e["id"],))) +
                                rb"\x1c\x00..\x02\x0c\x46\x0a\x05\x00\x00\x08\x0b\x0a\x01"
                                rb"\x1c\x00..\x02\x01\x00\x41\x96\x50\x00.\x09" +
                                re.escape(guard[1]) + rb"\xfd", data[start:start + 38], re.DOTALL))
            if interaction and owner is None and re.match(rb"\x17[\x00-\x3f]\x04\x01\x1f\x02\x18\x46\x43\x07\xff\xfd", data[start:start + 12]):
                closed_inn = True
                programs[index] = "graph_closed_inn"
                continue
            departure = None
            if not interaction and not e["flags"] and not e["id"] and cls is None:
                guard = re.match(rb"\x10(.)\x0b..\x0c..\x04\x00\x06", data[event:event + 11], re.DOTALL)
                departure = re.match(
                    rb"\x17\x80\x12\x01\x08\x1c\x01..\x05\x00\x02\x01\x18\x2f\x82\xfc"
                    rb"(\x41\xaf\x40\xfd([\x00-\xfe])\x0a\x03\x40\xfd\2\x0a\x03)"
                    rb"\x03[\x00-\x7f]..\xfd\xfc\xfd",
                    data[start:start + 36], re.DOTALL,
                ) if guard else None
                if departure:
                    slot = departure[2][0]
                    if slot >= count or (mword(0x80171C2C + 2 * 0xAE) >> 16) != 0x0548:
                        return None
                    departures.add((guard[1][0], slot))
            seen, pending = {}, [start]
            currency_switches = {}
            story_switches = set()
            count_switch = None
            switch_sizes = []
            branch_targets = set()
            while pending:
                pc = pending.pop()
                if pc in seen:
                    continue
                if not 0 <= pc < len(data) or len(seen) >= 512:
                    return None
                _, op, args, note = field.decode_stream(data, pc, 1)[0]
                if op == 0x3d:
                    cursor = callback_cursor(data, pc)
                    if not cursor or cursor.get("retry", True):
                        return None
                    end = pc + 2 + cursor["operands"]
                    args = data[pc + 1:end]
                    if not args[-1] or not data.startswith(b"\x2f\x02", end):
                        return None
                    if interaction and cursor["operands"] == 1 and cursor["target"] in (0x80010314, 0x800103a0):
                        currency_switches[end] = args[1]
                    elif story_choice and cursor["operands"] == 2 and cursor["target"] == 0x80011ffc:
                        story_switches.add(end)
                    elif (interaction and count_switch is None and cursor["operands"] == 1
                            and cursor["target"] == 0x80010270 and args[1] == 5):
                        count_switch = end
                    else:
                        return None
                if ("NULL" in note or "UNKNOWN" in note or op not in {
                     0, 1, 2, 3, 4, 5, 6, 7, 9, 0xa, 0xb, 0xc, 0xe, 0xf, 0x10, 0x11, 0x12, 0x14, 0x17, 0x18, 0x1c, 0x23, 0x24,
                     0x1f, 0x20, 0x25, 0x26, 0x29, 0x2d, 0x2e, 0x2f, 0x30, 0x31, 0x32, 0x33, 0x34, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x3b, 0x3d,
                     0x40, 0x41, 0x42, 0x43, 0x45, 0x46, 0x47, 0x4a, 0x4b, 0x4c, 0x50, 0xf0, *range(0xf8, 0x100),
                }):
                    return None
                end = pc + len(args) + 1
                seen[pc] = op, args, end
                try:
                    if op == 3:
                        target_file = filename
                        if len(args) == 6 and args[0] == 0xfa and point_exit and pc == start + 2:
                            world, point, target, _, _ = args[1:]
                            regions, _ = world_data()
                            matches = [row["file"] for row in file_slots if row["region"] == world and row["index"] == point]
                            if world not in regions or len(matches) != 1:
                                return None
                            target_file = "/" + Path(matches[0]).name
                            dest = field.AREA_ROOM_ID.get(target_file, {}).get(target)
                            if not dest:
                                return None
                            has_explicit_point = True
                        elif len(args) == 4 and args[0] == 0xfb and not interaction:
                            if field.explicit_world_target(args, *world_data()) is None:
                                return None
                            has_world_exit = True
                            continue
                        elif len(args) == 5 and args[0] == 0xfc:
                            dest = field.cross_area_room(filename, args[1], args[2], file_slots)
                            if dest not in field.ROOM_TO_SRC:
                                return None
                            target_file, target = field.ROOM_TO_SRC[dest]
                            if target_file != filename and not (ceremony_return(pc) or counter_room and counter_return(pc)):
                                return None
                            pending.append(end)
                        elif len(args) == 3 and args[0] < 0x80:
                            target = args[0]
                            dest = field.AREA_ROOM_ID[filename].get(target)
                        else:
                            return None
                        same_room = (target_file, target) == (filename, number)
                        if same_room:
                            if not (len(args) == 3 and args[0] < 0x80
                                    and max(args[1:]) < 254 and data.startswith(b"\xfd", end)):
                                return None
                            if interaction:
                                from event_script_reachability import successors
                                from field_blocker_report import scan_entry
                                rows, _ = scan_entry(data, start)
                                entries = {r["offset"]: (r["opcode"], bytes.fromhex(r["operands"])) for r in rows}

                                def reaches_warp(site):
                                    pending, visited = [site], set()
                                    while pending:
                                        current = pending.pop()
                                        if current == pc:
                                            return True
                                        if current in visited or current not in entries:
                                            continue
                                        visited.add(current)
                                        op, operands = entries[current]
                                        if op != 0xfd and (op != 3 or operands[:1] == b"\xfc"):
                                            pending.extend(successors(data, current, op, operands))
                                    return False

                                writes = [(op, operands) for site, (op, operands) in entries.items()
                                          if op in (9, 0x29) and reaches_warp(site)]
                                tests = re.match(rb"(?:[\x07\x08].[\x01-\xff]){1,8}", data[cls:cls + 24], re.DOTALL) if cls is not None else None
                                if tests is None or not any(
                                    args[0] == ix and (args[1] & mask == mask if test == 8 else args[1] & mask != 0)
                                    for test, ix, mask in zip(tests[0][::3], tests[0][1::3], tests[0][2::3])
                                    for op, args in writes if len(args) == 2 and op == {8: 9, 7: 0x29}[test]
                                ):
                                    return None
                        if not dest or "1" not in grid(target_file, target)[2]:
                            return None
                        destinations[dest] = (target_file, target, dest)
                    elif op == 0x2f:
                        arms = field.switch_2f_targets(data, pc)
                        switch_sizes.append(len(arms))
                        pending.extend(arms.values())
                    elif op == 0x14:
                        pending.append(pc + 1 + args[0])
                    elif op == 0x23:
                        pending.append(pc + 1 - args[0])
                    elif op == 0x2d:
                        pending.append(data.rindex(args, 0, pc + 1) + 1)
                    elif op == 0x2e:
                        pending.append(data.index(args, end) + 1)
                    elif op != 0xfd:
                        pending.append(end)
                    if op in (0x14, 0x23, 0x2d, 0x2e, 0x2f):
                        branch_targets.update(arms.values() if op == 0x2f else pending[-1:])
                except (ValueError, IndexError):
                    return None
                uses_motion |= op in (0, 3, 7, 0x10, 0x11, 0x32, 0x33, 0x3a, 0x4b) or (op == 0x41 and args in (b"\x78", b"\x96"))
                has_track |= op == 0x32
                has_choice |= op == 5 and args[1] >= 2
            fade_projection = set()
            wraps = sorted(pc for pc, (op, _, _) in seen.items() if op == 0x30)
            if interaction and e["flags"] == 2 and not e["id"] and cls is None and len(wraps) == 2:
                first, second = wraps
                swap = rb"\x24\x30\x40\xfe(.)(.)(.)\x0f(.)"
                a = re.fullmatch(swap + rb"\x3a\x80\x31\x25\x4c\x02\x00", data[first - 1:first + 15], re.DOTALL)
                b = re.fullmatch(swap + rb"\x07\x80\x01(.)\x07\x80\x02(.)\x31\x26\x00\x02\x25",
                                 data[second - 1:second + 21], re.DOTALL)
                if a and b and a[1] == b[4] and a[4] == b[1] and a[1] != a[4] and max(a[1][0], a[4][0]) < count:
                    if max(a[2][0], b[2][0], b[5][0]) >= width or max(a[3][0], b[3][0], b[6][0]) >= height:
                        return None
                    gw, gh, cells = grid(filename, number)
                    x, y = b[5][0], b[6][0]
                    if not (x < gw and y < gh and cells[y * gw + x] == "1"):
                        return None
                    fade_projection = {pc for pc in seen if first <= pc < first + 11 or pc == first + 12
                                       or second <= pc < second + 20}
                    if fade_projection & branch_targets:
                        return None
                    has_fade_placement = True
            count_reward_pc = None
            if count_switch is not None:
                for pc, (op, _, _) in seen.items():
                    if op != 0x32 or pc <= count_switch:
                        continue
                    reward = re.match(
                        rb"\x32\x80\x00\x04\x05\x33\x41\x96\x50\x00(.)\x0f(.)\x09(..)"
                        rb"\x41\x96\x00\x00\x0a\x0a\x0c\x01\x1c\x00", data[pc:pc + 26], re.DOTALL)
                    if (reward and reward[1][0] in field.RUNTIME_ITEM_BINDINGS and reward[2][0] < count
                            and reward[3][1] and any(guard == b"\x07" + reward[3] + b"\x06"
                                and script.startswith(b"\x0f" + reward[2] + b"\xfd")
                                for guard, script in initializer_rows)):
                        if {pc, pc + 8, pc + 11, pc + 18} & branch_targets:
                            return None
                        count_reward_pc = pc
                        break
            for pc, (op, args, end) in seen.items():
                if pc in fade_projection or pc in swap_projection:
                    if pc in branch_targets:
                        return None
                    continue
                if op == 0x0e and not (reset_flags and not interaction and pc == start + 6 and data[start] == 9
                                       and data[pc - 3:pc] == b"\x11\x80\x00" and data.startswith(b"\x0a\x05\x03", end)
                                       and pc not in branch_targets):
                    return None
                if op == 0 and args != b"\x00\x0a\x0a\x0c\x02" and not (gift and args == b"\x00\x08\x0b\x0a\x01") and not (
                        gate and pc == start and args == b"\x00\x0a\x0a\x0c\x01") and not (
                        story_choice and args in (b"\x00\x03\x13\x14\x03", b"\x00\x03\x14\x14\x02")) and not (
                        fade_projection and pc == start and args == b"\x00\x03\x13\x14\x03") and not (
                        count_reward_pc is not None and pc == count_reward_pc + 18):
                    return None
                if op == 0x0f and not ((gate and pc == gate[0] or story_choice and relocation_body(pc - 5)
                                       or count_reward_pc is not None and pc == count_reward_pc + 11) and pc not in branch_targets):
                    return None
                if op == 0x3a and args[0] >= 0x40:
                    return None
                if op == 0x40 and not (gate and pc == gate[0] + 2 and pc not in branch_targets) and (
                        not departure or pc - start not in (departure.start(1) + 2, departure.start(1) + 7)) and not (
                        story_choice and relocation_body(pc)):
                    return None
                if op in (0x30, 0x31) and not (reset_exit or story_choice and relocation_body(end if op == 0x30 else pc - 7)):
                    return None
                if op == 0x40 and story_choice and relocation_body(pc):
                    has_relocation_body = True
                if op == 0x26:
                    return None
            preceding = {end: (op, args) for op, args, end in seen.values()}
            count_loads, count_controls = set(), set()
            count_join_pc = count_aux = None
            if count_switch is not None:
                arms = field.switch_2f_targets(data, count_switch)
                member = e["id"]
                if (set(arms) != {1, 2} or not e["flags"] & 1 or member not in (2, 17, 20, 35, 67)
                        or not all(cid in field.PARTY_JOIN_NAMES for cid in (2, 17, 20, 35, 67))):
                    return None
                prompt = arms[1]
                handoff = re.fullmatch(
                    rb"\x0b\x80\x1c\x00\x00.\x02\x0c\x46"
                    rb"(\x42\x05\x42\x06)(?:(\x1f\x00)\x46|\x46(\x1f\x00))\x2e\xf9"
                    rb"(\xfa)(\x1f\x00)\xf9(\x4a\x00" + bytes((member,)) + rb")"
                    rb"(\x4b\x00" + bytes((member,)) + rb"[\x01-\xff])",
                    data[prompt:prompt + 29], re.DOTALL)
                if not handoff or prompt + handoff.start(4) != arms[2]:
                    return None
                count_controls = {prompt + handoff.start(1), prompt + handoff.start(1) + 2}
                count_loads = {prompt + handoff.start(2 if handoff[2] else 3), prompt + handoff.start(5)}
                count_aux = prompt + handoff.start(6)
                count_join_pc = prompt + handoff.start(7)
                jump = prompt + handoff.start(4) - 2
                if (seen.get(jump, ())[:2] != (0x2e, b"\xf9") or data.index(b"\xf9", jump + 2) + 1 != count_aux
                        or (count_loads | count_controls | {count_join_pc, count_switch - 3}) & branch_targets):
                    return None
                has_count_join = True
            departure_projection = set()
            if (interaction and e["flags"] == 3 and 0 < e["id"] < 108 and cls is not None
                    and data.startswith(bytes((0x11, e["id"])), cls) and data[event] == 0x0e
                    and data[event + 1] in field.PARTY_JOIN_NAMES):
                for pc, (op, args, end) in seen.items():
                    recruit = bytes((e["id"],))
                    if op != 0x4b or args != b"\x02" + recruit + b"\x02":
                        continue
                    cleanup = re.fullmatch(
                        rb"\x06\x01([\x00-\x3f])\x02\x02\x06\x01\1\x01\x04"
                        rb"\x06\x02\1\x01\x0f([\x00-\x3f])\x01\x0f\x06\x02\1\x02\x0a\2\x02\x0a"
                        rb"\x3a\1\x3a\2\x20" + re.escape(data[event + 1:event + 2]) + rb"\xfd", data[end:end + 33])
                    if (departure_projection or not cleanup or cleanup[1] == cleanup[2]
                            or preceding.get(pc) != (0x45, recruit)):
                        return None
                    departure_projection = {p for p in seen if pc <= p <= end + 30}
                    if departure_projection & branch_targets:
                        return None
            has_party_departure |= bool(departure_projection)
            has_currency |= bool(currency_switches)
            has_story_callback |= bool(story_switches)
            for switch_pc in currency_switches.keys() | story_switches:
                if switch_pc not in seen or set(field.switch_2f_targets(data, switch_pc)) != {1, 2}:
                    return None
            required_party = re.fullmatch(rb"\x14\xff\x04((?:\x0e.){4})\x05\x06", data[event:event + 13], re.DOTALL)
            reserve_growth = False
            if interaction and cls is not None and e["flags"] & 1 and 0 < e["id"] < 108 and required_party:
                member = bytes((e["id"],))
                required = set(required_party[1][1::2])
                if len(required) == 4 and not ({0, e["id"]} & required) and data[cls:cls + 3] == b"\x11" + member + b"\x06":
                    for pc, (op, args, end) in seen.items():
                        if op != 0x4b or args[:2] != b"\x00" + member or len(args) != 3 or not args[2]:
                            continue
                        track = seen.get(end)
                        if preceding.get(pc) == (0x45, member) and track and track[0] == 0x32:
                            wait = track[2]
                            if data[wait:wait + 4] == b"\x33\x3a" + track[1][:1] + b"\xfd":
                                reserve_growth = True
                                break
            has_reserve_growth |= reserve_growth
            inventory_cast = None
            casts = [(p, a, n) for p, (o, a, n) in seen.items() if o == 0x3b]
            releases = [p for p, (o, _, _) in seen.items() if o == 0x37]
            if (seen[start][0] == 0x10 or count_reward_pc is not None and seen[start][0] == 9
                    and seen.get(seen[start][2], (None,))[0] == 0x10) and len(casts) == len(releases) == 1:
                p, ids, setup = casts[0]
                release = releases[0]
                if (3 <= len(ids) <= 7 and ids[0] == len(ids) - 1 and ids[1] == 8
                        and len(set(ids[1:])) == ids[0] and all(i in field.PARTY_JOIN_NAMES for i in ids[1:])
                        and p < setup < release and p not in branch_targets and setup not in branch_targets
                        and data[setup:setup + 2] == b"\x36\x33" and data[release:release + 2] == b"\x37\x38"):
                    inventory_cast = p, setup, release, ids[0] - 1
            if count_reward_pc is not None:
                if not inventory_cast or count_join_pc is None or not inventory_cast[2] < count_join_pc < count_reward_pc:
                    return None
                has_count_reward = True
            charges = {paid for switch_pc, amount in currency_switches.items()
                       if (paid := field.switch_2f_targets(data, switch_pc)[1]) in seen
                       and seen[paid][:2] == (0x4c, bytes((1, amount)))}
            reserve = set()
            for pc, (op, args, end) in seen.items():
                if (op != 0x4b or len(args) != 3 or args[0] != 1 or args[1] not in field.PARTY_JOIN_NAMES
                        or pc in branch_targets or preceding.get(pc) != (0x45, args[1:2])):
                    continue
                charged = seen.get(end, ())[:2] == (0x4c, b"\x01\x64")
                track = seen.get(end + 3 * charged)
                if track and track[0] == 0x32 and seen.get(track[2], ())[:2] == (0x33, b""):
                    finish = seen.get(track[2] + 1)
                    if finish and finish[:2] == (0x3a, track[1][:1]) and (not charged or end not in branch_targets):
                        reserve.add(pc)
                        if charged:
                            charges.add(end)
            has_reserve |= bool(reserve)
            temporary = None
            for pc, (op, ids, end) in seen.items():
                if op != 0x3b or seen.get(end, (None,))[0] != 0x34:
                    continue
                places = seen[end][1]
                records = list(zip(*[iter(places[1:])] * 4, strict=True))
                ends = [p for p, (o, _, _) in seen.items() if o == 0x39 and p > end]
                if (temporary or seen[start][0] != 0x10 or len(ends) != 1 or pc in branch_targets or end in branch_targets
                        or not (3 <= len(ids) <= 7 and ids[0] == len(ids) - 1 and ids[1] == 8)
                        or len(set(ids[1:])) != ids[0] or any(i not in field.PARTY_JOIN_NAMES for i in ids[1:])
                        or len(records) != places[0] or sorted(i for i, _, _, _ in records) != sorted(ids[2:])
                        or any(mode not in (0, 2) or x >= width or y >= height for _, mode, x, y in records)):
                    return None
                temporary = pc, end, ends[0], len(records)
                has_temporary = True
            slot_load = slot_join = None
            loads = [(pc, args, end) for pc, (op, args, end) in seen.items() if op == 0x1f and pc not in count_loads]
            if loads:
                guard = data[cls:cls + 7] if cls is not None else b""
                if (len(loads) != 1 or not interaction or not temporary or e["flags"] != 3 or not 0 < e["id"] < 108
                        or not re.fullmatch(rb"\x07(.)[\x01-\xff]\x08\1[\x01-\xff]\x06", guard, re.DOTALL)):
                    return None
                binding = field.scene.character_bindings(data, section).get(e["id"])
                slot_load, args, slot_join = loads[0]
                join_op, join_args, _ = seen.get(slot_join, (None, b"", None))
                if (not binding or binding["index"] != 0 or args != b"\x00"
                        or not temporary[1] < slot_load < temporary[2]
                        or preceding.get(slot_load) != (0x46, b"") or slot_load in branch_targets or slot_join in branch_targets
                        or join_op != 0x4b or len(join_args) != 3 or join_args[:2] != bytes((0, e["id"]))
                        or not join_args[2] or e["id"] not in field.PARTY_JOIN_NAMES
                        or not data.startswith(b"\x39\x3a\x00\x41\x07\x41\x33\x09" + guard[4:6] + b"\xfd", temporary[2])):
                    return None
                if any((mword(0x80171C2C + 2 * (key & ~1)) >> (16 * (key & 1))) & 0xffff != value
                       for key, value in {7: 0x15, 0x33: 0x40c, 0x52: 0x42b}.items()):
                    return None
            council = (not temporary and seen[start][0] == 0x10 and switch_sizes.count(2) == 3
                       and any(op == 0x2d and args == b"\xf9" and data.rindex(args, start, pc + 1) + 1 < pc
                               for pc, (op, args, _) in seen.items()))
            def dismissal(pc):
                return pc >= start + 3 and data[pc - 3] == 9 and data.startswith(
                    b"\x20\xff\x46\x0a\x0f\x41\x4d\x24\x0a\x0a\x03", pc)

            ceremony = any(op == 3 and args[0] == 0xfc and (ceremony_return(pc) or counter_room and counter_return(pc))
                           for pc, (op, args, _) in seen.items())
            hero_choice = terminal_reply = False
            facility = None
            for op, args, end in seen.values():
                if op != 0x43 or data[end:end + 1] != b"\xfd":
                    continue
                ptr = callback(args[1])
                if ptr is None:
                    continue
                if not interaction and args[0] == 0x80 and data.startswith(
                        bytes.fromhex("e8ffbd271400bfaf1000b0af0000428c21808000"), ptr + 8):
                    hero_choice = True
                elif interaction and args[0] == 0xff and re.match(
                        rb"\x05\x80\x02\x3c..\x42\x24\x94\x04\x82\xac\x03\x00\x02\x34"
                        rb"\xe0\x04\x82\xa0\x98\x04\x80\xac\x08\x00\xe0\x03\xff\xff\x02\x24",
                        data[ptr:ptr + 32], re.DOTALL):
                    terminal_reply = True
                elif interaction and args[0] == 0x80:
                    overlay = field.field_service_overlay(data, args[1])
                    if overlay:
                        for slug, name in (("storage", "AZUKARI"), ("tablet", "STONE"), ("library", "BOOKS")):
                            if (overlay["lba"], overlay["size"]) == field.service_extent(name):
                                facility = slug
                                break
                        else:
                            return None
                    elif (owner is None or not data.startswith(bytes.fromhex("0c00448c1000628c"), ptr + 36)
                          or not data.startswith(bytes.fromhex("980402ae"), ptr + 76)):
                        return None

            bathhouse = (interaction and e["id"] == 95 and cls is not None
                         and data.startswith(b"\x10\x5f\x0f\x5f\x06", cls)
                         and re.match(rb"\x0b.\x12\x00\x5f\x1c\x00..\x02\x0c\xfd", data[start:start + 12], re.DOTALL))
            if any((hero_choice, terminal_reply, facility, ceremony, bathhouse, recruit_proxy, gift)):
                hub_variants.add(index)

            for pc, (op, args, end) in seen.items():
                if pc in fade_projection or pc in departure_projection or pc in swap_projection:
                    continue
                cast = temporary or inventory_cast
                selector_valid = args and (args[0] < 0x40 or cast and cast[1] < pc < cast[2]
                                           and 0x40 <= args[0] < 0x40 + cast[3])
                if op == 0x11 and not ((selector_valid or args[0] == 0x80) and args[1] <= 3):
                    return None
                if op == 0x32 and not (pc == count_reward_pc or selector_valid and re.fullmatch(rb".(?:[\x00-\x04\x06][\x00-\x7f]){1,8}\x05", args, re.DOTALL)
                                       or slot_load is not None and temporary[1] < pc < temporary[2] and selector_valid
                                       and re.fullmatch(rb"[\x40-\x7f](?:[\x00-\x04\x06][\x00-\x7f])*"
                                                        rb"[\x00-\x03][\x00-\x7f](?:[\x00-\x04\x06][\x00-\x7f])*"
                                                        rb"\x07[\x01-\x7f](?:[\x00-\x04\x06\x07][\x00-\x7f])*\x05", args)
                                       and len(args) <= 18
                                       or hero_choice and args in (b"\x80\x01\x01\x02\x00\x05", b"\x80\x01\x01\x05", b"\x80\x01\x02\x05")
                                       and data[end] == 0x33 or story_choice and args == b"\x80\x02\x03\x05" and data[end] == 0x33):
                    return None
                if op in (0xf0, 0xfe, 0xff) and not (pc in branch_targets and (currency_switches or temporary and op != 0xf0)):
                    return None
                if op == 0x34 and not (temporary and pc == temporary[1]):
                    return None
                if op == 0x4a and pc != count_aux:
                    return None
                if op == 0x42 and pc not in count_controls and not (point_exit and pc == start and args == b"\x11") and not (
                        ceremony and (ceremony_return(pc + 6) or counter_room and counter_return(end))):
                    return None
                if op == 6 or op == 0x20 and not (council and dismissal(pc)):
                    return None
                if op == 0x3b and not (cast and pc == cast[0]) and not (council and 2 <= len(args) <= 7 and args[0] == len(args) - 1
                                      and len(set(args[1:])) == args[0] and all(i in field.PARTY_JOIN_NAMES for i in args[1:])
                                      and data.startswith(b"\x36\x33", end)):
                    return None
                if op == 0x36 and not (inventory_cast and pc == inventory_cast[1]) and not (
                        council and preceding.get(pc, (None,))[0] == 0x3b and pc not in branch_targets):
                    return None
                if op in (0x37, 0x38) and not (inventory_cast and pc == inventory_cast[2] + op - 0x37 and pc not in branch_targets):
                    return None
                if op == 0x50:
                    if not (len(args) == 2 and args[0] <= 1 and args[1] in field.RUNTIME_ITEM_BINDINGS
                            and (gift and args[0] == 0 or inventory_cast and inventory_cast[1] < pc < inventory_cast[2]
                                 or count_reward_pc is not None and pc == count_reward_pc + 8)):
                        return None
                    has_inventory = True
                if op == 0x4c and pc not in charges:
                    return None
                if op == 0x39 and not (temporary and pc == temporary[2] and preceding.get(pc) == (0x33, b"")
                                       and pc not in branch_targets) and not (council and data[pc - 1] == 0x24 and data[end] == 9
                                      and any(p < pc and row[0] == 0x3b for p, row in seen.items())):
                    return None
                if op == 3 and args[0] == 0xfc and not (council or ceremony):
                    return None
                if op == 7:
                    if len(args) != 3 or args[0] >= 0x40:
                        return None
                    if args[1] == 1:
                        after = seen.get(end)
                        if not after or after[0] != 7 or after[1][:2] != bytes((args[0], 2)) or end in branch_targets:
                            return None
                        if not interaction:
                            placement_owners.add(index)
                    elif args[1] == 2:
                        before = preceding.get(pc)
                        if not before or before[0] != 7 or before[1][:2] != bytes((args[0], 1)):
                            return None
                    else:
                        return None
                if op == 0x4b:
                    if pc == count_join_pc:
                        continue
                    if (reset_flags and interaction and len(args) == 3 and args[0] == 1 and args[2]
                            and args[1] in field.PARTY_JOIN_NAMES and pc not in branch_targets
                            and preceding.get(pc) == (0x45, args[1:2])
                            and re.match(rb"\x24\x3a[\x00-\x3f]\x25\x2e", data[end:end + 5])):
                        has_fade_reserve = True
                        continue
                    if pc == slot_join:
                        continue
                    if pc in reserve:
                        continue
                    if (temporary and len(args) == 3 and args[0] == 1 and args[1] in field.PARTY_JOIN_NAMES
                            and pc not in branch_targets and preceding.get(pc) == (0x45, args[1:2])
                            and data[end] == 0xfd):
                        continue
                    if (len(args) == 3 and args[0] == 0 and args[2] and args[1] in field.PARTY_JOIN_NAMES
                            and pc not in branch_targets and pc >= start + 4
                            and data[pc - 4:pc] == bytes((0x45, args[1], 0x45, args[1]))
                            and re.match(rb"\x24\x3a[\x00-\x3f]\x25", data[end:end + 4])):
                        has_fade_join = True
                        continue
                    if (len(args) == 3 and args[0] == 0 and args[2] and args[1] in field.PARTY_JOIN_NAMES
                            and interaction and pc not in branch_targets and preceding.get(pc) == (0x45, args[1:2])
                            and re.fullmatch(rb"\x24\x3a[\x00-\x3f]\x25\xfd", data[end:end + 5])):
                        has_recovery_join = True
                        continue
                    if (len(args) != 3 or args[0] != 0 or args[1] not in field.PARTY_JOIN_NAMES or pc in branch_targets
                            or preceding.get(pc) != (0x45, args[1:2]) or seen.get(end, (None,))[0] != 0x32):
                        return None
                    has_join = True
            inn = any(op == 0x43 and args[:1] == b"\x06" for op, args, _ in seen.values())
            chest_recruit = False
            if (interaction and e["flags"] == 3 and 0 < e["id"] < 108 and cls is not None
                    and data.startswith(bytes((0x11, e["id"], 6)), cls)
                    and re.match(rb"\x14\xff[\x01-\xff]\x05\x06", data[event:event + 5])):
                for op, args, end in seen.values():
                    if op != 0x45 or args != bytes((e["id"],)):
                        continue
                    track, path, tail = seen.get(end, (None, b"", 0))
                    if (track == 0x32 and path and
                            data.startswith(b"\x33\x3a" + path[:1] + b"\xfd", tail)):
                        chest_recruit = True
                        break
            if chest_recruit:
                chest_recruits.add(index)
            has_shop |= interaction and any(op == 0x43 and args[:1] == b"\x02" for op, args, _ in seen.values())
            if 3 in switch_sizes and inn:
                has_inn = True
            custom = False
            if any(op == 0x47 for op, _, _ in seen.values()):
                prefix = re.compile(
                    rb"(?:\x41\x57)?\x0b.\x12..\x1c...\x02\x0c\x17.\x12..\x1c..."
                    rb"\x05...\x18\x46\x2f\x82\xfc(?:\x24\x47\xff[\x0c\x0d]|\x41\x06\x24\x47\xff\x0d"
                    rb"|\x46\x24\x47\xff\x0e)\xfd\xfc\xfd", re.DOTALL,
                )
                if owner is not None or not prefix.match(data, start):
                    return None
                has_customization = custom = True
            counter_reply = False
            if counter_room and (counter_menu or coordinate_reply or interaction):
                reply_calls = [args[1] for op, args, end in seen.values() if op == 0x43 and args[0] == 0xff
                               and data[end:end + 1] == b"\xfd"]
                counter_reply = bool(reply_calls) and all(counter_callback(i) for i in reply_calls)
                if (counter_menu or coordinate_reply) and not counter_reply:
                    return None
            tele = not counter_reply and any(op == 0x43 and args == b"\xff\x03" for op, args, _ in seen.values())
            if tele:
                if e["id"] != 97 or field.teleport_callback(data) is None:
                    return None
                has_teleport = True
            if any(op == 0x41 and args not in (b"\x57", b"\x78", b"\x96")
                   and not (slot_load is not None and args in (b"\x07", b"\x33", b"\x52"))
                   and not (departure and pc - start == departure.start(1) and args == b"\xaf")
                   and not (council and (args == b"\x4d" and dismissal(pc - 5)
                                        or args == b"\x50" and data[pc - 3:pc] == b"\x11\x80\x02"))
                   and not (ceremony and (args == b"\x08" and ceremony_return(pc + 2)
                                          or args == b"\x19" and pc == start
                                          or counter_room and args == b"\x02" and counter_return(pc + 4)))
                   and not (story_choice and (args == b"\xef" and data[pc - 6:pc] == b"\x00\x00\x03\x14\x14\x02"
                                              or args == b"\xf3" and relocation_body(pc + 3)))
                   for pc, (op, args, _) in seen.items()) and not custom:
                return None
            if council:
                council_variants.add(index)
            programs[index] = ("graph_customization" if custom else "graph_teleport" if tele
                               else "graph_departure" if departure
                               else "graph_slot_join" if slot_load is not None
                               else "graph_temporary" if temporary
                               else "graph_council" if council
                               else "graph_hero_choice" if hero_choice
                               else "graph_ceremony" if ceremony
                               else f"graph_{facility}" if facility
                               else "graph_bathhouse" if bathhouse
                               else "graph_counter_menu" if counter_menu
                               else "graph_counter_reply" if coordinate_reply
                               else "graph_currency" if currency_switches
                               else "graph_story_callback" if story_switches
                               else "graph_count_join" if count_switch is not None
                               else "graph_reset_exit" if reset_exit
                               else "graph_fade_placement" if fade_projection
                               else "graph_party_departure" if departure_projection
                               else "graph_story_clear_exit" if story_clear_exit
                               else "graph_inventory" if any(op == 0x50 for op, _, _ in seen.values())
                               else "graph_reserve_growth" if reserve_growth
                               else "graph_point_exit" if point_exit
                               else "graph_reserve" if reserve
                               else "graph_inn" if inn else "graph_dialogue")
        if not departures <= guarded_stages or ((council_variants or hub_variants or deferred_initializers or counter_room) and not departures):
            return None
        if has_world_exit and not has_temporary:
            return None
        chest_services = has_chests and has_fade_join and has_shop and has_inn and not has_owner
        chest_gate = has_chests and gate and has_owner and has_ordinary
        currency_chest = has_chests and has_currency and has_save_point and not has_owner and not has_ordinary
        money_chest = has_chests and has_money_chest and bool(chest_recruits) and not has_owner
        story_relocation = relocation and has_story_callback and has_relocation_body and reset_masks is not None and not has_owner
        party_departure = has_party_departure and has_story_clear_exit and has_choice and has_join and has_inn and has_owner
        gate_reset = reset_flags and has_retained_exit and has_story_init and has_fade_reserve and has_owner
        count_reward = has_count_reward and not (has_owner or has_chests or has_ordinary)
        count_join = has_count_join and (has_owner and has_choice or count_reward)
        terminal = {"graph_terminal_cross", "graph_terminal_world", "graph_terminal_point", "graph_terminal_delayed_point"}
        passive = {"exit", "delayed_exit", "graph_stages", "chest", "graph_money_chest",
                   "graph_scene_initializer", "graph_story_selector_initializer"} | terminal
        simple_forms = (not has_ordinary and simple_initializers
                        and all(index in simple_programs or kind in passive for index, kind in programs.items())
                        and (simple_programs or has_stages or has_money_chest or scene_initializers or terminal_travel)
                        and (not has_owner or not (has_chests or has_money_chest))
                        and (len(programs) <= 64 or has_stages or has_owner))
        if has_count_join and not count_join:
            return None
        if reset_flags and not gate_reset:
            return None
        recovery_chest = has_recovery and has_chests and has_temporary and has_ordinary and not has_owner
        recovery = recovery_chest or (has_recovery and has_recovery_join and has_owner and has_ordinary and not has_chests)
        if (has_recovery or has_recovery_join) and not recovery:
            return None
        if has_party_departure and not party_departure:
            return None
        if relocation and not story_relocation:
            return None
        if has_money_chest and not (money_chest or simple_forms):
            return None
        if (has_chests or gate or has_currency or has_save_point) and not (
                chest_services or chest_gate or currency_chest or money_chest or recovery_chest or simple_forms):
            return None
        motion = count_reward or has_choice and (has_track and (has_owner and (has_ordinary or has_inn and has_reserve or has_inventory)
                                                or has_join and has_inn or has_temporary) or departures or chest_services or chest_gate
                                 or currency_chest or money_chest or story_relocation or has_fade_placement or gate_reset or count_join)
        if ((has_ordinary or uses_motion) and not (motion or simple_forms)):
            return None
        if ((has_reserve_growth or has_explicit_point or has_exit_initializer)
                and not (has_reserve_growth and has_explicit_point and has_exit_initializer and has_owner and motion)):
            return None
        if ((closed_inn or staged_warp) and
                not (closed_inn and staged_warp and has_inn and not (has_owner or has_customization or has_teleport or has_stages))):
            return None
        legacy_scene = has_inn and has_owner or has_customization or has_teleport and has_stages or motion or closed_inn
        camera_scene = (camera_pushes and simple_initializers and not (has_ordinary or has_stages)
                        and all(kind in {"exit", "delayed_exit", "graph_camera_push"} for kind in programs.values()))
        if camera_pushes and not camera_scene:
            return None
        if ((direct_exits or terminal_travel or departures or has_explicit_point or story_relocation or party_departure) and (legacy_scene or simple_forms or camera_scene)
                and not (has_owner and (has_customization or has_teleport))
                and not (has_stages and not (has_customization or has_teleport or departures or story_relocation or simple_forms))):
            if not legacy_scene:
                programs.update(simple_programs)
            if money_chest:
                for index in chest_recruits:
                    programs[index] = "graph_chest_recruit"
            if recovery_chest:
                programs = {index: "graph_recovery_staging" if kind == "graph_temporary" else kind
                            for index, kind in programs.items()}
            return programs, destinations, has_stages or has_world_exit or has_explicit_point or has_fade_placement or gate_reset
        return None

    # Disc witnesses for the flag/placement and scripted travel cohorts.
    # The prefixes identify the special records, not a generic permission
    # to accept their flags or destinations.
    reviewed_rooms = {
        "vd1_room_6": (26, [(0, 3, 17, "09 c3 40 32 00 01 02 00"),
                           (2, 3, 61, "0b 02 12 00 3d 1c 00 03"), (3, 1, 61, "0b 02 12 00 3d 1c 00 03"),
                           (21, 16, 0, "30 4d 03 04 0e 4d 03 05 05 4d 03 06 0b 31 fd"),
                           (23, 2, 0, "17 80 04 01 04 02 18 46")],
                        {0: "mina_departure", 2: "mina_recruit_dance", 3: "mina_retry_dance",
                         **dict.fromkeys((6, 7, 9, 10, 12, 13, 20), "mina_reply"),
                         23: "mina_inn", 24: "mina_exit", 25: "exit"}),
        "vc6_room_14": (14, [
            (1, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 00 0e 31 fd"),
            (4, 3, 25, "41 56 07 04 01 09 07 04 02 1c"),
            (5, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 00 0e 31 fd"),
            (10, 16, 0, "30 0f 00 3e 00 31 fd"),
        ], dict.fromkeys((0, 1, 2, 4, 5, 6, 7, 9, 10), "kwanda_resolution")),
        "vd1_room_1": (6, [
            (0, 3, 45, "09 c3 04 10 17 10 11 80 00 11 00 02 3b 04 08 11 23 02"),
            (1, 1, 45, "09 c3 01 0b 00 12 00 2d"), (2, 1, 45, "0b 00 12 00 2d"),
            (5, 0, 0, "41 39 0a 05 03 00 4f 25 fd")],
            {0: "kimberly_letter", 1: "kimberly_reply", 2: "kimberly_reply", 5: "kimberly_exit"}),
        "vb3_room_5": (15, [(0, 0, 0, "03 00 32 15 fd"), (4, 16, 0, "30 07 01 01 09 07 01 02 0a"),
                           (5, 3, 121, "08 00 0a 17 06 1c 01 00 52"),
                           (10, 16, 0, "30 07 06 01 24 07 06 02 0f"),
                           (13, 3, 30, "10 15 0f 11 80 03 11 08 01"),
                           (14, 0, 0, "10 15 0f 11 80 03 11 08 01")],
                       {0: "kouan_south_exit", 1: "exit", 2: "exit", 4: "kouan_guard_initializer",
                        5: "kouan_guard_warning", 10: "kouan_guard_initializer",
                        13: "kouan_rescue_battle", 14: "kouan_rescue_battle"}),
        "va5_room_0": (7, [(0, 0, 0, "03 ff fd"), (4, 0, 0, "10 1d 19 11 80 02 3b 05 08 02 01 23 6d")],
                       {0: "sarady_world_return", **dict.fromkeys((1, 2, 3), "delayed_exit"),
                        4: "sarady_arrival", 5: "text", 6: "text"}),
        "va6_room_0": (11, [(0, 0, 0, "03 02 17 07 fd"), (1, 0, 0, "03 01 17 1c fd"),
                           (2, 0, 0, "32 00 03 03 00 00 05 32 01 01 03 00 00 05 33"),
                           (3, 0, 0, "32 00 03 03 00 00 05"), (4, 0, 0, "32 00 03 02 05")],
                       {0: "kwaba_walk_exit", 1: "kwaba_walk_exit", 2: "kwaba_main_scene",
                        3: "kwaba_refusal", 4: "kwaba_refusal", 5: "text", 6: "text", 9: "text", 10: "text"}),
        "va2_room_0": (43, [(22, 3, 125, "10 2f 18 10 24 18 3b 04 08 02 01 23"),
                            (25, 0x10, 0, "41 2e fd"),
                            (28, 3, 12, "10 1d 0c 11 80 00"),
                            (30, 0x10, 0, "30 3e 00 3e 01 3e 02 3e 03 0f 27 0f 28 31 fd"),
                            (31, 0x10, 0, "30 3e 04 3e 05 3e 06 3e 07 31 fd"),
                            (34, 0x10, 0, "30 3a 00 3a 01 07 09 01 3e 07 09 02 2b"),
                            (42, 7, 103, "0b 0d 12 00 67 04 00 13 02 0c 46 41 06 24 0a 07 47 ff 0b")],
                        {**dict.fromkeys(range(3), "world_transition"),
                         **dict.fromkeys((3, 4, 6, 8, 9, 10, 11, 22), "exit"),
                         **dict.fromkeys((5, 7, *range(12, 22), 23, 26, 27, 32, 33), "text"),
                         **dict.fromkeys((30, 31), "rockland_scenery"),
                         **dict.fromkeys((35, 36, 37), "rockland_battle"), 42: "rockland_cups"}),
        "vad_room_8": (4, [(0, 0, 0, "41 75 03 07 5b 0c fd"),
                           (1, 0, 0, "03 09 13 7c fd"),
                           (2, 0, 0, "41 67 03 09 13 7c fd"),
                           (3, 0x10, 0, "30 42 18 31 fd")],
                       {0: "exit", 1: "exit", 2: "exit"}),
        "vb6_room_0": (10, [(1, 0, 0, "09 27 10 03 fb 01 56 55 fd"),
                           (6, 0x10, 0, "30 3a 01 31 fd"),
                           (7, 3, 136, "10 21 23 32 00 04 01 02 0f 05 33 11 80 00")],
                       {0: "exit", 1: "forest_world_exit", 2: "exit", 3: "exit", 4: "exit", 5: "exit",
                        7: "forest_greeting", 8: "text", 9: "text"}),
        "vc3_room_29": (3, [(2, 0x203, 200, "07 00 01 29 07 00 02 0b 10 29 0f 09 23 08 47 00 fd")],
                         {0: "exit", 1: "exit", 2: "battle:vc3_dir_38650_1"}),
        "vc6_room_13": (3, [(2, 0x203, 201, "10 1f 1f 11 80 00 09 23 20 47 00 fd")],
                         {0: "exit", 1: "exit", 2: "battle:vc6_dir_7036c_1"}),
        "vf2_room_9": (6, [(0, 0x203, 188, "09 d1 80 10 27 10 11 80 03 0b 80 12 00 11 1c 00 00 1e 02 0c 46 41 06 47 00 fd")],
                        {0: "battle:vf2_dir_5b038_1", 1: "exit", 2: "exit", 3: "service", 5: "chest_grant"}),
        "vg2_room_1": (6, [(0, 0x203, 199, "0b 00 04 00 00 02 0c fd"),
                          (2, 0x10, 0, "30 07 00 03 f0 07 00 05 31 fd")],
                        {0: "text", 1: "delay", 3: "chest_grant", 4: "exit", 5: "exit"}),
        "vc6_room_4": (7, [(4, 8, 0, "16 00 01 fd"), (5, 8, 0, "16 00 02 fd")],
                        {0: "exit", 1: "exit", 2: "exit", 3: "exit", 6: "chest_grant"}),
        "vc3_room_32": (2, [(1, 0x20, 0, "41 96 0a 03 00 00 05 0a 13 02 1c 00 00 03 02 01 00 50 00 56 09 10 20 fd")],
                         {0: "exit", 1: "shared_inventory_edit"}),
        "vg2_room_3": (5, [(0, 3, 106, "10 19 0e 11 80 01 11 00 03 0b 00 12 00 6a"),
                          (3, 3, 27, "0b 00 12 00 1b 1c 00 01 06 02 0c fd")],
                        {0: "recruit_toggle", 1: "story_or", 2: "text", 4: "exit"}),
        "va4_room_0": (14, [(1, 0x403, 255, "41 98 0a 0a 11 00 02 fd"),
                           (7, 0x10, 0, "30 07 80 01 17 07 80 02 fe 26 00 00 31 fd")],
                         {0: "exit", 1: "delay", 2: "exit", 3: "exit",
                          7: "set_camera", 9: "align_hero", 12: "align_hero"}),
        "ve2_room_0": (17, [(3, 0x203, 190, "10 54 0f 11 80 01 4d 03 02 01 4d 02 02 41 96 49 fd a1"),
                           (6, 0x802, 0, "fd")],
                         {0: "scenery_stage", 1: "text", 3: "shared_inventory_edit", 7: "text", 8: "text",
                          9: "exit", 10: "exit", 11: "exit", 12: "exit", 14: "scenery_stage",
                          15: "story_or", 16: "story_or"}),
        "ve2_room_1": (16, [(0, 3, 18, "09 cd 01 10 29 36 11 80 00 11 00 02 30 07 03 01 29"),
                           (7, 0x802, 0, "09 bb 04 29 cd 40 49 6c 49 fe 02 0c 46 0a 05 2f 82 fc")],
                         {0: "exit", 1: "shared_inventory_edit", 2: "text", 3: "party_join", 4: "choice",
                          7: "chest_grant", 8: "story_or", 9: "story_andnot", 10: "fade_in",
                          11: "text", 12: "text", 13: "text", 14: "exit", 15: "exit"}),
        "vg1_room_0": (51, [(11, 1, 125, "41 96 49 fd 9d"),
                           (24, 0x601, 181, "10 27 25 11 80 01 4d 03 0b 01 4d 02 0b"),
                           (27, 0x802, 0, "10 27 25 11 80 01 4d 03 0b 01 4d 02 0b"),
                           (43, 0, 0, "17 80 12 01 08 1c 01 01 03 1c 01 01 04 05 00 02 01 18 2f 82 fb 42 0c 03 fb 09 2f 0d fb fd")],
                         {0: "exit", 4: "scenery_stage", 5: "scenery_stage", 6: "set_camera",
                          7: "choice", 8: "text", 10: "text", 11: "chest_grant", 12: "story_or",
                          13: "text", 14: "text", 15: "chest_grant", 16: "story_or", 17: "text",
                          18: "text", 19: "chest_grant", 20: "story_or", 21: "text", 22: "text",
                          24: "recruit_toggle", 25: "choice", 26: "text", 27: "recruit_toggle",
                          28: "choice", 29: "text", 34: "recruit_toggle", 35: "choice", 36: "text",
                          42: "exit", 43: "sail", **dict.fromkeys(range(44, 50), "exit"), 50: "story_or"}),
        "vaa_room_10": (5, [(4, 3, 110, "06 02 80 02 16 00 02 16 07 00 00 00 03 fc 00 00 65 07 fd")],
                          {0: "exit", 1: "exit", 3: "place_actor", 4: "exit"}),
        "vb5b1_room_10": (2, [(0, 0, 0, "3d 12 03 02 00 02 3d 14 03 00 0c 35 fd"),
                              (1, 0, 0, "3d 12 03 02 00 02 3d 14 29 e9 01 03 fc 11 00 0c 33 fd")],
                            {0: "alternate_dice_exit", 1: "alternate_dice_exit"}),
        "vb5b1_room_9": (14, [(0, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 07 00 31 fd"),
                             (1, 3, 12, "41 19 0a 19 0b 00 12 00 0c 1c 00 00 32")],
                           {0: "place_hero", 1: "dock_transfer"}),
        "vb5b3_room_2": (8, [(3, 0, 0, "03 fc 1a 00 27 09 fd"),
                            (4, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 04 00 07 00 01 17 07 00 02 0a 07 01 01 1f 07 01 02 28 31 fd"),
                            (5, 0, 0, "41 19 0a 19 32 01 00 17 03 08 00 00 05 33"),
                            (6, 3, 17, "fd"), (7, 3, 115, "fd")],
                         {0: "exit", 1: "exit", 2: "exit", 3: "council_walk_exit",
                          4: "council_initializer", 5: "council_transfer"}),
        "vz1_room_0": (6, [(0, 3, 8, "fd"), (1, 3, 2, "fd"), (2, 0x603, 180, "fd"),
                           (3, 16, 0, "30 3a 80 07 02 01 1b"),
                           (4, 0, 0, "0a 32 32 00 04 01 02 28 05"),
                           (5, 0, 0, "0a 32 32 02 04 01 0a 14 05")],
                       {4: "vz1_delay_only", 5: "vz1_delay_only"}),
        "vb5a1_room_0": (51, [(5, 0, 0, "11 80 00 0b 00 12 00 2e"),
                             (11, 3, 85, "0b 04 12 00 55 1c"),
                             (14, 16, 0, "30 07 06 01 23 07 06 02 10"),
                             (15, 7, 12, "10 23 0d 11 80 02 11 06 00"),
                             (50, 0, 0, "17 80 12 01 08 1c 01 01 10")],
                         dict.fromkeys((*range(4), 5, *range(7, 12), 13, *range(15, 19), *range(20, 51)), "toran_welcome_hall")),
        "vb5a2_room_0": (52, [
            (2, 16, 0, "30 07 00 01 2b 07 00 02 1f 31 fd"),
            (19, 0, 0, "41 50 0a 0a 0b 05"),
            (31, 3, 17, "09 e6 04 10 35 15 11 80 00"),
            (40, 16, 0, "30 07 08 01 fe 07 08 02 fe"),
        ], dict.fromkeys((0, 1, 3, 4, 6, 7, *range(8, 18), 19, 20, *range(23, 30),
                         31, 32, 39, *range(40, 51)), "toran_founding_council")),
        "va1_room_0": (55, [(0, 0, 0, "03 ff fd"), (1, 0, 0, "41 06 03 11 17 1c fd"),
                            (3, 0, 0, "11 80 00 0e 0a 02 41 53 03 01 17 2c fd"),
                            (4, 0, 0, "42 07 11 80 00 0e 0a 02 03 03 17 2c fd"),
                            (37, 3, 35, "10 3f 1b 11 80 00 11 07 02"),
                            (39, 3, 114, "10 65 65 07 09 01 65 07 09 02 65"),
                            (41, 16, 0, "30 09 05 40"), (43, 0, 0, "10 65 4f 11 80 02"),
                            (44, 0, 0, "07 03 01 63 07 03 02 50")],
                        dict.fromkeys((*range(45), 54), "gregminster_opening")),
        "va1_room_3": (18, [(0, 0, 0, "03 00 49 51 fd"), (1, 0, 0, "41 75 03 04 2b 14 fd"),
                            (5, 3, 46, "32 80 00 04 05 33 17 00 12 01 2e"),
                            (16, 3, 35, "10 17 29 07 01 01 17 07 01 02 39"),
                            (17, 16, 0, "30 41 06 07 00 01 1e 07 00 02 22 07 00 00 00 31 fd")],
                        {0: "exit", 1: "exit", **dict.fromkeys((2, 3, 4), "gregminster_inn_menu"),
                         5: "gregminster_inn_overnight", **dict.fromkeys(range(7, 16), "gregminster_inn_reply"),
                         16: "gregminster_inn_departure"}),
        "vc5_room_0": (11, [(4, 16, 0, "30 11 80 00 26 04 00 41 07 41 37 31 fd"),
                            (5, 0, 0, "0a 1e 08 02 1c 10 17 20 3b 04 08 02 04 24"),
                            (6, 2, 0, "46 43 07 ff fd"),
                            (7, 3, 58, "0b 00 12 00 3a 1c 00 01 00 02 0c")],
                        {**dict.fromkeys(range(4), "forest_map_exit"), 5: "forest_map_scene",
                         6: "forest_map_save", 7: "forest_map_recruit"}),
        "vb5b1_room_1": (9, [(0, 0, 0, "03 00 08 12 fd"), (1, 0, 0, "03 03 2c 0f fd"),
                             (7, 3, 100, "41 20 29 2d 08 fd"), (8, 1, 100, "0b 05 12 00 64")],
                         {0: "exit", 1: "exit", **dict.fromkeys(range(2, 7), "text"), 7: "castle_gate_reset"}),
        "vb5bg_room_3": (10, [(0, 0, 0, "03 00 05 21 fd"),
                             (8, 16, 0, "30 3a 80 26 04 00 3a 00 3a 01 3a 02"),
                             (9, 0, 0, "41 19 0a 19 0a 0f 4d 00 05 4d 02 05")],
                         {0: "exit", 1: "text", 2: "text", 3: "text", 9: "late_toran_departure"}),
        "vb5bg_room_2": (27, [(16, 16, 0, "30 07 80 01 0a 07 80 02 fa 26 00 11"),
                             (18, 0, 0, "41 19 0a 19 32 06 02 10 03 0e 05"),
                             (25, 16, 0, "30 07 08 01 2d 07 08 02 20 31 fd")],
                         {0: "exit", **dict.fromkeys(range(1, 9), "text"), 9: "toran_muster_teleport",
                          10: "scenery_stage", 11: "scenery_stage", 13: "scenery_stage", 15: "place_hero",
                          18: "toran_muster_exit", 20: "toran_muster_exit", 22: "toran_muster_recruit",
                          25: "toran_muster_init", 26: "text"}),
        "vb5cg_room_2": (27, [(16, 16, 0, "30 07 80 01 0a 07 80 02 fa 26 00 11"),
                             (18, 0, 0, "41 19 0a 19 32 06 02 10 03 0e 05"),
                             (25, 16, 0, "30 07 08 01 2d 07 08 02 20 31 fd")],
                         {0: "exit", **dict.fromkeys(range(1, 9), "text"), 9: "toran_muster_teleport",
                          11: "scenery_stage", 12: "scenery_stage", 14: "scenery_stage", 15: "place_hero",
                          18: "toran_muster_exit", 20: "toran_muster_exit", 22: "toran_muster_recruit",
                          25: "toran_muster_init", 26: "text"}),
        "vb5cg_room_3": (11, [(3, 0, 0, "03 00 05 21 fd"),
                             (9, 16, 0, "30 3a 80 26 04 00 3a 00 3a 01 3a 02"),
                             (10, 0, 0, "41 19 0a 19 0a 0f 4d 00 05 4d 02 05")],
                         {0: "text", 1: "text", 2: "text", 3: "exit", 10: "late_toran_departure"}),
        "vb5c3_room_2": (6, [(1, 0, 0, "03 fc 12 00 27 09 fd"),
                            (2, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 04 00 07 00 01 17 07 00 02 0a 07 01 01 1f 07 01 02 28 31 fd"),
                            (3, 0, 0, "41 19 0a 19 32 01 00 17 03 08 00 00 05 33"),
                            (4, 7, 17, "fd"), (5, 3, 115, "fd")],
                         {0: "exit", 1: "council_walk_exit", 2: "council_initializer", 3: "council_transfer"}),
        "vb5c4_room_8": (28, [(0, 3, 27, "41 06 0a 0a 41 fa 0a 10 41 48"),
                             (1, 16, 0, "30 07 80 01 3c 07 80 02 08 11 80 02 26 28 00"),
                             (6, 0, 0, "20 ff 0a 0f 2a 41 56 07 0e 01 3c 07 0e 02 0e"),
                             (7, 0, 0, "17 0e 12 01 76 1c 01 0c 23"),
                             (8, 0, 0, "17 0e 12 01 76 1c 01 0c 2f")],
                         {0: "ceremony_choice", 1: "place_hero", **dict.fromkeys(range(2, 7), "text"),
                          7: "ceremony_dock", 8: "ceremony_dock", 26: "exit", 27: "exit"}),
        "vb5cc_room_3": (10, [(0, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 01 0a 31 fd"),
                             (1, 3, 12, "41 19 0a 19 0b 00 12 00 0c 1c 00 01 32")],
                           {0: "place_hero", 1: "dock_transfer"}),
        "vi1_room_3": (12, [(0, 3, 132, "09 d3 20 10 13 22 11 80 00 11 00 02"),
                           (5, 3, 132, "09 d3 80 0b 05 1c 00 00 24 02 0c 46"),
                           (9, 16, 0, "30 26 00 00 07 80 01 fe 07 80 02 fe"),
                           (11, 0, 0, "03 fc 01 00 33 0d fd")],
                         {0: "exit", 4: "text", 5: "hall_exit", 8: "chest_grant",
                          10: "exit", 11: "hall_exit"}),
        "ve2_room_22": (11, [(0, 3, 35, "41 69 09 cd 04 42 12 10 17 2e 11 80 00"),
                             (4, 0, 0, "09 cd 10 42 11 42 10 10 13 2a 10 13 2a"),
                             (9, 16, 0, "30 0f 00 0f 01 40 fe 02 16 24 31 fd")],
                           {0: "village_departure", 4: "village_return", 5: "exit", 6: "exit",
                            7: "scenery_stage", 8: "scenery_stage", 10: "actor_transition"}),
        "vi2_room_0": (17, [(0, 3, 122, "41 59 09 d5 01 10 25 44 11 80 03"),
                           (1, 3, 35, "09 d5 02 10 17 2d 11 80 02"),
                           (10, 16, 0, "30 40 fe 00 16 1a 31 fd")],
                         {0: "late_village_arrival", 1: "late_village_choice", 11: "chest_grant",
                          12: "align_hero", 13: "exit", 14: "exit", 15: "exit", 16: "exit"}),
        "vs1_room_6": (8, [(0, 3, 10, "09 d6 04 10 13 2d 11 80 02 08 02 03 3b"),
                           (2, 0x203, 184, "09 d6 80 10 13 22 11 80 02 0b 80")],
                         {0: "castle_staging", 2: "battle:vs1_dir_69554_1", 3: "scenery_stage",
                          4: "scenery_stage", 5: "chest_grant", 6: "exit", 7: "exit"}),
        "vs1_room_1": (4, [(3, 16, 0, "42 18 fd")], {0: "ending_passage", 1: "ending_passage", 2: "exit"}),
        "vb5_room_19": (5, [(1, 0, 0, "41 06 03 fc 06 04 0a 0b fd"),
                           (2, 16, 0, "30 41 35 31 fd"), (3, 32, 0, "09 b0 02 41 74 49 91"),
                           (4, 32, 0, "09 b0 04 41 74 49 40")],
                         {0: "exit", 1: "exit", 3: "chest_grant", 4: "chest_grant"}),
        "vb7_room_4": (13, [(3, 16, 0, "30 41 2a 31 fd"),
                           (4, 3, 27, "0a 0a 32 00 04 01 00 07 01 03 05 33")],
                         {0: "exit", 1: "exit", 2: "exit", 4: "castle_founding"}),
        "ve3_room_4": (6, [(2, 16, 0, "3d 1b 0a 0e fd")], {0: "exit", 1: "exit"}),
        "ve3_room_10": (5, [(4, 16, 0, "30 09 dd 10 3d 1b 0a 0d 31 fd")], {0: "exit", 1: "exit"}),
        "ve3_room_21": (4, [(3, 16, 0, "30 09 dd 20 3d 1b 0a 0e 31 fd")], {0: "exit", 1: "exit"}),
        "vh1_room_6": (8, [(0, 0, 0, "32 80 06 00 06 01 06 00 04 01 00 01 05 33 03 09"),
                           (6, 0, 0, "10 2a 2c 11 80 03 3b 03 08 0f 17"),
                           (7, 16, 0, "30 40 fe 0f 15 2c 31 fd")],
                         {**dict.fromkeys(range(6), "gallery_exit"), 6: "story_or"}),
        "vz3_room_0": (18, [(9, 16, 0, "09 2b 01 fd")],
                         {0: "world_transition", 1: "world_transition", **dict.fromkeys(range(2, 9), "exit"),
                          9: "entrance_story_init", **dict.fromkeys(range(10, 18), "text")}),
        "va8_room_0": (6, [(2, 0, 0, "10 16 15 11 80 02 3b 05 08 02 01 23 6d"),
                           (3, 16, 0, "30 42 11 31 fd"), (4, 16, 0, "09 2b 10 fd")],
                         {0: "exit", 1: "world_transition", 2: "story_or", 3: "story_or",
                          4: "entrance_story_init", 5: "chest_grant"}),
        "vz2_room_0": (23, [(6, 0, 0, "00 00 0a 0a 0a 01 04 00 09 02 01 00 fd"),
                           (11, 16, 0, "09 2a 80 fd"), (18, 2, 255, "0b 80 04 00 03 02 0c 46 0a 05")],
                         {**dict.fromkeys(range(3), "world_transition"), **dict.fromkeys((3, 4, 5, 7, 8, 9, 10), "exit"),
                          6: "align_hero", 11: "entrance_story_init", **dict.fromkeys(range(12, 23), "text")}),
        "vz5_room_0": (7, [(4, 16, 0, "09 2b 02 fd")],
                         {0: "world_transition", **dict.fromkeys(range(1, 4), "exit"), 4: "entrance_story_init",
                          5: "text", 6: "text"}),
        "vs1_room_2": (14, [(0, 3, 10, "41 56 09 d6 08 17 01 12 01 0a 1c"),
                           (1, 1, 10, "41 4c 09 d6 20 11 40 02"),
                           (9, 16, 0, "42 18 fd")],
                         {0: "castle_battle", 1: "align_hero", 4: "scenery_stage", 5: "scenery_stage",
                          6: "scenery_stage", 10: "align_hero", 11: "chest_grant", 12: "exit", 13: "exit"}),
        "va9_room_0": (10, [(0, 3, 19, "09 d2 01 09 d2 02 3d 0b 01 80 00"),
                           (3, 3, 112, "09 d2 08 42 13 10 17 25 0b 80"),
                           (8, 0, 0, "29 d2 01 3d 0c 80 02 3d 0b 00 80 00 03 01 fe fe fd")],
                         {0: "tigerwolf_entry", 1: "tigerwolf_entry", 3: "tigerwolf_flight",
                          8: "tigerwolf_door", 9: "set_camera"}),
        "va9_room_1": (7, [(0, 3, 19, "09 d2 01 3d 0b 01 80 00 30"),
                          (2, 3, 111, "09 d2 04 10 20 17 11 80 01"),
                          (4, 0, 0, "29 d2 01 3d 0c 80 00 3d 0b 00 80 00 03 00 17 34 fd")],
                        {0: "tigerwolf_entry", 1: "set_camera", 2: "align_hero", 3: "tigerwolf_reply",
                         4: "tigerwolf_door", 5: "align_hero", 6: "align_hero"}),
        "vf1_room_8": (17, [(0, 3, 19, "30 07 80 01 ff 07 80 02 ff 31 3b 03 08 15"),
                           (4, 3, 7, "41 68 09 cf 10 32 80 01 0c"),
                           (13, 16, 0, "30 0f 00 40 fe 0d 1f 22")],
                         {0: "seek_rescue", 4: "seek_farewell", 5: "text", 7: "text", 8: "text",
                          10: "seek_scenery", 11: "seek_scenery", 12: "seek_scenery",
                          14: "exit", 15: "exit", 16: "exit"}),
        "vf1_room_10": (6, [(2, 0, 0, "03 fb 05 53 2d fd"), (5, 16, 0, "30 42 11 31 fd")],
                          {0: "exit", 1: "exit", **dict.fromkeys(range(2, 5), "seek_world_exit"), 5: "story_or"}),
        "vf4_room_0": (10, [(0, 0x403, 108, "09 d1 02 10 1e 2b 10 1a 2b"),
                           (9, 0, 0, "03 fa 05 01 0a 1c 06 fd")],
                         {0: "dragon_grass", 9: "dragon_grass"}),
        "ve4_room_0": (28, [(0, 3, 35, "09 ca 01 10 2f 0b"),
                           (5, 3, 35, "09 ca 02 10 2b 1e 10 2b 26"),
                           (25, 0x10, 0, "30 40 fe 00 2a 0b 0f 01 31 fd"),
                           (26, 0x10, 0, "30 40 fe 01 2a 0b 0f 00 31 fd")],
                         {0: "lorimar_gate", 5: "branch_choice", 6: "choice", 7: "choice", 8: "story_or",
                          16: "recruit_toggle", 17: "text", **dict.fromkeys(range(19, 25), "exit"),
                          25: "scenery_stage", 26: "scenery_stage", 27: "story_or"}),
        "ve1_room_0": (55, [(5, 3, 121, "41 4e 09 cb 40 32 80 01"),
                           (42, 1, 103, "0b 27 12 00 67 1c 00 03 0b 02 0c 09 a2 20 41 06 24 47 ff 0b fd")],
                         {0: "exit", 5: "kirov_battle", 6: "exit", 17: "story_or", 18: "story_or",
                          **dict.fromkeys(range(19, 27), "text"), **dict.fromkeys(range(37, 41), "text"), 43: "text",
                          41: "recruit_toggle", 42: "kirov_cups", 44: "world_transition",
                          **dict.fromkeys(range(45, 49), "exit"), 49: "story_or", 50: "exit", 54: "story_or"}),
        "ve6_room_0": (33, [(0, 3, 140, "09 ce 01 42 16 10 34 11"),
                           (22, 1, 140, "41 53 09 ce 04 10 27 0d"),
                           (29, 0x10, 0, "30 09 dd 08 3d 1b 0a 0c 31 fd")],
                         {0: "warriors_hix", **dict.fromkeys(range(2, 18), "text"), 19: "story_or",
                          20: "text", 21: "text", 22: "warriors_tengaar", 24: "warriors_world",
                          25: "exit", 31: "story_or"}),
        "va1_room_1": (45, [(8, 3, 6, "32 01 02 02 00 00 05 33"),
                           (27, 0x10, 0, "30 07 04 01 03 07 04 02 25"),
                           (32, 0, 0, "0a 0a 17 04 12 01 6c 1c")],
                         {**dict.fromkeys(range(3), "exit"), 3: "place_actor", 4: "choice", 6: "choice",
                          **dict.fromkeys((5, 7, 9, 11, 14, 15, 16, 17, 18, 23, 26), "text"),
                          8: "manor_rune", 10: "story_or", 13: "story_or", 25: "story_or",
                          **dict.fromkeys(range(19, 23), "party_join"), 24: "exit", 27: "actor_transition",
                          28: "exit", 29: "place_actor", 30: "story_andnot", 32: "place_actor", 33: "exit"}),
        "va1_room_7": (12, [(5, 3, 10, "0b 00 12 00 0a 04 00 02 02 0c 46 11 02 03"),
                           (7, 3, 10, "0b 00 12 00 0a 04 00 00 02 0c 16 05 02 fd")],
                         {0: "exit", **dict.fromkeys((1, 2, 3, 4, 6, 8, 9, 10, 11), "text"),
                          5: "sonya_reply", 7: "sonya_reply"}),
        "va1_room_5": (5, [(0, 0, 0, "41 2c 41 75 03 04 03 22"),
                           (2, 0, 0, "11 01 03 17 01 12 01 02 1c 01 04 04")],
                         {0: "exit", 1: "story_or", 2: "inn_hall_reply", 3: "text", 4: "text"}),
        "va1_room_16": (5, [(2, 3, 108, "0b 02 12 00 6c 1c 00 02 22 02 0c 17 03")],
                          {2: "manor_departure"}),
        "va4_room_11": (4, [(2, 16, 0, "30 07 80 01 17 07 80 02 45 11 80 00 26 04 04 31 fd"),
                           (3, 0, 0, "0a 0a 0a 08 08 02 66 0b 00 12 00 76")],
                         {0: "exit", 1: "text", 2: "astral_init", 3: "astral_reward"}),
        "vz3_room_3": (4, [(1, 3, 136, "10 32 11 11 80 00 11 00 02 3b 02 08 0f"),
                          (2, 3, 136, "0b 00 04 00 30 02 0c fd"), (3, 3, 136, "0b 00 04 00 0d 02 0c fd")],
                       {0: "exit", 1: "krin_departure", 2: "krin_reply", 3: "krin_reply"}),
        "vc4_room_1": (16, [(1, 0, 0, "11 80 00 0e 0a 02 03 02 17 1a fd"),
                           (9, 3, 36, "30 07 00 01 1f 07 00 02 1f 07 01 01 1f")],
                       {0: "exit", **dict.fromkeys(range(1, 9), "pannu_door"), 9: "pannu_story",
                        **dict.fromkeys(range(13, 16), "text")}),
        "vc4_room_9": (9, [(2, 3, 9, "10 17 16 3b 03 08 02 04 36"),
                          (3, 3, 9, "0b 00 12 00 09 04 00 11 02 0c fd"),
                          (4, 3, 138, "10 17 0e 11 80 00 11 01 02 32 00 01 03 03")],
                       {0: "exit", 1: "exit", 2: "pannu_story", 3: "pannu_reply", 4: "pannu_departure",
                        **dict.fromkeys(range(5, 9), "text")}),
        "vd5_room_0": (11, [(0, 3, 122, "11 80 00 32 00 01 02 05 32 01 03 02 05 33"),
                            (9, 0, 0, "41 34 11 80 00 42 16 0e 0a 05 03 01 2f 5a fd")],
                         {0: "soniere_warning", 1: "soniere_warning", **dict.fromkeys(range(2, 6), "text"),
                          **dict.fromkeys(range(6, 9), "world_transition"), 9: "soniere_entrance", 10: "story_or"}),
        "ve2_room_23": (3, [(0, 0, 0, "41 69 09 cd 08 11 80 00 3b 03 08 23 01 36"),
                            (1, 0, 0, "41 69 09 cd 08 11 80 00 3b 03 08 23 01 36"),
                            (2, 0, 0, "03 16 17 24 fd")],
                         {0: "kalekka_watch", 1: "kalekka_watch", 2: "exit"}),
        "vh1_room_0": (19, [(4, 16, 0, "30 09 2a 08 31 fd"),
                            (5, 3, 122, "10 1f 14 0b 00 1c 00 00 01 02 0c 07 0d 01"),
                            (7, 3, 124, "10 1f 1e 0b 02 1c 00 00 00 02 0c 32 80 06")],
                         {0: "world_transition", 1: "world_transition", 2: "world_transition", 3: "exit",
                          4: "story_or", 5: "shasarazade_entry", 7: "shasarazade_watch"}),
        "vb1_room_0": (17, [(0, 0, 0, "09 27 01 03 fe 56 0e fd"),
                            (7, 0, 0, "10 30 26 11 80 02 3b 04 08 02 01 23"),
                            (12, 3, 27, "10 2a 29 11 80 00 11 04 02 3b 04 08 02 01"),
                            (13, 3, 27, "10 2a 29 11 80 00 11 04 02 3b 04 08 02 01")],
                         {0: "seika_world", **dict.fromkeys(range(1, 7), "exit"), 7: "seika_entrance", 8: "text",
                          12: "seika_reunion", 13: "seika_reunion", 14: "seika_reply", 15: "text", 16: "text"}),
        "vb3_room_0": (21, [(4, 0, 0, "41 59 11 80 00 0e 0a 02 03 05 2d 26 fd"),
                            (6, 0, 0, "09 27 04 09 2f 80 03 ff fd"),
                            (15, 3, 15, "10 1f 2d 11 80 00 11 03 02 0b 03 12 00 0f")],
                         {**dict.fromkeys((0, 1, 2, 3, 4, 5, 7, 16, 17), "exit"), 6: "kouan_world",
                          8: "align_hero", 9: "align_hero", 12: "story_or", 13: "text", 14: "text", 15: "kouan_krin",
                          18: "story_or", 19: "text", 20: "text"}),
        "vaad_room_0": (38, [(0, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 06 0e 31 fd"),
                             (2, 0, 0, "0a 0a 48 40 41 f2 2a 2b"),
                             (3, 0, 0, "41 f2 2a 3a 09 3a 0a"),
                             (4, 3, 141, "45 00 45 01 45 02")],
                          {0: "palace_war_init", 1: "palace_war_foyer", 2: "palace_war_foyer",
                           3: "palace_war", 4: "palace_recruit_debug"}),
        "vac_room_0": (21, [(1, 0, 0, "41 18 41 07 03 11 17 1c fd"),
                            (2, 0, 0, "41 06 03 11 17 1c fd"),
                            (14, 16, 0, "30 07 80 01 65 07 80 02 78 07 00 01 67"),
                            (15, 0, 0, "09 2a 40 32 80 00 14 05 32 00 00 14 05")],
                         {0: "world_transition", **dict.fromkeys((1, 2, 5, 6, 7, 8, 10, 11, 12), "exit"),
                          **dict.fromkeys((3, 4, 9, 13), "align_hero"), 14: "gregminster_muster_init",
                          15: "gregminster_muster", 16: "story_or"}),
        "vd1_room_0": (43, [(0, 3, 50, "41 57 09 c3 10 11 00 01"),
                            (2, 3, 98, "0b 02 12 00 62 1c 00 03 06 02 0c"),
                            (14, 16, 0, "30 3a 02 3a 03 3a 04 3a 05 3a 06 31 fd"),
                            (23, 0, 0, "11 80 03 21 03 02 fd"), (42, 16, 0, "30 09 28 10 31 fd")],
                         {**dict.fromkeys((1, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13), "text"), 2: "milich_choice",
                          12: "milich_reply", 15: "world_transition", 16: "world_transition",
                          **dict.fromkeys(range(17, 23), "exit"),
                          **dict.fromkeys((*range(23, 30), *range(33, 42)), "milich_camera"), 30: "story_or", 42: "story_or"}),
        "vaad_room_1": (22, [
            (0, 16, 0, "30 07 03 01 16 07 03 02 12"),
            (1, 0, 0, "32 03 02 0e 05 33 0b 03"),
            (2, 0, 0, "0b 04 12 00 76 1c 00 00 08"),
            (3, 16, 0, "30 07 06 01 16 07 06 02 0d"),
            (4, 0, 0, "0b 06 12 00 7a 1c 00 00 10"),
            (5, 0, 0, "0a 0a 0b 02 12 00 17"),
            (6, 0, 0, "0a 0a 17 09 12 01 9d"),
        ], {0: "palace_debrief_init", 1: "palace_debrief", 2: "palace_debrief",
            3: "palace_debrief_init", 4: "palace_debrief", 5: "palace_debrief", 6: "palace_debrief"}),
        "va3_room_2": (29, [(1, 2, 0, "41 a4 0a 0a 40 fe 29 35 05 10 38 08 03 01 25 09 fd"),
                           (2, 2, 0, "41 a4 0a 0a 40 fe 29 35 05 10 38 08 41 61 03 01 25 09 fd"),
                           (4, 0x10, 0, "30 07 0a 01 24 07 0a 02 1e 3a 00 31 fd"),
                           (5, 0, 0, "41 59 10 1f 1e 11 80 01 3b 05 08 02 01 23 6d"),
                           (7, 0x10, 0, "30 11 80 02 34 03 02 00 1c 22 01 00 1f 25 23 00 22 22 31 fd"),
                           (9, 8, 0, "10 35 0a 11 80 00 0a 0a 41 a4"),
                           (11, 2, 0, "17 00 1c 01 00 03 02 18 0a 0a"),
                           (15, 3, 8, "11 01 02 0b 01 12 00 02")],
                       {0: "exit", 1: "keyaki_clock", 2: "keyaki_clock", 3: "exit", 4: "keyaki_init", 5: "keyaki_scene",
                        6: "story_andnot", 8: "keyaki_scene", 9: "keyaki_clock", 10: "keyaki_closed",
                        11: "keyaki_night", 12: "keyaki_stay", 15: "keyaki_track", 24: "text",
                        26: "keyaki_closed", 27: "keyaki_closed", 28: "keyaki_stay"}),
        "va3_room_0": (20, [(3, 0, 0, "11 80 00 0e 0a 02 41 59 03 02 1f 28"),
                           (11, 0, 0, "10 2f 52 3b 04 08 02 01 23")],
                         {0: "world_transition", 1: "world_transition", **dict.fromkeys(range(2, 11), "delayed_exit"),
                          11: "bandit_intro", **dict.fromkeys(range(12, 20), "text")}),
        "vf3_room_2": (27, [(1, 3, 77, "09 d0 02 10 12 16 10 17 16 11 80 00 3d 03 07"),
                           (9, 3, 19, "41 53 09 d0 20 20 1d 45 ff 1d"),
                           (22, 0x802, 0, "09 bb 10 29 dc 80 49 6d 49 fe")],
                         {0: "text", **dict.fromkeys(range(1, 5), "fortress_search"),
                          5: "exit", 6: "text", 8: "text", 9: "exit", 13: "advance_character",
                          14: "text", 15: "text", 20: "place_hero", 21: "chest_grant", 22: "chest_grant",
                          23: "story_or", 24: "story_andnot", 25: "exit", 26: "exit"}),
        "ve3_room_23": (17, [(0, 3, 121, "09 ce 02 10 27 2d 3b 04 08 01 23 3f"),
                            (1, 1, 121, "09 ce 10 3b 04 08 01 23 3f 36"),
                            (13, 16, 0, "3d 1b 0a 0e fd"),
                            (14, 0x802, 0, "41 28 10 26 26 11 80 02")],
                          {0: "battle:ve3_dir_8ddac_1", 1: "castle_rescue_reply", 10: "castle_rescue_recruit",
                           12: "place_hero", 14: "align_hero", 15: "chest_grant", 16: "exit"}),
        "vd4_room_0": (9, [(0, 3, 7, "09 c2 01 10 1b 12 11 00 01 11 80 03"),
                          (6, 0, 0, "17 80 12 01 08 1c 01 01 03"),
                          (8, 16, 0, "30 09 2a 20 31 fd")],
                        {0: "hermitage_recap", 4: "world_transition", 5: "world_transition",
                         6: "hermitage_boat", 7: "exit", 8: "story_or"}),
        "vb4_room_0": (30, [(0, 3, 35, "09 c6 04 11 00 01 0b 00 12 00 23"),
                           (1, 1, 35, "09 c6 08 0b 00 12 00 23 1c 00 00 05"),
                           (24, 0, 0, "11 80 03 21 00 01 fd")],
                         {0: "scouting_battle", 1: "scouting_party", 4: "choice", 5: "story_andnot",
                          8: "align_hero", 10: "party_join", 11: "text", 12: "advance_character", 13: "choice",
                          14: "place_hero", 16: "story_or", **dict.fromkeys(range(18, 24), "exit"),
                          24: "camera_push", 25: "camera_push", 27: "camera_push", 28: "camera_push"}),
        "vd5_room_1": (17, [(0, 3, 28, "09 c4 04 10 09 3d 11 80 00"),
                           (13, 0, 0, "09 c4 08 10 0d 3a 11 80 01 40 fe 01"),
                           (14, 0, 0, "29 c4 08 10 0a 3a 10 0d 3a 11 80 01 40 fe 00")],
                        {0: "soniere_escape", 7: "service", 8: "service", 9: "chest_grant", 10: "chest_grant",
                         11: "exit", 12: "exit", 13: "soniere_gate", 14: "soniere_gate",
                         15: "scenery_stage", 16: "scenery_stage"}),
        "vd6_room_0": (28, [(0, 3, 28, "09 c5 01 10 18 34 10 27 34 11 80 02"),
                           (1, 1, 28, "09 c5 01 10 36 34 10 27 34 11 80 02")],
                         {0: "qlon_release", 1: "qlon_release", 11: "text", 12: "story_or", 13: "text",
                          16: "place_hero", 17: "qlon_exit", 18: "qlon_exit", 19: "scenery_stage",
                          20: "story_or", **dict.fromkeys(range(21, 27), "exit"), 27: "story_or"}),
        "vg3_room_0": (9, [(0, 3, 40, "09 c7 04 0b 00 12 00 28"),
                          (1, 3, 78, "09 c7 08 0b 01 12 00 4e"),
                          (3, 16, 0, "30 11 00 00 11 01 00 31 fd")],
                        {0: "moravia_recruit", 1: "moravia_recruit", 2: "moravia_gate", 4: "exit",
                         5: "world_transition", 6: "world_transition", 7: "world_transition", 8: "story_or"}),
        "vi1_room_0": (28, [(0, 3, 8, "09 d3 01 07 80 01 fe 07 80 02 fe"),
                           (4, 1, 108, "09 d3 04 32 03 04"),
                           (5, 1, 108, "09 d3 08 10 16 37 11 80 02"),
                           (20, 16, 0, "30 07 03 01 2b 07 03 02 1e")],
                         {0: "siege_arrival", 3: "align_hero", 4: "place_actor", 5: "siege_reload",
                          6: "text", 7: "text", 8: "exit", 12: "text", 13: "text", 14: "text",
                          18: "set_camera", 19: "scenery_stage", 20: "siege_stage", 21: "chest_grant",
                          22: "align_hero", 23: "exit", 24: "align_hero", 25: "exit", 26: "align_hero", 27: "exit"}),
        "vaa_room_0": (27, [(11, 3, 19, "17 04 12 01 13 1c 01 02 4c 02 18 46")],
                        {**dict.fromkeys(range(9), "text"), 9: "align_hero", 10: "palace_flight",
                         11: "palace_flight", 12: "text", 13: "delay", 14: "exit", 15: "exit",
                         16: "exit", 21: "story_or", 23: "place_hero", 25: "story_or"}),
        "vb2_room_0": (36, [(21, 3, 32, "0b 03 12 00 20 1c 00 00 26 02 0c 46 32 03 02 05 01 00 05"),
                           (24, 0x10, 0, "30 42 00 29 18 10 31 fd")],
                        {**dict.fromkeys(range(8), "exit"), 8: "board_menu",
                         **dict.fromkeys(range(9, 12), "scenery_stage"), **dict.fromkeys(range(12, 21), "text"),
                         21: "board_tracks", 22: "exit", 23: "text", **dict.fromkeys(range(25, 31), "text"),
                         31: "party_join", 32: "text", 33: "story_or", 34: "text", 35: "text"}),
        "vb5_room_0": (8, [(0, 0, 0, "03 01 18 4c fd"),
                          (2, 3, 32, "09 0c 20 10 11 1b 3b 05 08 02 01 23 03 36 33")],
                        {1: "exit", 2: "advance_character", 3: "exit", 5: "chest_grant"}),
        "vad_room_5": (16, [(2, 0, 0, "10 07 10 10 1d 13 07 09 01 1d 07 09 02 13 4d 03 09 00"),
                           (3, 3, 122, "32 00 04 04 03 1b 02 00 05 33 09 1a 80 47 00 fd")],
                        {0: "exit", 1: "exit", 2: "capital_return", **dict.fromkeys(range(3, 6), "capital_battle")}),
        **{f"{area}_room_3": (4, [
            (i, 7, 136, f"0b 00 04 00 {8 - i:02x} 02 0c 46 0a 05 09 2f 20 "
                        f"{request}49 {0x94 + i:02x} 49 {message} 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd")
            for i in (1, 2)],
            {0: "exit", 1: "crystal_gift", 2: "crystal_gift", 3: "text"})
           for area, request, message in [("va5", "", "fe"), ("vz5", "41 74 ", "ff")]},
        "vb3_room_7": (8, [
            *((i, 0, 0, "10 0f 18 3b 04 08 02 01 23 34 ff 30") for i in (3, 4, 5)),
            (6, 0, 0, "29 0e 80 fd"), (7, 0, 0, "29 0e 40 fd")],
            {0: "exit", 1: "exit", 2: "exit", 3: "kouan_storehouse", 4: "kouan_storehouse",
             5: "kouan_storehouse", 6: "story_andnot", 7: "story_andnot"}),
        "vb3_room_17": (12, [
            (2, 0x20, 0, "09 ad 20 41 74 49 8f 49 ff 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd"),
            *((8 + index, 0, 0, f"51 {index:02x} {direction:02x} 33 41 db 2a 03 0d 18 21 fd")
              for index, direction in enumerate((2, 1, 3, 1)))],
            {0: "exit", 1: "exit", 2: "local_chest", **dict.fromkeys(range(8, 12), "vector_exit")}),
        "vb3_room_30": (3, [(1, 2, 0, "10 13 12 11 80 00 0f 0c"),
                            (2, 16, 0, "30 0f 0c 31 fd")],
                       {0: "exit", 1: "kirinji_reward", 2: "kirinji_stage"}),
        "vf2_room_1": (6, [
            (0, 0x20, 0, "09 b5 02 41 74 49 14 49 ff 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd"),
            (2, 2, 0, "09 d2 10 fd")],
            {0: "local_chest", 2: "chest_story_prop", 4: "exit", 5: "exit"}),
        "vb8_room_1": (10, [(1, 3, 11, "0b 00 12 00 0b 1c 00 00 09 02 0c"),
                           (3, 3, 11, "10 17 18 11 80 00 3b 03 08 20 26 36 33")],
                       {0: "exit", 1: "challenge_result", 2: "story_andnot", 3: "guarded_challenge",
                        **dict.fromkeys(range(4, 10), "text")}),
        "vg1_room_5": (11, [(1, 2, 0, "17 80 04 01 04 02 18 46"),
                           (5, 1, 125, "41 96 49 fd a0 00 00 06 0b 10 01"),
                           (8, 3, 84, "0b 02 12 00 54 1c 00 02 1f 02 0c 09 a3 80"),
                           (9, 1, 84, "0b 02 12 00 54 1c 00 02 1e 02 0c 09 a3 20 41 06 24 47 ff 0f fd")],
                       {**dict.fromkeys(range(1, 4), "guarded_inn"), 4: "text", 5: "guarded_trade", 6: "story_or",
                        7: "text", 8: "guarded_inn_recruit", 9: "guarded_card_game", 10: "exit"}),
        "vc1_room_8": (3, [(2, 3, 14, "10 10 19 07 00 01 18 07 00 02 08 32")],
                       {0: "exit", 1: "exit", 2: "ordinary_cast_scene"}),
        "vz3_room_9": (6, [(1, 7, 125, "10 17 12 32 00 04 04 00 05 01 07 02 00 05")],
                       {0: "exit", 1: "ordinary_cast_scene", **dict.fromkeys(range(2, 6), "ordinary_cast_reply")}),
        "vd1_room_5": (2, [
            (0, 3, 34, "09 c3 08 10 17 15 11 80 00 11 00 02 3b 04 08 23 11 02 36 33"),
            (1, 0, 0, "11 80 02 0e 0a 05 03 00 41 16 fd")],
            {0: "recruit_cast_conversation", 1: "recruit_cast_exit"}),
        "vg1_room_6": (3, [
            (0, 3, 24, "41 53 09 c8 01 10 17 19 11 80 00 11 00 02 3b 02 08 20 36 33"),
            (1, 3, 102, "0b 01 12 00 66 1c 00 02 1d 02 0c 0a 0a 41 96")],
            {0: "recruit_cast_conversation", 1: "recruit_cast_join", 2: "exit"}),
        "vd1_room_7": (4, [
            (0, 3, 57, "49 fd 9b 0b 00 12 00 39 1c 00 03 12 02 0c 46 0a 05 41 96 00 00 0a 0a 0c 02 "
                       "12 00 39 1c 00 02 01 02 01 00 46 45 39 24 3a 00 25 fd"),
            (2, 1, 57, "09 a1 01 0b 00 12 00 39 1c 00 03 10 02 0c 46 fd")],
            {0: "placed_fade_recruit", 1: "placed_recruit_reply", 2: "placed_recruit_reply", 3: "exit"}),
        "ve2_room_14": (5, [
            (0, 3, 64, "0b 00 12 00 40 1c 00 02 10 02 0c 0a 05 41 96 00 00 0a 0a 0c 02 "
                       "12 00 40 1c 00 03 01 02 01 00 46 45 40 4b 00 40 31 24 3a 00 25 fd")],
            {0: "placed_fade_recruit", 1: "placed_recruit_reply", 2: "exit", 3: "exit", 4: "exit"}),
        "vd6_room_3": (6, [
            (0, 3, 100, "0b 00 12 00 64 1c 00 02 07 02 0c 46 41 96 00 00 0a 0a 0c 02 "
                        "12 00 64 1c 00 01 01 02 01 00 46 45 64 24 3a 00 25 fd"),
            (2, 0x20, 0, "41 74 49 90 49 ff 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd")],
            {0: "placed_fade_recruit", 1: "placed_recruit_reply", 2: "placed_recruit_chest",
             3: "exit", 4: "exit", 5: "exit"}),
        "vg1_room_2": (2, [(0, 0, 0, "09 a2 04 0a 05 17 80 12 01 08 1c 01 00 13 02 18 46 fd")],
                       {0: "linear_spatial_reply", 1: "exit"}),
        "vb6_room_9": (4, [(1, 3, 148, "fd"), (2, 2, 0, "43 02 00 fd"),
                          (3, 0, 0, "11 00 03 0b 00 04 00 03 02 0c 11 00 02 32 80 02 03 05 33 fd")],
                       {0: "exit", 2: "spatial_reply_shop", 3: "linear_spatial_reply"}),
        "vb3_room_20": (9, [(1, 0, 0, "00 00 0a 0a 0a 01 04 00 00 02 01 00 fd"),
                            (3, 0, 0, "41 07 41 54 03 1c 15 3b fd"),
                            (4, 0x20, 0, "09 ad 40 41 74 49 39"), (5, 0x20, 0, "09 ad 80 41 74 49 0f"),
                            (6, 0x20, 0, "09 ae 01 41 74 49 19"), (7, 0x20, 0, "09 ae 02 41 74 49 67"),
                            (8, 3, 39, "10 15 1d 11 80 00 11 00 02")],
                       {0: "exit", 1: "juppo_locked", 2: "exit", 3: "juppo_wheel_passage", 4: "staged_scene_chest",
                        5: "staged_scene_chest", 6: "staged_scene_chest", 7: "staged_scene_chest", 8: "juppo_recruit"}),
        "vd3_room_0": (23, [(0, 3, 112, "17 80 12 01 08 1c 01 02 03"), (1, 1, 112, "09 c1 10 29 c1 20 29 c1 40"),
                           (2, 3, 110, "09 c1 01 50 01 b0"), (5, 3, 20, "09 c1 04 10 30 28 10 30 3f"),
                           (7, 3, 112, "09 c1 08 17 80 12 01 08"),
                           (15, 0x10, 0, "30 07 0a 01 fe 07 0a 02 fe 07 0b 01 fe 07 0b 02 fe 07 0c 01 fe 07 0c 02 fe 31 fd"),
                           (16, 0, 0, "11 80 00 29 a1 20 29 a1 40 03 fb 03 6e 48 fd"),
                           (22, 0x10, 0, "30 09 28 40 31 fd")],
                       {0: "rikon_board", 1: "rikon_return", 2: "rikon_unload", 5: "rikon_launch",
                        7: "rikon_board", 11: "text", 12: "text", 13: "story_or", 14: "rikon_reply",
                        15: "rikon_park", 16: "rikon_exit", 17: "rikon_flag", 18: "rikon_flag",
                        19: "exit", 20: "exit", 21: "exit", 22: "rikon_init"}),
        "va4_room_3": (10, [(3, 3, 26, "10 14 14 11 80 00 0b 00 12 00 1a 1c 00 00 4a 02 0c 46 0a 05 41 8f 2a 47 00 fd"),
                            (4, 0, 0, "07 01 01 14 07 01 02 14 07 02 01 14 07 02 02 14"),
                            (9, 0x20, 0, "09 ac 04 41 74 49 0b 49 ff 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd")],
                       {0: "exit", 1: "exit", 2: "exit", 3: "staged_golem", 4: "staged_golem_briefing", 9: "staged_scene_chest"}),
        "vh1_room_13": (6, [(0, 0x20, 0, "41 74 49 a8 49 ff 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd"),
                            (2, 3, 35, "10 09 0d 10 19 0d 11 80 02 3b 03 08 0f 17 34 02 0f 00 19 0d 17 00 19 0d"),
                            (4, 3, 50, "3a 02 fd"), (5, 2, 0, "41 57 0b 02 12 00 32 1c 00 01 00 02 0c")],
                       {0: "staged_scene_chest", 1: "exit", 2: "staged_reserve_join", 5: "staged_separate_recruit"}),
        "vad_room_7": (13, [(2, 0, 0, "11 00 01 07 00 01 26 07 00 02 2c"),
                           (9, 3, 122, "32 06 04 04 03 0d 05 33 09 1b 80 47 00 fd"),
                           (10, 0x20, 0, "09 ba 20 41 74 49 08 49 ff"),
                           (11, 0x20, 0, "09 ba 40 41 74 49 35 49 ff"), (12, 2, 0, "43 07 ff fd")],
                       {0: "exit", 1: "exit", 2: "staged_viktor", 9: "staged_neclord",
                        10: "staged_scene_chest", 11: "staged_scene_chest", 12: "staged_save"}),
        "vg3_room_1": (9, [(0, 3, 13, "09 c7 10 10 17 17 11 80 00"),
                           (2, 3, 5, "09 c7 20 11 01 02 10 2d 15"),
                           (4, 3, 22, "0b 02 12 00 16 1c 00 02 00"), (5, 1, 22, "0b 02 12 00 16 1c 00 02 00"),
                           (7, 0x20, 0, "41 74 49 5f 49 ff")],
                       {0: "staged_kun_to", 1: "text", 2: "staged_fire_spears", 3: "text",
                        4: "staged_paid_offer", 5: "staged_unpaid_offer", 7: "staged_scene_chest", 8: "exit"}),
        "vad_room_1": (6, [(2, 0, 0, "32 00 04 04 03 13 05 32 01 04 04 03 13 05 33 09 1a 10 47 00 fd"),
                          (5, 0x20, 0, "09 ba 10 41 74 49 18 49 ff 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd")],
                       {0: "exit", 1: "exit", 2: "chest_track_battle", 5: "guarded_battle_chest"}),
        **{f"{area}_room_7": (6, [
            (0, 3, 122, "0a 02 32 00 06 00 06 01 05 32 01 06 00 06 01 05 32 02 06 00 06 01 05 "
                        "32 03 06 00 06 01 05 33 0a 02 10 13 0e 11 80 01 0a 02 "
                        "32 00 04 04 03 08 02 00 05 32 01 04 04 00 02 03 08 05 32 02 04 04 03 07 00 04 05 "
                        "32 03 04 04 03 03 00 07 01 00 05 33 09 2e 10 0a 05 47 00 fd"),
            (5, 0x20, 0, "09 ac 20 41 74 49 0c 49 ff 02 0c 46 0a 05 2f 82 fc 43 08 00 fd fc fd")],
            {0: "chest_track_battle", 4: "exit", 5: "guarded_battle_chest"})
           for area in ("va2", "vz2")},
        "vad_room_3": (6, [(2, 3, 122, "32 00 04 04 01 0e 02 00 05 32 01 04 04 03 0e 02 00 05 33 09 1a 20 47 00 fd"),
                          (3, 3, 122, "32 02 04 04 01 0e 02 00 05 32 03 04 04 03 0e 02 00 05 33 09 1a 40 47 00 fd")],
                       {0: "exit", 1: "exit", 2: "terminal_track_battle", 3: "terminal_track_battle"}),
        "vad_room_6": (8, [(2, 0, 0, "34 01 11 ff 00 00 32 40"),
                           (3, 3, 122, "32 00 04 04 02 05 05 33 09 1b 04 47 00 fd")],
                        {0: "exit", 1: "exit", 2: "align_hero", **dict.fromkeys(range(3, 8), "patrol_battle")}),
        "vb6_room_1": (5, [(2, 0, 0, "03 01 03 1e fd"), (3, 0, 0, "3b 03 08 02 04 36 33 11 41 00")],
                        {0: "exit", 1: "exit", 2: "forest_gate", 3: "story_or", 4: "story_or"}),
        **{f"{area}_room_10": (3, [
            (i, 3, 122, "11 00 01 11 01 01 0a 02 10 1f 0f 11 80 03 0a 02 "
                        "32 00 04 04 01 0a 02 01 01 00 05 32 01 04 04 01 05 00 03 01 00 05 "
                        "33 09 2e 08 0a 05 47 00 fd") for i in (0, 1)],
            {0: "terminal_track_battle", 1: "terminal_track_battle", 2: "exit"})
           for area in ("va2", "vz2")},
        "vb5ag_room_0": (10, [(4, 3, 4, "10 11 26 11 80 02 0a 05 0b ff 12 00 04"),
                             (9, 0x603, 200, "41 50 10 11 24 11 80 02 0b ff 12 00 04")],
                          {0: "exit", 1: "board_menu", 2: "exit", 3: "exit",
                           5: "align_hero", 6: "align_hero", 9: "exit"}),
        "vac_room_15": (2, [(0, 0x403, 27, "0a 28 41 4c 0b 00 12 00 1b")], {0: "ending"}),
        "vac_room_16": (15, [(0, 16, 0, "30 07 80 01 ff 07 80 02 ff 26 52 08 41 28 31 fd"),
                             (1, 0, 0, "0a 28 08 02 64 0a 14"),
                             (4, 0, 0, "4d 03 06 01 4d 02 06")],
                        {1: "final_court_talk", 2: "final_court_recruit_reply",
                         3: "story_or", 4: "final_court_departure"}),
        "ve1_room_1": (16, [(0, 3, 140, "41 50 09 cb 02 42 13"),
                           (3, 3, 63, "41 4d 09 cb 08 10 20 22"),
                           (9, 3, 35, "41 4d 42 13 09 cb 10"),
                           (14, 16, 0, "30 07 07 01 30 07 07 02 0e 07 07 03 f2 31 fd")],
                        {**dict.fromkeys((0, 3, 5, 9, 10, 11, 13), "warriors_house_scene"),
                         **dict.fromkeys((1, 2, 4, 7), "warriors_house_reply"), 15: "exit"}),
        "vac_room_17": (7, [(5, 0x10, 0, "30 07 00 01 ff 07 00 02 ff 07 01 01 17 07 01 02 0a 31 fd")],
                         {0: "exit", 1: "exit", 3: "battle:vac_dir_66b70_1", 4: "exit"}),
        "vc4_room_0": (9, [(5, 0, 0, "10 17 22 07 00 01 17 07 00 02 11 32 00 02 0c 05 33")],
                        {**dict.fromkeys(range(4), "entry_return"), 4: "exit",
                         5: "entry_return", 6: "entry_return", 8: "service"}),
        "vh1_room_5": (12, [(2, 0, 0, "07 08 01 1b 07 08 02 2a 32 08 00 13 05 33")],
                        {0: "set_camera", 1: "recruit_toggle", 2: "entry_return", 3: "entry_return"}),
        "vf2_room_0": (9, [(1, 1, 255, "09 d1 04 29 dc 01 29 d1 10 10 13 11 11 80 02 1a 00 42 0d 4e 01 03 fe 0e 3c fd")],
                        {0: "place_hero", 1: "flight", 2: "place_hero", 3: "place_hero", 7: "story_or", 8: "exit"}),
        "vf3_room_0": (16, [(2, 1, 255, "09 dc 40 10 1c 2a 11 80 03 11 04 01 0b 04 12 00 1d")],
                        {0: "align_hero", 1: "flight", 2: "dragon_return", 3: "flight", 5: "choice",
                         7: "text", 8: "text", 9: "text", 10: "text", 11: "entry_return", 12: "exit", 15: "story_or"}),
        "vb5g_room_1": (5, [(4, 0x603, 255, "03 ff fd")],
                         {0: "battle:vb5g_dir_34a18_1", 1: "story_or", 2: "exit", 4: "entry_return"}),
        "vb5b3_room_6": (30, [(0, 3, 27, "20 ff 41 06 0a 0a 41 fa 0a 10 41 48")],
                          {0: "choice", 1: "place_actor", 2: "story_or", 3: "text", 4: "story_or",
                           5: "story_or", 6: "story_or", 7: "exit", 8: "exit", 26: "exit", 27: "exit",
                           28: "exit", 29: "scenery_stage"}),
    }
    reviewed_rooms.update({
        "va2_room_3": (28, [(8, 2, 0, "0b 00 12 00 74"), (11, 0, 0, "10 4d 36 06 01 01 03 03"),
                           (25, 16, 0, "30 3e 00 3e 01 3e 02 0f 22 3a 00 31 fd"),
                           (27, 32, 0, "09 ac 10 41 74 49 19 49 ff")],
                       {**dict.fromkeys(range(7), "exit"), 7: "text", 8: "rockland_mansion_interaction",
                        9: "rockland_mansion_scene", 10: "text", 11: "rockland_mansion_choice", 12: "text",
                        13: "rockland_mansion_departure", 14: "exit",
                        **dict.fromkeys((18, 19, 21), "rockland_mansion_battle"), 26: "text", 27: "rockland_mansion_chest"}),
        "vd2_room_0": (25, [(0, 3, 67, "09 c0 08 10 36 12 11 80 00 3b 05 08 14 23 11 02"),
                           (1, 3, 66, "0b 01 12 00 42"), (3, 3, 121, "17 03 1c 01 00 22 02 18 46 42 0c 03 fb 09 2e 5f fd"),
                           (14, 16, 0, "30 40 fe 01 5a 25 0f 00 31 fd"), (15, 16, 0, "30 40 fe 00 5a 26 0f 01 31 fd"),
                           (24, 16, 0, "30 09 28 20 31 fd")],
                       {0: "teien_briefing", 1: "teien_recruit", 2: "text", 3: "teien_board",
                        **dict.fromkeys(range(5, 14), "text"), 16: "teien_board_choice", 17: "teien_board_choice",
                        18: "exit", 19: "teien_blocked_door", **dict.fromkeys(range(20, 24), "exit"), 24: "teien_init"}),
        "vb5b4_room_3": (12, [(5, 16, 0, "30 07 01 01 21 07 01 02 24"),
                             (10, 16, 0, "30 07 80 01 05 07 80 02 0b 11 80 03 26 00 00 40 fe 22 0c 02 40 fe 23 22 02 31 fd")],
                         {0: "exit", 1: "text", 2: "text", 3: "text", 4: "toran_hall_scene", 5: "toran_hall_init",
                          6: "toran_hall_choice", 7: "toran_hall_reply", 8: "toran_hall_reply", 11: "castle_relocation_reward"}),
        "vb5c4_room_3": (12, [(5, 16, 0, "30 07 01 01 21 07 01 02 25 11 01 03"),
                             (10, 16, 0, "30 07 80 01 05 07 80 02 0b 11 80 03 26 00 00 40 fe 23 0c 02 40 fe 24 22 02 31 fd")],
                         {0: "exit", 1: "text", 2: "text", 3: "text", 4: "toran_hall_scene", 5: "toran_hall_init",
                          6: "toran_hall_choice", 7: "toran_hall_reply", 8: "toran_hall_reply", 11: "castle_relocation_reward"}),
        "vb5c4_room_7": (12, [(4, 3, 118, "41 25 09 e7 08 10 17 11"),
                             (5, 16, 0, "30 07 01 01 21 07 01 02 29"),
                             (10, 16, 0, "30 40 fe 25 0c 02 40 fe 26 22 02 31 fd"),
                             (11, 0, 0, "41 19 0a 19 07 05 01 17")],
                         {0: "exit", 1: "text", 2: "text", 3: "text",
                          4: "castle_relocation_scene", 5: "castle_relocation_init",
                          6: "castle_relocation_choice", 7: "castle_relocation_reply",
                          8: "castle_relocation_reply", 11: "castle_relocation_reward"}),
        "vc3_room_0": (8, [(3, 3, 152, "17 00 1c 01 00 01 02 18 46 32"),
                           (6, 16, 0, "30 29 14 80 29 15 01"), (7, 16, 0, "30 42 11 31 fd")],
                       {0: "vault_entry_world", 1: "exit", 2: "text", 3: "vault_entry_reply", 4: "vault_entry_reply",
                        5: "text", 7: "vault_entry_init"}),
        "vd5_room_7": (27, [(0, 3, 7, "09 c4 02 11 00 00 10 0a 40"),
                           (17, 16, 0, "30 40 fe 00 04 3a 0f 01 31 fd")],
                       {0: "prison_toggle", 1: "prison_battle", 2: "prison_toggle", 4: "prison_battle", 5: "prison_toggle",
                        7: "prison_battle", 8: "prison_toggle", 10: "prison_battle", 11: "prison_toggle",
                        14: "chest_grant", 15: "chest_grant", 16: "exit", **dict.fromkeys(range(17, 27), "prison_init")}),
        "vh2_room_0": (12, [(0, 16, 0, "30 26 14 22 07 80 01 27 07 80 02 46 31 fd"),
                           (1, 3, 27, "32 80 00 23 05 32 00 00 23 05")],
                       {0: "shasarazade_staging", 1: "shasarazade_departure"}),
        "vb3_room_14": (6, [(3, 0, 0, "32 80 04 01 00 00 07 0a 02 00 05 33 fd"),
                            (4, 0, 0, "32 80 04 01 00 0a 05 33 fd"), (5, 16, 0, "30 3e 00 31 fd")],
                        {0: "exit", 1: "exit", 2: "exit", 3: "scenery_ladder", 4: "scenery_ladder", 5: "vault_append"}),
        "vc1_room_5": (6, [(3, 16, 0, "30 3e 00 3e 01 3e 02 3e 03 3e 04 3e 05 31 fd"),
                           (4, 0, 0, "41 4e 10 1f 0d 10 18 0d 3b")],
                       {0: "exit", 1: "exit", 2: "exit", 3: "vault_append", 4: "story_or", 5: "chest_grant"}),
        "vc3_room_5": (12, [(2, 2, 0, "29 14 80 41 a8 3f 0b 02"),
                           (8, 16, 0, "30 3e 00 3e 01"), (9, 16, 0, "30 3e 0b 3e 0c 3e 0d 31 fd")],
                       {0: "exit", 1: "exit", **dict.fromkeys(range(2, 8), "vault_switch"),
                        8: "vault_append", 9: "vault_append", 11: "chest_grant"}),
        "vc3_room_15": (24, [(2, 0, 0, "10 09 14 32 80 02 03 05 33 40 00"),
                            (4, 16, 0, "30 40 fe 00 1a 16 31 fd"),
                            (22, 16, 0, "30 40 fe 06 16 40 31 fd")],
                        {0: "exit", 1: "exit", **dict.fromkeys((2, 3, 5, 6, 8, 9, 11, 12, 14, 15, 17, 18, 20, 21), "vault_conveyor"),
                         23: "chest_grant"}),
        "vc3_room_21": (16, [(2, 2, 0, "17 80 1c 01 00 02 02 18 fd"),
                            (3, 16, 0, "30 3e 00 3e 01"), (4, 16, 0, "30 3e 0a 31 fd"),
                            (15, 0, 0, "41 f0 09 16 04 0f ff 0a fd")],
                        {0: "exit", 1: "exit", 2: "text", 3: "vault_append", 4: "vault_append", 5: "vault_plate",
                         10: "vault_plate", 15: "vault_gate",
                         **dict.fromkeys((6, 7, 8, 9, 11, 12, 13, 14), "story_andnot")}),
        "va7_room_0": (7, [(0, 0, 0, "41 35 03 01 27 5b fd"), (1, 0, 0, "41 30 03 ff fd"),
                          (2, 3, 114, "10 10 20 3b 05 08 02 6c 06 01 36 33"),
                          (3, 3, 114, "32 80 02 03 03 03 02 04 03 0e 02 04 05 33"),
                          (4, 16, 0, "41 30 fd"), (5, 16, 0, "42 11 fd"), (6, 16, 0, "09 2b 08 fd")],
                       {0: "exit", 1: "world_transition", 2: "seifu_entrance", 3: "seifu_entrance", 6: "seifu_init"}),
        "va7_room_9": (12, [(2, 0, 0, "10 1f 14 4d 00 05 4d 02 05 47 00 fd"),
                           (3, 0, 0, "32 80 00 00 04 01 07 03 05 33"),
                           (5, 0, 0, "0a 14 0b 00 12 00 72")],
                       {0: "exit", 1: "exit", 2: "seifu_battle", 3: "seifu_battle", 5: "story_or"}),
        "va7_room_13": (17, [(1, 0, 0, "32 80 00 0b 01 02 00 00 05 33"),
                            (3, 0, 0, "0b 00 12 00 0c 1c 00 00 3d"),
                            (5, 0, 0, "41 30 32 09 06 02 06 00 06 02 06 00 06 02 05 33")],
                        {0: "exit", 1: "seifu_battle", 3: "seifu_battle", 5: "seifu_return"}),
    })
    canonical = ROOT / "kit/work/build/canonical"
    room_media = json.loads((canonical / "room.json").read_bytes())
    wheel_clips = room_media.get("player_clips") if any(
        room["id"] == "vb3_room_28" and room.get("wheel_map") is not None for room in room_media["rooms"]
    ) else None
    wheel_cues = set()
    if wheel_clips:
        audio = canonical / "audio/sfx/battle_sfx.json"
        if audio.is_file():
            raw_audio = audio.read_bytes()
            if raw_audio.lstrip().startswith(b"."):
                import re
                wheel_cues = {int(m.group(1), 0) for m in re.finditer(rb"\.id = (0x[0-9a-fA-F]+|\d+)", raw_audio)}
            else:
                wheel_cues = {row["id"] for row in json.loads(raw_audio)["cues"]}
        reviewed_rooms["vb3_room_28"] = (7, [
            (0, 0, 0, "41 07 41 34 03 14 09 27 fd"),
            (1, 0, 0, "41 07 41 34 03 1d 13 1c fd"),
            (2, 0, 0, "10 15 22 34 01 08 00 15 22"),
            (3, 0, 0, "10 15 0b 34 01 08 00 15 0b"),
            (4, 0, 0, "10 15 22 34 01 08 00 15 22"),
            (5, 0, 0, "09 2c 01 fd"), (6, 3, 200, "fd"),
        ], {0: "wheel_door", 1: "wheel_door", 2: "wheel_spin", 3: "wheel_return", 4: "wheel_spin", 5: "wheel_watch"})
    for filename, number, room_id in field.OPENING_ROOMS:
        if room_id in explicit_ids:
            continue
        data, _ = source(filename)
        record = field.scene.room_record(data, number)
        section = field.scene.section_off(data, record["section"])
        half_width, half_height = (2 * field.scene.u16(data, section + offset) for offset in (0, 2))
        entities = field.scene.entities(data, record)
        if len(entities) != record["entity_count"]:
            continue
        if room_id == "vb6_room_6":
            kobold_village_source(data, entities)
            candidates.append((filename, number, room_id))
            continue
        if filename == "/VB1.BIN" and number == 5:
            candidates.append((filename, number, room_id))
            signatures[room_id] = seika_school_source(data, section, entities)
            continue
        if filename == "/VB7D.BIN" and number in (0, 1):
            candidates.append((filename, number, room_id))
            signatures[room_id] = teo_duel_source(data, entities, number, file_slots)
            continue
        if room_id in reviewed_rooms:
            count, witnesses, programs = reviewed_rooms[room_id]
            assert len(entities) == count, room_id
            if room_id == "va3_room_2":
                slots = [e for e in entities if e["flags"] & 0x101 and e["stream_offsets"][0] is not None]
                assert [(slots[i]["index"], slots[i]["id"]) for i in (0, 10)] == [(10, 119), (25, 201)]
                guard = entities[4]["stream_offsets"][1]
                assert data[guard:guard + 7] == bytes.fromhex("07 09 10 08 0a 02 06")
                assert entities[9]["stream_offsets"][2] == entities[23]["stream_offsets"][2] == 0x2A6AC
                assert field.switch_2f_targets(data, 0x2A3BC) == {0: 0x2A3C0, 1: 0x2A3CC, 2: 0x2A3E3}
                assert field.switch_2f_targets(data, 0x2A526) == {0: 0x2A529, 1: 0x2A546}
                assert data[0x2A3E5:0x2A3E9] == bytes.fromhex("43 07 ff fd")
                assert data[0x2A7A7:0x2A7AE] == bytes.fromhex("20 6d 39 09 09 20 fd")
                arguments = field.scene.ptr_at(data, field.scene.root(data) + 16)
                context = field.scene.ptr_at(data, arguments + 12 + 4 * 4)
                price = field.scene.ptr_at(data, context)
                assert price == 0x2BFEC and data[price:price + 2] == bytes((70, 1))
            if room_id == "vc6_room_14":
                from hashlib import sha256
                from unittest.mock import patch
                from event_script_reachability import CALLBACK_CURSORS, callback_target
                from field_blocker_report import scan_entry

                assert [(entities[i]["x_half"], entities[i]["y_half"]) for i in (2, 4, 12)] == [(254, 254), (9, 28), (254, 254)]
                for i, guard in ((1, "08 12 10 07 12 08 06"), (5, "08 12 20 07 12 10 06"), (10, "07 12 20 06")):
                    assert data.startswith(bytes.fromhex(guard), entities[i]["stream_offsets"][1])
                assert field.switch_2f_targets(data, 0x3E4BA) == {0: 0x3E4BD, 1: 0x3E57C}
                assert field.switch_2f_targets(data, 0x3E5FD) == {0: 0x3E600, 1: 0x3E66C}
                assert mword(0x80171718 + 4 * 0x3D) == 0x80144048
                assert mword(0x801440A4) == 0x24620001  # MAIN consumes the selector.
                assert mword(0x80142C7C) == 0x2442AF84  # Callback receives the cursor address.
                expected = {0x3E504: (0x49FC, "07 00 ff 01 02"), 0x3E50A: (0x6BC4, "0d 09 21 02"),
                            0x3E50F: (0x49FC, "07 01 01 01 02"), 0x3E546: (0x58BC, "10 00 ff 05")}
                for pc, (target, _) in expected.items():
                    assert callback_target(data, pc) == 0x80010000 + target
                # Derive deltas from the MIPS cursor updates on the traced
                # paths; include increments/decrements in jump delay slots.
                def cursor_delta(sites):
                    words = [int.from_bytes(data[pc:pc + 4], "little") for pc in sites]
                    assert all(word in (0x24420001, 0x2442FFFF) for word in words)
                    return sum(1 if word == 0x24420001 else -1 for word in words)

                palette_setup = (0x4B20, 0x4B5C, 0x4BE8, 0x4C10)
                palette_skip = (0x4CAC, 0x4CD0, 0x4CF4)
                palette_rewind = (0x4FC4, 0x4FE8, 0x500C, 0x5030, 0x5054, 0x5078)
                assert cursor_delta(palette_setup + palette_rewind) == -2
                assert cursor_delta(palette_skip + palette_rewind[1:]) == -2
                assert cursor_delta(palette_skip + (0x4D50,)) == 4
                particle_skip = (0x6F64, 0x6F88, 0x6FAC)
                assert cursor_delta(particle_skip + (0x743C, 0x7460, 0x7484, 0x74A8, 0x74CC)) == -2
                assert cursor_delta((0x7508, 0x752C, 0x7550)) == 3
                assert cursor_delta((0x5BEC, 0x5C10)) == -2
                assert cursor_delta((0x5A3C, 0x5A7C, 0x59AC, 0x5AA0, 0x5AC4, 0x5AE8, 0x5BEC, 0x5C10)) == -2
                assert cursor_delta((0x5C4C, 0x5C70, 0x5C94)) == 3
                spans = [(0x49FC, 0x50AC, 4), (0x6BC4, 0x7570, 3), (0x58BC, 0x5CB0, 3)]
                with patch.dict(CALLBACK_CURSORS, {0x80010000 + a: (b, n, True, sha256(data[a:b]).hexdigest()) for a, b, n in spans}):
                    rows, stops = scan_entry(data, entities[4]["stream_offsets"][2])
                assert not stops and len(rows) == 266
                assert {r["offset"]: r["operands"] for r in rows if r["opcode"] == 0x3D} == {pc: raw for pc, (_, raw) in expected.items()}
                assert [r["operands"] for r in rows if r["opcode"] == 0x4B] == ["00 19 1d"]
                assert data[0x3E319:0x3E31D] == bytes.fromhex("43 80 03 fd")
                wrapper = field.scene.ptr_at(data, field.scene.ptr_at(data, field.scene.root(data) + 16) + 12)
                assert wrapper == 0x49C and data[0x4CC:0x4D0] == bytes.fromhex("18 00 44 8c")
                module = mword(mword(0x8016B358) + 24)
                assert (mword(module + 4), mword(module)) == (161940, 138612)
            if room_id == "vd3_room_0":
                allocated = [e["index"] for e in entities if e["flags"] & 0x101 and e["stream_offsets"][0] is not None]
                assert allocated[10:13] == [11, 12, 13]
                assert [entities[i]["id"] for i in allocated[10:13]] == [125, 129, 148]
                guard = entities[15]["stream_offsets"][1]
                assert data[guard:guard + 16] == bytes.fromhex("07 c6 02 08 c0 20 08 c1 01 07 c1 20 07 c1 40 06")
                assert field.switch_2f_targets(data, 0x4468B) == {0: 0x4468E, 1: 0x44698}
                assert field.switch_2f_targets(data, 0x4492E) == {0: 0x44931, 1: 0x44938}
                for site in (0x44693, 0x44933):
                    assert data[site:site + 5] == bytes.fromhex("03 fb 0a 55 0f")
                assert data[0x447C0:0x447C4] == bytes.fromhex("20 43 20 14")
                guard = entities[17]["stream_offsets"][1]
                assert data[guard:guard + 12] == bytes.fromhex("15 02 14 ff 04 08 a1 20 0c 05 0a 06")
            for index, flags, cid, raw in witnesses:
                entity = entities[index]
                entry = entity["stream_offsets"][2]
                assert (entity["flags"], entity["id"]) == (flags, cid), (room_id, index)
                assert entry is not None and data.startswith(bytes.fromhex(raw), entry), (room_id, index)
            if room_id == "va2_room_3":
                from battle_placement import directory_encounters, scripted_directory
                from field_blocker_report import scan_entry

                assert section == 0xFE24 and len(field.scene.scenery_records(data, section)) == 58
                table = field.scene.ptr_at(data, section + 0x28)
                assert data[table + 5 * 34:table + 5 * 35] == bytes.fromhex("6a 34 4f c3 01")
                assert data[table + 5 * 58:table + 5 * 61] == bytes.fromhex("6c 2e 44 09 01 68 36 44 09 01 6b 33 44 09 01")
                assert data.startswith(bytes.fromhex("08 07 20 07 07 04 06"), entities[25]["stream_offsets"][1])
                assert (entities[8]["x_half"], entities[8]["y_half"]) == (77, 34)
                assert entities[7]["stream_offsets"][2] == entities[8]["stream_offsets"][2] == 0x270D4
                assert data[0x27025:0x27028] == bytes.fromhex("2f 82 fc")
                assert data[0x27043:0x27046] == bytes.fromhex("2e fb fc") and data[0x27056] == 0xFB
                battle_sites = set()
                for entity in entities:
                    rows, stops = scan_entry(data, entity["stream_offsets"][2])
                    assert not stops
                    battle_sites.update(row["offset"] for row in rows if row["opcode"] == 0x47)
                assert battle_sites == {0x2740B, 0x27459, 0x274C1}
                for index, pc, selector, mask in ((18, 0x2740B, 0, 1), (19, 0x27459, 0, 2), (21, 0x274C1, 1, 4)):
                    assert data[pc:pc + 3] == bytes((0x47, selector, 0xFD))
                    assert data.startswith(bytes((7, 7, 4, 8, 46, mask)), entities[index]["stream_offsets"][1])
                    directory = scripted_directory(data, section, selector, field.scene.RAM_BASE)
                    assert directory == (0x405B0, 0x405E8)[selector]
                    _, (formation,) = directory_encounters(data, directory, field.scene.RAM_BASE)
                    assert formation["roster"] == ([2, 2, 0, 0, 0, 0], [3, 3, 3, 1, 1, 4])[selector]
            if room_id == "vd2_room_0":
                scenery = field.scene.scenery_records(data, section)
                assert len(scenery) == 100
                assert [(row["x_half"], row["y_half"], row["type"]) for row in scenery[:2]] == [(254, 254, 6), (254, 254, 76)]
                assert entities[16]["stream_offsets"][2] == entities[17]["stream_offsets"][2] == 0x45D18
                for i, guard in ((16, "07 c6 01 08 e7 20"), (17, "07 c6 01 07 e7 20")):
                    assert data.startswith(bytes.fromhex(guard), entities[i]["stream_offsets"][1])
                assert data[0x45D2A:0x45D36] == bytes.fromhex("2f 82 fb 42 0c 03 fb 09 2e 5f fb fd")
                # The switch searches bytes, not decoded instruction starts.
                label = data.index(data[0x45D2C:0x45D2D], 0x45D2E)
                assert label == 0x45D30 and data[label + 1:label + 4] == bytes.fromhex("09 2e 5f")
                assert data[0x45C7D:0x45C89] == bytes.fromhex("45 42 45 42 4b 00 42 2e 24 3a 01 25")
                assert data.startswith(bytes.fromhex("11 42 13 08 28 14 ff 02 05 06"), entities[1]["stream_offsets"][1])
                assert data.startswith(bytes.fromhex("11 80 03 03 fb 03 6f 33 fd"), entities[18]["stream_offsets"][2])
                for i, destination in enumerate((2, 1, 3, 4), 20):
                    assert data.startswith(bytes((0x11, 0x80, 0, 0x0E, 0x0A, 5, 3, destination, 23, 27, 0xFD)),
                                           entities[i]["stream_offsets"][2])
            if room_id == "vd1_room_6":
                from field_blocker_report import scan_entry

                assert field.actor_allocation_order(entities)[4:7] == [5, 8, 11]
                init = entities[21]["stream_offsets"]
                assert init[0] is None and data.startswith(bytes.fromhex("07 c6 01 06"), init[1])
                rows, stops = scan_entry(data, init[2])
                assert not stops and [(r["opcode"], r["operands"]) for r in rows] == [
                    (0x30, ""), (0x4D, "03 04 0e"), (0x4D, "03 05 05"),
                    (0x4D, "03 06 0b"), (0x31, ""), (0xFD, ""),
                ]
                for i, count, arms, x, y in (
                    (2, 167, {0: 0x4B465, 1: 0x4B666}, 43, 15),
                    (3, 151, {0: 0x4B691, 1: 0x4B6AB}, 35, 19),
                ):
                    _, guard, action = entities[i]["stream_offsets"]
                    pred = "11 3d 14 ff 02 18 1d 05 06" if i == 2 else "11 3d 05 06"
                    assert data.startswith(bytes.fromhex(pred), guard)
                    rows, stops = scan_entry(data, action)
                    assert not stops and len(rows) == count
                    switch, = [r["offset"] for r in rows if r["opcode"] == 0x2F]
                    assert field.switch_2f_targets(data, switch) == arms
                    assert [r["operands"] for r in rows if r["opcode"] == 7 and r["operands"].startswith("80 ")] == [
                        f"80 01 {x:02x}", f"80 02 {y:02x}",
                    ]
                    assert [r["operands"] for r in rows if r["opcode"] == 0x4B] == (["00 3d 0d"] if i == 2 else [])
                    assert field.nearest_walkable(grid(filename, number), x * 8, y * 8) == (x * 8, y * 8)
                for actor, a, b in ((5, 6, 7), (8, 9, 10), (11, 12, 13)):
                    assert entities[actor]["flags"] == 0x603
                    for proxy, guard in ((a, "11 3d 05 06"), (b, "19 3d 05 06")):
                        assert (entities[proxy]["x_half"], entities[proxy]["y_half"]) == (entities[actor]["x_half"], entities[actor]["y_half"])
                        assert entities[proxy]["flags"] == 2 and entities[proxy]["id"] == 0
                        assert data.startswith(bytes.fromhex(guard), entities[proxy]["stream_offsets"][1])
                inn, stops = scan_entry(data, entities[23]["stream_offsets"][2])
                assert not stops and [r["operands"] for r in inn if r["opcode"] == 0x43] == ["06 01", "07 ff"]
                args = field.scene.ptr_at(data, field.scene.root(data) + 16)
                context = field.scene.ptr_at(data, args + 16)
                rate = field.scene.ptr_at(data, context)
                assert data[rate] * data[rate + 1] == 170
            if room_id == "vd1_room_1":
                from field_blocker_report import scan_entry
                from item_tables import items

                cls, guard, action = entities[0]["stream_offsets"]
                assert data.startswith(bytes.fromhex("08 c3 04 06"), cls)
                assert data.startswith(bytes.fromhex("07 e6 40 08 c3 04 05 06"), guard)
                for i, pred in ((1, "08 e6 40 08 c3 01 05 06"), (2, "07 c3 01 08 e6 40 08 c3 04 08 c3 02 05 06")):
                    classifier, event, _ = entities[i]["stream_offsets"]
                    assert classifier is None and data.startswith(bytes.fromhex(pred), event)
                rows, stops = scan_entry(data, action)
                assert not stops and len(rows) == 278
                assert [(r["opcode"], r["operands"]) for r in rows if r["opcode"] in (0, 0x50, 0x45, 0x4B)] == [
                    (0x50, "01 5a"), (0, "00 06 0b 10 02"), (0, "00 0a 0a 0c 02"),
                    (0x45, "2d"), (0x4B, "00 2d 10"), (0x45, "ff 2d"),
                ]
                assert next(row["name"] for row in items() if row["id"] == 0x5A) == "Mathiu's letter"
                assert [r["opcode"] for r in rows if r["opcode"] in (0x24, 0x25)] == [0x24, 0x25] * 3
                hero_axes = [(r["offset"], r["operands"]) for r in rows if r["opcode"] == 7 and r["operands"].startswith("80 ")]
                assert hero_axes == [(0x4AFEC, "80 01 fe"), (0x4AFF0, "80 02 fe"), (0x4B0C8, "80 01 17"), (0x4B0CC, "80 02 11")]
                assert data[0x4B0C7] == 0x24 and field.nearest_walkable(grid(filename, number), 184, 136) == (184, 136)
                assert mword(0x80171C9C) >> 16 & 0xFFFF == 0x0412
            if room_id == "vb3_room_20":
                import maindec

                pressed = entities[1]["stream_offsets"][1]
                assert data[pressed:pressed + 12] == bytes.fromhex("0b 26 28 0c 29 29 04 02 08 0e 10 06")
                text_table = field.scene.ptr_at(data, record["record_off"] + 12)
                locked = field.scene.ptr_at(data, text_table)
                assert (text_table, locked, data[locked:locked + 7]) == (0x43B68, 0x43838, bytes.fromhex("36 1f 13 1b 15 14 00"))
                constructor = entities[8]["stream_offsets"][0]
                assert data[constructor:constructor + 4] == bytes.fromhex("08 0d 08 06")
                assert data[0x432CF:0x432DB] == bytes.fromhex("09 0d 08 42 19 45 27 4b 00 27 09 fd")
                assert [maindec.mword(0x80171C2C + 2 * i) & 0xFFFF for i in (7, 0x54, 0x19)] == [0x15, 0x42D, 0xA1]
                for switch in (0x430F6, 0x4310E, 0x43126, 0x4313E):
                    assert field.switch_2f_targets(data, switch) == {0: switch + 3, 1: switch + 7}
            if room_id == "vb3_room_5":
                from battle_placement import directory_encounters, scripted_directory
                from field_blocker_report import scan_entry

                assert field.actor_allocation_order(entities) == [3, 5, 6, 7, 8, 9, 11, 12, 13]
                assert data.startswith(bytes.fromhex("0b 2c 2e 0c 2b 2b 04 02 06"), entities[0]["stream_offsets"][1])
                for i, mask, slots in ((4, 2, range(1, 6)), (10, 1, range(6, 8))):
                    _, guard, action = entities[i]["stream_offsets"]
                    assert data.startswith(bytes((8, 14, mask, 6)), guard)
                    rows, stops = scan_entry(data, action)
                    assert not stops and len(rows) == 3 + 3 * len(slots)
                    assert [(r["opcode"], bytes.fromhex(r["operands"])[:2]) for r in rows if r["opcode"] == 7] == [
                        (7, bytes((slot, axis))) for slot in slots for axis in (1, 2)
                    ]
                    assert [r["operands"] for r in rows if r["opcode"] == 0x11] == [f"{slot:02x} 01" for slot in slots]
                assert mword(0x80171B98 + 4) == 3
                for i, count in ((13, 37), (14, 30)):
                    _, guard, action = entities[i]["stream_offsets"]
                    tail = "12 06 06" if i == 13 else "06"
                    assert data.startswith(bytes.fromhex(f"0b 18 18 0c 0a 10 08 0e 04 0f 1e {tail}"), guard)
                    full, _ = field.decode_predicate(data, guard, "event", coordinate_ranges=True, full=True)
                    assert [p for p in full["terms"] if p["kind"] == "party_count_equals"] == (
                        [{"kind": "party_count_equals", "count": 6}] if i == 13 else []
                    )
                    rows, stops = scan_entry(data, action)
                    assert not stops and len(rows) == count
                    assert [(r["opcode"], r["operands"]) for r in rows[-7:]] == [
                        (0x1F, "00"), (0x4B, "00 1e 11"), (0x4A, "00 1e"), (10, "0a"),
                        (0x41, "59"), (0x47, "01"), (0xFD, ""),
                    ]
                directory = scripted_directory(data, section, 1, field.scene.RAM_BASE)
                assert directory == 0x67DA4
                formations = directory_encounters(data, directory, field.scene.RAM_BASE)[1]
                assert [f["roster"] for f in formations] == [[4] * 6]
            if room_id == "va5_room_0":
                from field_blocker_report import scan_entry

                assert data.startswith(bytes.fromhex("0c 2c 2c 06"), entities[0]["stream_offsets"][1])
                for i, xy in ((1, "25 27 0c 20 20"), (2, "0f 11 0c 17 17"), (3, "34 34 0c 12 12")):
                    _, guard, action = entities[i]["stream_offsets"]
                    assert data.startswith(bytes.fromhex(f"0b {xy} 04 00 06"), guard)
                    assert data.startswith(bytes.fromhex("11 80 00 0e 0a 02 03"), action)
                cls, guard, action = entities[4]["stream_offsets"]
                assert cls is None and data.startswith(bytes.fromhex("07 08 40 08 08 80 06"), guard)
                rows, stops = scan_entry(data, action)
                assert not stops and len(rows) == 28
                assert [r["operands"] for r in rows if r["opcode"] == 0x1C] == ["01 00 45", "01 00 46"]
                assert bytes.fromhex("39 09 08 80 fd") == data[action + 0x78:action + 0x7D]
            if room_id == "va6_room_0":
                from field_blocker_report import scan_entry

                for i, guard in enumerate(("02 2b 2d 06", "02 05 07 06",
                                          "0b 1a 24 0c 13 13 07 0a 08 08 0a 10 06",
                                          "0b 1a 24 0c 13 13 08 21 40 08 0a 08 06",
                                          "0b 1c 22 0c 15 15 08 21 40 07 0a 10 06")):
                    cls, predicate, action = entities[i]["stream_offsets"]
                    assert cls is None and data.startswith(bytes.fromhex(guard), predicate)
                    rows, stops = scan_entry(data, action)
                    assert not stops and len(rows) == (1, 1, 124, 13, 13)[i]
                    if i in (3, 4):
                        assert [r["operands"] for r in rows if r["opcode"] == 0x32 and r["operands"].startswith("80")] == [
                            "80 00 03 05" if i == 3 else "80 02 03 05",
                        ]
                for y in (136, 184):
                    assert field.nearest_walkable(grid(filename, number), 248, y) == (248, y)
            if room_id in {"va4_room_3", "vad_room_7"}:
                from battle_placement import directory_encounters, scripted_directory

                directory, descriptor = {"va4_room_3": (0x67554, 0x675BC), "vad_room_7": (0x76150, 0x7546C)}[room_id]
                assert scripted_directory(data, section, 0, field.scene.RAM_BASE) == directory
                formations = directory_encounters(data, directory, field.scene.RAM_BASE)[1]
                assert [formation["descriptor_offset"] for formation in formations] == [descriptor]
            if room_id == "vh1_room_13":
                assert data.startswith(bytes.fromhex("4b 00 25 27"), 0x49CEA)
                assert data.startswith(bytes.fromhex("03 05 ff ff"), entities[2]["stream_offsets"][2] + 292)
            if room_id == "vad_room_7":
                assert field.switch_2f_targets(data, 0x4C633) == {0: 0x4C636, 1: 0x4C645}
                assert data.startswith(bytes.fromhex("20 23 03 06 05 0c"), 0x4C6AB)
            if room_id == "vg3_room_1":
                assert data.startswith(bytes.fromhex("41 96 50 00 58"), 0x158CD)
                assert field.switch_2f_targets(data, 0x15934) == {0: 0x15937, 1: 0x15969}
                assert field.switch_2f_targets(data, 0x159B0) == {0: 0x159B3, 1: 0x159C0}
                assert data.startswith(bytes.fromhex("4c 01 c8"), 0x15947)
                assert data.startswith(bytes.fromhex("45 16 4b 01 16 04 24 3a 02 25"), 0x1595D)
            if room_id == "ve1_room_1":
                from field_blocker_report import scan_entry

                src0, ev0, act0 = entities[0]["stream_offsets"]
                src1, _, _ = entities[1]["stream_offsets"]
                assert data.startswith(bytes.fromhex("07 cb 01 08 cb 02 06"), src0)
                assert data.startswith(bytes.fromhex("07 cb 01 08 cb 02 05 06"), ev0)
                assert data.startswith(bytes.fromhex("07 cb 02 08 cb 10 06"), src1)
                assert data.startswith(bytes.fromhex("07 cb 08 08 cb 10 06"), entities[14]["stream_offsets"][1])
                assert data[0x3908D:0x3909B] == data[0x39288:0x39296]
                for index, count, speeches in ((0, 119, 16), (3, 92, 12), (5, 18, 1), (9, 38, 2),
                                                 (10, 52, 7), (11, 18, 1), (13, 28, 1)):
                    rows, stops = scan_entry(data, entities[index]["stream_offsets"][2])
                    assert not stops and len(rows) == count
                    assert sum(r["opcode"] == 0x1C for r in rows) == speeches
                assert data[act0 + 0x103:act0 + 0x108] == bytes.fromhex("03 01 14 18 fd")
                assert field.nearest_walkable(grid(filename, number), 160, 192) == (160, 192)
            if room_id == "vac_room_16":
                from field_blocker_report import scan_entry

                init, council, reply, latch, departure = (e["stream_offsets"] for e in entities[:5])
                assert not any(e[0] for e in (init, council, reply, latch, departure))
                assert init[1] == council[1] and data.startswith(bytes.fromhex("07 1a 08 08 2c 08 06"), init[1])
                assert data.startswith(bytes.fromhex("07 2c 08 08 2c 10 10 06 06"), reply[1])
                assert data.startswith(bytes.fromhex("07 2c 08 08 2c 10 06"), latch[1])
                assert data.startswith(bytes.fromhex("07 2c 10 06"), departure[1])
                assert mword(0x80171C2C + 2 * 0x28) & 0xFFFF == 0x0401
                council_rows, council_stops = scan_entry(data, council[2])
                assert not council_stops and len(council_rows) == 34
                assert [rec["operands"] for rec in council_rows if rec["opcode"] == 0x1C] == [
                    "00 00 46", "01 00 47", "00 00 48", "01 00 49", "00 00 4a",
                ]
                dep_rows, dep_stops = scan_entry(data, departure[2])
                assert not dep_stops and len(dep_rows) == 58
                assert [(rec["opcode"], rec["operands"]) for rec in dep_rows[-6:]] == [
                    (0x0A, "0a"), (0x42, "1a"), (0x0A, "14"), (0x24, ""), (0x0A, "14"), (3, "0f 00 ff"),
                ]
                assert field.nearest_walkable(grid(filename, 15), 0, 2040) == (0, 240)
            if room_id in ("vb5b4_room_3", "vb5c4_room_3"):
                from field_blocker_report import scan_entry

                late = room_id == "vb5c4_room_3"
                assert field.actor_allocation_order(entities) == [1, 2, 3, 4, 6, 9]
                assert (mword(0x80171C6C) >> (16 * late)) & 0xFFFF == 0x0203 + late
                assert data.startswith(bytes.fromhex("07 c4 04 08 e7 01 06"), entities[5]["stream_offsets"][1])
                assert data.startswith(bytes.fromhex("07 1f 10 08 1f 20 06"), entities[10]["stream_offsets"][1])
                scenery = field.scene.scenery_records(data, section)
                assert len(scenery) == 36 + late
                for slot in (34 + late, 35 + late):
                    assert (scenery[slot]["x_half"], scenery[slot]["y_half"], scenery[slot]["type"]) == (200, 200, 45)
                for i in (7, 8):
                    rows, stops = scan_entry(data, entities[i]["stream_offsets"][2])
                    assert not stops
                    assert [row["operands"] for row in rows if row["opcode"] == 3] == (["03 05 0b"] if late else [])
            if room_id == "vb5c4_room_7":
                scenery = field.scene.scenery_records(data, section)
                assert len(scenery) == 39
                for slot, x, y in ((37, 12, 2), (38, 34, 2)):
                    assert (scenery[slot]["x_half"], scenery[slot]["y_half"], scenery[slot]["type"]) == (200, 200, 45)
                    site = entities[10]["stream_offsets"][2] + 1 + (slot - 37) * 5
                    assert data[site:site + 5] == bytes((0x40, 0xFE, slot, x, y))
                assert data[0x3DE55:0x3DE5F] == bytes.fromhex("40 fe 25 0c 02 40 fe 26 22 02")
                for site in (0x3DECC, 0x3E0A0):
                    assert data[site:site + 10] == bytes.fromhex("40 fe 25 ff ff 40 fe 26 ff ff")
                assert data[0x3E045:0x3E048] == bytes.fromhex("50 00 b2")
            if room_id == "vb3_room_7":
                from field_blocker_report import scan_entry

                for i, expected_count, texts, guard in (
                    (3, 31, ["01 03", "00 04"], "07 0e 08 08 0e 10 08 0e 20"),
                    (4, 26, ["01 03"], "07 0e 08 08 0e 10 07 0e 20"),
                    (5, 30, ["00 06", "01 07"], "07 0e 08 07 0e 10 08 0e 20 08 2e 40"),
                ):
                    classifier, predicate, entry = entities[i]["stream_offsets"]
                    assert classifier is None and data.startswith(bytes.fromhex("0b 08 16 0c 18 18 " + guard + " 06"), predicate)
                    rows, stops = scan_entry(data, entry)
                    assert not stops and len(rows) == expected_count
                    assert [r["operands"] for r in rows if r["opcode"] == 4] == texts
                    assert [r["operands"] for r in rows if r["opcode"] == 9] == (["2e 40"] if i == 5 else [])
                assert field.nearest_walkable(grid(filename, number), 64, 200) == (64, 200)
            if room_id == "vb3_room_30":
                from field_blocker_report import scan_entry

                leave, reward, stage = (entity["stream_offsets"] for entity in entities)
                assert all(classifier is None for classifier, _, _ in (leave, reward, stage))
                assert (entities[1]["x_half"], entities[1]["y_half"]) == (19, 16)
                assert data[leave[1]:leave[1] + 7] == bytes.fromhex("0b 0e 18 0c 1e 1e 06")
                assert data[leave[2]:leave[2] + 5] == bytes.fromhex("03 1d 13 07 fd")
                assert data[reward[1]:reward[1] + 5] == bytes.fromhex("08 0d 10 05 06")
                assert data[stage[1]:stage[1] + 4] == bytes.fromhex("07 0d 10 06")
                rows, stops = scan_entry(data, reward[2])
                assert not stops and len(rows) == 44
                ops = [(r["opcode"], r["operands"]) for r in rows]
                assert [args for op, args in ops if op == 0x1C] == [
                    "00 00 24", "01 00 25", "00 00 26", "01 00 27",
                ]
                assert ops[-5:] == [(0x37, ""), (0x38, ""), (0x50, "00 af"), (9, "0d 10"), (0xfd, "")]
                assert mword(0x80171C2C + 2 * 0x96) & 0xFFFF == 0x052A
                assert len(field.scene.scenery_records(data, section)) > 12
            if room_id == "vb3_room_28":
                from export_scripted_travel import kouan_wheel

                wheel = kouan_wheel()
                assert [variant["consumed"] for variant in wheel["variants"]] == [325, 59, 325]
                assert [row["offset"] for row in wheel["variants"][0]["branches"]] == [
                    0x40E55, 0x40E7A, 0x40F47, 0x40EA2, 0x40ED4, 0x40EFC, 0x40F30,
                ]
                assert data.startswith(bytes.fromhex("08 2c 01 17 50 06"), entities[5]["stream_offsets"][1])
                assert data.startswith(bytes.fromhex("06 ff 00"), entities[6]["stream_offsets"][0])
            if room_id == "vd5_room_7":
                from battle_placement import directory_encounters, scripted_directory

                for index, selector, expected in ((1, 0, 0x5B5D4), (4, 1, 0x5B5F0), (7, 3, 0x5B628), (10, 4, 0x5B644)):
                    pc = entities[index]["stream_offsets"][2] + 31
                    assert data[pc:pc + 3] == bytes((0x47, selector, 0xFD))
                    directory = scripted_directory(data, section, selector, field.scene.RAM_BASE)
                    assert directory == expected and len(directory_encounters(data, directory, field.scene.RAM_BASE)[1]) == 1
                scenery = field.scene.scenery_records(data, section)
                for i in range(17, 27):
                    pc = entities[i]["stream_offsets"][2]
                    tick, move, mode, active, x, y, stage, hidden, yield_tick, end = data[pc:pc + 10]
                    assert (tick, move, mode, stage, yield_tick, end) == (0x30, 0x40, 0xFE, 0x0F, 0x31, 0xFD)
                    assert active != hidden
                    for slot in (active, hidden):
                        assert (scenery[slot]["x_half"], scenery[slot]["y_half"]) == (x, y)
            if room_id == "vh2_room_0":
                assert data[0x24DE8:0x24DF0] == bytes.fromhex("03 fa 07 01 00 ff ff fd")
            if room_id in ("vb3_room_14", "vc1_room_5", "vc3_room_5", "vc3_room_21"):
                from field_scenery import room_templates

                initial, templates = {"vb3_room_14": (3, 1), "vc1_room_5": (2, 6),
                                      "vc3_room_5": (11, 14), "vc3_room_21": (1, 11)}[room_id]
                assert field.scene.u16(data, section + 0x24) == initial
                assert room_templates(data, number) == tuple(range(templates))
                for template in range(templates):
                    assert field.scene.scenery_template(data, section, template)["index"] == initial + template
            if room_id == "vc3_room_15":
                for i in (4, 7, 10, 13, 16, 19, 22):
                    pc = entities[i]["stream_offsets"][2]
                    assert data[pc:pc + 4] == bytes((0x30, 0x40, 0xFE, i // 3 - 1))
                    assert data[pc + 6:pc + 8] == b"\x31\xfd"
            if room_id == "va7_room_0":
                assert all(data[entities[i]["stream_offsets"][1]] == 6 for i in (4, 5))
                assert data.startswith(bytes.fromhex("07 21 40 06"), entities[6]["stream_offsets"][1])
                assert mword(0x80171718 + 4 * 0x42) == 0x801398F8
                assert (mword(0x800C1B04), mword(0x80141B0C), mword(0x80141B14)) == (0x80141AF8, 0x34420002, 0xA06201B6)
            if room_id in ("va7_room_9", "va7_room_13"):
                from battle_placement import directory_encounters, scripted_directory

                sites = (0x24F89, 0x250A2) if number == 9 else (0x2557F, 0x255E0)
                directories = (0x5BDF8, 0x5BE14) if number == 9 else (0x5BE4C, 0x5BE30)
                for selector, (pc, expected) in enumerate(zip(sites, directories)):
                    assert data[pc:pc + 3] == bytes((0x47, selector, 0xFD))
                    directory = scripted_directory(data, section, selector, field.scene.RAM_BASE)
                    assert directory == expected
                    assert len(directory_encounters(data, directory, field.scene.RAM_BASE)[1]) == 1
            if room_id == "vg2_room_3":
                assert entities[3]["y_half"] >= half_height
            if room_id == "vad_room_8":
                assert data.startswith(bytes.fromhex("07 1a 08 08 26 80 06"), entities[3]["stream_offsets"][1])
            if room_id == "vz1_room_0":
                from field_blocker_report import scan_entry

                assert field.actor_allocation_order(entities) == [0, 1, 2]
                assert all((e["x_half"], e["y_half"]) == (255, 255) for e in entities[:3])
                assert mword(0x80171C2C + 12) & 0xFFFF == 0x14
                u32 = field.scene.u32
                root = field.scene.to_file(data, u32(data, 0))
                table = field.scene.to_file(data, u32(data, root + 16))
                pump, stops = scan_entry(data, entities[3]["stream_offsets"][2])
                assert not stops and [r["opcode"] for r in pump] == [0x30, 0x3A, *([7] * 6), 0x26, 0x31, 0xFD]
                assert data[entities[3]["stream_offsets"][1]] == 6
                for idx, selector, guard, mode in ((4, 4, b"\x10\x02\x06", 1), (5, 3, b"\x06", 0)):
                    cls, event, action = entities[idx]["stream_offsets"]
                    assert cls is None and data.startswith(guard, event)
                    rows, stops = scan_entry(data, action)
                    assert not stops and [(r["opcode"], r["operands"]) for r in rows[-3:]] == [
                        (0x41, "06"), (0x43, f"ff {selector:02x}"), (0xFD, ""),
                    ]
                    assert all(r["opcode"] in (0x0A, 0x32, 0x33, 0x41, 0x43, 0x4D, 0xFD) for r in rows)
                    callback = field.scene.to_file(data, u32(data, table + 4 * selector))
                    assert callback == (0x74 if mode else 0x18)
                    assert [u32(data, callback + i) for i in (0x1C, 0x24, 0x28, 0x30)] == [
                        0x8C420048, 0x0040F809, 0x34040050, 0xAC224B58,
                    ]
                    mode_at = callback + 0x38
                    if mode:
                        assert u32(data, mode_at) == 0x34030001
                        mode_at += 4
                    assert u32(data, mode_at) == (0xA4430004 if mode else 0xA4400004)
                    hi, lo, store = (u32(data, mode_at + i) for i in (4, 8, 12))
                    assert (hi >> 16, lo >> 16, store) == (0x3C02, 0x2442, 0xAE020498)
                    resume = ((hi & 0xFFFF) << 16) + (lo & 0xFFFF)
                    assert resume == 0x80010240
                    resume_at = field.scene.to_file(data, resume)
                    assert (u32(data, resume_at + 0x10), u32(data, resume_at + 0x2C)) == (0x8C844B58, 0x84830004)
            if room_id == "vb5a1_room_0":
                from field_blocker_report import scan_entry

                for i, guard in ((5, "10 2e 0f 2e 0b 40 42 0c 0d 0e 08 a0 01 15 08 03 06"),
                                 (6, "10 2e 0f 2e 0b 40 42 0c 0d 0e 03 06"),
                                 (13, "10 69 0b 41 43 0c 2f 30 03 06")):
                    assert data.startswith(bytes.fromhex(guard), entities[i]["stream_offsets"][1])
                for i, callbacks in ((5, ["ff 06", "07 ff"]), (6, ["ff 06", "07 ff"]), (11, ["80 2c"]),
                                     (13, ["ff 03"]), (41, ["ff 04"]), (42, ["ff 05"])):
                    rows, stops = scan_entry(data, entities[i]["stream_offsets"][2])
                    assert not stops and [row["operands"] for row in rows if row["opcode"] == 0x43] == callbacks
                assert data[0x3AA17:0x3AA1C] == bytes.fromhex("09 13 10 20 ff")
                assert data[0x3AC21:0x3AC31] == bytes.fromhex("41 af 40 fd 3c 0a 03 40 fd 3c 0a 03 03 05 17 0f")
                assert field.switch_2f_targets(data, 0x3AC1E) == {0: 0x3AC21, 1: 0x3AC32}
                assert mword(0x80171C2C + 2 * 0xAE) >> 16 == 0x548
                for i, first, end in zip(range(43, 50), (4, 16, 19, 22, 25, 42, 60), (16, 19, 22, 25, 42, 60, 61)):
                    raw = b"\x30" + b"".join(bytes((0x0F, j)) for j in range(first, end)) + b"\x31\xfd"
                    assert data.startswith(raw, entities[i]["stream_offsets"][2])
                # The authored intruder is separate from the 51 source records.
                for package in ("canonical", "journey"):
                    battle = ROOT / f"kit/work/build/{package}/battle"
                    if all((battle / name).is_file() for name in ("trial.json", "spells.json", "actors.png", "ground.png", "spell_effects.png")):
                        if all(any(row["id"] == "toran_intruder" for row in json.loads((battle / filename).read_bytes())[key])
                               for filename, key in (("trial.json", "encounters"), ("spells.json", "hurt_poses"))):
                            programs[51] = "toran_welcome_hall"
                            width, _, cells = grid("/VB5A2.BIN", 0)
                            assert all(cells[y * width + 10] == "1" for y in (28, 30))
                        break
            if room_id == "vb5a2_room_0":
                from field_blocker_report import scan_entry

                assert entities[2]["stream_offsets"][2] == entities[5]["stream_offsets"][2] == 0x3FD24
                assert data[0x3FC0C:0x3FC15] == bytes.fromhex("07 0f 04 08 0f 08 12 06 06")
                order = field.actor_allocation_order(entities)
                assert (order[0], order[13], order[17]) == (8, 31, 38)
                rows, stops = scan_entry(data, 0x40248)
                assert [(stop["offset"], stop["reason"]) for stop in stops] == [(0x40356, "unresolved callback cursor")]
                assert data[0x40356:0x4035E] == bytes.fromhex("3d 05 28 1a 01 0d 01 00")
                for i, first, end in ((43, 22, 26), (44, 26, 32), (45, 32, 33)):
                    raw = b"\x30" + b"".join(bytes((0x0F, j)) for j in range(first, end)) + b"\x31\xfd"
                    assert data.startswith(raw, entities[i]["stream_offsets"][2])
                assert field.nearest_walkable(grid(filename, number), 432, 152) == (432, 152)
                assert field.nearest_walkable(grid(filename, number), 464, 152) == (464, 152)
                index = len(entities)
                for package in ("canonical", "journey"):
                    battle = ROOT / f"kit/work/build/{package}/battle"
                    if all((battle / name).is_file() for name in ("trial.json", "spells.json", "actors.png", "ground.png", "spell_effects.png")):
                        if all(any(row["id"] == "toran_intruder" for row in json.loads((battle / filename).read_bytes())[key])
                               for filename, key in (("trial.json", "encounters"), ("spells.json", "hurt_poses"))):
                            programs[index] = "toran_founding_overnight"
                            index += 1
                        break
                later, _ = source("/VB5B3.BIN")
                for pc, operands in ((0x2EC58, "09 e6 40"), (0x2ECAB, "50 00 5a"),
                                     (0x2ECC4, "09 e6 80"), (0x2ED21, "50 00 57")):
                    assert later.startswith(bytes.fromhex(operands), pc)
                programs.update(zip(range(index, index + 3), ("toran_founding_rescue", "toran_founding_grant", "toran_founding_grant")))
            if room_id == "va1_room_0":
                from hashlib import sha256
                from field_blocker_report import scan_entry

                for i in (2, 7, 9, 11, 13, 15, 17, 19, 21, 23):
                    _, guard, action = entities[i]["stream_offsets"]
                    assert data[guard + 6:guard + 11] == bytes.fromhex("04 00 07 05 40")
                    assert action == 0x3B4A4 and data[action:action + 14] == bytes.fromhex("00 00 06 0a 12 01 1c 00 02 6e 02 01 00 fd")
                assert mword(0x80171C2C + 2 * 0x52) >> 16 == 0x042C
                assert mword(0x80171C2C + 2 * 6) & 0xFFFF == 0x14
                assert mword(0x800C1ADC) == 0x80141974
                assert mword(0x80141980) == 0x38420008 and mword(0x80141988) == 0xA022159B
                rows, stops = scan_entry(data, entities[37]["stream_offsets"][2])
                assert not stops and [(r["opcode"], r["operands"]) for r in rows if r["opcode"] in (3, 0x1F, 0x2F, 0x4B)] == [
                    (0x2F, "82 fb"), (0x2F, "82 fa"), (0x2F, "82 f9"), (0x1F, "00"), (0x4B, "00 23 06"), (3, "00 3f 1b"),
                ]
                assert data[0x3B5A0:0x3B5A5] == bytes.fromhex("20 6c 09 03 10")
                _, guard, action = entities[41]["stream_offsets"]
                assert data[guard:guard + 7] == bytes.fromhex("07 05 20 08 06 08 06")
                assert sha256(data[action:action + 0x69]).hexdigest() == "45c0aa8d60cc212765d34c279d101a5576015d901dce6b5b4dcf44b25ea80d3f"
                rows, stops = scan_entry(data, action)
                assert not stops and sum(r["opcode"] == 7 for r in rows) == 24
                assert data[0x3B9EB:0x3B9F3] == bytes.fromhex("09 06 08 10 65 6d 03 ff")
                assert data[0x3BA4D:0x3BA4F] == b"\x03\xff"
                assert field.nearest_walkable(grid(filename, number), 808, 872) == (808, 872)
            if room_id == "va1_room_3":
                from field_blocker_report import scan_entry

                assert field.actor_allocation_order(entities) == [5, 7, 9, 11, 12, 14, 15]
                guards = {2: "05 07 05 80 06", 3: "05 07 01 40 06", 4: "05 06",
                          5: "07 05 20 08 05 80 06", 16: "0b 10 1e 0c 29 29 07 06 01 08 06 02 06",
                          17: "07 05 20 08 05 80 06"}
                for i, guard in guards.items():
                    assert data.startswith(bytes.fromhex(guard), entities[i]["stream_offsets"][1])
                for i in (2, 3, 4):
                    rows, stops = scan_entry(data, entities[i]["stream_offsets"][2])
                    assert not stops and [(r["opcode"], r["operands"]) for r in rows if r["opcode"] in (0x2F, 0x43)] == [
                        (0x2F, "83 fc fb"), (0x43, "06 04"), (0x43, "07 ff"),
                    ]
                u32 = field.scene.u32
                offset = field.scene.to_file
                root = offset(data, u32(data, 0))
                table = offset(data, u32(data, root + 16))
                entry = offset(data, u32(data, table + 12 + 4 * 4))
                rate = offset(data, u32(data, entry))
                assert data[rate] * data[rate + 1] == 30
                for selector, expected in ((6, 0x14), (0x65, 0x43E), (0x75, 0x508)):
                    assert (mword(0x80171C2C + 2 * (selector & ~1)) >> (16 * (selector & 1))) & 0xFFFF == expected
                assert data[0x3DB11:0x3DB1B] == bytes.fromhex("24 41 65 0a 19 03 05 14 0d fd")
                assert field.switch_2f_targets(data, 0x3DB6F) == {0: 0x3DB72, 1: 0x3DB8C}
                assert data[0x3DCE1:0x3DCEA] == bytes.fromhex("09 06 02 39 03 00 49 51 fd")
                for i in (8, 10, 11, 14):
                    rows, stops = scan_entry(data, entities[i]["stream_offsets"][2])
                    assert not stops and [(r["opcode"], r["operands"]) for r in rows[-2:]] == [(0x16, "05 01"), (0xFD, "")]
            if room_id == "vc5_room_0":
                from field_blocker_report import scan_entry

                assert field.actor_allocation_order(entities) == [7, 8, 9, 10]
                guards = ("0b 00 01 06", "0c 00 06 06", "0b 2d 2e 06", "0c 29 2a 06")
                for e, guard in zip(entities[:4], guards):
                    _, predicate, action = e["stream_offsets"]
                    assert data.startswith(bytes.fromhex(guard), predicate) and data.startswith(b"\x03\xff\xfd", action)
                for i in (4, 5):
                    assert data.startswith(bytes.fromhex("08 11 02 07 11 01 06"), entities[i]["stream_offsets"][1])
                rows, stops = scan_entry(data, entities[5]["stream_offsets"][2])
                assert not stops and len(rows) == 170
                assert [(r["opcode"], r["operands"]) for r in rows[-3:]] == [(0x39, ""), (9, "11 02"), (0xFD, "")]
                rows, stops = scan_entry(data, entities[7]["stream_offsets"][2])
                assert not stops and [(r["opcode"], r["operands"]) for r in rows if r["opcode"] in (0x2F, 0x45, 0x50)] == [
                    (0x2F, "82 fc"), (0x45, "3a"), (0x50, "00 52"),
                ]
                choice, = (r["offset"] for r in rows if r["opcode"] == 0x2F)
                arms = field.switch_2f_targets(data, choice)
                assert arms == {0: 0x2034D, 1: 0x2039B}
                assert arms[0] < 0x20396 < arms[1]
                assert field.nearest_walkable(grid(filename, number), 184, 256) == (184, 256)
                for selector, expected in ((7, 0x15), (0x37, 0x410), (0x93, 0x527), (0x96, 0x52A)):
                    assert (mword(0x80171C2C + 2 * (selector & ~1)) >> (16 * (selector & 1))) & 0xFFFF == expected
            if room_id == "vb5b1_room_1":
                from field_blocker_report import scan_entry

                assert mword(0x80171C2C + 2 * 0x20) & 0xFFFF == 0x0203
                reset_class, reset_guard, _ = entities[7]["stream_offsets"]
                war_class, war_guard, war_action = entities[8]["stream_offsets"]
                assert data.startswith(bytes.fromhex("10 64 06 ff"), reset_class)
                assert data.startswith(bytes.fromhex("07 2d 08 06"), reset_guard)
                assert war_class is None and data.startswith(bytes.fromhex("05 06"), war_guard)
                assert (entities[8]["x_half"], entities[8]["y_half"]) == (0, 0)
                rows, stops = scan_entry(data, war_action)
                assert not stops and len(rows) == 20
                assert [(r["opcode"], r["operands"]) for r in rows if r["opcode"] in (0x2F, 0x41, 0x47)] == [
                    (0x2F, "82 fc"), (0x41, "06"), (0x47, "ff 0e"),
                ]
                for idx, character in enumerate((19, 29, 73, 78, 40), 2):
                    assert (entities[idx]["flags"], entities[idx]["id"]) == (7, character)
                    assert data.startswith(bytes.fromhex("05 06"), entities[idx]["stream_offsets"][1])
                    rows, stops = scan_entry(data, entities[idx]["stream_offsets"][2])
                    assert not stops and [r["opcode"] for r in rows] == [0x0B, 0x12, 0x1C, 2, 0x0C, 0xFD]
            if room_id in ("vb5bg_room_2", "vb5cg_room_2"):
                from field_blocker_report import scan_entry

                late = room_id == "vb5cg_room_2"
                assert field.actor_allocation_order(entities) == [1, 3, 4, 5, 6, 7, 21, 22, 23, 24]
                assert field.teleport_callback(data) == (0x36B4 if late else 0x110)
                assert data.startswith(bytes.fromhex("07 1e 20 08 1e 40 06"), entities[16]["stream_offsets"][1])
                rows, stops = scan_entry(data, entities[16]["stream_offsets"][2])
                assert not stops and len(rows) == 11 and rows[-1]["opcode"] == 0xFD
                assert data.startswith(bytes.fromhex("07 1f 40 08 1f 80 08 20 01 11 0a 06"), entities[25]["stream_offsets"][1])
                destinations = (("fc 14 00 1d 09", "vb5c4_room_0", (232, 72)), ("fc 13 00 ff ff", "vb5c3_room_0", (576, 480))) if late else (
                    ("fc 1c 00 1d 09", "vb5b4_room_0", (232, 72)), ("fc 1a 00 ff ff", "vb5b2_room_0", (592, 384)))
                for i, (raw, destination, spawn) in zip((18, 20), destinations):
                    rows, stops = scan_entry(data, entities[i]["stream_offsets"][2])
                    assert not stops and (rows[-2]["opcode"], rows[-2]["operands"]) == (3, raw)
                    _, point, room, x, y = bytes.fromhex(raw)
                    assert field.cross_area_room(filename, point, room, file_slots) == destination
                    assert field.nearest_walkable(grid(*field.ROOM_TO_SRC[destination]), x * 8, y * 8) == spawn
            if room_id in ("vb5bg_room_3", "vb5cg_room_3"):
                from field_blocker_report import scan_entry

                late = room_id == "vb5cg_room_3"
                init = 9 if late else 8
                parking = (4, 8) if late else (7,)
                for idx in parking:
                    guard, action = entities[idx]["stream_offsets"][1:]
                    assert (entities[idx]["flags"], entities[idx]["id"]) == (16, 0)
                    assert data.startswith(bytes.fromhex("07 c3 08 08 e6 80 06"), guard)
                    assert data.startswith(bytes.fromhex("30 07 02 01 fe 07 02 02 fe 31 fd"), action)
                for idx in (init, init + 1):
                    guard = entities[idx]["stream_offsets"][1]
                    assert data.startswith(bytes.fromhex("07 1e 80 08 1f 01 06"), guard)
                raw, stops = scan_entry(data, entities[init]["stream_offsets"][2])
                assert not stops
                assert [(r["opcode"], r["operands"]) for r in raw] == [
                    (0x30, ""), (0x3A, "80"), (0x26, "04 00"), (0x3A, "00"), (0x3A, "01"), (0x3A, "02"),
                    (7, "03 01 17"), (7, "03 02 08"), (7, "04 01 13"), (7, "04 02 0d"),
                    (7, "05 01 1b"), (7, "05 02 0d"), (0x31, ""), (0xFD, ""),
                ]
                rows, stops = scan_entry(data, entities[init + 1]["stream_offsets"][2])
                assert not stops and len(rows) == 73
                assert [(r["opcode"], r["operands"]) for r in rows[-4:]] == [
                    (0x0a, "0f"), (0x41, "08"), (3, f"fc 2b {int(late):02x} 14 14"), (0xfd, ""),
                ]
                assert field.cross_area_room(filename, 43, int(late), file_slots) == "vb9_room_0"
                assert field.nearest_walkable(grid(*field.ROOM_TO_SRC["vb9_room_0"]), 160, 160) == (160, 160)
            if room_id in ("vb5b3_room_2", "vb5c3_room_2"):
                from field_blocker_report import scan_entry

                early = room_id == "vb5b3_room_2"
                init = 4 if early else 2
                walk_point, transfer_point = (26, 24) if early else (18, 16)
                walk_room, transfer_room = ("vb5b2_room_0", "vb5bg_room_2") if early else ("vb5c2_room_0", "vb5cg_room_2")
                assert field.actor_allocation_order(entities) == [init + 2, init + 3]
                assert (half_width, half_height) == (48, 32)
                for i in (init, init + 1):
                    guard = entities[i]["stream_offsets"][1]
                    assert data.startswith(bytes.fromhex("07 1f 02 08 1f 04 06"), guard)
                rows, stops = scan_entry(data, entities[init + 1]["stream_offsets"][2])
                assert not stops
                assert [(r["opcode"], r["operands"]) for r in rows[-5:]] == [
                    (0x42, "14"), (0x0a, "0f"), (0x41, "08"), (3, f"fc {transfer_point:02x} 02 ff ff"), (0xfd, ""),
                ]
                assert field.cross_area_room(filename, walk_point, 0, file_slots) == walk_room
                assert field.cross_area_room(filename, transfer_point, 2, file_slots) == transfer_room
                assert field.nearest_walkable(grid(*field.ROOM_TO_SRC[transfer_room]), 2040, 2040) == (368, 400)
            if room_id == "vb5c4_room_8":
                from field_blocker_report import scan_entry

                for i in (7, 8):
                    guard, action = entities[i]["stream_offsets"][1:]
                    tail = bytes.fromhex("16 6b 06" if i == 7 else "06")
                    assert data.startswith(bytes.fromhex("07 20 10 08 20 20") + tail, guard)
                    rows, stops = scan_entry(data, action)
                    assert not stops and len(rows) == (114 if i == 7 else 49)
                    assert [(r["opcode"], r["operands"]) for r in rows[-6:]] == [
                        (0x42, "14"), (0x24, ""), (0x0a, "0f"), (0x41, "08"), (3, "fc 17 03 ff ff"), (0xfd, ""),
                    ]
                assert field.cross_area_room(filename, 23, 3, file_slots) == "vb5cc_room_3"
                destination = field.ROOM_TO_SRC["vb5cc_room_3"]
                assert field.nearest_walkable(grid(*destination), 255 * 8, 255 * 8) == (352, 368)
            if room_id in ("va1_room_16", "va4_room_11"):
                from field_blocker_report import scan_entry

                manor = room_id == "va1_room_16"
                rows, stops = scan_entry(data, entities[2 if manor else 3]["stream_offsets"][2])
                assert not stops
                if manor:
                    assert [(r["opcode"], r["operands"]) for r in rows[-5:]] == [
                        (0x46, ""), (0x33, ""), (0x0a, "0f"), (0x41, "63"), (3, "01 0a 0b"),
                    ]
                    width, _, cells = grid("/VA1.BIN", 1)
                    assert cells[11 * width + 10] == "1"
                else:
                    assert entities[2]["stream_offsets"][1] == entities[3]["stream_offsets"][1]
                    assert [(r["opcode"], r["operands"]) for r in rows[-4:]] == [
                        (0x50, "00 54"), (9, "02 04"), (0x41, "31"), (0xfd, ""),
                    ]
            if room_id == "vz3_room_3":
                from field_blocker_report import scan_entry

                guard, action = entities[1]["stream_offsets"][1:]
                assert data.startswith(bytes.fromhex("0e 0f 05 06"), guard)
                assert field.actor_allocation_order(entities) == [1]
                rows, stops = scan_entry(data, action)
                assert not stops and [(r["opcode"], r["operands"]) for r in rows[-3:]] == [
                    (0x20, "0f"), (9, "2d 02"), (0xfd, ""),
                ]
            if room_id in ("vc4_room_1", "vc4_room_9"):
                from field_blocker_report import scan_entry

                if number == 1:
                    for i in range(1, 9):
                        guard, action = entities[i]["stream_offsets"][1:]
                        assert data[guard + 6:guard + 9] == bytes.fromhex("04 00 06")
                        assert data[action + 6:action + 8] == bytes((3, i + 1))
                else:
                    guard, action = entities[4]["stream_offsets"][1:]
                    assert data.startswith(bytes.fromhex("08 12 01 07 11 40 05 06"), guard)
                    rows, stops = scan_entry(data, action)
                    assert not stops and [(r["opcode"], r["operands"]) for r in rows[-5:]] == [
                        (9, "12 01"), (0x41, "06"), (0x24, ""), (0x0a, "19"), (3, "0b 17 09"),
                    ]
            if room_id == "vd5_room_0":
                assert mword(0x80171C94) & 0xFFFF == 0x040D
                assert mword(0x800C1B18) == 0x80141B88
                assert mword(0x80141B9C) == 0x34420020
                assert mword(0x80141BA4) == 0xA06201B6
            if room_id == "ve2_room_23":
                assert mword(0x80171CFC) >> 16 == 0x0442
                for i, variant in enumerate((4, 8)):
                    guard = entities[i]["stream_offsets"][1]
                    assert data.startswith(bytes((7, 0xD5, variant)) + bytes.fromhex("08 cd 08 0b 15 1a 0c 12 19 06"), guard)
            if room_id == "vh1_room_0":
                from field_blocker_report import scan_entry

                guard, action = entities[5]["stream_offsets"][1:]
                assert data.startswith(bytes.fromhex("0b 18 26 0c 1c 1c 08 16 40 06"), guard)
                rows, stops = scan_entry(data, action)
                assert not stops and [(r["opcode"], r["operands"]) for r in rows[-3:]] == [
                    (0x10, "1f 0c"), (9, "16 40"), (3, "01 1f 21"),
                ]
            if room_id == "vb1_room_0":
                assert mword(0x80171CC8) & 0xFFFF == 0x0427
                for i in (13, 14):
                    assert entities[i]["stream_offsets"][0] is None
                assert data.startswith(bytes.fromhex("07 14 08 07 2d 01 08 0a 20 05 06"), entities[12]["stream_offsets"][1])
                assert data.startswith(bytes.fromhex("07 14 08 08 0a 20 05 06"), entities[13]["stream_offsets"][1])
            if room_id == "vb3_room_0":
                from field_blocker_report import scan_entry

                assert mword(0x80171CDC) >> 16 == 0x0432
                rows, stops = scan_entry(data, entities[15]["stream_offsets"][2])
                assert not stops
                assert [(r["offset"], r["operands"]) for r in rows if r["opcode"] == 0x0D] == [(0x412E5, "01 00")]
                assert (rows[-1]["opcode"], rows[-1]["operands"]) == (3, "0b 23 10")
            if room_id == "vaad_room_0":
                from export_scripted_travel import gregminster_war_return
                from field_blocker_report import scan_entry

                assert mword(0x80171E10) & 0xFFFF == 0x081E
                rows, stops = scan_entry(data, entities[3]["stream_offsets"][2])
                assert not stops and [(r["opcode"], r["operands"]) for r in rows[-4:]] == [
                    (9, "21 10"), (0x24, ""), (0x47, "ff 08"), (0xfd, ""),
                ]
                assert gregminster_war_return() == (0, 11, 1, 255, 255)
                rows, stops = scan_entry(data, entities[4]["stream_offsets"][2])
                assert not stops and [r["opcode"] for r in rows] == [0x45] * 108 + [0x4B, 0xFD]
                assert [int(r["operands"], 16) for r in rows[:-2]] == list(range(108))
                assert rows[-2]["operands"] == "00 08 5f"
            if room_id == "vac_room_0":
                from field_blocker_report import scan_entry

                assert grid(filename, number)[:2] == (184, 112)
                assert field.actor_allocation_order(entities) == [17, 18, 19, 20]
                assert entities[14]["stream_offsets"][1] == entities[15]["stream_offsets"][1]
                table = field.scene.ptr_at(data, field.scene.root(data) + 16)
                assert field.scene.ptr_at(data, table + 7 * 4) == 0x7C
                assert data[0x230:0x23C] == bytes.fromhex("0580053c 602ba524 09f84000")
                rows, stops = scan_entry(data, entities[15]["stream_offsets"][2])
                assert not stops and [(r["opcode"], r["operands"]) for r in rows[-4:]] == [
                    (0x4A, "00 11"), (9, "19 01"), (0x43, "ff 07"), (0xFD, ""),
                ]
            if room_id == "vd1_room_0":
                from field_blocker_report import scan_entry

                guard, action = entities[2]["stream_offsets"][1:]
                assert data.startswith(bytes.fromhex("11 62 14 ff 03 07 c5 01 05 06"), guard)
                rows, stops = scan_entry(data, action)
                assert not stops
                assert [(r["opcode"], r["operands"]) for r in rows if r["opcode"] in (0x2F, 0x45)] == [
                    (0x2F, "82 fc"), (0x45, "62"),
                ]
                for ptr in entities[12]["stream_offsets"][:2]:
                    assert data.startswith(bytes.fromhex("19 3d 08 c3 80 06"), ptr)
            if room_id == "vaad_room_1":
                from field_blocker_report import scan_entry

                order = field.actor_allocation_order(entities)
                assert order == list(range(7, 22))
                assert [entities[order[slot]]["id"] for slot in (3, 6, 4, 7, 8, 9)] == [4, 141, 118, 150, 140, 157]
                assert [(entities[i]["x_half"], entities[i]["y_half"]) for i in (14, 15, 16)] == [(99, 99)] * 3
                assert mword(0x80171B98) == 1 and mword(0x80171BA0) == 0
                assert mword(0x80171CD0) >> 16 == 0x042C
                for i, count in enumerate((9, 30, 34, 21, 22, 31, 19)):
                    rows, stops = scan_entry(data, entities[i]["stream_offsets"][2])
                    assert not stops and len(rows) == count
                    routes = ["00 ff ff"] if i in (1, 2) else ["fa 0b 00 00 65 82"] if i in (5, 6) else []
                    assert [r["operands"] for r in rows if r["opcode"] == 3] == routes
                assert field.switch_2f_targets(data, 0x8510) == {0: 0x8513, 1: 0x8521}
                assert data[0x858C:0x8591] == bytes.fromhex("11 08 02 31 fd")
                guard = entities[5]["stream_offsets"][1]
                assert data[guard:guard + 9] == bytes.fromhex("10 17 07 21 20 08 21 40 06")
                assert field.nearest_walkable(grid(filename, 0), 2040, 2040) == (368, 496)
                assert next(row["file"] for row in file_slots if row["region"] == 11 and row["index"] == 0).endswith("/VAC.BIN")
                assert field.nearest_walkable(grid("/VAC.BIN", 0), 808, 1040) == (808, 880)
            if room_id == "va2_room_0":
                from battle_placement import directory_encounters, scripted_directory
                from field_blocker_report import scan_entry
                from field_scenery import room_templates

                assert entities[28]["stream_offsets"][2] == entities[32]["stream_offsets"][2]
                assert (entities[28]["x_half"], entities[28]["y_half"]) == (254, 254)
                assert room_templates(data, number) == tuple(range(8))
                for i in (35, 36, 37):
                    rows, stops = scan_entry(data, entities[i]["stream_offsets"][2])
                    assert not stops
                    assert [(r["opcode"], r["operands"]) for r in rows if r["opcode"] in (9, 0x47)] == [
                        (9, "22 08"), (0x47, "00"),
                    ]
                directory = scripted_directory(data, section, 0, field.scene.RAM_BASE)
                assert directory == 0x40604
                _, (formation,) = directory_encounters(data, directory, field.scene.RAM_BASE)
                assert formation["roster"] == [3, 2, 1, 0, 0, 0]
            if room_id == "vb6_room_0":
                from field_blocker_report import scan_entry

                assert mword(0x80171C2C + 2 * 0x6C) & 0xFFFF == 0x0445
                assert data.startswith(bytes.fromhex("41 6c 03 01 03 1e fd"), entities[0]["stream_offsets"][2])
                assert data.startswith(bytes.fromhex("07 0f 08 08 0f 10 06"), entities[6]["stream_offsets"][1])
                rows, stops = scan_entry(data, entities[7]["stream_offsets"][2])
                assert not stops and len(rows) == 32
                assert [(r["opcode"], r["operands"]) for r in rows[-4:]] == [
                    (0x37, ""), (0x38, ""), (9, "0f 10"), (0xfd, ""),
                ]
            if room_id == "vb5_room_0":
                assert 1 not in field.AREA_ROOM_ID[filename]
            if room_id == "vb5ag_room_0":
                assert (entities[4]["x_half"], entities[4]["y_half"]) == (255, 255)
            candidates.append((filename, number, room_id))
            signatures[room_id] = {index: "flag_room:" + kind for index, kind in programs.items()}
            continue
        if not entities:
            candidates.append((filename, number, room_id))
            signatures[room_id] = {}
            continue
        if (boat := boat_room_signature(data, entities, filename, number, section)) is not None:
            candidates.append((filename, number, room_id))
            signatures[room_id] = boat
            continue
        if (graph_room := graph_dialogue_signature(data, entities, filename, number, half_width, half_height, room_id, section)) is not None:
            programs, _, _ = graph_room
            candidates.append((filename, number, room_id))
            signatures[room_id] = programs
            continue
        if filename.startswith("/VB5") and len(entities) <= 4:
            menus = [elevator_arms(data, entity) for entity in entities]
            if all(menus):
                destinations = {}
                for menu in menus:
                    for point, target, _, _ in menu:
                        dest_id = field.cross_area_room(filename, point, target, file_slots)
                        if dest_id not in field.ROOM_TO_SRC:
                            break
                        dest_file, dest_room = field.ROOM_TO_SRC[dest_id]
                        if dest_room != target or "1" not in grid(dest_file, dest_room)[2]:
                            break
                        destinations[dest_id] = (dest_file, dest_room, dest_id)
                    else:
                        continue
                    break
                else:
                    candidates.append((filename, number, room_id))
                    signatures[room_id] = {idx: f"choice_{len(menu)}" for idx, menu in enumerate(menus)}
                continue
        targets = {}
        programs = {}
        services = 0
        talks = 0
        residents = 0
        chests = 0
        crosses = 0
        local_exits = 0
        menus = {e["index"]: menu for e in entities if (menu := local_choice(data, e)) is not None}
        if len(menus) > 1:
            continue
        has_inn = any(menu[0] == "inn" for menu in menus.values())
        offers = [(e, cid) for e in entities if (cid := recruit_offer(data, e))]
        shops = {e["index"]: shop for e in entities if (shop := shared_shop_offer(data, e))}
        shared_cid = None
        if shops:
            primary = [idx for idx, (_, is_primary, _) in shops.items() if is_primary]
            if menus or offers or len(primary) != 1 or len(shops) > 2 or len({row[0] for row in shops.values()}) != 1:
                continue
            shared_cid, _, reload_xy = shops[primary[0]]
            if shared_cid in (72, 87):
                successor = primary[0] + 1
                if (successor >= len(entities)
                        or not entities[primary[0]]["x_half"] or not entities[primary[0]]["y_half"]
                        or field.interaction_actor_candidates(data, entities, successor) != primary):
                    continue
                if shared_cid == 72 and set(shops) != {primary[0], successor}:
                    continue
                if shared_cid == 87 and shared_shop_companion(data, entities[successor], shared_cid) != "recruit_reply":
                    continue
            else:
                residents_by_kind = defaultdict(list)
                for e in entities:
                    kind = shared_shop_companion(data, e, shared_cid)
                    if kind in ("resident", "replacement"):
                        residents_by_kind[kind].append((e["x_half"], e["y_half"]))
                if (len(residents_by_kind["resident"]) != 1
                        or residents_by_kind["resident"] != residents_by_kind["replacement"]):
                    continue
                destination = field.AREA_ROOM_ID[filename].get(0)
                if not reload_xy or not destination or "1" not in grid(filename, 0)[2]:
                    continue
                targets[destination] = (filename, 0, destination)
        reply_index = None
        recruit_service = False
        shop_greeting = False
        recruit_cid = None
        if offers:
            owner, recruit_cid = offers[0]
            if (len(offers) != 1 or menus
                    or owner["x_half"] >= half_width or owner["y_half"] >= half_height):
                continue
            if recruit_cid != 70:
                if owner["index"] + 1 >= len(entities):
                    continue
                reply = entities[owner["index"] + 1]
                classification, event, stream = reply["stream_offsets"]
                if (reply["id"] != owner["id"] or reply["flags"] != 3 or reply["x_half"] or reply["y_half"]
                        or classification is not None or event is None or stream is None
                        or not data.startswith(b"\x05\x06", event)
                        or not re.compile(recruit_line(reply["id"]) + rb"\xfd", re.DOTALL).match(data, stream)
                        or data[stream + 4] != recruit_cid
                        or field.interaction_actor_candidates(data, entities, reply["index"]) != [owner["index"]]):
                    continue
                reply_index = reply["index"]
        for entity in entities:
            classifier, predicate, action = entity["stream_offsets"]
            if predicate is None or action is None:
                break
            index = entity["index"]
            if shared_cid is not None:
                if index in shops:
                    programs[index] = "shared_shop"
                    talks += 1
                    continue
                companion = shared_shop_companion(data, entity, shared_cid)
                if companion in ("resident", "replacement"):
                    continue
                if companion:
                    programs[index] = companion
                    talks += 1
                    continue
                if entity["id"] or classifier is not None:
                    break
            if offers and index == offers[0][0]["index"]:
                programs[index] = "recruit_offer"
                talks += 1
                continue
            if index == reply_index:
                programs[index] = "recruit_reply"
                talks += 1
                continue
            if recruit_cid == 70:
                if (entity["flags"] == 3 and data.startswith(b"\x05\x06", predicate) and data[action] == 0xFD
                        and ((entity["id"] == 70 and (classifier is None or data.startswith(b"\x11\x46\x06", classifier)))
                             or (entity["id"] == 146 and classifier is not None and data.startswith(b"\x10\x46\x06", classifier)))):
                    continue
                if (entity["flags"] == 2 and not entity["id"] and classifier is None
                        and data.startswith(b"\x11\x46\x05\x06", predicate)
                        and re.compile(recruit_line(70) + rb"\x46\x43\x03.\xfd", re.DOTALL).match(data, action)):
                    if shop_greeting:
                        break
                    shop_greeting = True
                    programs[index] = "shop_greeting"
                    talks += 1
                    continue
            if (offers and ((entity["flags"] == 3 and entity["id"] and classifier is not None and data[classifier] == 6)
                            or (entity["flags"] == 2 and not entity["id"] and classifier is None))
                    and data.startswith(b"\x05\x06", predicate)
                    and re.fullmatch(rb"\x43\x03.\xfd", data[action:action + 4], re.DOTALL)):
                if recruit_service:
                    break
                recruit_service = True
                programs[index] = "standalone_service"
                talks += 1
                continue
            if index in menus:
                programs[index] = menus[index]
                talks += 1
                continue
            if entity["flags"] == 2 and not entity["id"] and data[action] == 0xFD:
                closed = data[predicate:predicate + 3]
                if len(closed) == 3 and closed[0] == 8 and closed[2] and (
                    classifier is None and data.startswith((b"\x06", b"\x05\x06"), predicate + 3)
                    or classifier is not None and data.startswith(closed + b"\x06", classifier)
                    and data.startswith(b"\x05\x06", predicate + 3)
                ):
                    continue
            if entity["flags"] == 0x20 and not entity["id"] and classifier is not None:
                chest = CHEST_SCRIPT.match(data, action)
                closed = data[classifier:classifier + 4]
                if (chest is not None and len(closed) == 4 and closed[0] == 8 and closed[2] != 0
                        and closed[3] == 6 and data.startswith(closed[:3] + b"\x05\x06", predicate)
                        and chest[1] in (None, closed[1:3]) and chest[2][0] in field.RUNTIME_ITEM_BINDINGS
                        and 0 < entity["x_half"] < half_width and 0 < entity["y_half"] < half_height
                        and 1 <= chest[2][0] <= 179):
                    programs[index] = "chest"
                    chests += 1
                    continue
            if data.startswith(b"\x05\x06", predicate):
                if (entity["flags"] in ((3, 7) if has_inn else (3,)) and entity["id"]
                        and classifier is not None and data[classifier] == 6):
                    if data[action] == 0xFD:
                        residents += 1
                        continue
                    if re.fullmatch(rb"\x0b[\x00-\x02]\x04\x00.\x02\x0c\xfd", data[action:action + 8], re.DOTALL):
                        programs[index] = "dialogue"
                        talks += 1
                        continue
                if entity["flags"] == 2 and not entity["id"] and classifier is None:
                    if re.fullmatch(rb"\x0b\x00\x04\x00.\x02\x0c\x46\x43[\x02-\x05].\xfd", data[action:action + 12], re.DOTALL):
                        programs[index] = "service"
                        services += 1
                        continue
                break
            if entity["id"] or entity["flags"] not in (0, 2, 8) or classifier is not None:
                break
            terms = WARP_PREDICATE.match(data, predicate)
            if not terms:
                break
            ranges = {}
            direction = False
            invalid = False
            for term in re.finditer(rb"\x04.|[^\x04]..", terms[0][:-1], re.DOTALL):
                op = term[0][0]
                if op == 4:
                    invalid |= direction
                    direction = True
                elif op in (1, 2, 0x0b, 0x0c):
                    axis = "x" if op in (1, 0x0b) else "y"
                    lo, hi = term[0][1:]
                    lo, hi = lo + (op < 3), hi - (op < 3)
                    invalid |= axis in ranges or lo > hi
                    ranges[axis] = [lo, hi]
            if invalid or not ranges:
                break
            if cross := CROSS_WARP.match(data, action):
                if shared_cid is not None:
                    break
                point, target, x, y = (value[0] for value in cross.groups())
                target_id = field.cross_area_room(filename, point, target, file_slots)
                if target_id not in field.ROOM_TO_SRC:
                    break
                dest_file, dest_room = field.ROOM_TO_SRC[target_id]
                if dest_room != target or field.outside_box_walkable(
                    grid(filename, number), ranges.get("x", []), ranges.get("y", [])
                ) is None:
                    break
                programs[index] = "cross"
                crosses += 1
            else:
                local = LOCAL_WARP.match(data, action)
                if not local:
                    break
                target, x, y = (value[0] for value in local.groups())
                target_id = field.AREA_ROOM_ID[filename].get(target)
                if target_id is None:
                    break
                dest_file, dest_room = filename, target
                programs[index] = local_warp_kind(local)
                local_exits += 1
            width, height, cells = grid(dest_file, dest_room)
            if (cross and (x >= width or y >= height or cells[y * width + x] != "1")) or "1" not in cells:
                break
            targets[target_id] = (dest_file, dest_room, target_id)
        else:
            if (not local_exits or services > 1 or (services and talks)
                    or ((crosses or chests) and (services or talks or residents)) or (crosses and chests)):
                continue
            candidates.append((filename, number, room_id))
            signatures[room_id] = programs

    assert candidates, "field discovery census unexpectedly empty"
    if reference is None:
        reference = field.build_package(art)
    by_room = {binding["room"]: binding for binding in reference["rooms"]}
    schema = reference["schema"]
    result = [by_room[room_id] for _, _, room_id in candidates]
    assert [binding["room"] for binding in result] == [room_id for _, _, room_id in candidates]
    dialogue = ("open_box", "wait_boxes", "text", "wait_for_accept", "close_box", "wait_boxes")
    kinds = {
        ("room_transition",): "exit",
        ("delay", "room_transition"): "delayed_exit",
        ("jump", "align_hero", "end_stream", "room_transition"): "cross",
        dialogue + ("end_stream",): "dialogue",
        dialogue + ("wait_event_flags_low2", "service", "end_stream"): "service",
        dialogue[:2] + ("start_or_wait_dialogue",) + dialogue[2:] + ("wait_event_flags_low2", "service", "end_stream"): "shop_greeting",
        ("service", "end_stream"): "standalone_service",
        ("continue_tick", "scenery_stage", "yield_tick", "end_stream"): "stage",
        ("story_or",) + dialogue[:3] + ("choice",) + dialogue[4:] + (
            "wait_event_flags_low2", "branch_choice", "label", "world_mode", "jump",
            "label", "align_hero", "end_stream", "world_transition",
        ): "boat_choice",
        ("chest_grant",) + dialogue + ("wait_event_flags_low2", "delay", "jump", "label")
        + dialogue + dialogue + ("end_stream", "label", "end_stream"): "chest",
    }
    for options in (2, 4):
        tags = dialogue[:3] + ("choice",) + dialogue[4:] + ("branch_choice",)
        kinds[tags + ("label", "room_transition", "end_stream") * options] = f"choice_{options}"
    for greeting_wait in (False, True):
        for save_wait in (False, True):
            wait = ("wait_event_flags_low2",)
            tags = (
                dialogue + wait * greeting_wait + dialogue[:3] + ("choice",) + dialogue[4:] + wait
                + ("branch_choice", "label", "inn_stay", "end_stream", "label", "end_stream", "label")
                + wait * save_wait + ("end_stream",)
            )
            kinds[tags] = ("inn", greeting_wait, save_wait)
    kinds[dialogue + dialogue[:3] + ("choice",) + dialogue[4:]
          + ("branch_choice", "label", "fade_out", "fade_in", "end_stream", "label", "end_stream")] = ("fade_choice",)
    for binding in result:
        if binding["room"] == "vd1_room_6":
            population = binding["population"]
            assert population["schema"] == "suikoden-scene-population/4"
            assert population["entities"][21]["event"]["status"] == "source_only"
            assert [actor["entity"] for actor in binding["actors"]] == [2, 5, 8, 11, 20, 22]
            for actor, a, b in ((5, 6, 7), (8, 9, 10), (11, 12, 13)):
                resident, pre, post = (population["entities"][i] for i in (actor, a, b))
                assert resident["resource_domain"] == "active_party_character"
                assert resident["position"] == pre["position"] == post["position"]
                assert all(p["record_role"] == "event" and p["classification"]["terms"] == [] for p in (pre, post))
        if binding["room"] == "vb6_room_6":
            check_kobold_village_binding(binding)
            continue
        if binding["room"] == "vc6_room_14":
            assert binding["content"]["schema"] == "suikoden-event-ir/29"
            assert binding["dialogue"]["schema"] == "suikoden-field-dialogue/9"
            assert [a["entity"] for a in binding["actors"]] == [4]
            programs = {p["entity"]: p for p in binding["content"]["programs"]}
            assert list(programs) == [0, 1, 2, 4, 5, 6, 7, 9, 10]
            for i in (1, 5):
                assert programs[i]["commands"][1:3] == [
                    {"kind": "place_hero", "x": 2040, "y": 2040}, {"kind": "set_camera", "x": 0, "y": 112},
                ]
            assert programs[10]["commands"][1:3] == [
                {"kind": "scenery_stage", "scenery_object": 0}, {"kind": "scenery_append", "scenery_object": 1},
            ]
            assert programs[7]["commands"][-2] == {"kind": "battle", "battle": "duel:shu_kwanda", "defeat_ends_run": True}
            choice = programs[4]["commands"]
            assert choice[12] == {"kind": "branch_choice", "target": 15}
            assert choice[14] == {"kind": "jump", "target": 18}
            assert choice[17] == {"kind": "advance_character", "character": "kwanda", "level_advances": 29}
        if binding["room"] == "vb3_room_28":
            assert binding["content"]["schema"] == "suikoden-event-ir/29"
            assert binding["content"]["forward_branches"]
            assert binding["population"]["schema"] == "suikoden-scene-population/3"
            assert binding["dialogue"]["schema"] == "suikoden-field-dialogue/9"
            assert len(binding["dialogue"]["anchors"]) == 8 and not binding["dialogue"]["prefixes"]
            monster, *proxies = binding["actors"]
            assert [actor["entity"] for actor in binding["actors"]] == [6, 3, 2, 4]
            assert not monster.get("clips") and monster["poses"]
            assert all(actor["clips"] == wheel_clips for actor in proxies)
            assert [actor["scene_actor"]["y"] for actor in proxies] == [88, 272, 272]
            assert len(binding["content"]["tracks"]) == 4
            assert binding["population"]["entities"][6]["event"]["status"] == "source_only"
        if binding["room"] == "vb1_room_5":
            check_seika_school_binding(binding, signatures[binding["room"]])
            continue
        if binding["room"] in ("vb7d_room_0", "vb7d_room_1"):
            check_teo_duel_binding(binding, signatures[binding["room"]])
            continue
        if binding["room"] == "ve1_room_1":
            assert binding["population"]["entities"][14]["event"]["status"] == "source_only"
            assert [actor["entity"] for actor in binding["actors"]] == [0, 1, 2, 3, 4, 5, 7, 9, 10, 11, 12]
        if binding["room"] == "vac_room_16":
            assert binding["population"]["entities"][0]["event"]["status"] == "source_only"
            assert [actor["entity"] for actor in binding["actors"]] == list(range(5, 15))
        if binding["room"] == "vd3_room_0":
            assert [actor["entity"] for actor in binding["actors"]] == [0, 5, 6, 11, 12, 13]
        if not binding["population"]["entities"]:
            assert not binding["actors"] and not binding["population"]["programs"]
            assert not binding["content"]["actors"] and not binding["content"]["tracks"]
            assert not binding["content"]["programs"] and not binding["dialogue"]["anchors"]
        programs = {}
        for program in binding["content"]["programs"]:
            tags = tuple(cmd["kind"] for cmd in program["commands"])
            index = program["entity"]
            assert index not in programs, (binding["room"], index)
            expected = signatures[binding["room"]].get(index)
            if isinstance(expected, str) and expected.startswith("flag_room:"):
                _, kind = expected.split(":", 1)
                if kind == "exit":
                    assert tags[-1] == "room_transition"
                elif kind in ("mina_recruit_dance", "mina_retry_dance"):
                    assert tags.count("branch_choice") == tags.count("choice") == 1
                    assert tags.count("fade_out") == tags.count("fade_in") == 2
                    assert not set(tags) & {"queue_track", "actor_motion", "actor_transition", "place_actor"}
                    if kind == "mina_recruit_dance":
                        assert program["commands"][13]["target"] == 69
                        assert program["commands"][23] == {"kind": "place_hero", "x": 344, "y": 120}
                        assert program["commands"][67] == {"kind": "party_join", "character": "mina", "level_advances": 13}
                        assert tags[-1] == "room_transition"
                    else:
                        assert program["owner_actors"] == ["vd1_room_6_actor_02_061"]
                        assert program["commands"][13]["target"] == 29
                        assert program["commands"][37] == {"kind": "place_hero", "x": 280, "y": 152}
                        assert "party_join" not in tags and tags[-1] == "end_stream"
                elif kind == "mina_reply":
                    assert tags.count("text") == 1 and tags[-2:] == ("wait_event_flags_low2", "end_stream")
                    assert program["selection"] == [{"kind": "recruit_absent" if index in (6, 9, 12) else "recruit_ever", "index": 61}]
                elif kind == "mina_departure":
                    assert tags.count("text") == 3 and tags[0] == "story_or" and tags[-1] == "room_transition"
                    assert program["commands"][0]["flag"] == {"id": "scenario_0195", "mask": 64}
                elif kind == "mina_inn":
                    assert program["commands"][16] == {"kind": "inn_stay", "amount": 170}
                    assert program["commands"][14] == {"kind": "branch_choice", "target": 18}
                elif kind == "mina_exit":
                    assert tags == ("delay", "room_transition") and program["commands"][0]["updates"] == 25
                elif kind == "kwanda_resolution":
                    assert tags[-1] == ("room_transition" if index in (0, 2, 4, 6) else "end_stream")
                elif kind == "kimberly_letter":
                    assert len(tags) == 243 and tags.count("text") == 30 and "open_fixed_box" not in tags
                    guard = {"kind": "story_mask_set", "flag": {"id": "scenario_0230", "mask": 64}}
                    flag = {"id": "scenario_0195", "mask": 4}
                    assert program["conditions"] == [guard, {"kind": "story_mask_clear", "flag": flag}]
                    assert program["commands"][0] == {"kind": "story_or", "flag": flag}
                    assert program["commands"][3] == {
                        "kind": "shared_inventory_edit", "inventory": {"take": "mathiu_s_letter__source_90", "failure_target": 4},
                    }
                    fades = [i for i, tag in enumerate(tags) if tag in ("fade_out", "fade_in")]
                    assert [tags[i] for i in fades] == ["fade_out", "fade_in"] * 3
                    assert program["commands"][fades[-2] + 1] == {"kind": "place_hero", "x": 184, "y": 136}
                    assert program["commands"][-3:] == [
                        {"kind": "recruit_toggle", "index": 45},
                        {"kind": "advance_character", "character": "kimberly", "level_advances": 16},
                        {"kind": "end_stream"},
                    ]
                elif kind == "kimberly_reply":
                    assert program["owner_actors"] == ["vd1_room_1_actor_00_045"]
                    assert tags.count("text") == 1 and tags[-1] == "end_stream"
                    assert ("story_or" in tags) == (index == 1)
                elif kind == "kimberly_exit":
                    assert tags == ("delay", "room_transition") and program["commands"][0]["updates"] == 25
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "vd1_room_0", "x": 632, "y": 296}
                elif kind == "kouan_south_exit":
                    assert tags == ("room_transition",)
                    assert program["selection"][-2:] == [{"kind": "hero_y_inclusive", "min": 42, "max": 43},
                                                         {"kind": "pressed_mask", "mask": 16384}]
                elif kind == "kouan_guard_initializer":
                    n = 5 if index == 4 else 2
                    assert program["entry"] == "initialization"
                    assert tags == ("continue_tick",) + ("place_actor",) * (2 * n) + ("actor_transition",) * n + ("yield_tick", "end_stream")
                elif kind == "kouan_guard_warning":
                    assert tags.count("text") == 2 and tags[-4:] == ("delay", "story_or", "align_hero", "end_stream")
                elif kind == "kouan_rescue_battle":
                    assert program["selection"][-1] == {"kind": "party_absent", "index": 30}
                    assert program["commands"][-4:] == [
                        {"kind": "party_join", "character": "lepant", "level_advances": 17},
                        {"kind": "delay", "updates": 50, "wait": {"kind": "delay", "id": "delay"}},
                        {"kind": "battle", "battle": "vb3_dir_67da4_1", "defeat_ends_run": True}, {"kind": "end_stream"},
                    ]
                elif kind == "sarady_world_return":
                    assert program["commands"] == [{"kind": "world_transition", "return_to_entry": True}]
                elif kind == "sarady_arrival":
                    assert tags.count("text") == 2 and tags[0] == "align_hero"
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0008", "mask": 128}}, {"kind": "end_stream"},
                    ]
                elif kind == "kwaba_walk_exit":
                    assert tags == ("room_transition",)
                    cell = 44 if index == 0 else 6
                    assert program["selection"] == [{"kind": "hero_y_inclusive", "min": cell, "max": cell}]
                elif kind == "kwaba_main_scene":
                    assert tags.count("text") == 15 and tags.count("delay") == 8 and tags.count("align_hero") == 3
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "va6_room_2", "x": 184, "y": 56}
                elif kind == "kwaba_refusal":
                    assert tags.count("text") == 1 and tags[-2:] == ("align_hero", "end_stream")
                    assert (program["commands"][-2]["x"], program["commands"][-2]["y"]) == (248, 136 if index == 3 else 184)
                elif kind == "warriors_house_scene":
                    assert not {"queue_track", "actor_motion", "place_actor"}.intersection(tags)
                    if index == 0:
                        assert tags.count("text") == 16 and tags[-1] == "room_transition"
                        assert [k for k in tags if k.startswith("fade_")] == ["fade_out", "fade_in"]
                        assert program["commands"][-1] == {"kind": "room_transition", "destination": "ve1_room_1", "x": 160, "y": 192}
                    else:
                        assert tags[-1] == "end_stream"
                        assert tags.count("text") == {3: 12, 5: 1, 9: 2, 10: 7, 11: 1, 13: 1}[index]
                elif kind == "warriors_house_reply":
                    assert tags.count("text") == 1 and tags[-1] == "end_stream"
                elif kind.startswith("final_court_"):
                    if kind == "final_court_talk":
                        assert tags.count("text") == 5 and tags[-2:] == ("story_or", "end_stream")
                        assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == [200, 100, 50, 50]
                    elif kind == "final_court_recruit_reply":
                        assert tags.count("text") == 1 and tags[-2:] == ("story_or", "end_stream")
                        assert program["selection"] == [{"kind": "recruit_present", "index": 6}]
                    else:
                        assert kind == "final_court_departure" and tags.count("text") == 7
                        assert tags[-4:] == ("delay", "fade_out", "delay", "room_transition")
                        assert program["commands"][-1] == {"kind": "room_transition", "destination": "vac_room_15", "x": 0, "y": 240}
                elif kind == "manor_departure":
                    assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == [50, 25, 25, 25, 10, 75]
                    assert program["commands"][-3:] == [
                        {"kind": "wait_event_flags_low2"},
                        {"kind": "delay", "updates": 75, "wait": {"kind": "delay", "id": "delay"}},
                        {"kind": "room_transition", "destination": "va1_room_1", "x": 80, "y": 88},
                    ]
                elif kind == "astral_init":
                    assert program["commands"] == [
                        {"kind": "continue_tick"}, {"kind": "place_hero", "x": 184, "y": 552},
                        {"kind": "actor_transition", "actor": "hero", "transition": 1},
                        {"kind": "set_camera", "x": 32, "y": 32}, {"kind": "yield_tick"}, {"kind": "end_stream"},
                    ]
                elif kind == "astral_reward":
                    grant = tags.index("shared_inventory_edit")
                    assert program["commands"][grant:] == [
                        {"kind": "shared_inventory_edit", "inventory": {"give": "astral_conclusions", "failure_target": grant + 1}},
                        {"kind": "story_or", "flag": {"id": "scenario_0002", "mask": 4}}, {"kind": "end_stream"},
                    ]
                elif kind == "krin_departure":
                    assert program["selection"] == [{"kind": "party_contains", "index": 15}]
                    assert program["commands"][-3:] == [
                        {"kind": "party_leave", "character": "krin"},
                        {"kind": "story_or", "flag": {"id": "scenario_0045", "mask": 2}}, {"kind": "end_stream"},
                    ]
                elif kind == "krin_reply":
                    assert program["owner_actors"] == ["vz3_room_3_actor_01_136"]
                    assert tags.count("text") == 1 and tags[-1] == "end_stream"
                elif kind == "pannu_door":
                    assert tags == ("delay", "room_transition")
                    assert program["commands"][0]["updates"] == 10
                    assert program["selection"][-1] == {"kind": "pressed_mask", "mask": 4096}
                    assert program["commands"][1]["destination"] == f"vc4_room_{index + 1}"
                elif kind == "pannu_story":
                    search = binding["room"] == "vc4_room_1"
                    mask = 32 if search else 64
                    assert program["conditions"][0] == {"kind": "story_mask_clear", "flag": {"id": "scenario_0017", "mask": mask}}
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0017", "mask": mask}}, {"kind": "end_stream"},
                    ]
                    assert [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "align_hero"] == (
                        [(248, 296)] if search else [(184, 176)]
                    )
                elif kind == "pannu_reply":
                    assert program["owner_actors"] == ["vc4_room_9_actor_02_009"]
                    assert "text" in tags and tags[-1] == "end_stream"
                elif kind == "pannu_departure":
                    assert tags[-4:] == ("story_or", "fade_out", "delay", "room_transition")
                    assert program["commands"][-2]["updates"] == 125
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "vc4_room_11", "x": 184, "y": 72}
                elif kind == "soniere_warning":
                    assert "text" in tags and tags[-2:] == ("align_hero", "end_stream")
                    assert program["commands"][-2]["x"] == 296 and program["commands"][-2]["y"] == 120
                    assert program["selection"][-1] == {"kind": "pressed_mask", "mask": 4096}
                elif kind == "soniere_entrance":
                    assert tags == ("delay", "room_transition")
                    assert program["commands"][0]["updates"] == 25
                    assert program["commands"][1] == {"kind": "room_transition", "destination": "vd5_room_1", "x": 376, "y": 720}
                elif kind == "kalekka_watch":
                    assert program["conditions"] == [
                        {"kind": "story_mask_set", "flag": {"id": "scenario_0213", "mask": 4 << index}},
                        {"kind": "story_mask_clear", "flag": {"id": "scenario_0205", "mask": 8}},
                    ]
                    assert program["commands"][0] == {"kind": "story_or", "flag": {"id": "scenario_0205", "mask": 8}}
                    assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == ([25] * 4 if index == 0 else [])
                    assert program["commands"][-2:] == [
                        {"kind": "align_hero", "x": 168, "y": 136, "wait": {"kind": "alignment", "id": "alignment"}},
                        {"kind": "end_stream"},
                    ]
                elif kind == "shasarazade_entry":
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": {"id": "scenario_0022", "mask": 64}}]
                    assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == [100, 25]
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0022", "mask": 64}},
                        {"kind": "room_transition", "destination": "vh1_room_1", "x": 248, "y": 264},
                    ]
                elif kind == "shasarazade_watch":
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0022", "mask": 32}}, {"kind": "end_stream"},
                    ]
                    assert [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "align_hero"] == [(248, 240)]
                elif kind == "seika_entrance":
                    assert "text" in tags and tags[-3:] == ("story_or", "align_hero", "end_stream")
                    assert program["commands"][-3]["flag"] == {"id": "scenario_0010", "mask": 128}
                    assert (program["commands"][-2]["x"], program["commands"][-2]["y"]) == (376, 264)
                elif kind == "seika_world":
                    assert tags == ("story_or", "world_transition")
                    assert program["commands"][0]["flag"] == {"id": "scenario_0039", "mask": 1}
                    assert program["commands"][1] == {"kind": "world_transition", "retain_world_region": True, "x": 96, "y": 22}
                elif kind in ("seika_reunion", "seika_reply"):
                    assert program.get("owner_actors") == (None if index == 12 else ["vb1_room_0_actor_12_027"])
                    flag = {"id": "scenario_0045", "mask": 1} if index == 14 else {"id": "scenario_0010", "mask": 32}
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": flag}, {"kind": "end_stream"},
                    ]
                elif kind == "kouan_world":
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0039", "mask": 4}},
                        {"kind": "story_or", "flag": {"id": "scenario_0047", "mask": 128}},
                        {"kind": "world_transition", "return_to_entry": True},
                    ]
                elif kind == "kouan_krin":
                    assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == [25, 15, 25, 25, 50]
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0047", "mask": 64}},
                        {"kind": "room_transition", "destination": "vb3_room_11", "x": 280, "y": 128},
                    ]
                    assert not any(tag.startswith("scenery_") for tag in tags)
                elif kind == "palace_war_init":
                    assert tags == ("continue_tick", "place_hero", "set_camera", "yield_tick", "end_stream")
                    assert program["commands"][1:3] == [
                        {"kind": "place_hero", "x": 2040, "y": 2040}, {"kind": "set_camera", "x": 48, "y": 112},
                    ]
                elif kind == "palace_war_foyer":
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0033", "mask": 1 if index == 1 else 4}},
                        {"kind": "room_transition", "destination": "vaad_room_1", "x": 368, "y": 496},
                    ]
                elif kind == "palace_war":
                    assert program["commands"][-4:] == [
                        {"kind": "battle", "battle": "war:gregminster", "defeat_ends_run": True},
                        {"kind": "jump", "target": len(tags) - 1}, {"kind": "end_stream"},
                        {"kind": "room_transition", "destination": "vaad_room_1", "x": 192, "y": 256, "world_entry": "world_a_point_11"},
                    ]
                    assert [a["entity"] for a in binding["actors"]] == [4, 5]
                elif kind == "palace_recruit_debug":
                    assert [c["index"] for c in program["commands"] if c["kind"] == "recruit_toggle"] == list(range(108))
                    assert program["commands"][-2:] == [
                        {"kind": "party_join", "character": "hero", "level_advances": 95}, {"kind": "end_stream"},
                    ]
                elif kind == "gregminster_muster_init":
                    assert tags == ("continue_tick", "place_hero", *("place_actor",) * 8, "yield_tick", "end_stream")
                    assert program["commands"][1] == {"kind": "place_hero", "x": 808, "y": 960}
                    assert [c["y"] for c in program["commands"] if c["kind"] == "place_actor" and "y" in c] == [984, 1000, 1016, 1016]
                elif kind == "gregminster_muster":
                    assert [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "align_hero"] == [(808, 800)]
                    assert [c["character"] for c in program["commands"] if c["kind"] == "party_load"] == ["viktor", "flik"]
                    assert [c["area"] for c in program["commands"] if c["kind"] == "area_action"] == [
                        {"kind": "auxiliary_party_add", "character": 35}, {"kind": "auxiliary_party_add", "character": 17},
                    ]
                    assert tags[-3:] == ("story_or", "party_select", "end_stream")
                elif kind == "milich_choice":
                    assert program["selection"] == [{"kind": "recruit_absent", "index": 98}, {"kind": "stage_at_least", "min": 3}]
                    assert tags.count("choice") == tags.count("branch_choice") == tags.count("recruit_toggle") == 1
                    assert program["commands"][tags.index("recruit_toggle")] == {"kind": "recruit_toggle", "index": 98}
                    assert all(binding["population"]["entities"][i]["event"]["status"] == "source_only" for i in (0, 14))
                elif kind == "milich_reply":
                    assert program["selection"] == [{"kind": "recruit_ever", "index": 61}]
                    assert binding["population"]["entities"][12]["classification"]["terms"] == [
                        {"kind": "story_mask_clear", "flag": {"id": "scenario_0195", "mask": 128}},
                    ]
                elif kind == "milich_camera":
                    assert tags == ("actor_transition", "camera_push", "end_stream")
                    assert program["commands"][1]["push"]["updates"] == 8
                    if index == 23:
                        assert program["commands"][1]["push"] == {"dx": -16, "dy": 8, "updates": 8, "repeats": 2}
                elif kind == "palace_debrief_init":
                    assert program["entry"] == "initialization" and len(tags) == (8 if index == 0 else 20)
                    assert tags[0] == "continue_tick" and tags[-2:] == ("yield_tick", "end_stream")
                    assert program["commands"][3:6] == [
                        {"kind": "place_hero", "x": 176, "y": 280},
                        {"kind": "actor_transition", "actor": "hero", "transition": 1},
                        {"kind": "set_camera", "x": 24, "y": 168 if index == 0 else 0},
                    ]
                    if index == 3:
                        assert program["commands"][-5:-2] == [
                            {"kind": "place_actor", "x": 224, "actor": "vaad_room_1_actor_16_157"},
                            {"kind": "place_actor", "y": 264, "actor": "vaad_room_1_actor_16_157"},
                            {"kind": "actor_transition", "transition": 0, "actor": "vaad_room_1_actor_15_140"},
                        ]
                    assert [a["entity"] for a in binding["actors"]] == list(range(7, 22))
                    assert all(e["event"]["status"] == "source_only" for e in binding["population"]["entities"][7:])
                elif kind == "palace_debrief":
                    assert len(tags) == {1: 31, 2: 37, 4: 21, 5: 37, 6: 23}[index]
                    assert binding["content"]["schema"] == "suikoden-event-ir/27"
                    assert binding["population"]["schema"] == "suikoden-scene-population/3"
                    assert not binding["content"]["tracks"]
                    assert program["selection"] == ([{"kind": "recruit_present", "index": 23}] if index == 5 else [])
                    assert program["commands"][-2] == {
                        "kind": "story_or", "flag": {"id": "scenario_0033", "mask": {1: 2, 2: 8, 4: 32, 5: 64, 6: 64}[index]},
                    }
                    if index == 2:
                        assert program["commands"][13:15] == [{"kind": "branch_choice", "target": 22}, {"kind": "label"}]
                        assert tags[22] == "label"
                    tail = ({"kind": "end_stream"} if index == 4 else
                            {"kind": "room_transition", "destination": "vaad_room_0", "x": 368, "y": 496} if index < 4 else
                            {"kind": "room_transition", "destination": "vac_room_0", "x": 808, "y": 880, "world_entry": "world_z_point_0"})
                    assert program["commands"][-1] == tail
                elif kind == "kouan_storehouse":
                    assert tags[-1] == "end_stream"
                    assert [(row["x"], row["y"]) for row in program["commands"] if row["kind"] == "align_hero"] == [(120, 192), (64, 200)]
                    assert tags.count("text") == (1 if index == 4 else 2)
                    assert ("story_or" in tags) == (index == 5)
                elif kind == "kirinji_reward":
                    assert tags[0] == "align_hero" and tags.count("text") == 5
                    flag = {"id": "scenario_0013", "mask": 16}
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["commands"][-3:] == [
                        {"kind": "shared_inventory_edit", "inventory": {"give": "kirinji", "failure_target": 43}},
                        {"kind": "story_or", "flag": flag}, {"kind": "end_stream"},
                    ]
                elif kind == "kirinji_stage":
                    assert program["entry"] == "initialization"
                    assert tags == ("continue_tick", "scenery_stage", "yield_tick", "end_stream")
                    assert program["commands"][1]["scenery_object"] == 12
                elif kind == "wheel_door":
                    target, x, y = [(20, 72, 312), (29, 152, 224)][index]
                    assert program["commands"] == [{"kind": "room_transition", "destination": f"vb3_room_{target}", "x": x, "y": y}]
                elif kind == "wheel_spin":
                    commands = program["commands"]
                    assert len(commands) == 141
                    assert commands[8] == {"kind": "branch_wheel", "targets": [9, 21, 101, 36, 53, 68, 92]}
                    assert [commands[n]["kind"] for n in commands[8]["targets"]] == [
                        "play_sound" if 0x52A in wheel_cues else "label", *["label"] * 6,
                    ]
                    expected_cues = [0x52A, 0x505, 0x505, 0x52A, 0x52A, 0x505, 0x52A]
                    assert [cmd["cue"] for cmd in commands if cmd["kind"] == "play_sound"] == [
                        cue for cue in expected_cues if cue in wheel_cues
                    ]
                    assert commands[51] == {"kind": "battle", "battle": "vb3_wheel_monster", "defeat_ends_run": True}
                    for grant, failure, item in ((81, 126, "dragon_seal_incense" if index == 2 else "fortune_rune_piece"), (114, 133, "medicine")):
                        assert commands[grant] == {"kind": "chest_grant", "item_name": item, "failure_target": failure}
                        assert commands[grant + 2] == commands[failure + 1]
                        assert commands[failure + (5 if grant == 81 else 6)] == {"kind": "item_overload", "item_name": item}
                elif kind == "wheel_return":
                    assert len(tags) == 20 and tags.count("queue_track") == 2
                    assert program["commands"][7] == {"kind": "wheel_turn", "updates": 90}
                    assert program["commands"][-3] == {"kind": "place_hero", "x": 168, "y": 328}
                elif kind == "wheel_watch":
                    flag = {"id": "scenario_0044", "mask": 1}
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["selection"] == [{"kind": "has_item", "index": 80, "require_key": False}]
                    assert program["commands"] == [{"kind": "story_or", "flag": flag}, {"kind": "end_stream"}]
                elif kind == "patrol_battle":
                    flag = {"id": "scenario_0027", "mask": 4 << (index - 3)}
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": flag},
                        {"kind": "battle", "battle": "vad_dir_76150_1", "defeat_ends_run": True}, {"kind": "end_stream"},
                    ]
                elif kind == "forest_gate":
                    assert tags == ("align_hero", "end_stream")
                    assert program["selection"] == [
                        {"kind": "hero_x_inclusive", "min": 60, "max": 60},
                        *({"kind": "party_absent", "index": member} for member in (4, 9, 75, 51)),
                    ]
                elif kind == "delayed_exit":
                    assert tags == ("delay", "room_transition")
                    assert program["commands"][0]["updates"] == 10
                elif kind == "inn_hall_reply":
                    assert program["commands"][-3:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0006", "mask": 1}},
                        {"kind": "align_hero", "x": 120, "y": 64, "wait": {"kind": "alignment", "id": "alignment"}},
                        {"kind": "end_stream"},
                    ]
                elif kind == "bandit_intro":
                    assert program["commands"][-3:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0006", "mask": 16}},
                        {"kind": "party_leave", "character": "viktor"}, {"kind": "end_stream"},
                    ]
                elif kind == "sonya_reply":
                    assert program["owner_actors"] == ["va1_room_7_actor_03_010"]
                    assert tags.count("text") == (2 if index == 5 else 1)
                    assert tags.count("wait_event_flags_low2") == (1 if index == 5 else 0)
                    assert tags[-1] == "end_stream"
                elif kind == "vz1_delay_only":
                    delays = [250, 250] if index == 4 else [250, 25, 25, 250]
                    assert tags == ("delay",) * len(delays) + ("end_stream",)
                    assert [c["updates"] for c in program["commands"][:-1]] == delays
                    assert not program["conditions"] and program["trigger"] == "none"
                    assert program["selection"] == ([{"kind": "recruit_present", "index": 2}] if index == 4 else [])
                    assert not binding["actors"] and not binding["content"]["actors"] and not binding["dialogue"]["anchors"]
                    assert binding["content"]["schema"] == "suikoden-event-ir/1"
                    assert binding["population"]["schema"] == "suikoden-scene-population/3"
                    pump = binding["population"]["entities"][3]
                    assert pump["initialization_order"] == 0
                    assert pump["event"]["status"] == "source_only" and pump["event"]["program_id"] is None
                elif kind == "toran_welcome_hall":
                    pop = binding["population"]["entities"]
                    assert [a["entity"] for a in binding["actors"]] == [4, 7, 8, 9, 11, 12, 15, 17, 20, 41, 42]
                    assert [e["source_order"] for e in pop if e["event"]["status"] == "source_only"] == [4, 6, 12, 14, 19]
                    if index < 4:
                        room, x, y = ((6, 136, 216), (7, 248, 216), (1, 304, 112), (2, 56, 120))[index]
                        assert program["commands"] == [{"kind": "room_transition", "destination": f"vb5a1_room_{room}", "x": x, "y": y}]
                    elif index == 5:
                        assert program["selection"][-2:] == [{"kind": "party_absent", "index": 46}, {"kind": "recruit_present", "index": 46}]
                        for i in (5, 6, 13):
                            assert not {"random_chance", "pressed_mask", "party_excludes"}.intersection(
                                t["kind"] for t in pop[i]["event_selection"]["terms"]
                            )
                        assert tags.count("align_hero") == 3 and tags.count("branch_choice") == 1
                        assert not {"service", "inn_stay"}.intersection(tags)
                    elif index == 11:
                        assert program["commands"][-2:] == [{"kind": "service", "facility": "storage"}, {"kind": "end_stream"}]
                    elif index == 15:
                        assert program["commands"][-2:] == [
                            {"kind": "story_or", "flag": {"id": "scenario_0019", "mask": 16}}, {"kind": "end_stream"},
                        ]
                        assert tags.count("choice") == 1 and "branch_choice" not in tags
                    elif 43 <= index <= 49:
                        assert tags == ("continue_tick",) + ("scenery_stage",) * (12, 3, 3, 3, 17, 18, 1)[index - 43] + ("yield_tick", "end_stream")
                    elif index == 50:
                        assert tags[-4:] == ("label", "align_hero", "end_stream", "room_transition")
                        assert program["commands"][-1] == {"kind": "room_transition", "destination": "vb5a1_room_5", "x": 184, "y": 120}
                    elif index == 51:
                        assert pop[51]["event"]["reference"] == "vb5a1_room_0_intruder_authored"
                        assert program["commands"][6:8] == [
                            {"kind": "party_dismiss"}, {"kind": "battle", "battle": "toran_intruder", "defeat_ends_run": True},
                        ]
                        assert program["commands"][-2:] == [
                            {"kind": "story_or", "flag": {"id": "scenario_0019", "mask": 96}},
                            {"kind": "room_transition", "destination": "vb5a2_room_0", "x": 80, "y": 240},
                        ]
                    else:
                        assert tags.count("text") == 1 and tags[-1] == "end_stream"
                elif kind == "gregminster_opening":
                    pop = binding["population"]["entities"]
                    assert [e["source_order"] for e in pop if e["event"]["status"] == "source_only"] == list(range(45, 54))
                    assert [a["entity"] for a in binding["actors"]] == [27, 28, 29, 30, 32, 33, 35, 37, 38, 45, 46, 54]
                    door_targets = {1: 17, 3: 1, 4: 3, 6: 3, 8: 6, 10: 6, 12: 7, 14: 8,
                                    16: 9, 18: 11, 20: 13, 22: 14, 24: 15, 38: 1}
                    if index in door_targets:
                        assert tags == (("room_transition",) if index in (1, 38) else ("delay", "room_transition"))
                        assert program["commands"][-1]["destination"] == f"va1_room_{door_targets[index]}"
                        if index not in (1, 38):
                            assert program["commands"][0]["updates"] == 10
                    elif index in (0, 43, 44):
                        assert program["commands"][-1] == {"kind": "world_transition", "return_to_entry": True}
                        if index == 43:
                            assert tags.count("branch_choice") == 1 and tags[-3:] == ("story_or", "align_hero", "world_transition")
                            assert (program["commands"][-2]["x"], program["commands"][-2]["y"]) == (808, 872)
                        elif index == 44:
                            assert tags == ("delay", "world_transition") and program["commands"][0]["updates"] == 25
                        else:
                            assert tags == ("world_transition",)
                    elif index == 37:
                        assert tags.count("branch_choice") == tags.count("choice") == 3
                        assert program["commands"][-3] == {"kind": "party_join", "character": "viktor", "level_advances": 6}
                        assert program["commands"][-1] == {"kind": "room_transition", "destination": "va1_room_0", "x": 504, "y": 216}
                    elif index == 39:
                        assert program["commands"][tags.index("party_leave")] == {"kind": "party_leave", "character": "ted"}
                        assert tags.count("story_or") == 6
                    elif index == 40:
                        assert tags == ("story_andnot", "end_stream")
                    elif index == 41:
                        assert program["entry"] == "initialization" and tags == ("story_or", "end_stream")
                        assert program["commands"][0]["flag"] == {"id": "scenario_0005", "mask": 64}
                    else:
                        assert tags.count("text") == (5 if index == 42 else 1) and tags[-1] == "end_stream"
                elif kind == "toran_founding_council":
                    assert [actor["entity"] for actor in binding["actors"]] == [8, 10, 12, 16, 23, 24, 25, 26, 27, 28, 31, 33, 34, 36, 38]
                    assert binding["content"]["schema"] == "suikoden-event-ir/29" and not binding["content"]["tracks"]
                    pop = binding["population"]["entities"]
                    assert all(pop[i]["event"]["status"] == "source_only" for i in (2, 5, 18, 21, 22, 51))
                    if index in (19, 20):
                        assert len(tags) == (176 if index == 19 else 168)
                        assert ("party_select" in tags) == (index == 19)
                        assert {"kind": "party_join", "character": "kirkis", "level_advances": 14} in program["commands"]
                    elif index == 31:
                        assert len(tags) == 119 and tags[-2:] == ("align_hero", "end_stream")
                    elif index in (32, 39):
                        assert {"kind": "battle", "battle": "war:garan", "defeat_ends_run": True} in program["commands"]
                    elif index == 40:
                        assert sum(c.get("if_actor_constructed", False) for c in program["commands"]) == 8
                elif kind == "toran_founding_overnight":
                    assert len(tags) == 19 and tags[-7:] == ("branch_choice", "fade_out", "party_restore", "story_or", "story_or", "fade_in", "end_stream")
                    assert program["commands"][12]["target"] == 18
                elif kind == "toran_founding_rescue":
                    original = next(p for p in binding["content"]["programs"] if p["entity"] == 42)
                    assert program["entry"] == "initialization" and program["commands"] == original["commands"]
                elif kind == "toran_founding_grant":
                    assert len(tags) == 16 and tags[6] == "shared_inventory_edit"
                    assert program["commands"][6]["inventory"]["failure_target"] == 9
                    assert program["owner_actors"] == ["vb5a2_room_0_actor_38_027"]
                elif kind == "gregminster_inn_menu":
                    assert tags.count("branch_choice") == tags.count("inn_stay") == 1
                    assert program["commands"][tags.index("inn_stay")]["amount"] == 30
                    assert "service" not in tags and tags.count("end_stream") == 3
                elif kind == "gregminster_inn_overnight":
                    assert tags[-4:] == ("delay", "fade_out", "delay", "room_transition")
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "va1_room_5", "x": 160, "y": 104}
                    assert binding["population"]["entities"][17]["event"]["status"] == "source_only"
                elif kind == "gregminster_inn_reply":
                    assert tags.count("text") == 1 and tags[-1] == "end_stream"
                    if index in (8, 10, 13):
                        owner, character = {8: (7, 121), 10: (9, 122), 13: (12, 121)}[index]
                        assert program["owner_actors"] == [f"va1_room_3_actor_{owner:02d}_{character:03d}"]
                    if index == 11:
                        assert program["conditions"] == [{"kind": "story_mask_clear", "flag": {"id": "scenario_0005", "mask": 128}}]
                elif kind == "gregminster_inn_departure":
                    assert tags.count("branch_choice") == tags.count("jump") == tags.count("align_hero") == 1
                    assert program["commands"][-2:] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0006", "mask": 2}},
                        {"kind": "room_transition", "destination": "va1_room_0", "x": 584, "y": 648},
                    ]
                elif kind == "forest_map_exit":
                    assert program["commands"] == [{"kind": "world_transition", "return_to_entry": True}]
                    axis, lo, hi = (("x", 0, 1), ("y", 0, 6), ("x", 45, 46), ("y", 41, 42))[index]
                    assert program["selection"] == [{"kind": f"hero_{axis}_inclusive", "min": lo, "max": hi}]
                elif kind == "forest_map_scene":
                    assert tags.count("text") == 12 and tags[0:2] == ("delay", "align_hero")
                    assert tags[-2:] == ("story_or", "end_stream")
                    assert program["commands"][-2]["flag"] == {"id": "scenario_0017", "mask": 2}
                    assert binding["population"]["entities"][4]["event"]["status"] == "source_only"
                    assert [a["entity"] for a in binding["actors"]] == [7]
                elif kind == "forest_map_save":
                    assert program["commands"] == [{"kind": "service", "facility": "save_point"}, {"kind": "end_stream"}]
                elif kind == "forest_map_recruit":
                    assert tags.count("branch_choice") == 1
                    grant = tags.index("shared_inventory_edit")
                    assert program["commands"][grant] == {
                        "kind": "shared_inventory_edit", "inventory": {"give": "suiko_map", "failure_target": grant + 1},
                    }
                    assert program["commands"][tags.index("recruit_toggle")] == {"kind": "recruit_toggle", "index": 58}
                elif kind == "castle_gate_reset":
                    flag = {"id": "scenario_0045", "mask": 8}
                    assert program["trigger"] == "none" and not program["selection"]
                    assert program["conditions"] == [{"kind": "story_mask_set", "flag": flag}]
                    assert program["commands"] == [{"kind": "story_andnot", "flag": flag}, {"kind": "end_stream"}]
                    reset, war = binding["population"]["entities"][7:]
                    assert reset["classification"]["terms"] == [{"kind": "recruit_present", "slot": 100}]
                    assert war["event"]["status"] == "source_only" and war["event"]["program_id"] is None
                    assert [a["entity"] for a in binding["actors"]] == list(range(2, 8))
                elif kind == "toran_muster_teleport":
                    assert program["owner_actors"] == [f"{binding['room']}_actor_07_097"]
                    assert [c for c in program["commands"] if c["kind"] == "service"] == [{"kind": "service", "facility": "teleport"}]
                elif kind == "toran_muster_exit":
                    late = binding["room"] == "vb5cg_room_2"
                    routes = (("vb5c4_room_0", 232, 72, 20), ("vb5c3_room_0", 576, 480, 19)) if late else (
                        ("vb5b4_room_0", 232, 72, 28), ("vb5b2_room_0", 592, 384, 26))
                    dest, x, y, point = routes[index == 20]
                    assert tags[-3:] == ("jump", "end_stream", "room_transition")
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": dest, "x": x, "y": y, "world_point": point}
                    assert binding["population"]["entities"][16]["event"]["status"] == "source_only"
                elif kind == "toran_muster_recruit":
                    assert tags.count("branch_choice") == 2
                    assert program["commands"][-4] == {"kind": "party_join", "character": "sonya", "level_advances": 47}
                elif kind == "toran_muster_init":
                    assert tags == ("continue_tick", "place_actor", "place_actor", "yield_tick", "end_stream")
                    assert [c["actor"] for c in program["commands"][1:3]] == [f"{binding['room']}_actor_23_001"] * 2
                elif kind == "late_toran_departure":
                    assert len(tags) == 57 and tags.count("text") == 7
                    assert tags[-5:] == ("fade_out", "delay", "jump", "end_stream", "room_transition")
                    assert program["commands"][-3]["target"] == len(tags) - 1
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vb9_room_0", "x": 160, "y": 160, "world_point": 43,
                    }
                    late = binding["room"] == "vb5cg_room_3"
                    initializers = [e for e in binding["population"]["entities"] if e["record_role"] == "initialization"]
                    assert [e["source_order"] for e in initializers] == ([4, 8, 9] if late else [7, 8])
                    assert all(e["event"]["status"] == "source_only" and e["event"]["program_id"] is None for e in initializers)
                    assert [a["entity"] for a in binding["actors"]] == ([0, 1, 2] if late else [1, 2, 3])
                elif kind == "council_walk_exit":
                    early = binding["room"] == "vb5b3_room_2"
                    assert tags == ("jump", "align_hero", "end_stream", "room_transition")
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vb5b2_room_0" if early else "vb5c2_room_0",
                        "x": 312, "y": 72, "world_point": 26 if early else 18,
                    }
                elif kind == "council_initializer":
                    assert tags == ("continue_tick", "place_hero", "set_camera", *("place_actor",) * 4, "yield_tick", "end_stream")
                    assert program["commands"][1] == {"kind": "place_hero", "x": 2040, "y": 2040}
                    assert program["commands"][6] == {
                        "kind": "place_actor", "y": 320, "actor": f"{binding['room']}_actor_{index + 3:02d}_115",
                    }
                elif kind == "council_transfer":
                    early = binding["room"] == "vb5b3_room_2"
                    assert tags[-3:] == ("jump", "end_stream", "room_transition")
                    assert program["commands"][-3]["target"] == len(tags) - 1
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vb5bg_room_2" if early else "vb5cg_room_2",
                        "x": 368, "y": 400, "world_point": 24 if early else 16,
                    }
                elif kind == "ceremony_choice":
                    assert tags.count("branch_choice") == 3
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vb5c4_room_6", "x": 272, "y": 240,
                    }
                elif kind == "ceremony_dock":
                    assert tags[-3:] == ("jump", "end_stream", "room_transition")
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vb5cc_room_3", "x": 352, "y": 368, "world_point": 23,
                    }
                    assert program["commands"][-3]["target"] == len(tags) - 1
                    assert ("recruit_toggle" in tags) == (index == 7)
                elif kind == "dock_transfer":
                    assert tags[-5:] == ("fade_out", "delay", "jump", "end_stream", "room_transition")
                    assert ("world_mode" in tags) == (binding["room"] == "vb5cc_room_3")
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vb5bg_room_0", "x": 704, "y": 448, "world_point": 24,
                    }
                elif kind == "seek_world_exit":
                    assert program["commands"] == [
                        {"kind": "room_transition", "destination": "world_f", "x": 744, "y": 424},
                    ]
                elif kind == "castle_founding":
                    from export_scripted_travel import hq_party_dismissal, hq_party_recovery
                    assert program["commands"][tags.index("party_restore")] == hq_party_recovery()["command"]
                    assert program["commands"][tags.index("party_dismiss")] == hq_party_dismissal()["command"]
                    assert tags[-5:] == ("party_restore", "party_dismiss", "jump", "end_stream", "room_transition")
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vb5a2_room_0", "x": 80, "y": 224, "world_point": 34,
                    }
                elif kind == "rockland_mansion_interaction":
                    assert program["trigger"] == "interaction" and tags[-1] == "end_stream"
                    assert binding["population"]["schema"] == "suikoden-scene-population/4"
                    assert binding["content"]["schema"] == "suikoden-event-ir/8"
                    assert binding["dialogue"]["schema"] == "suikoden-field-dialogue/9"
                    placed_event = binding["population"]["entities"][8]
                    assert placed_event["record_role"] == "event" and placed_event["position"]["placement"] == "placed"
                    assert binding["population"]["entities"][25]["event"]["status"] == "source_only"
                elif kind == "rockland_mansion_scene":
                    assert tags.count("wait_event_flags_low2") == 4 and tags[-3:] == ("story_or", "align_hero", "end_stream")
                    assert program["commands"][-3]["flag"] == {"id": "scenario_0007", "mask": 16}
                elif kind == "rockland_mansion_choice":
                    assert program["commands"][135] == {"kind": "branch_choice", "target": 153}
                    assert program["commands"][152] == {"kind": "jump", "target": 162}
                    assert program["commands"][-2]["flag"] == {"id": "scenario_0003", "mask": 32}
                elif kind == "rockland_mansion_departure":
                    assert tags[-3:] == ("story_or", "align_hero", "room_transition")
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "va2_room_0", "x": 448, "y": 176}
                elif kind == "rockland_mansion_battle":
                    mask, encounter, landing = {
                        18: (1, "va2_rescue_pair", (536, 352)), 19: (2, "va2_rescue_pair", (400, 192)),
                        21: (4, "va2_rescue_squad", (72, 232)),
                    }[index]
                    assert tags[-3:] == ("battle", "align_hero", "end_stream")
                    assert program["commands"][tags.index("story_or")]["flag"] == {"id": "scenario_0046", "mask": mask}
                    assert program["commands"][-3] == {"kind": "battle", "battle": encounter, "defeat_ends_run": True}
                    assert (program["commands"][-2]["x"], program["commands"][-2]["y"]) == landing
                elif kind == "rockland_mansion_chest":
                    assert program["commands"][0] == {
                        "kind": "chest_grant", "item_name": "medicine", "failure_target": 10,
                        "flag": {"id": "scenario_0172", "mask": 16},
                    }
                    assert program["commands"][9] == {"kind": "jump", "target": 24}
                    assert tags[23:] == ("end_stream", "label", "end_stream")
                elif kind == "rockland_scenery":
                    assert tags[0] == "continue_tick" and tags[-2:] == ("yield_tick", "end_stream")
                    assert [c["scenery_object"] for c in program["commands"] if c["kind"] == "scenery_append"] == (
                        [41, 42, 43, 44] if index == 30 else [45, 46, 47, 48]
                    )
                    assert [c["scenery_object"] for c in program["commands"] if c["kind"] == "scenery_stage"] == (
                        [39, 40] if index == 30 else []
                    )
                elif kind == "rockland_battle":
                    battle = tags.index("battle")
                    assert program["commands"][battle] == {
                        "kind": "battle", "battle": "va2_s0_e11", "defeat_ends_run": True,
                    }
                    assert tags[battle - 1:battle + 3] == ("story_or", "battle", "align_hero", "end_stream")
                elif kind == "rockland_cups":
                    assert program["commands"] == [{"kind": "service", "facility": "cup_game"}, {"kind": "end_stream"}]
                    assert all(binding["population"]["entities"][i]["event"]["status"] == "source_only"
                               for i in (25, 28, 34))
                elif kind == "forest_world_exit":
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0039", "mask": 16}},
                        {"kind": "room_transition", "destination": "world_b", "x": 768, "y": 744},
                    ]
                elif kind == "forest_greeting":
                    assert tags[-3:] == ("story_or", "align_hero", "end_stream")
                    assert [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "align_hero"] == [
                        (264, 280), (240, 304),
                    ]
                    assert binding["population"]["entities"][6]["event"]["status"] == "source_only"
                elif kind == "ending_passage":
                    assert tags == ("jump", "align_hero", "end_stream", "room_transition")
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vs2_room_0", "x": 344, "y": 200, "world_point": 0,
                    }
                elif kind == "gallery_exit":
                    assert tags == ("room_transition",)
                    assert program["commands"][0]["destination"] == f"vh1_room_{(9, 15, 12, 12, 13, 11)[index]}"
                elif kind == "entrance_story_init":
                    assert program["entry"] == "initialization"
                    flag, mask = {"vz2_room_0": (42, 128), "vz3_room_0": (43, 1),
                                  "vz5_room_0": (43, 2), "va8_room_0": (43, 16)}[binding["room"]]
                    assert program["conditions"] == [
                        {"kind": "story_mask_set", "flag": {"id": "scenario_0033", "mask": 64}},
                    ]
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": {"id": f"scenario_{flag:04d}", "mask": mask}},
                        {"kind": "end_stream"},
                    ]
                elif kind == "seifu_entrance":
                    assert program["trigger"] == "none"
                    assert [actor["entity"] for actor in binding["actors"]] == [2]
                    writes = [c["flag"] for c in program["commands"] if c["kind"] == "story_or"]
                    assert writes == [{"id": "scenario_0003", "mask": 64} if index == 2 else {"id": "scenario_0024", "mask": 128}]
                    assert tags[-1] == "end_stream"
                    if index == 2:
                        cells = [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "align_hero"]
                        assert cells == [(128, 256), (232, 304)]
                    else:
                        assert "align_hero" not in tags
                elif kind == "seifu_init":
                    assert program["entry"] == "initialization"
                    assert program["conditions"] == [{"kind": "story_mask_set", "flag": {"id": "scenario_0033", "mask": 64}}]
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0043", "mask": 8}},
                        {"kind": "end_stream"},
                    ]
                    assert all(binding["population"]["entities"][i]["event"]["status"] == "source_only" for i in (4, 5))
                elif kind == "vault_entry_world":
                    assert tags == ("story_or", "world_transition")
                    assert program["commands"][-1] == {"kind": "world_transition", "return_to_entry": True}
                elif kind == "vault_entry_init":
                    assert tags == ("continue_tick", "story_or", "yield_tick", "end_stream")
                    assert program["commands"][1]["flag"] == {"id": "scenario_0038", "mask": 2}
                    assert binding["population"]["entities"][6]["event"]["status"] == "source_only"
                elif kind == "vault_entry_reply":
                    assert program["owner_actors"] == ["vc3_room_0_actor_02_152"]
                    assert tags[-1] == "end_stream"
                elif kind == "toran_hall_scene":
                    assert tags.count("choice") == 1 and "branch_choice" not in tags
                    assert [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "place_hero"] == [(40, 88)] * 2
                    assert tags[-2:] == ("align_hero", "end_stream")
                    assert not any(tag.startswith("scenery_") for tag in tags)
                    assert binding["population"]["entities"][10]["event"]["status"] == "source_only"
                    assert [a["entity"] for a in binding["actors"]] == [1, 2, 3]
                elif kind == "toran_hall_init":
                    assert tags.count("place_actor") == 4
                    assert tags.count("actor_transition") == (2 if binding["room"] == "vb5c4_room_3" else 0)
                    assert tags[0] == "continue_tick" and tags[-2:] == ("yield_tick", "end_stream")
                elif kind == "toran_hall_choice":
                    assert tags.count("branch_choice") == 3
                    assert tags.count("align_hero") == (2 if binding["room"] == "vb5c4_room_3" else 1)
                elif kind == "toran_hall_reply":
                    if binding["room"] == "vb5c4_room_3":
                        assert tags[-5:] == ("story_or", "fade_out", "delay", "align_hero", "end_stream")
                    else:
                        assert tags[-6:] == ("fade_out", "place_hero", "delay", "fade_in", "story_or", "end_stream")
                elif kind == "castle_relocation_scene":
                    assert tags[43:] == ("fade_out", "delay", "place_hero", "fade_in", "align_hero", "end_stream")
                    assert program["commands"][45] == {"kind": "place_hero", "x": 192, "y": 88}
                    assert tags.count("choice") == 1 and "branch_choice" not in tags
                    assert not any(tag.startswith("scenery_") for tag in tags)
                    assert binding["population"]["entities"][10]["event"]["status"] == "source_only"
                elif kind == "castle_relocation_init":
                    assert tags == ("continue_tick", "place_actor", "place_actor", "actor_transition",
                                    "place_actor", "place_actor", "actor_transition", "yield_tick", "end_stream")
                elif kind == "castle_relocation_choice":
                    assert tags.count("branch_choice") == 3 and tags[-2:] == ("align_hero", "end_stream")
                elif kind == "castle_relocation_reply":
                    assert tags[-3:] == ("story_or", "align_hero", "end_stream")
                elif kind == "castle_relocation_reward":
                    assert program["commands"][15] == {
                        "kind": "shared_inventory_edit", "inventory": {"give": "copper_axe", "failure_target": 16},
                    }
                    assert tags[-5:] == ("fade_out", "delay", "fade_in", "story_or", "end_stream")
                    assert not any(tag.startswith("scenery_") for tag in tags)
                elif kind == "teien_briefing":
                    assert tags[:2] == ("story_or", "align_hero") and tags.count("wait_event_flags_low2") == 3
                    assert tags[-3:] == ("delay", "align_hero", "end_stream")
                elif kind == "teien_recruit":
                    assert program["selection"] == [
                        {"kind": "recruit_absent", "index": 66}, {"kind": "level_at_least", "index": 8, "min": 40},
                        {"kind": "stage_at_least", "min": 2},
                    ]
                    assert program["commands"][13] == {"kind": "branch_choice", "target": 35}
                    assert program["commands"][29:32] == [
                        {"kind": "recruit_toggle", "index": 66}, {"kind": "recruit_toggle", "index": 66},
                        {"kind": "party_join", "character": "eikei", "level_advances": 46},
                    ]
                    assert tags[32:35] == ("fade_out", "fade_in", "jump")
                elif kind in ("teien_board", "teien_board_choice"):
                    assert program["commands"][-1] == {"kind": "world_transition", "destination": "world_j", "x": 56, "y": 103}
                    if kind == "teien_board_choice":
                        assert program["commands"][6:13] == [
                            {"kind": "branch_choice", "target": 9}, {"kind": "label"}, {"kind": "jump", "target": 13},
                            {"kind": "label"}, {"kind": "story_or", "flag": {"id": "scenario_0046", "mask": 95}},
                            {"kind": "align_hero", "x": 696, "y": 296, "wait": {"kind": "alignment", "id": "alignment"}},
                            {"kind": "end_stream"},
                        ]
                    else:
                        assert tags[-2:] == ("wait_event_flags_low2", "world_transition")
                elif kind == "teien_blocked_door":
                    assert tags[-3:] == ("wait_event_flags_low2", "align_hero", "end_stream")
                elif kind == "teien_init":
                    assert tags == ("continue_tick", "story_or", "yield_tick", "end_stream")
                    assert program["commands"][1]["flag"] == {"id": "scenario_0040", "mask": 32}
                    assert all(binding["population"]["entities"][i]["event"]["status"] == "source_only" for i in (14, 15))
                elif kind == "prison_init":
                    assert tags == ("continue_tick", "scenery_stage", "yield_tick", "end_stream")
                    assert program["commands"][1]["scenery_object"] == (index - 17) ^ 1
                    assert program["entry"] == "initialization"
                elif kind == "prison_toggle":
                    swap = tags.index("scenery_restore")
                    assert tags[swap:swap + 2] == ("scenery_restore", "scenery_stage")
                    show = {0: 1, 2: 3, 5: 5, 8: 9, 11: 7}[index]
                    assert [c["scenery_object"] for c in program["commands"][swap:swap + 2]] == [show, show - 1]
                elif kind == "prison_battle":
                    assert tags[-2:] == ("battle", "end_stream")
                    directory = {1: 0x5B5D4, 4: 0x5B5F0, 7: 0x5B628, 10: 0x5B644}[index]
                    assert program["commands"][-2] == {"kind": "battle", "battle": f"vd5_dir_{directory:x}_1", "defeat_ends_run": True}
                elif kind == "shasarazade_staging":
                    assert tags == ("continue_tick", "set_camera", "place_hero", "yield_tick", "end_stream")
                    assert program["commands"][1:3] == [{"kind": "set_camera", "x": 160, "y": 272},
                                                         {"kind": "place_hero", "x": 312, "y": 560}]
                elif kind == "shasarazade_departure":
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "vd7_room_0",
                                                        "world_entry": "world_h_point_1", "x": 272, "y": 288}
                elif kind == "vault_append":
                    start, stop = {
                        ("vb3_room_14", 5): (3, 4), ("vc1_room_5", 3): (2, 8),
                        ("vc3_room_5", 8): (11, 25), ("vc3_room_5", 9): (22, 25),
                        ("vc3_room_21", 3): (1, 11), ("vc3_room_21", 4): (11, 12),
                    }[binding["room"], index]
                    assert program["entry"] == "initialization"
                    assert tags == ("continue_tick",) + ("scenery_append",) * (stop - start) + ("yield_tick", "end_stream")
                    assert [c["scenery_object"] for c in program["commands"][1:-2]] == list(range(start, stop))
                elif kind == "scenery_ladder":
                    assert tags == ("queue_track", "wait_tracks", "end_stream")
                    ident = f"vb3_room_14_ladder_{index}"
                    assert program["commands"][0]["track"] == ident
                    tracks = {t["id"]: t for t in binding["content"]["tracks"]}
                    assert tracks[ident]["actor"] == "hero"
                    assert {"kind": "pressed_mask", "mask": 0x4000 if index == 3 else 0x1000} in program["selection"]
                elif kind == "vault_switch":
                    groups = ([11, 17, 20, 21], [12, 14, 16, 19], [13, 15, 18])
                    objects = groups[(index - 2) // 2]
                    stage = index % 2
                    assert tags[0] == ("story_or" if stage else "story_andnot")
                    assert tags[1:1 + len(objects)] == (("scenery_stage" if stage else "scenery_restore"),) * len(objects)
                    assert [c["scenery_object"] for c in program["commands"][1:1 + len(objects)]] == objects
                elif kind == "vault_conveyor":
                    assert tags == ("align_hero",) + ("queue_track", "wait_tracks") * 3 + (("story_andnot" if index in (3, 6, 9, 12, 15, 18, 21) else "story_or"), "end_stream")
                    assert all(binding["population"]["entities"][i]["event"]["status"] == "source_only" for i in (4, 7, 10, 13, 16, 19, 22))
                elif kind == "vault_plate":
                    assert tags == ("continue_tick", "sequence_input", "story_or", "end_stream")
                    assert program["commands"][1] == {
                        "kind": "sequence_input", "flag": {"id": "scenario_0023", "mask": 255}, "parameter": 0x96, "value": int(index == 10),
                    }
                elif kind == "vault_gate":
                    assert tags == ("continue_tick", "scenery_stage", "story_or", "end_stream")
                    assert program["commands"][1]["scenery_object"] == 11
                elif kind == "seifu_battle":
                    encounter, landing = {
                        ("va7_room_9", 2): ("va7_r9_b0", (320, 176)),
                        ("va7_room_9", 3): ("va7_r9_b1", (248, 184)),
                        ("va7_room_13", 1): ("va7_r13_b0", (216, 232)),
                        ("va7_room_13", 3): ("va7_r13_b1", (216, 216)),
                    }[binding["room"], index]
                    battle = tags.index("battle")
                    commands = program["commands"]
                    assert commands[battle] == {"kind": "battle", "battle": encounter, "defeat_ends_run": True}
                    assert tags[-2:] == ("align_hero", "end_stream")
                    assert (commands[-2]["x"], commands[-2]["y"]) == landing
                    if encounter == "va7_r9_b1":
                        assert tags.count("choice") == tags.count("branch_choice") == 1
                        assert tags[battle - 4:battle] == ("party_leave",) * 4
                        assert [c["character"] for c in commands[battle - 4:battle]] == ["hero", "gremio", "cleo", "pahn"]
                        suffix = [("party_join", "hero"), ("party_leave", "ted"),
                                  *(("party_join", member) for member in ("gremio", "pahn", "cleo", "ted"))]
                        assert [(c["kind"], c["character"]) for c in commands[battle + 1:-2]] == suffix
                    else:
                        assert tags[battle:] == ("battle", "align_hero", "end_stream")
                elif kind == "seifu_return":
                    assert tags.count("fade_out") == 2 and tags.count("fade_in") == 1
                    assert program["commands"][-4] == {"kind": "story_or", "flag": {"id": "scenario_0004", "mask": 1}}
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "va7_room_0", "x": 304, "y": 152}
                elif kind == "dragon_grass":
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vf2_room_10", "x": 224, "y": 48,
                        "world_entry": "world_f_point_1",
                    }
                    if index == 0:
                        assert tags.count("choice") == tags.count("branch_choice") == 2
                        grant = program["commands"][tags.index("shared_inventory_edit")]["inventory"]
                        assert grant == {"give": "moonlight_grass", "failure_target": tags.index("shared_inventory_edit") + 1}
                    else:
                        assert tags == ("room_transition",)
                elif kind == "fortress_search":
                    branches = [c for c in program["commands"] if c["kind"] == "branch_party"]
                    assert len(branches) == (2 if index < 3 else 1)
                    assert all(c["index"] == 7 and len(set(c["targets"])) == 2 for c in branches)
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vf1_room_8", "x": 16, "y": 368, "world_point": 0,
                    }
                elif kind == "lorimar_gate":
                    assert tags.count("branch_choice") == 2 and "choice" not in tags
                    swap = tags.index("scenery_restore")
                    assert program["commands"][swap:swap + 2] == [
                        {"kind": "scenery_restore", "scenery_object": 1},
                        {"kind": "scenery_stage", "scenery_object": 0},
                    ]
                elif kind == "kirov_battle":
                    battle = tags.index("battle")
                    assert program["commands"][battle:] == [
                        {"kind": "battle", "battle": "ve1_dir_57450_1", "defeat_target": battle + 1},
                        {"kind": "party_restore", "hp_only": True}, {"kind": "end_stream"},
                    ]
                elif kind == "kirov_cups":
                    assert program["owner_actors"] == ["ve1_room_0_actor_41_103"]
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0162", "mask": 32}},
                        {"kind": "service", "facility": "cup_game"}, {"kind": "end_stream"},
                    ]
                elif kind in ("warriors_hix", "warriors_tengaar"):
                    member, levels = ("hix", 37) if index == 0 else ("tengaar", 41)
                    load = tags.index("party_load")
                    assert program["commands"][load:load + 2] == [
                        {"kind": "party_load", "character": member},
                        {"kind": "advance_character", "character": member, "level_advances": levels},
                    ]
                    if index == 0:
                        assert sum(len(c.get("targets", [])) == 3 for c in program["commands"] if c["kind"] == "branch_choice") == 4
                        assert program["commands"][-1] == {
                            "kind": "room_transition", "destination": "ve3_room_1", "x": 248, "y": 464, "world_point": 2,
                        }
                    else:
                        assert program["commands"][load - 1] == {"kind": "party_leave", "character": "viktor"}
                elif kind == "warriors_world":
                    assert tags == ("story_andnot", "story_andnot", "world_transition")
                    assert program["commands"][-1] == {"kind": "world_transition", "retain_world_region": True, "x": 54, "y": 80}
                elif kind == "manor_rune":
                    assert program["owner_actors"] == ["va1_room_1_actor_06_006"]
                    assert program["commands"][tags.index("party_leave")] == {"kind": "party_leave", "character": "pahn"}
                    grant = tags.index("rune_grant")
                    assert program["commands"][grant - 1:grant + 1] == [
                        {"kind": "place_hero", "x": 80, "y": 88},
                        {"kind": "rune_grant", "character": "hero", "rune": "soul_eater"},
                    ]
                elif kind == "qlon_release":
                    assert tags.count("choice") == tags.count("branch_choice") == 2
                    tiers = program["commands"][tags.index("branch_castle_tier")]["targets"]
                    assert [program["commands"][i + 1]["world_entry"] for i in tiers] == [
                        "world_b_point_24", "world_b_point_16", "world_b_point_16",
                    ]
                elif kind == "qlon_exit":
                    assert program["commands"][-1] == {"kind": "world_transition", "retain_world_region": True, "x": 50, "y": 60}
                elif kind == "world_transition":
                    assert tags == ("world_transition",)
                elif kind == "hermitage_recap":
                    assert tags == ("open_box", "wait_boxes", "text", "wait_for_accept", "close_box", "wait_boxes", "story_or", "end_stream")
                    assert program["commands"][0]["actor"] == "hero"
                elif kind == "scouting_battle":
                    assert tags[-3:] == ("fade_out", "battle", "end_stream")
                    assert program["commands"][-2]["battle"] == "war:scarleticia_pollen"
                elif kind == "scouting_party":
                    assert tags[-8:] == ("party_select", "party_load") * 3 + ("story_or", "end_stream")
                    selects = [c for c in program["commands"] if c["kind"] == "party_select"]
                    assert [c["index"] for c in selects] == [35, 17, 2]
                    assert all(c["required_party"] == [35, 17, 2] for c in selects)
                elif kind == "hermitage_boat":
                    assert tags.count("choice") == tags.count("branch_choice") == tags.count("world_mode") == 1
                    assert program["commands"][-1] == {"kind": "world_transition", "destination": "world_k", "x": 62, "y": 93}
                elif kind == "soniere_escape":
                    assert tags.index("warehouse_deposit") < tags.index("party_leave") < tags.index("party_dismiss")
                    tiers = program["commands"][tags.index("branch_castle_tier")]["targets"]
                    assert [program["commands"][i]["destination"] for i in tiers] == [
                        "vb5b4_room_3", "vb5c4_room_3", "vb5c4_room_7",
                    ]
                    assert all("world_entry" not in program["commands"][i] for i in tiers)
                elif kind == "soniere_gate":
                    swap = [c["scenery_object"] for c in program["commands"] if c["kind"] in ("scenery_restore", "scenery_stage")]
                    assert swap == ([1, 0, 3, 2] if index == 13 else [0, 1, 2, 3])
                    assert tags[0] == ("continue_tick" if index == 13 else "align_hero")
                elif kind == "moravia_recruit":
                    assert tags.count("branch_choice") == 1 and "choice" not in tags
                    assert tags.count("party_join") == (1 if index == 0 else 0)
                elif kind == "moravia_gate":
                    assert tags.count("choice") == tags.count("branch_choice") == 2
                elif kind == "siege_arrival":
                    assert program["commands"][-2] == {"kind": "place_hero", "x": 184, "y": 384}
                elif kind == "siege_reload":
                    assert tags.count("choice") == tags.count("branch_choice") == 2
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "vi1_room_0", "x": 176, "y": 440}
                elif kind == "siege_stage":
                    guarded = [c for c in program["commands"] if c.get("if_actor_constructed")]
                    assert [c["kind"] for c in guarded] == ["place_actor", "place_actor", "actor_transition"]
                    assert {c["actor"] for c in guarded} == {"vi1_room_0_actor_03_108"}
                elif kind == "village_departure":
                    assert tags[0] == "story_or" and tags[-2:] == ("wait_event_flags_low2", "room_transition")
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vi1_room_0", "x": 184, "y": 184,
                    }
                elif kind in ("village_return", "castle_staging"):
                    assert tags[0] == "story_or" and tags[-1] == "end_stream"
                    alignments = [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "align_hero"]
                    assert alignments == ([(152, 336), (152, 336)] if kind == "village_return" else [(152, 360), (128, 304)])
                elif kind == "castle_battle":
                    assert tags.count("choice") == 1 and "branch_choice" not in tags
                    assert tags[-2:] == ("battle", "end_stream")
                    assert program["commands"][-2]["battle"] == "vs1_dir_69570_1"
                elif kind == "late_village_arrival":
                    assert tags.index("fade_out") < tags.index("place_hero") < tags.index("fade_in")
                    assert program["commands"][tags.index("place_hero")] == {"kind": "place_hero", "x": 352, "y": 240}
                elif kind == "late_village_choice":
                    assert tags.count("choice") == tags.count("branch_choice") == tags.count("room_transition") == 1
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "ve2_room_23", "x": 192, "y": 152,
                        "world_entry": "world_e_point_1",
                    }
                    assert [cmd["flag"]["mask"] for cmd in program["commands"] if cmd["kind"] == "story_or"] == [2, 4, 8]
                elif kind == "tigerwolf_entry":
                    assert tags[0] == "story_or" and tags[-2:] == ("place_hero", "end_stream")
                    expected_cell = {"va9_room_0": [(184, 296), (184, 368)], "va9_room_1": [(248, 48)]}
                    assert (program["commands"][-2]["x"], program["commands"][-2]["y"]) == expected_cell[binding["room"]][index]
                elif kind == "tigerwolf_flight":
                    assert "fade_out" in tags and program["commands"][-1]["destination"] == "vf3_room_2"
                elif kind == "tigerwolf_door":
                    assert tags == ("story_andnot", "room_transition")
                    assert program["commands"][-1]["destination"] == ("va9_room_1" if binding["room"].endswith("_0") else "va9_room_0")
                elif kind == "tigerwolf_reply":
                    assert "text" in tags and program["owner_actors"] == ["va9_room_1_actor_02_111"]
                    assert any(actor["id"] == program["owner_actors"][0] for actor in binding["actors"])
                elif kind == "seek_rescue":
                    assert tags.count("place_hero") == 1 and tags[-2:] == ("align_hero", "end_stream")
                    assert program["commands"][tags.index("place_hero")] == {"kind": "place_hero", "x": 192, "y": 280}
                elif kind == "seek_farewell":
                    assert tags.count("party_leave") == 1 and tags[-2:] == ("align_hero", "end_stream")
                    assert program["commands"][tags.index("party_leave")] == {"kind": "party_leave", "character": "liukan"}
                elif kind == "seek_scenery":
                    assert tags == ("delay",) * 10 + ("end_stream",)
                elif kind == "castle_rescue_reply":
                    assert tags[0] == "story_or" and "text" in tags and tags[-1] == "end_stream"
                    assert "battle" not in tags
                elif kind == "castle_rescue_recruit":
                    assert tags.count("choice") == tags.count("branch_choice") == tags.count("party_join") == 1
                    assert program["commands"][tags.index("party_join")] == {
                        "kind": "party_join", "character": "pesmerga", "level_advances": 47,
                    }
                elif kind == "hall_exit":
                    if index == 5:
                        assert tags[0] == "story_or" and tags[-3:] == ("jump", "end_stream", "room_transition")
                    else:
                        assert tags == ("jump", "align_hero", "end_stream", "room_transition")
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vi2_room_0", "x": 408, "y": 104,
                    }
                elif kind == "alternate_dice_exit":
                    if index == 0:
                        assert tags == ("room_transition",)
                        assert program["commands"][-1]["destination"] == "vb5b1_room_0"
                    else:
                        assert tags == ("story_andnot", "jump", "end_stream", "room_transition")
                        assert program["commands"][-1]["destination"] == "vb5c1_room_0"
                        assert program["commands"][-1]["world_point"] == 17
                elif kind == "palace_flight":
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "va4_room_0", "x": 184, "y": 0, "world_point": 3,
                    }
                elif kind == "capital_return":
                    assert tags.count("branch_choice") == 3
                    assert program["commands"][-1] == {
                        "kind": "room_transition", "destination": "vac_room_16", "x": 176, "y": 272, "world_point": 0,
                    }
                elif kind == "capital_battle":
                    assert tags == ("story_or", "battle", "end_stream")
                    assert program["commands"][1]["battle"] == "vad_dir_76134_1"
                elif kind == "crystal_gift":
                    flag = {"id": "scenario_0047", "mask": 32}
                    separate_flag = binding["room"] == "vz5_room_3"
                    grant = {"kind": "chest_grant", "item_name": "fortune_crystal" if index == 1 else "prosperity_crystal",
                             "failure_target": 19 if separate_flag else 18}
                    assert program["conditions"] == [
                        {"kind": "story_mask_clear", "flag": {"id": f"scenario_{index - 1:04}", "mask": 128 if index == 1 else 16}},
                        {"kind": "story_mask_clear", "flag": flag},
                    ]
                    if separate_flag:
                        assert program["commands"][8] == {"kind": "story_or", "flag": flag}
                    else:
                        grant["flag"] = flag
                        assert "story_or" not in tags
                    assert program["commands"][tags.index("chest_grant")] == grant
                    assert tags[grant["failure_target"]] == "label"
                    target = program["commands"][tags.index("jump")]["target"]
                    assert target == grant["failure_target"] + 14 and tags[target:] == ("label", "end_stream")
                    assert program.get("owner_actors", []) == (
                        [f"{binding['room']}_actor_01_136"] if index == 2 else [])
                elif kind == "local_chest":
                    counter = binding["room"] == "vb3_room_17"
                    flag = {"id": "scenario_0173" if counter else "scenario_0181", "mask": 32 if counter else 2}
                    assert program["trigger"] == "interaction"
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["commands"][0] == {"kind": "chest_grant",
                                                      "item_name": "counter_crystal" if counter else "master_robe",
                                                      "failure_target": 10, "flag": flag}
                    assert tags[10] == "label"
                    assert program["commands"][tags.index("jump")] == {"kind": "jump", "target": 24}
                    assert tags[24:] == ("label", "end_stream")
                elif kind == "chest_story_prop":
                    assert program["trigger"] == "interaction" and tags == ("story_or", "end_stream")
                    assert not program["conditions"] and not program["selection"]
                    assert program["commands"][0] == {"kind": "story_or", "flag": {"id": "scenario_0210", "mask": 16}}
                elif kind == "vector_exit":
                    assert program["trigger"] == "none" and tags == ("room_transition",)
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": {"id": "scenario_0013", "mask": 8}}]
                    x_min, x_max, y_min, y_max = ((16, 16, 8, 24), (18, 19, 26, 26),
                                                  (22, 27, 20, 21), (4, 21, 16, 16))[index - 8]
                    assert program["selection"] == [
                        {"kind": "hero_x_inclusive", "min": x_min, "max": x_max},
                        {"kind": "hero_y_inclusive", "min": y_min, "max": y_max},
                    ]
                    assert program["commands"][0] == {"kind": "room_transition", "destination": "vb3_room_13",
                                                      "x": 192, "y": 264}
                elif kind == "challenge_result":
                    assert program["trigger"] == "none"
                    assert [c["index"] for c in program["commands"] if c["kind"] == "recruit_toggle"] == [11, 41, 43]
                    assert [(c["character"], c["level_advances"]) for c in program["commands"] if c["kind"] == "party_join"] == [
                        ("anji", 39), ("leonardo", 35), ("kanak", 36),
                    ]
                    assert tags[-4:] == ("fade_out", "fade_in", "story_or", "end_stream")
                elif kind == "guarded_challenge":
                    assert program["trigger"] == "interaction" and program["owner_actors"] == ["vb8_room_1_actor_01_011"]
                    assert program["selection"] == [{"kind": "party_contains", "index": 32},
                                                    {"kind": "party_contains", "index": 38},
                                                    {"kind": "stage_at_least", "min": 3}]
                    assert program["commands"][tags.index("branch_choice")] == {"kind": "branch_choice", "target": 33}
                    at = tags.index("battle")
                    assert program["commands"][at:at + 3] == [
                        {"kind": "battle", "battle": "vb8_dir_1ecd4_1", "defeat_ends_run": True},
                        {"kind": "story_or", "flag": {"id": "scenario_0037", "mask": 4}},
                        {"kind": "story_or", "flag": {"id": "scenario_0045", "mask": 32}},
                    ]
                    assert "battle" not in tags[33:]
                elif kind == "guarded_inn":
                    assert program["trigger"] == "interaction"
                    assert program["commands"][tags.index("branch_choice")] == {"kind": "branch_choice", "target": 18}
                    assert program["commands"][tags.index("inn_stay")] == {"kind": "inn_stay", "amount": 200}
                elif kind == "guarded_trade":
                    assert program["owner_actors"] == ["vg1_room_5_actor_04_125"]
                    assert program["commands"][0] == {"kind": "shared_inventory_edit",
                                                      "inventory": {"take": "sugar", "failure_target": 1}}
                    assert program["commands"][tags.index("chest_grant")] == {
                        "kind": "chest_grant", "item_name": "yardstick", "failure_target": 25,
                    }
                    assert tags[25] == "label" and tags[39:] == ("label", "end_stream")
                elif kind == "guarded_inn_recruit":
                    assert program["trigger"] == "none" and tags[-5:] == ("delay", "fade_out", "delay", "fade_in", "end_stream")
                    assert program["commands"][tags.index("recruit_toggle")] == {"kind": "recruit_toggle", "index": 84}
                elif kind == "guarded_card_game":
                    assert program["owner_actors"] == ["vg1_room_5_actor_08_084"]
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": {"id": "scenario_0163", "mask": 32}},
                        {"kind": "service", "facility": "card_game"}, {"kind": "end_stream"},
                    ]
                elif kind == "ordinary_cast_scene":
                    forest = binding["room"] == "vc1_room_8"
                    flag = {"id": "scenario_0016" if forest else "scenario_0037", "mask": 4 if forest else 32}
                    conditions = [{"kind": "story_mask_clear", "flag": flag}]
                    if forest:
                        conditions.append({"kind": "story_mask_set", "flag": {"id": "scenario_0016", "mask": 2}})
                        assert program["selection"] == [
                            {"kind": "hero_x_inclusive", "min": 26, "max": 26},
                            {"kind": "hero_y_inclusive", "min": 26, "max": 31},
                        ]
                    else:
                        assert program["selection"] == [{"kind": "party_contains", "index": 76}]
                    assert program["trigger"] == "none" and program["conditions"] == conditions
                    assert [(c["x"], c["y"]) for c in program["commands"] if c["kind"] == "align_hero"] == (
                        [(128, 200), (216, 208)] if forest else [(184, 144)])
                    assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == ([25] if forest else [50, 75])
                    assert program["commands"][tags.index("story_or")] == {"kind": "story_or", "flag": flag}
                    assert tags[-2:] == (("align_hero", "end_stream") if forest else ("story_or", "end_stream"))
                elif kind == "ordinary_cast_reply":
                    assert program["trigger"] == "interaction" and tags[-1] == "end_stream" and "text" in tags
                    owners = {2: ["vz3_room_9_actor_01_125"], 3: ["vz3_room_9_actor_01_125"],
                              4: [], 5: ["vz3_room_9_actor_04_126"]}
                    assert program.get("owner_actors", []) == owners[index]
                elif kind == "recruit_cast_conversation":
                    retreat = binding["room"] == "vd1_room_5"
                    flag = {"id": "scenario_0195" if retreat else "scenario_0200", "mask": 8 if retreat else 1}
                    assert program["trigger"] == "interaction" and not program["selection"]
                    assert program["conditions"] == [
                        {"kind": "story_mask_set", "flag": {"id": "scenario_0195" if retreat else "scenario_0199",
                                                          "mask": 4 if retreat else 32}},
                        {"kind": "story_mask_clear", "flag": flag},
                    ]
                    assert program["commands"][0] == {"kind": "story_or", "flag": flag}
                    assert program["commands"][1] == {"kind": "align_hero", "x": 184, "y": 168 if retreat else 200,
                                                      "wait": {"kind": "alignment", "id": "alignment"}}
                    at = tags.index("recruit_toggle")
                    assert program["commands"][at] == {"kind": "recruit_toggle", "index": 34 if retreat else 24}
                    assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == ([50, 50] if retreat else [50, 50, 50])
                    if retreat:
                        assert tags[at + 1:at + 4] == ("fade_out", "delay", "fade_in") and tags[-1] == "end_stream"
                    else:
                        assert tags[at + 1:] == ("room_transition",)
                        assert program["commands"][-1] == {"kind": "room_transition", "destination": "vg1_room_0", "x": 224, "y": 480}
                elif kind == "recruit_cast_join":
                    assert program["trigger"] == "interaction" and not program["conditions"] and not program["selection"]
                    assert tags[-3:] == ("recruit_toggle", "party_join", "end_stream")
                    assert program["commands"][-3:-1] == [
                        {"kind": "recruit_toggle", "index": 102},
                        {"kind": "party_join", "character": "lester", "level_advances": 12},
                    ]
                elif kind == "recruit_cast_exit":
                    assert program["trigger"] == "none" and tags == ("delay", "room_transition")
                    assert program["commands"][0]["updates"] == 25
                    assert program["commands"][1] == {"kind": "room_transition", "destination": "vd1_room_0", "x": 520, "y": 176}
                elif kind == "placed_fade_recruit":
                    room = binding["room"]
                    recruit = {"vd1_room_7": 57, "ve2_room_14": 64, "vd6_room_3": 100}[room]
                    assert program["trigger"] == "interaction" and not program.get("owner_actors")
                    stage = {"kind": "stage_at_least", "min": 4 if recruit == 64 else 2}
                    selection = [stage]
                    conditions = []
                    completion = ["recruit_toggle", "fade_out", "fade_in", "end_stream"]
                    if recruit == 57:
                        flag = {"id": "scenario_0161", "mask": 1}
                        conditions.append({"kind": "story_mask_set", "flag": flag})
                        selection.append({"kind": "has_item", "index": 155, "require_key": False})
                        assert program["commands"][0] == {"kind": "shared_inventory_edit",
                                                          "inventory": {"take": "opal", "failure_target": 1}}
                    elif recruit == 64:
                        completion.insert(1, "party_join")
                        assert program["commands"][tags.index("party_join")] == {
                            "kind": "party_join", "character": "crowley", "level_advances": 49,
                        }
                    else:
                        selection.insert(0, {"kind": "recruit_absent", "index": 100})
                        selection.append({"kind": "party_contains", "index": 28})
                    assert program["selection"] == selection and program["conditions"] == conditions
                    assert tags[-len(completion):] == tuple(completion)
                    assert program["commands"][tags.index("recruit_toggle")] == {"kind": "recruit_toggle", "index": recruit}
                elif kind == "placed_recruit_reply":
                    room = binding["room"]
                    recruit = {"vd1_room_7": 57, "ve2_room_14": 64, "vd6_room_3": 100}[room]
                    assert program["trigger"] == "interaction" and tags[-1] == "end_stream" and "text" in tags
                    assert program["owner_actors"] == [f"{room}_actor_00_{recruit:03}"]
                    if room == "vd1_room_7" and index == 2:
                        assert program["commands"][0] == {"kind": "story_or", "flag": {"id": "scenario_0161", "mask": 1}}
                elif kind == "placed_recruit_chest":
                    assert program["trigger"] == "interaction"
                    assert program["commands"][0] == {"kind": "chest_grant", "item_name": "spark_crystal", "failure_target": 10}
                    assert program["conditions"] == [
                        {"kind": "story_mask_clear", "flag": {"id": "scenario_0179", "mask": 128}},
                    ]
                elif kind == "linear_spatial_reply":
                    pressed = binding["room"] == "vg1_room_2"
                    assert program["trigger"] == "none"
                    selection = [
                        {"kind": "hero_x_inclusive", "min": 30 if pressed else 10, "max": 32 if pressed else 12},
                        {"kind": "hero_y_inclusive", "min": 11 if pressed else 10, "max": 11 if pressed else 10},
                    ]
                    lead = ()
                    tail = ()
                    if pressed:
                        selection.append({"kind": "pressed_mask", "mask": 4096})
                        flag = {"id": "scenario_0162", "mask": 4}
                        assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                        assert program["commands"][0] == {"kind": "story_or", "flag": flag}
                        assert program["commands"][1]["updates"] == 25
                        lead, tail = ("story_or", "delay"), ("wait_event_flags_low2",)
                    else:
                        assert not program["conditions"]
                    assert program["selection"] == selection
                    assert tags == (lead + ("open_box", "wait_boxes", "text", "wait_for_accept", "close_box", "wait_boxes")
                                    + tail + ("align_hero", "end_stream"))
                    assert program["commands"][-2] == {"kind": "align_hero", "x": 240 if pressed else 80,
                                                       "y": 96 if pressed else 88,
                                                       "wait": {"kind": "alignment", "id": "alignment"}}
                elif kind == "spatial_reply_shop":
                    assert program["trigger"] == "interaction" and tags == ("service", "end_stream")
                    assert program["commands"][0] == {"kind": "service", "selector": 2, "index": 0,
                                                      "shop_items": ["medicine", "mega_medicine", "needle", "counter_crystal"]}
                elif kind in {"staged_golem", "staged_golem_briefing"}:
                    assert program["trigger"] == "none"
                    flag = {"id": "scenario_0002", "mask": 1}
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    aligns = [(cmd["x"], cmd["y"]) for cmd in program["commands"] if cmd["kind"] == "align_hero"]
                    if kind == "staged_golem":
                        assert program["selection"] == [{"kind": "hero_y_inclusive", "min": 30, "max": 30}]
                        assert tags[-3:] == ("battle", "align_hero", "end_stream") and aligns == [(160, 160)] * 2
                        assert program["commands"][-3] == {"kind": "battle", "battle": "va4_golem", "defeat_ends_run": True}
                    else:
                        assert tags[-3:] == ("story_or", "align_hero", "end_stream") and aligns == [(160, 168)]
                        assert program["commands"][-3] == {"kind": "story_or", "flag": flag}
                elif kind == "keyaki_init":
                    assert program["entry"] == "initialization"
                    assert program["conditions"] == [
                        {"kind": "story_mask_set", "flag": {"id": "scenario_0009", "mask": 16}},
                        {"kind": "story_mask_clear", "flag": {"id": "scenario_0010", "mask": 2}},
                    ]
                    assert program["commands"] == [
                        {"kind": "continue_tick"},
                        {"kind": "place_actor", "x": 288, "actor": "va3_room_2_actor_25_201"},
                        {"kind": "place_actor", "y": 240, "actor": "va3_room_2_actor_25_201"},
                        {"kind": "place_actor", "x": 2032, "y": 2032, "actor": "va3_room_2_actor_10_119"},
                        {"kind": "actor_motion", "value": 0, "actor": "va3_room_2_actor_10_119"},
                        {"kind": "yield_tick"}, {"kind": "end_stream"},
                    ]
                    assert [a["entity"] for a in binding["actors"]] == [10, 24, 25, 27]
                    assert all(binding["population"]["entities"][i]["event"]["status"] == "source_only"
                               for i in (7, 13, 16, 23, 25))
                elif kind == "keyaki_clock":
                    assert program["trigger"] == "interaction"
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "va3_room_1", "x": 296, "y": 72}
                    assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == (
                        [50, 100, 35, 75] if index == 9 else [50]
                    )
                    if index == 9:
                        assert tags[-4:] == ("story_or", "fade_out", "delay", "room_transition")
                        assert program["commands"][-4] == {"kind": "story_or", "flag": {"id": "scenario_0006", "mask": 64}}
                elif kind == "keyaki_scene":
                    commands = program["commands"]
                    flag = (9, 32) if index == 5 else (10, 4)
                    assert tags.count("text") == (5 if index == 5 else 3)
                    assert commands[-2] == {"kind": "story_or", "flag": {"id": f"scenario_{flag[0]:04d}", "mask": flag[1]}}
                    if index == 5:
                        assert commands[-3] == {"kind": "party_leave", "character": "odessa"}
                elif kind == "keyaki_night":
                    commands = program["commands"]
                    assert [(i, c["target"]) for i, c in enumerate(commands) if c["kind"] == "branch_choice"] == [(13, 23), (141, 159)]
                    assert [(i, c["target"]) for i, c in enumerate(commands) if c["kind"] == "jump"] == [(22, 42), (158, 184)]
                    assert tags[39:42] == ("label", "wait_event_flags_low2", "end_stream") and "service" not in tags
                    assert commands[45] == {"kind": "place_hero", "x": 408, "y": 80}
                    assert commands[-2] == {"kind": "story_or", "flag": {"id": "scenario_0006", "mask": 32}}
                elif kind == "keyaki_stay":
                    assert program["commands"][tags.index("inn_stay")] == {"kind": "inn_stay", "amount": 70}
                    assert program["commands"][tags.index("branch_choice")] == {"kind": "branch_choice", "target": 18}
                elif kind == "keyaki_closed":
                    assert tags == dialogue + ("end_stream",)
                    body = program["commands"][2]["text"]
                    tokens = next(t["tokens"] for t in binding["dialogue"]["texts"] if t["id"] == body)
                    assert "".join(t["text"] for t in tokens) == "No rooms are available tonight."
                    assert program.get("owner_actor") == ("va3_room_2_actor_10_119" if index == 10 else None)
                    assert binding["dialogue"]["schema"] == "suikoden-field-dialogue/9"
                elif kind == "keyaki_track":
                    assert tags[-3:] == ("queue_track", "wait_tracks", "end_stream")
                    assert binding["content"]["tracks"] == [{
                        "id": program["commands"][-3]["track"], "actor": "hero",
                        "commands": [{"kind": "move", "direction": "up", "cells": 3}, {"kind": "finish"}],
                    }]
                elif kind == "rikon_park":
                    assert program["entry"] == "initialization" and not program["selection"]
                    assert [(c["kind"], c["flag"]["id"], c["flag"]["mask"]) for c in program["conditions"]] == [
                        ("story_mask_set", "scenario_0198", 2), ("story_mask_clear", "scenario_0192", 32),
                        ("story_mask_clear", "scenario_0193", 1), ("story_mask_set", "scenario_0193", 32),
                        ("story_mask_set", "scenario_0193", 64),
                    ]
                    assert program["commands"] == [{"kind": "continue_tick"}, *(
                        {"kind": "place_actor", axis: 2032, "actor": f"vd3_room_0_actor_{i:02d}_{cid:03d}"}
                        for i, cid in ((11, 125), (12, 129), (13, 148)) for axis in ("x", "y")
                    ), {"kind": "yield_tick"}, {"kind": "end_stream"}]
                elif kind == "rikon_board":
                    assert program["selection"][-1] == {"kind": "pressed_mask", "mask": 8192}
                    commands = program["commands"]
                    assert commands[tags.index("branch_choice")] == {"kind": "branch_choice", "target": 12}
                    assert commands[tags.index("world_mode")] == {"kind": "world_mode", "code": 12}
                    assert commands[11] == {"kind": "jump", "target": 16}
                    assert tags[12:16] == ("label", "align_hero", "align_hero", "end_stream")
                    assert commands[-1] == {"kind": "world_transition", "destination": "world_k", "x": 95, "y": 23}
                elif kind == "rikon_unload":
                    commands = program["commands"]
                    assert commands[1] == {"kind": "shared_inventory_edit", "inventory": {"take": "prodigy", "failure_target": 2}}
                    assert [c["character"] for c in commands if c["kind"] == "party_leave"] == ["kamandol", "gen"]
                    assert tags[-3:] == ("fade_out", "delay", "room_transition")
                    assert commands[-1] == {"kind": "room_transition", "destination": "vd3_room_4", "x": 40, "y": 96}
                elif kind == "rikon_reply":
                    assert program["owner_actors"] == ["vd3_room_0_actor_13_148"] and tags == dialogue + ("end_stream",)
                elif kind == "rikon_flag":
                    assert tags == ("story_or",) * (2 if index == 17 else 1) + ("end_stream",)
                    assert program["selection"] == [
                        {"kind": "hero_y_inclusive", "min": 5, "max": 10},
                        *([{"kind": "stage_at_least", "min": 4}] if index == 17 else []),
                    ]
                elif kind in {"rikon_return", "rikon_launch", "rikon_exit", "rikon_init"}:
                    leading_tags = {
                        "rikon_return": ("story_or", "story_andnot", "story_andnot"),
                        "rikon_launch": ("story_or", "align_hero", "align_hero"),
                        "rikon_exit": ("story_andnot", "story_andnot", "room_transition"),
                        "rikon_init": ("continue_tick", "story_or", "yield_tick"),
                    }
                    assert tags[:3] == leading_tags[kind]
                    if kind == "rikon_exit":
                        assert program["commands"][-1] == {"kind": "room_transition", "destination": "world_d", "x": 960, "y": 640}
                    else:
                        assert tags[-1] == "end_stream"
                elif kind == "staged_reserve_join":
                    assert program["trigger"] == "none" and not program["selection"]
                    assert program["conditions"] == [
                        {"kind": "story_mask_set", "flag": {"id": "scenario_0024", "mask": 1}},
                        {"kind": "story_mask_clear", "flag": {"id": "scenario_0024", "mask": 2}},
                    ]
                    assert [(c["x"], c["y"]) for c in program["commands"][:2]] == [(72, 104), (200, 104)]
                    at = tags.index("party_load")
                    assert program["commands"][at:at + 2] == [
                        {"kind": "party_load", "character": "warren"},
                        {"kind": "advance_character", "character": "warren", "level_advances": 39},
                    ]
                    assert [c["index"] for c in program["commands"] if c["kind"] == "recruit_toggle"] == [37, 79, 35]
                    assert program["commands"][-1] == {"kind": "room_transition", "destination": "vh1_room_5", "x": 368, "y": 304}
                elif kind == "staged_separate_recruit":
                    assert program["trigger"] == "interaction" and tags[-4:] == ("recruit_toggle", "fade_out", "fade_in", "end_stream")
                    assert program["selection"] == [{"kind": "recruit_absent", "index": 50}, {"kind": "stage_at_least", "min": 2}]
                    assert program["commands"][-4] == {"kind": "recruit_toggle", "index": 50}
                elif kind == "staged_scene_chest":
                    story, mask, item, writes_flag = {
                        ("va4_room_3", 9): (172, 4, "leather_coat", True),
                        ("vh1_room_13", 0): (182, 64, "mother_earth_crystal", False),
                        ("vad_room_7", 10): (186, 32, "horned_helmet", True),
                        ("vad_room_7", 11): (186, 64, "power_ring", True),
                        ("vg3_room_1", 7): (182, 4, "window_setting_0", False),
                        ("vb3_room_20", 4): (173, 64, "fire_rune_piece", True),
                        ("vb3_room_20", 5): (173, 128, "leather_armor", True),
                        ("vb3_room_20", 6): (174, 1, "medicine", True),
                        ("vb3_room_20", 7): (174, 2, "white_paint", True),
                    }[binding["room"], index]
                    flag = {"id": f"scenario_{story:04d}", "mask": mask}
                    grant = {"kind": "chest_grant", "item_name": item, "failure_target": 10}
                    if writes_flag:
                        grant["flag"] = flag
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["commands"][0] == grant and tags[10] == "label" and tags[24:] == ("label", "end_stream")
                elif kind == "juppo_locked":
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": {"id": "scenario_0014", "mask": 16}}]
                    assert program["selection"] == [
                        {"kind": "hero_x_inclusive", "min": 38, "max": 40}, {"kind": "hero_y_inclusive", "min": 41, "max": 41},
                        {"kind": "pressed_mask", "mask": 0x4000},
                    ]
                    assert tags == ("open_box", "wait_boxes", "text", "wait_for_accept", "close_box", "wait_boxes", "align_hero", "end_stream")
                    text_id = program["commands"][2]["text"]
                    text = next(text for text in binding["dialogue"]["texts"] if text["id"] == text_id)
                    assert "".join(token["text"] for token in text["tokens"]) == "Locked"
                    assert (program["commands"][-2]["x"], program["commands"][-2]["y"]) == (304, 336)
                elif kind == "juppo_wheel_passage":
                    assert program["commands"] == [{"kind": "room_transition", "destination": "vb3_room_28", "x": 168, "y": 472}]
                elif kind == "juppo_recruit":
                    flag = {"id": "scenario_0013", "mask": 8}
                    assert program["trigger"] == "interaction" and not program["conditions"] and not program["selection"]
                    resident = binding["population"]["entities"][8]
                    assert resident["classification"]["terms"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert tags.count("text") == 8 and tags.count("start_or_wait_dialogue") == 4
                    assert program["commands"][-5:] == [
                        {"kind": "story_or", "flag": flag}, {"kind": "world_mode", "code": 25},
                        {"kind": "recruit_toggle", "index": 39},
                        {"kind": "advance_character", "character": "juppo", "level_advances": 9}, {"kind": "end_stream"},
                    ]
                    assert not ({"party_join", "party_load", "queue_track", "play_sound", "wheel_spin", "field_music"} & set(tags))
                    assert "queues" not in binding and "party_actors" not in binding
                elif kind == "staged_viktor":
                    commands = program["commands"]
                    assert program["conditions"] == [{"kind": "story_mask_set", "flag": {"id": "scenario_0026", "mask": 8}}]
                    assert (commands[0]["x"], commands[0]["y"]) == (424, 352)
                    assert commands[22] == {"kind": "branch_choice", "target": 33}
                    assert commands[32] == {"kind": "jump", "target": 42}
                    assert tags[-3:] == ("fade_out", "party_leave", "room_transition")
                    assert commands[-2:] == [{"kind": "party_leave", "character": "viktor"},
                                             {"kind": "room_transition", "destination": "vad_room_6", "x": 40, "y": 96}]
                elif kind == "staged_neclord":
                    flag = {"id": "scenario_0027", "mask": 128}
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["commands"] == [
                        {"kind": "story_or", "flag": flag},
                        {"kind": "battle", "battle": "vad_dir_76150_1", "defeat_ends_run": True}, {"kind": "end_stream"},
                    ]
                elif kind == "staged_save":
                    assert program["commands"] == [{"kind": "service", "facility": "save_point"}, {"kind": "end_stream"}]
                elif kind == "staged_kun_to":
                    commands = program["commands"]
                    assert commands[0] == {"kind": "story_or", "flag": {"id": "scenario_0199", "mask": 16}}
                    assert [(c["x"], c["y"]) for c in commands if c["kind"] == "align_hero"] == [(184, 184), (176, 192)]
                elif kind == "staged_fire_spears":
                    commands = program["commands"]
                    assert commands[6:8] == [
                        {"kind": "shared_inventory_edit", "inventory": {"give": "fire_spear", "failure_target": 15}},
                        {"kind": "story_or", "flag": {"id": "scenario_0199", "mask": 32}},
                    ]
                    assert tags[14:16] == ("end_stream", "open_box") and "story_or" not in tags[15:]
                elif kind in {"staged_paid_offer", "staged_unpaid_offer"}:
                    paid = kind == "staged_paid_offer"
                    commands = program["commands"]
                    assert program["selection"] == [
                        {"kind": "recruit_absent", "index": 22}, {"kind": "stage_at_least", "min": 2},
                        *([{"kind": "money_at_least", "amount": 20000}] if paid else []),
                    ]
                    assert commands[31 if paid else 26] == {"kind": "branch_choice", "target": 53 if paid else 35}
                    assert commands[52 if paid else 34] == {"kind": "jump", "target": 61 if paid else 42}
                    if paid:
                        assert commands[49] == {"kind": "recruit_toggle", "index": 22} and tags[50:52] == ("fade_out", "fade_in")
                    else:
                        assert "recruit_toggle" not in tags and program["owner_actors"] == ["vg3_room_1_actor_04_022"]
                elif kind == "chest_track_battle":
                    room = binding["room"]
                    capital = room == "vad_room_1"
                    encounter = {"va2_room_7": "va2_dir_405cc_1", "vz2_room_7": "vz2_dir_3f608_1",
                                 "vad_room_1": "vad_dir_76134_1"}[room]
                    flag = {"id": "scenario_0026" if capital else "scenario_0046", "mask": 16}
                    conditions = [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["trigger"] == "none"
                    if capital:
                        assert tags == ("story_or", "battle", "end_stream")
                        assert program["selection"] == [
                            {"kind": "hero_x_inclusive", "min": 32, "max": 38},
                            {"kind": "hero_y_inclusive", "min": 44, "max": 44},
                        ]
                    else:
                        conditions.insert(0, {"kind": "story_mask_set", "flag": {"id": "scenario_0007", "mask": 4}})
                        assert not program["selection"]
                        assert tags == ("delay", "delay", "align_hero", "delay", "story_or", "delay", "battle", "end_stream")
                        assert program["commands"][2] == {"kind": "align_hero", "x": 152, "y": 112,
                                                          "wait": {"kind": "alignment", "id": "alignment"}}
                        assert [cmd["updates"] for cmd in program["commands"] if cmd["kind"] == "delay"] == [10, 10, 10, 25]
                    assert program["conditions"] == conditions
                    assert program["commands"][tags.index("story_or")] == {"kind": "story_or", "flag": flag}
                    assert program["commands"][-2] == {"kind": "battle", "battle": encounter, "defeat_ends_run": True}
                elif kind == "guarded_battle_chest":
                    capital = binding["room"] == "vad_room_1"
                    flag = {"id": "scenario_0186" if capital else "scenario_0172", "mask": 16 if capital else 32}
                    assert program["trigger"] == "interaction"
                    assert program["conditions"] == [{"kind": "story_mask_clear", "flag": flag}]
                    assert program["commands"][0] == {"kind": "chest_grant", "failure_target": 10, "flag": flag,
                                                      "item_name": "windspun_armor" if capital else "brass_armor"}
                    assert tags[10] == "label" and tags[24:] == ("label", "end_stream")
                elif kind == "terminal_track_battle":
                    encounter = {"va2_room_10": "va2_dir_405cc_1", "vz2_room_10": "vz2_dir_3f608_1",
                                 "vad_room_3": "vad_dir_76134_1"}[binding["room"]]
                    assert program["commands"][-2] == {"kind": "battle", "battle": encounter, "defeat_ends_run": True}
                    if binding["room"] == "vad_room_3":
                        assert tags == ("story_or", "battle", "end_stream")
                        assert program["selection"] == [
                            {"kind": "hero_x_inclusive", "min": 26, "max": 44},
                            {"kind": "hero_y_inclusive", "min": 43 if index == 2 else 25, "max": 43 if index == 2 else 25},
                        ]
                        flag = {"id": "scenario_0026", "mask": 32 if index == 2 else 64}
                    else:
                        assert tags == ("delay", "align_hero", "delay", "story_or", "delay", "battle", "end_stream")
                        assert program["commands"][1] == {"kind": "align_hero", "x": 248, "y": 120,
                                                          "wait": {"kind": "alignment", "id": "alignment"}}
                        assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == [10, 10, 25]
                        flag = {"id": "scenario_0046", "mask": 8}
                        assert program["conditions"][0] == {"kind": "story_mask_set", "flag": {"id": "scenario_0007", "mask": 4}}
                    assert program["conditions"][-1] == {"kind": "story_mask_clear", "flag": flag}
                    assert program["commands"][tags.index("story_or")] == {"kind": "story_or", "flag": flag}
                elif kind == "board_menu":
                    assert "branch_choice" in tags and "world_mode" in tags and tags[-1] == "world_transition"
                    assert program["commands"][-1]["destination"] == "world_j"
                elif kind == "board_tracks":
                    assert tags.count("queue_track") == 3
                    assert tags[tags.index("queue_track"):][:4] == ("queue_track",) * 3 + ("wait_tracks",)
                    assert [t["actor"] for t in binding["content"]["tracks"]] == [
                        "vb2_room_0_actor_21_032", "vb2_room_0_actor_22_038", "hero",
                    ]
                    assert program["commands"][-1] == {
                        "kind": "world_transition", "destination": "world_j", "x": 119, "y": 75,
                    }
                elif kind == "entry_return":
                    assert program["commands"][-1] == {"kind": "world_transition", "return_to_entry": True}
                elif kind == "flight":
                    assert tags[-3:] == ("world_mode", "auto_route", "world_transition")
                    x, y = (24, 68) if binding["room"] == "vf2_room_0" else (77, 51)
                    assert program["commands"][-1] == {"kind": "world_transition", "retain_world_region": True, "x": x, "y": y}
                elif kind == "dragon_return":
                    branch = program["commands"][tags.index("branch_castle_tier")]
                    assert len(set(branch["targets"])) == 3
                    assert [c["world_entry"] for c in program["commands"] if c["kind"] == "room_transition"] == [
                        "world_b_point_24", "world_b_point_16", "world_b_point_16",
                    ]
                elif kind == "ending":
                    assert tags[-2:] == ("battle", "end_stream")
                    assert program["commands"][-2] == {"kind": "battle", "battle": "ending:main", "defeat_ends_run": False}
                elif kind == "sail":
                    assert tags[-5:] == ("branch_choice", "jump", "end_stream", "world_mode", "world_transition")
                    assert program["commands"][-1] == {"kind": "world_transition", "destination": "world_j", "x": 47, "y": 13}
                elif kind.startswith("battle:"):
                    assert tags[-2:] == ("battle", "end_stream")
                    assert program["commands"][-2] == {
                        "kind": "battle", "battle": kind.split(":", 1)[1], "defeat_ends_run": True,
                    }
                    has_bound_actor = index in {actor["entity"] for actor in binding["actors"]}
                    assert has_bound_actor == (binding["room"] == "ve3_room_23")
                else:
                    assert kind in tags and tags[-1] == "end_stream", (binding["room"], index, tags)
                    if kind == "chest_grant" and binding["room"] in ("ve2_room_1", "vg1_room_0"):
                        grant = tags.index("chest_grant")
                        target = program["commands"][grant]["failure_target"]
                        assert tags[target:target + 3] == ("label", "open_box", "wait_boxes")
                        assert program["commands"][target + 1]["actor"] == "hero"
                programs[index] = expected
            elif expected == "graph_town_rehearsal":
                assert program["trigger"] == "none" and tags[0] == "story_or" and tags[-1] == "end_stream"
                assert tags.count("fade_out") == tags.count("fade_in") == tags.count("align_hero") == 1
                assert tags.index("fade_out") < tags.index("fade_in") < tags.index("align_hero")
                programs[index] = expected
            elif expected == "graph_town_recruit":
                assert program["trigger"] == "interaction"
                assert tags[-5:] == ("recruit_toggle", "party_join", "fade_out", "fade_in", "end_stream")
                programs[index] = expected
            elif expected == "graph_town_recruit_reply":
                assert program["trigger"] == "interaction" and len(program["owner_actors"]) == 1
                assert tags in (dialogue + ("end_stream",), ("story_or",) + dialogue + ("end_stream",))
                programs[index] = expected
            elif expected == "graph_audience":
                assert program["trigger"] == "interaction" and tags[0] == "story_or" and tags[-1] == "end_stream"
                assert tags.count("align_hero") == 1
                programs[index] = expected
            elif expected == "graph_imperial_audience":
                assert tags[-3:] == ("story_or", "wait_event_flags_low2", "end_stream")
                assert [c for c in program["commands"] if c["kind"] == "place_hero"] == [
                    {"kind": "place_hero", "x": 184, "y": 360},
                ]
                assert "branch_choice" in tags and "jump" in tags
                programs[index] = expected
            elif expected == "graph_imperial_audience_reply":
                assert "text" in tags and tags[-1] == "end_stream"
                assert ("align_hero" in tags) == (index in (20, 21))
                programs[index] = expected
            elif expected == "graph_audience_reply":
                assert program["trigger"] == "interaction" and len(program["owner_actors"]) == 1
                assert tags[-1] == "end_stream" and tags.count("text") == 1
                programs[index] = expected
            elif expected == "graph_audience_world":
                assert program["trigger"] == "none" and tags == ("room_transition",)
                assert program["commands"][0]["destination"].startswith("world_")
                programs[index] = expected
            elif expected == "graph_audience_choice":
                assert program["trigger"] == "none" and tags[-1] == "room_transition"
                assert tags.count("choice") == tags.count("branch_choice") == 1
                programs[index] = expected
            elif expected == "graph_performance_choice":
                assert program["trigger"] == "none" and tags[-3:] == ("align_hero", "story_or", "end_stream")
                assert tags.count("choice") == tags.count("branch_choice") == 1
                programs[index] = expected
            elif expected == "graph_performance_start":
                assert program["trigger"] == "interaction" and tags[0] == "align_hero"
                assert tuple(tag for tag in tags if tag != "delay")[-4:] == ("fade_out", "story_or", "fade_in", "end_stream")
                programs[index] = expected
            elif expected == "graph_performance_align":
                assert program["trigger"] == "interaction" and tags[0] == "align_hero" and tags[-1] == "end_stream"
                assert tags.count("text") == 1
                programs[index] = expected
            elif expected == "graph_performance_reply":
                assert program["trigger"] == "interaction" and len(program["owner_actors"]) == 1
                assert tags[-1] == "end_stream" and tags.count("text") == 1
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_reunion_"):
                check = {
                    "graph_reunion_reply": "text", "graph_reunion_depart": "party_leave",
                    "graph_reunion_fade_exit": "fade_out", "graph_reunion_prize": "chest_grant",
                    "graph_reunion_return": "room_transition", "graph_reunion_align": "align_hero",
                }
                assert check[expected] in tags
                assert tags[-1] in ("end_stream", "room_transition")
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_harbor_"):
                check = {"graph_harbor_reply": "text", "graph_harbor_briefing": "story_or",
                         "graph_harbor_point": "room_transition", "graph_harbor_return": "fade_out",
                         "graph_harbor_choice": "branch_choice"}
                assert check[expected] in tags
                assert tags[-1] in ("end_stream", "room_transition")
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_dock_"):
                check = {"graph_dock_offer": "branch_party", "graph_dock_board": "world_transition",
                         "graph_dock_reply": "text", "graph_dock_handoff": "room_transition",
                         "graph_dock_tier": "branch_castle_tier"}
                assert check[expected] in tags
                assert tags[-1] in ("end_stream", "room_transition", "world_transition")
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_manor_inn_"):
                check = {"graph_manor_inn_dialogue": "text", "graph_manor_inn_choice": "branch_choice",
                         "graph_manor_inn_reload": "room_transition", "graph_manor_inn_align": "align_hero"}
                assert check[expected] in tags and tags[-1] in ("end_stream", "room_transition")
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_manor_"):
                check = {"graph_manor_growth": "advance_character", "graph_manor_reply": "text",
                         "graph_manor_cast": "place_actor", "graph_manor_battle": "battle",
                         "graph_manor_join": "party_join"}
                assert check[expected] in tags and tags[-1] == "end_stream"
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_palace_"):
                check = {"graph_palace_dialogue": "text", "graph_palace_exit": "room_transition",
                         "graph_palace_item": "shared_inventory_edit", "graph_palace_choice": "branch_choice"}
                assert check[expected] in tags and tags[-1] in ("end_stream", "room_transition")
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_mansion_"):
                if expected == "graph_mansion_party":
                    assert "party_join" in tags or "party_leave" in tags
                elif expected == "graph_mansion_arrival":
                    assert "room_transition" in tags or "place_hero" in tags
                else:
                    check = {"graph_mansion_dialogue": "text", "graph_mansion_reload": "room_transition",
                             "graph_mansion_save": "service", "graph_mansion_choice": "branch_choice",
                             "graph_mansion_reset": "story_andnot"}
                    assert check[expected] in tags
                assert tags[-1] in ("end_stream", "room_transition")
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_night_"):
                check = {"graph_night_choice": "branch_choice", "graph_night_reply": "text",
                         "graph_night_recovery": "party_restore", "graph_night_service": "choice",
                         "graph_night_dialogue": "text"}
                if binding["room"] == "va8_room_10" and expected == "graph_night_recovery":
                    assert tags[-2:] == ("party_restore", "room_transition")
                else:
                    assert check[expected] in tags and tags[-1] == "end_stream"
                if binding["room"] == "va8_room_10" and expected == "graph_night_choice":
                    assert program["commands"][172] == {"kind": "jump", "target": 173}
                    assert tags[173] == "open_box"
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_hydra_"):
                if expected == "graph_hydra_battle":
                    assert tags[-3:] == ("battle", "align_hero", "end_stream")
                else:
                    assert tags[-1] == "end_stream"
                    assert ("text" if expected == "graph_hydra_reply" else "story_or") in tags
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_hideout_"):
                check = {"graph_hideout_reply": "text", "graph_hideout_track": "queue_track",
                         "graph_hideout_choice": "branch_choice", "graph_hideout_battle": "battle",
                         "graph_hideout_departure": "soul_eater_advance"}
                assert check[expected] in tags and tags[-1] in ("end_stream", "room_transition")
                programs[index] = expected
            elif expected == "graph_tier_departure":
                assert tags[-5:] == ("branch_castle_tier", "room_transition", "end_stream", "room_transition", "end_stream")
                assert program["commands"][-5]["targets"] == [len(tags) - 4, len(tags) - 2, len(tags) - 2]
                assert all("world_point" in program["commands"][i] for i in (-4, -2))
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_castle_"):
                if expected == "graph_castle_fa":
                    assert "branch_choice" in tags and program["commands"][-1]["world_entry"] == "world_h_point_2"
                elif expected == "graph_castle_cast_dialogue":
                    assert tags[-2:] == ("align_hero", "end_stream") and "branch_choice" in tags
                    assert [c["index"] for c in program["commands"] if c["kind"] == "branch_party"] == [35]
                else:
                    assert tags[-1] in ("end_stream", "room_transition", "world_transition")
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_authored_"):
                suffix = expected.removeprefix("graph_authored_")
                assert program["id"] == f"{binding['room']}_{suffix}" and program["trigger"] == "interaction"
                if suffix == "rescue_party":
                    assert tags == ("party_select", "end_stream")
                else:
                    assert tags[6:9] == ("shared_inventory_edit", "story_or", "end_stream")
                    assert program["commands"][6]["inventory"]["failure_target"] == 9
                programs[index] = expected
            elif isinstance(expected, str) and expected.startswith("graph_muster_"):
                if expected == "graph_muster_departure":
                    assert {"party_load", "advance_character", "branch_choice"} <= set(tags)
                    assert program["commands"][-1]["world_entry"] == "world_b_point_24"
                elif expected == "graph_muster_local":
                    assert tags[-1] == "room_transition"
                else:
                    assert "text" in tags and tags[-1] == "end_stream"
                programs[index] = expected
            elif expected == "graph_staged_exit":
                assert program["trigger"] == "interaction" and tags == ("room_transition",)
                programs[index] = expected
            elif expected == "graph_closed_inn":
                assert program["trigger"] == "interaction" and tags == dialogue + ("end_stream",)
                assert program["commands"][0]["actor"] == "hero"
                assert not any(c["kind"] == "inn_stay" for c in program["commands"])
                programs[index] = expected
            elif expected == "graph_stages":
                assert tags[0] == "continue_tick" and tags[-2:] == ("yield_tick", "end_stream")
                assert len(tags) > 3 and set(tags[1:-2]) == {"scenery_stage"}
                programs[index] = expected
            elif expected == "graph_currency":
                assert tags.count("branch_choice") > tags.count("choice") > 0
                assert "money_edit" not in tags
                programs[index] = expected
            elif expected == "graph_story_callback":
                assert tags.count("branch_choice") == tags.count("choice") + 1
                programs[index] = expected
            elif expected == "graph_count_join":
                assert tags.count("branch_choice") == tags.count("choice") + 1
                select = tags.index("party_select")
                assert tags[select + 1] == "party_join"
                request = program["commands"][select]
                assert request["parameter"] == 5 and request["required_party"] == [2, 17, 20, 35, 67]
                assert program["commands"][select + 1]["character"] == field.PARTY_JOIN_NAMES[request["index"]]
                programs[index] = expected
            elif expected == "graph_relocation_init":
                assert tags == ("continue_tick", "scenery_append", "scenery_stage", "yield_tick", "end_stream")
                programs[index] = expected
            elif expected == "graph_reset_exit":
                assert len(tags) >= 3 and tags[-1] == "room_transition" and set(tags[:-1]) == {"story_andnot"}
                programs[index] = expected
            elif expected == "graph_retained_exit":
                assert set(tags[:-1]) == {"story_andnot"} and tags[-1] == "world_transition"
                target = program["commands"][-1]
                assert target["retain_world_region"] and "destination" not in target
                programs[index] = expected
            elif expected == "graph_flag_initializer":
                assert program["entry"] == "initialization"
                assert tags == ("continue_tick", "story_or", "yield_tick", "end_stream")
                programs[index] = expected
            elif expected == "graph_fade_placement":
                assert tags.count("choice") == 1 and tags.count("place_hero") == 1
                place = tags.index("place_hero")
                assert tags[place - 1:place + 2] == ("fade_out", "place_hero", "fade_in")
                assert not set(tags) & {"party_restore", "set_camera", "scenery_append", "scenery_stage"}
                programs[index] = expected
            elif expected == "graph_money_chest":
                assert tags == ("story_or", "money_edit") + dialogue + ("wait_event_flags_low2", "end_stream")
                assert program["conditions"][0]["flag"] == program["commands"][0]["flag"]
                assert program["commands"][1]["parameter"] == 3 and program["commands"][1]["amount"] > 0
                programs[index] = expected
            elif expected == "graph_party_departure":
                assert tags[-3:] == ("recruit_toggle", "party_leave", "end_stream")
                member = next(term["index"] for term in program["selection"] if term["kind"] == "party_contains")
                assert program["commands"][-2]["character"] == field.PARTY_JOIN_NAMES[member]
                programs[index] = expected
            elif expected == "graph_recovery_menu":
                assert tags[:7] == dialogue[:3] + ("choice",) + dialogue[4:] + ("branch_choice",)
                assert tags[7:].count("end_stream") == 3
                assert set(tags[7:]) == {"end_stream", "party_restore", "service"}
                assert next(c["facility"] for c in program["commands"] if c["kind"] == "service") == "save_point"
                programs[index] = expected
            elif expected == "graph_recovery_staging":
                assert program["trigger"] == "none" and tags[0] == "align_hero"
                assert tags[-2:] == ("story_or", "end_stream")
                assert not set(tags) & {"choice", "queue_track", "place_actor", "party_join", "party_load"}
                programs[index] = expected
            elif expected == "graph_story_clear_exit":
                assert tags == ("story_andnot", "room_transition")
                programs[index] = expected
            elif expected == "graph_chest_recruit":
                assert tags.count("choice") == 1 and tags.count("recruit_toggle") == 1
                slot = next(c["index"] for c in program["commands"] if c["kind"] == "recruit_toggle")
                assert {"kind": "recruit_absent", "slot": slot} in binding["population"]["entities"][index]["classification"]["terms"]
                programs[index] = expected
            elif expected == "graph_save_point":
                assert tags == ("service", "end_stream") and program["commands"][0]["facility"] == "save_point"
                programs[index] = expected
            elif expected == "graph_customization":
                assert tags == dialogue[:3] + ("choice",) + dialogue[4:] + ("branch_choice", "service", "end_stream")
                assert program["commands"][-3]["target"] == len(tags) - 1
                assert program["commands"][-2]["facility"] in ("window_styles", "sound_themes", "music_player")
                programs[index] = expected
            elif expected == "graph_teleport":
                assert tags[-5:] == ("label", "service", "end_stream", "label", "end_stream")
                assert program["commands"][-4]["facility"] == "teleport"
                assert program["commands"][tags.index("branch_choice")]["target"] == len(tags) - 2
                programs[index] = expected
            elif expected == "graph_departure":
                assert tags[-9:] == ("branch_choice", "label", "delay", "delay", "jump", "label",
                                     "align_hero", "end_stream", "room_transition")
                assert [c["updates"] for c in program["commands"] if c["kind"] == "delay"] == [15, 15]
                assert program["commands"][-9]["target"] == len(tags) - 4
                assert program["commands"][-5]["target"] == len(tags) - 1
                programs[index] = expected
            elif expected == "graph_council":
                assert tags.count("choice") == tags.count("branch_choice") == 3
                assert binding["content"]["forward_branches"] is False
                assert any(c["kind"] == "jump" and c["target"] < i
                           for i, c in enumerate(program["commands"]))
                assert tags[-1] == "room_transition"
                programs[index] = expected
            elif expected == "graph_temporary":
                assert tags[0] == "align_hero" and tags[-1] == "end_stream"
                assert tags.count("choice") == tags.count("branch_choice") > 0
                assert not {"queue_track", "place_actor", "party_join", "party_load"}.intersection(tags)
                programs[index] = expected
            elif expected == "graph_slot_join":
                mark = tags.index("recruit_mark_loaded")
                assert tags[mark + 1] == "party_join"
                member = program["commands"][mark]["index"]
                assert program["commands"][mark + 1]["character"] == field.PARTY_JOIN_NAMES[member]
                assert tags[-2:] == ("story_or", "end_stream")
                assert not {"queue_track", "place_actor"}.intersection(tags)
                programs[index] = expected
            elif expected == "graph_hero_choice":
                assert tags[-7:] == ("branch_choice", "label", "align_hero", "end_stream",
                                     "label", "align_hero", "end_stream")
                assert tags.count("choice") == 1 and "service" not in tags
                programs[index] = expected
            elif expected == "graph_ceremony":
                assert tags[-3:] == ("jump", "end_stream", "room_transition")
                assert "world_point" in program["commands"][-1]
                programs[index] = expected
            elif expected == "graph_counter_menu":
                assert tags.count("choice") == tags.count("branch_choice") == 1
                assert tags.count("align_hero") == tags.count("end_stream") == 3
                assert tags.count("wait_event_flags_low2") == 2 and "service" not in tags
                assert program["commands"][tags.index("choice")]["options"] == 2
                assert tags[program["commands"][tags.index("branch_choice")]["target"]] == "label"
                programs[index] = expected
            elif expected == "graph_counter_reply":
                assert tags[-3:] == ("wait_event_flags_low2", "align_hero", "end_stream") and "service" not in tags
                assert program["trigger"] == "none"
                programs[index] = expected
            elif expected in ("graph_storage", "graph_bathhouse", "graph_library", "graph_tablet", "graph_card_game", "graph_cup_game"):
                assert tags[-2:] == ("service", "end_stream")
                assert program["commands"][-2]["facility"] == expected.removeprefix("graph_")
                programs[index] = expected
            elif expected == "graph_inventory":
                edits = [(i, cmd["inventory"]) for i, cmd in enumerate(program["commands"]) if cmd["kind"] == "shared_inventory_edit"]
                assert edits and all(edit["failure_target"] == i + 1 and len({"give", "take"} & edit.keys()) == 1 for i, edit in edits)
                programs[index] = expected
            elif expected == "graph_reserve":
                assert "recruit_toggle" in tags and tags[-1] == "end_stream"
                assert not {"party_join", "party_load", "advance_character", "money_edit"}.intersection(tags)
                programs[index] = expected
            elif expected == "graph_reserve_growth":
                assert tags[-4:] == ("recruit_toggle", "party_load", "advance_character", "end_stream")
                load, growth = program["commands"][-3:-1]
                assert load["character"] == growth["character"] and growth["level_advances"] > 0
                programs[index] = expected
            elif expected in ("graph_point_exit", "graph_terminal_point", "graph_terminal_delayed_point"):
                delay = ("delay",) if expected == "graph_terminal_delayed_point" else ()
                assert tags == delay + ("room_transition",) and "world_entry" in program["commands"][-1]
                programs[index] = expected
            elif expected == "graph_terminal_cross":
                assert tags[-4:] == ("jump", "align_hero", "end_stream", "room_transition")
                assert tags[:-4] in ((), ("story_or",))
                assert program["commands"][-4]["target"] == len(tags) - 1
                assert "world_point" in program["commands"][-1]
                programs[index] = expected
            elif expected == "graph_terminal_world":
                assert tags[-1] == "world_transition" and set(tags[:-1]) <= {"story_or"}
                assert any(program["commands"][-1].get(k) for k in ("return_to_entry", "retain_world_region"))
                programs[index] = expected
            elif expected == "graph_fixed_dice":
                assert tags == ("fixed_dice", "room_transition") and program["trigger"] == "none"
                programs[index] = expected
            elif expected == "graph_panned_transfer":
                assert program["trigger"] == "none"
                assert tags == ("delay", "pan", "delay", "story_or", "room_transition")
                assert (program["commands"][1]["dy"], program["commands"][1]["updates"]) == (-1, 144)
                programs[index] = expected
            elif expected == "graph_camera_transfer":
                assert program["trigger"] == "none"
                assert tags == ("delay", "delay", "story_or", "jump", "end_stream", "room_transition")
                assert program["commands"][3]["target"] == 5 and "world_point" in program["commands"][5]
                programs[index] = expected
            elif expected == "graph_story_selector_initializer":
                assert program["entry"] == "initialization" and program["trigger"] == "none"
                assert tags == ("continue_tick", "story_or", "yield_tick", "end_stream")
                assert program["commands"][1]["flag"] == {"id": "scenario_0038", "mask": 2}
                programs[index] = expected
            elif expected == "graph_scene_initializer":
                assert program["entry"] == "initialization" and program["trigger"] == "none"
                assert tags[0] == "continue_tick" and tags[-2:] == ("yield_tick", "end_stream")
                assert set(tags[1:-2]) <= {"place_actor", "actor_transition", "set_camera", "place_hero", "set_hero_display",
                                           "story_or", "story_andnot", "actor_motion", "scenery_stage", "scenery_append"}
                programs[index] = expected
            elif expected == "graph_camera_push":
                assert program["trigger"] == "none" and tags == ("actor_transition", "camera_push", "end_stream")
                assert program["commands"][0]["actor"] == "hero"
                assert program["commands"][1]["push"]["updates"] == 8
                programs[index] = expected
            elif expected == "graph_random_reply":
                assert {"kind": "random_chance", "divisor": 3} in program["selection"]
                assert tags[-1] == "end_stream" and "text" in tags
                programs[index] = expected
            elif expected == "graph_linear_service":
                assert program["trigger"] == "interaction" and tags[-2:] == ("service", "end_stream")
                assert tags.count("service") == 1 and not {"choice", "branch_choice"}.intersection(tags)
                programs[index] = expected
            elif expected in ("graph_inn", "graph_dialogue"):
                assert tags[-1] in ("end_stream", "room_transition")
                if expected == "graph_inn":
                    assert tags.count("choice") == tags.count("branch_choice") == tags.count("inn_stay") == 1
                    choice = tags.index("branch_choice")
                    target = program["commands"][choice]["target"]
                    assert choice < tags.index("inn_stay") < target and tags[target] == "label"
                else:
                    assert "inn_stay" not in tags
                programs[index] = expected
            elif expected == "shared_shop":
                assert tags.count("choice") == tags.count("branch_choice") == tags.count("jump") == 1
                branch, jump = (tags.index(k) for k in ("branch_choice", "jump"))
                decline = program["commands"][branch]["target"]
                continuation = program["commands"][jump]["target"]
                assert branch < jump < decline < continuation < len(tags)
                assert tags[decline] == "label"
                assert tags[continuation] in ("label", "room_transition")
                assert not {"recruit_toggle", "party_join"}.intersection(tags[decline:])
                selector = next((t["index"] for t in program["selection"] if t["kind"] == "has_item"), None)
                if selector is None:
                    assert tags.count("service") == 1 and decline < tags.index("service") < continuation
                    assert "shared_inventory_edit" not in tags
                else:
                    assert "service" not in tags and tags.count("shared_inventory_edit") == 1
                    edit = tags.index("shared_inventory_edit")
                    assert (branch < edit < jump if selector == 0xac else decline < edit < continuation)
                    assert program["commands"][edit]["inventory"] == {
                        "take": field.RUNTIME_ITEM_BINDINGS[selector], "failure_target": edit + 1,
                    }
                programs[index] = "shared_shop"
            elif program.get("owner_actors"):
                assert tags == dialogue + ("end_stream",), (binding["room"], index, tags)
                programs[index] = "recruit_reply"
            elif "recruit_toggle" in tags and "choice" in tags:
                core = tuple(tag for tag in tags if tag not in ("delay", "wait_event_flags_low2", "party_join", "start_or_wait_dialogue"))
                choice_start = core.index("choice") - 3
                head, rest = core[:choice_start], core[choice_start:]
                toggle = rest.index("recruit_toggle")
                accept, decline = rest[8:toggle], rest[toggle + 3:-1]
                assert (head in (dialogue, dialogue * 2, dialogue * 3)
                        and rest[:8] == dialogue[:3] + ("choice",) + dialogue[4:] + ("branch_choice", "label")
                        and accept in (dialogue * 2, dialogue * 3, dialogue * 4)
                        and decline in (dialogue, dialogue * 2, dialogue * 3, dialogue + ("service",))
                        and rest[toggle + 1:toggle + 3] == ("end_stream", "label")
                        and rest[-1] == "end_stream"), (binding["room"], index, tags)
                branch = tags.index("branch_choice")
                target = program["commands"][branch]["target"]
                assert branch < tags.index("recruit_toggle") < target < len(tags)
                assert tags[target] == "label" and tags[target - 1] == "end_stream"
                assert not {"recruit_toggle", "party_join"}.intersection(tags[target:])
                programs[index] = "recruit_offer"
            else:
                assert tags in kinds, (binding["room"], index, tags)
                programs[index] = kinds[tags]
        assert programs == signatures[binding["room"]], (binding["room"], programs)
    return schema, result


def main():
    native = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT / "kit/work/build/field-zig/field_events.json"
    art = ROOT / "kit/work/build/opening/canonical_field_art.json"
    rooms = (
        ("/VA3.BIN", 3, "va3_room_3"),
        ("/VB5AB.BIN", 2, "vb5ab_room_2"),
        ("/VC2.BIN", 1, "vc2_room_1"),
        ("/VC2.BIN", 2, "vc2_room_2"),
        ("/VC2.BIN", 11, "vc2_room_11"),
        ("/VC2.BIN", 3, "vc2_room_3"),
        ("/VC2.BIN", 4, "vc2_room_4"),
        ("/VC4.BIN", 2, "vc4_room_2"),
        ("/VC4.BIN", 3, "vc4_room_3"),
        ("/VC4.BIN", 4, "vc4_room_4"),
        ("/VZ3.BIN", 1, "vz3_room_1"),
        ("/VAC.BIN", 11, "vac_room_11"),
        ("/VD2.BIN", 3, "vd2_room_3"),
        ("/VG1.BIN", 3, "vg1_room_3"),
        ("/VG1.BIN", 4, "vg1_room_4"),
        ("/VA2.BIN", 5, "va2_room_5"),
        ("/VA2.BIN", 6, "va2_room_6"),
        ("/VZ2.BIN", 6, "vz2_room_6"),
        ("/VA2.BIN", 2, "va2_room_2"),
        ("/VA8.BIN", 5, "va8_room_5"),
        ("/VA3.BIN", 4, "va3_room_4"),
        ("/VA3.BIN", 8, "va3_room_8"),
        ("/VA3.BIN", 9, "va3_room_9"),
        ("/VA3.BIN", 5, "va3_room_5"),
        ("/VB5A1.BIN", 2, "vb5a1_room_2"),
        ("/VB5AG.BIN", 1, "vb5ag_room_1"),
        ("/VE3.BIN", 1, "ve3_room_1"),
        ("/VB5C1.BIN", 1, "vb5c1_room_1"),
        ("/VE2.BIN", 11, "ve2_room_11"),
        ("/VAA.BIN", 9, "vaa_room_9"),
        ("/VA7.BIN", 4, "va7_room_4"),
        ("/VG1.BIN", 1, "vg1_room_1"),
        ("/VA1.BIN", 14, "va1_room_14"),
        ("/VA1.BIN", 15, "va1_room_15"),
        ("/VA1.BIN", 11, "va1_room_11"),
        ("/VD3.BIN", 2, "vd3_room_2"),
        ("/VA1.BIN", 13, "va1_room_13"),
        ("/VC2.BIN", 7, "vc2_room_7"),
        ("/VAC.BIN", 13, "vac_room_13"),
        ("/VZ3.BIN", 8, "vz3_room_8"),
        ("/VA1.BIN", 8, "va1_room_8"),
        ("/VA3.BIN", 6, "va3_room_6"),
        ("/VA3.BIN", 7, "va3_room_7"),
        ("/VB1.BIN", 2, "vb1_room_2"),
        ("/VB2.BIN", 1, "vb2_room_1"),
        ("/VC4.BIN", 5, "vc4_room_5"),
        ("/VC4.BIN", 6, "vc4_room_6"),
        ("/VAC.BIN", 8, "vac_room_8"),
        ("/VB3.BIN", 3, "vb3_room_3"),
        ("/VC4.BIN", 7, "vc4_room_7"),
        ("/VZ3.BIN", 4, "vz3_room_4"),
        ("/VB2.BIN", 4, "vb2_room_4"),
        ("/VB2.BIN", 7, "vb2_room_7"),
        ("/VB3.BIN", 4, "vb3_room_4"),
    )
    # Source discovery still decides membership and order. Every byte of
    # every selected binding comes from one fresh, unfiltered full export.
    full = field.build_package(art)
    bindings = {binding["room"]: binding for binding in full["rooms"]}
    assert len(bindings) == len(full["rooms"]) == 585, "full Python field census changed"
    explicit_ids = {room[2] for room in rooms}
    schema, discovered = discovered_room_reference(art, explicit_ids, reference=full)
    discovered_ids = {binding["room"] for binding in discovered}
    assert len(explicit_ids) == len(rooms) and len(discovered_ids) == len(discovered), "duplicate room in admission census"
    assert not explicit_ids & discovered_ids, "room admitted both explicitly and by discovery"
    admitted = explicit_ids | discovered_ids
    assert admitted == bindings.keys(), (
        "field admission must cover the full Python census",
        sorted(bindings.keys() - admitted),
        sorted(admitted - bindings.keys()),
    )
    packet = {"schema": schema, "rooms": [bindings[room[2]] for room in rooms] + discovered}
    expected = (json.dumps(packet, separators=(",", ":")) + "\n").encode()
    actual = native.read_bytes()
    if actual != expected:
        for index, (left, right) in enumerate(zip(actual, expected)):
            if left != right:
                raise SystemExit("field packet mismatch at byte %d: native=%r python=%r" % (index, actual[max(0, index-40):index+80], expected[max(0, index-40):index+80]))
        raise SystemExit("field packet length mismatch: %d vs %d" % (len(actual), len(expected)))
    print(f"Field compiler PASS: {len(actual)} bytes identical to full Python export "
          f"({len(rooms)} explicit + {len(discovered)} discovered rooms)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
