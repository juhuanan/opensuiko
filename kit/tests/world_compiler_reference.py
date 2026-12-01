"""Emit a fresh world-resource/navigation oracle on stdout; no package writes."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import sys
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "kit/tools"))

import disc
from area_data_select import area_table
from event_script_reachability import loader_file_slots
import export_crossing_art
from export_world_points import bind_river_navigation, bind_world_points, world_points
import maindec
import world_map_pages
import world_map_render


def digest(data):
    return hashlib.sha256(data).hexdigest()


def span(offset, size):
    return {"offset": offset, "bytes": size}


def reference():
    catalog = json.loads((ROOT / "kit/data/catalogs/extracted/iso_files.json").read_text())
    files = {entry["path"]: entry for entry in catalog if not entry.get("dir")}
    result = {}
    for region, path in world_map_pages.AREAS.items():
        entry = files[path]
        data = disc.extract(entry["lba"], entry["size"])
        plane = world_map_render.parse_worldmap(data)
        # The page census is a second pointer/container walk. Its diagnostic
        # interpretation of the selectors and 3-CLUT view is not used.
        census = world_map_pages.parse_scene(data)
        d_off, s_off = plane["d_off"], plane["s_off"]
        w, h = plane["w"], plane["h"]
        threshold = struct.unpack_from("<H", data, d_off + 4)[0]
        assert (w, h, plane["count"]) == (160, 120, 5)
        assert threshold == world_map_pages.EXPECTED_D_PLUS_04[region]
        assert plane["pal_count"] == world_map_pages.EXPECTED_S_PLUS_04[region] >> 8
        assert len(census["pages"]) == plane["count"]
        nav = dict(width=w * 8, height=h * 8)
        bridges = (0x4C, 0xA1) if region in ("A", "Z") else ()
        nav["walkable"] = "".join("1" if code >= threshold or code in bridges else "0" for code in plane["codes"])
        if region == "J":
            nav["boat_walkable"] = "".join("1" if code < 21 else "0" for code in plane["codes"])
        if region == "K":
            nav["id"] = "world_k"
            bind_river_navigation(nav, plane["codes"])
            del nav["id"]

        def table(field, count):
            address = struct.unpack_from("<I", data, s_off + field)[0]
            return span(address - world_map_render.AREA_BASE, count * 4)

        def container(offset):
            return span(offset, struct.unpack_from("<I", data, offset)[0] + 4)

        result[region.lower()] = {
            "source": dict(path=path, lba=entry["lba"], size=entry["size"], sha256=digest(data)),
            "header": {
                "dimensions": {"columns": w, "rows": h},
                "page_count": plane["count"],
                "palette_count": plane["pal_count"],
                "movement_threshold": threshold,
                "descriptor_offset": d_off,
                "header_offset": s_off,
                "page_table": table(8, plane["count"]),
                "palette_table": table(12, plane["pal_count"]),
                "selector_table": table(16, plane["count"]),
                "cells_container": container(plane["tilemap_off"]),
            },
            "cells_sha256": digest(struct.pack(f"<{w*h}H", *plane["codes"])),
            "pages": [
                dict(container=container(offset), selector_span=span(selector_offset, 64),
                     texel_sha256=digest(pixels), selector_sha256=digest(bytes(selectors)))
                for offset, selector_offset, pixels, selectors in zip(
                    plane["page_offsets"], plane["etab_offsets"], plane["pages"], plane["etabs"], strict=True
                )
            ],
            "palettes": [dict(span=span(offset, 512), words_sha256=digest(data[offset:offset + 512]))
                         for offset in plane["clut_offsets"]],
            "navigation": nav,
        }
        if region != "J":
            image = world_map_render.compose(plane).resize((1280, 960)).convert("RGBA")
            x, y = (2816, 1908) if region == "A" else (0, 0)
            art = {
                "rgba_sha256": digest(image.tobytes()),
                "draw": {
                    "rect": {"x": x, "y": y, "w": 1280, "h": 960},
                    "x": 0, "y": 0, "depth": -1000, "hidden_by": None, "frames": [],
                },
            }
            if region != "A":
                art["scenery_atlas"] = f"field/world_{region.lower()}.png"
            result[region.lower()]["static_art"] = art
    return result


def point_reference():
    _, slots, _ = loader_file_slots()
    body = maindec.body()
    result = []
    for region in area_table():
        index = region["index"]
        files = [slot.get("file") for slot in slots if slot["region"] == index]
        points = []
        if index != 8:  # I_DATA.BIN has no world map.
            start = maindec.mword(0x80170064 + 4 * index) - maindec.MBASE
            for n in range(64):
                offset = start + 14 * n
                kind, room, x, y, spawn_x, spawn_y = struct.unpack_from("<BBHHBB", body, offset)
                if kind == 8:
                    break
                points.append({
                    "kind": kind, "room_number": room, "camera": {"column": x, "row": y},
                    "spawn_half_cells": {"x": spawn_x, "y": spawn_y}, "source_offset": offset,
                })
            else:
                raise ValueError("unterminated reference world points")
        result.append({"points": points, "field_sources": files})
    return result


def room_point_reference(path):
    package = json.loads(path.read_text())
    entries, placements = world_points(package)
    bind_world_points(package)
    return {
        "entries": entries,
        "placements": [{"world_room": world, "exit": exit} for world, exit in placements],
        "initial_world_entry": package["initial_world_entry"],
        "source_areas": {room["id"]: room["source_area"] for room in package["rooms"] if "source_area" in room},
    }


def crossing_reference():
    packet, image, proof = export_crossing_art.build()
    return {
        "packet": packet,
        "rgba_sha256": digest(image.tobytes()),
        "boat": {key: value for key, value in proof["boat"].items() if key != "verified_pixels"},
        "terrain": proof["terrain"],
        "source_words": [{"address": int(address, 16), "word": int(word, 16)}
                         for address, word in proof["source_words"].items()],
    }


def field_admission_reference():
    import area_scene
    from export_first_room import source
    from field_encounter_inventory import configuration

    result = []
    for name, room_numbers in (("VB6.BIN", range(7)), ("VD6.BIN", range(5))):
        raw, origin = source("/" + name)
        for number in room_numbers:
            section = area_scene.section_off(raw, area_scene.room_record(raw, number)["section"])
            address = area_scene.u32(raw, section + 0x38)
            row = {"path": origin["file"], "room": number, "section": section, "config": None}
            if address:
                directories = {}
                info = configuration(raw, origin, address, directories)
                directory = directories[info["directory"]]
                row["config"] = {
                    key: info[key] for key in ("rate", "counter_threshold", "source_offset")
                } | {
                    "directory": int(directory["address"], 16) - area_scene.RAM_BASE,
                }
            result.append(row)
    return result


def world_admission_reference(rooms_path, trial_path):
    from assemble_battle_review import compile_field_encounter_groups
    from export_route_battles import FIELD_ENCOUNTER_GROUPS, WORLD_DATA_FILES

    package = json.loads(rooms_path.read_text())
    trial = json.loads(trial_path.read_text())
    known = {room["id"] for room in package["rooms"]}
    groups = [group for group in FIELD_ENCOUNTER_GROUPS if group["rooms"][0] in ("world_a", "world_b")]
    for region, _ in WORLD_DATA_FILES:
        room = "world_" + region
        if region in ("a", "b") or room not in known:
            continue
        prefix = "world_c_encounter_" if region == "c" else "area_" + region + "_"
        ids = sorted((row["id"] for row in trial["encounters"] if row["id"].startswith(prefix)),
                     key=lambda name: int(name.rsplit("_", 1)[1]))
        if ids:
            groups.append({"rooms": [room], "rate": 8, "counter_threshold": 4, "encounters": ids})
    return compile_field_encounter_groups({
        "schema": "suikoden-field-encounter-groups/1", "groups": groups,
        "suppress_when": {"kind": "story_mask_set", "flag": {"id": "scenario_0043", "mask": 64}},
        "clear_suppression_on_world_entry": True,
    }, package, trial)


def full_admission_reference(rooms, trial, discovery, journey):
    from export_route_battles import append_field_encounters

    # Exercise the real publisher over private JSON inputs, never a live tree.
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "battle").mkdir()
        (root / "room.json").write_bytes(rooms.read_bytes())
        (root / "battle/trial.json").write_bytes(trial.read_bytes())
        (root / "battle/provenance.json").write_bytes(discovery.read_bytes())
        (root / "journey.json").write_bytes(journey.read_bytes())
        append_field_encounters(root)
        assert not append_field_encounters(root)
        return json.loads((root / "journey.json").read_text())


def teleport_reference():
    from export_first_room import source
    from war_text import decode

    assets = ROOT / "kit/data/reports/game_reference/travel"
    viki = json.loads((assets / "viki.json").read_text())
    mirror = json.loads((assets / "mirror.json").read_text())
    catalog = json.loads((ROOT / "kit/data/catalogs/extracted/iso_files.json").read_text())
    files = {(row["size"], row["lba"]): row["path"] for row in catalog if not row.get("dir")}
    main = maindec.body()
    base = maindec.MBASE

    def word(address):
        return struct.unpack_from("<I", main, address - base)[0]

    def xy(x, y):
        return {"x": x, "y": y}

    def arrival(region, point, room, sx, sy):
        descriptor = word(word(0x8016F67C + region * 4) + point * 4)
        size, lba = struct.unpack_from("<II", main, descriptor - base)
        return {
            "area": files[size, lba], "area_lba": lba, "area_size": size,
            "area_sha256": digest(disc.extract(lba, size)),
            "room": room, "source_spawn": xy(sx, sy), "spawn": xy(sx * 8, sy * 8),
        }

    def normalize(projected):
        return {key: value for key, value in projected.items()
                if key in ("area", "area_lba", "area_size", "area_sha256", "room")} | {
            key: xy(projected[key]["x"], projected[key]["y"]) for key in ("source_spawn", "spawn")
        }

    raw, _ = source(viki["table"]["source"])
    records, labels = viki["table"]["offset"], viki["labels"]["offset"]
    out = []
    for n, tracked in enumerate(viki["destinations"]):
        flag, mask, region, point = struct.unpack_from("<4B", raw, records + n * 4)
        ptr = struct.unpack_from("<I", raw, labels + n * 4)[0] - 0x80010000
        name = decode(raw[ptr:ptr + 128], length=128)[0]
        address = word(0x80170064 + region * 4) + point * 14
        _, room, x, y, sx, sy = struct.unpack_from("<BBHHBB", main, address - base)
        row = dict(source_order=n, name=name, scenario_byte=flag, mask=mask, region=region, point=point,
                   world_camera=xy(x, y + 2), arrival=arrival(region, point, room, sx, sy))
        assert row == dict(source_order=tracked["source_order"], name=tracked["name"],
                           scenario_byte=tracked["unlock"]["byte_index"], mask=tracked["unlock"]["mask"],
                           region=tracked["region"], point=tracked["point"],
                           world_camera=xy(tracked["arrival"]["world_camera"]["x"], tracked["arrival"]["world_camera"]["y"]),
                           arrival=normalize(tracked["arrival"]))
        out.append(row)
    tiers = []
    for n, tracked in enumerate(mirror["tiers"]):
        index = main[0x8016F3AF - base + n]
        region = word(0x80128D40) & 0xFF
        sx, sy = word(0x80128D80) & 0xFF, word(0x80128D88) & 0xFF
        row = dict(tier=n, area_index=index, region=region, arrival=arrival(region, index, 2, sx, sy))
        assert row == dict(tier=tracked["tier"], area_index=tracked["area_index"], region=tracked["region"], arrival=normalize(tracked))
        tiers.append(row)
    mode = word(0x800D13C0) & 0xFF
    assert mode == mirror["world_mode"]["outside_value"]
    return dict(viki=out, mirror_tiers=tiers, mirror_required_world_mode=mode)


def transport_reference(rooms_path, events_path):
    rooms = {r["id"]: r for r in json.loads(rooms_path.read_text())["rooms"]}
    events = {r["room"]: r for r in json.loads(events_path.read_text())["rooms"]}
    water = json.loads((ROOT / "kit/data/reports/game_reference/travel/water.json").read_text())

    def commands(room, entity=None):
        return [cmd for p in events[room]["content"]["programs"]
                if entity is None or p["entity"] == entity for cmd in p["commands"]]

    def command(rows, kind):
        found = [row for row in rows if row["kind"] == kind]
        assert len(found) == 1, (kind, found)
        return found[0]

    def destination(room, x, y, entry):
        return dict(room=room, spawn=dict(x=x, y=y), retained_entry=entry)

    def flag(row):
        return dict(byte=int(row["flag"]["id"].split("_")[-1]), mask=row["flag"]["mask"])

    flights = []
    for origin, entity, landing in (("vf3_room_0", 1, 1), ("vf3_room_0", 3, 1), ("vf2_room_0", 1, 2)):
        instr = commands(origin, entity)
        start = command(instr, "world_transition")
        selector = command(instr, "auto_route")["value"]
        assert start["retain_world_region"] and command(instr, "world_mode")["code"] == 13
        exit = next(e for e in rooms["world_f"]["exits"] if e["world_entry"] == f"world_f_point_{landing}")
        flights.append(dict(source_file=events[origin]["population"]["source"]["file"], entity=entity, selector=selector,
                            source_camera=dict(column=start["x"] - 10, row=start["y"] - 8),
                            start_cell=dict(column=start["x"], row=start["y"]),
                            landing=destination(exit["room"], exit["spawn_x"], exit["spawn_y"], exit["world_entry"])))
    dragon_commands = commands("vf3_room_0", 2)
    dragon = []
    for target in command(dragon_commands, "branch_castle_tier")["targets"]:
        while dragon_commands[target]["kind"] == "label":
            target += 1
        x = dragon_commands[target]
        assert x["kind"] == "room_transition"
        dragon.append(destination(x["destination"], x["x"], x["y"], x["world_entry"]))
    castle = []
    for tier, pos in enumerate((45, 46, 47), 2):
        point = next(p for p in water["points"]["rows"] if p["index"] == pos)
        rule = next(r for r in water["point_rules"] if r["kind"] == point["kind"])["clauses"][0]
        assert rule["tier"] == tier and not rule["present"]
        room = f'{point["destination"]}_room_{point["room"]}'
        onward = command(commands(room), "room_transition")
        clear = flag(command(commands(room), "story_or"))
        assert clear == dict(byte=rule["story_index"], mask=rule["mask"])
        castle.append(dict(tier=tier, boat_point=pos, required_clear=clear,
                           landing=destination(room, point["spawn_x"], point["spawn_y"], f"world_j_point_{pos}"),
                           onward=destination(onward["destination"], onward["x"], onward["y"],
                                              f'world_j_point_{onward["world_point"]}')))
    upgrades = []
    for origin, entity in (("vb5bg_room_0", 1), ("vb5cg_room_0", 2)):
        instr = commands(origin, entity)
        effects = [flag(c) for c in instr if c["kind"] == "story_or"]
        start = command(instr, "world_transition")
        assert command(instr, "world_mode")["code"] == 12 and not any(c["kind"] == "auto_route" for c in instr)
        upgrades.append(dict(source_file=events[origin]["population"]["source"]["file"], entity=entity,
                             requires_character=command(instr, "branch_party")["index"], world_room=start["destination"],
                             camera=dict(column=start["x"], row=start["y"]), upgrade_flag=effects[0], sail_flag=effects[1],
                             recruits=[c["index"] for c in instr if c["kind"] == "recruit_toggle"], parity_only=True))
    return dict(flights=flights, dragon_return=dragon, castle_landings=castle, upgrades=upgrades)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rooms", type=Path, help="Optional read-only room.json geometry for entrance projection")
    parser.add_argument("--scripted-routes", action="store_true", help="Regenerate the Python scripted route source")
    parser.add_argument("--trial", type=Path, help="Optional read-only battle/trial.json to compare regional encounter binding")
    parser.add_argument("--discovery", type=Path, help="Read-only battle provenance to compare full encounter assembly")
    parser.add_argument("--journey", type=Path, help="Read-only journey.json for full encounter assembly")
    parser.add_argument("--events", type=Path, help="Read-only Python-produced field_events.json for travel handoff parity")
    args = parser.parse_args()
    if args.trial and not args.rooms:
        parser.error("--trial requires --rooms")
    if args.discovery and not (args.trial and args.journey):
        parser.error("--discovery requires --trial and --journey")
    if args.events and not args.rooms:
        parser.error("--events requires --rooms")
    result = {
        "worlds": reference(), "point_source": point_reference(), "crossing": crossing_reference(),
        "field_admission": field_admission_reference(), "teleport": teleport_reference(),
    }
    if args.rooms:
        result["room_points"] = room_point_reference(args.rooms)
    if args.trial:
        result["world_admission"] = world_admission_reference(args.rooms, args.trial)
    if args.discovery:
        result["full_admission"] = full_admission_reference(args.rooms, args.trial, args.discovery, args.journey)
    if args.events:
        result["transport"] = transport_reference(args.rooms, args.events)
    if args.scripted_routes:
        from export_scripted_travel import outputs
        _, files = outputs()
        result["scripted_routes"] = files["game/assets/travel/scripted_routes.zig"].decode("ascii")
    json.dump(result, sys.stdout, sort_keys=True, separators=(",", ":"))
    print()
