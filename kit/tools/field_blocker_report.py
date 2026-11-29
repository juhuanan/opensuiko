#!/usr/bin/env python3
"""Audit native field-room rejections against an independent full Python export."""
import argparse
from collections import Counter, defaultdict, deque
from functools import cache
import hashlib
import json
from pathlib import Path

import export_opening_field_package as field
from event_script_decode import decode_stream
from event_script_reachability import callback_cursor, callback_target, successors

ROOT = Path(__file__).resolve().parents[2]
DEFAULT_OUTPUT = ROOT / "kit/work/scratch/field-blockers"
FAMILIES = {
    "travel": {0x03, 0x42},
    "actor staging and tracks": {0x06, 0x07, 0x10, 0x11, 0x26, 0x32, 0x33, 0x4D, 0x4F},
    "party changes": {0x1F, 0x20, 0x34, 0x36, 0x37, 0x38, 0x39, 0x3A, 0x3B, 0x45, 0x4A, 0x4B},
    "scenery and tick wrappers": {0x0D, 0x0F, 0x30, 0x31, 0x3E, 0x40},
    "battle or overlay dispatch": {0x47},
    "service dispatch": {0x43},
    "inventory and money": {0x49, 0x4C, 0x50},
    "overlay callbacks": {0x3D},
}
WARP_FORMS = {
    0xFA: "FA explicit world point", 0xFB: "FB explicit world exit",
    0xFC: "FC cross-area exit", 0xFD: "FD castle-tier destination",
    0xFE: "FE retained-region return", 0xFF: "FF entry-point return",
}
COMPOSITION_STOPS = {
    "ordinary_without_qualified_motion": "Ordinary event present, but the room did not qualify for the motion path",
    "chest_composition": "Item chest present, but its companion programs did not match an admitted combination",
    "no_qualified_scene_family": "Entity scan passed, but no room composition accepted the program combination",
}
PRESENTATION_COMMANDS = {
    "text", "wait_for_accept", "wait_boxes", "open_box", "close_box", "start_or_wait_dialogue",
    "open_fixed_box", "end_stream", "jump", "label", "wait_event_flags_low2",
}


def packet_bytes(packet):
    return (json.dumps(packet, separators=(",", ":")) + "\n").encode()


def read_trace(lines):
    traces = defaultdict(dict)
    for line in lines:
        if not line.startswith("field-blocker\t"):
            continue
        _, room, route, phase, result, entity, pc, opcode, related, detail = line.rstrip("\n").split("\t")
        if route not in {"graph", "fallback"} or route in traces[room]:
            raise ValueError(f"{room}: unexpected or repeated native trace route {route}")
        row = {"phase": phase, "result": result}
        row.update((k, int(v)) for k, v in (("entity", entity), ("offset", pc), ("opcode", opcode),
                                             ("related_entity", related))
                   if v != "null")
        if detail:
            row["detail"] = detail
        traces[room][route] = row
    return dict(traces)


def scan_entry(data, start, limit=512):
    """Static paths only, no cursor resync or inference from rendered output."""
    pending = deque([start])
    visited = set()
    rows, frontiers = [], []
    while pending:
        pc = pending.popleft()
        if pc in visited:
            continue
        if len(visited) >= limit:
            frontiers.append({"offset": pc, "reason": "instruction budget"})
            break
        visited.add(pc)
        if not 0 <= pc < len(data):
            frontiers.append({"offset": pc, "reason": "outside source"})
            continue
        _, op, args, note = decode_stream(data, start=pc, max_insns=1)[0]
        row = {"offset": pc, "opcode": op, "operands": args.hex(" ")}
        rows.append(row)
        try:
            if op == 0x3D:
                cursor = callback_cursor(data, pc)
                if cursor is None:
                    raise ValueError("unresolved callback cursor")
                end = pc + 2 + cursor["operands"]
                if end > len(data):
                    raise ValueError("truncated callback operands")
                row.update(callback=cursor, operands=data[pc + 1:end].hex(" "))
                pending.append(end)
            elif any(word in note.upper() for word in ("UNKNOWN", "TRUNCATED", "NULL")):
                raise ValueError(note)
            elif op == 0x03:
                if args[0] == 0xFC:
                    pending.append(pc + 1 + len(args))
            elif op != 0xFD:
                pending.extend(successors(data, pc, op, args))
        except (IndexError, ValueError) as error:
            frontiers.append({**row, "reason": str(error)})
    return rows, frontiers


def opcode_shape(instructions, truncated=False):
    """Summarize a source prefix without treating its operands as equivalent."""
    tokens = []
    for row in instructions[:16]:
        op = row["opcode"]
        operands = bytes.fromhex(row["operands"])
        token = f"{op:02X}"
        if op in {0x07, 0x11} and operands:
            target = "Hero" if operands[0] == 0x80 else "actor" if operands[0] < 0x40 else "other"
            if op == 0x07 and len(operands) == 3:
                token += f"/{target}:{operands[1]:02X}"
            else:
                token += f"/{target}"
        elif op in {0x40, 0x42} and operands:
            token += f"/{operands[0]:02X}"
        tokens.append(token)
    return " ".join(tokens) + (" …" if tokens and (truncated or len(instructions) > 16) else "")


def blocker(row):
    """Classify the observed stop, not every potentially unsupported effect."""
    graph = row["native"]["graph"]
    stop = row["native"]["fallback"] if graph["phase"] == "not_attempted" else graph
    phase, error = stop["phase"], stop["result"]
    record = stop.get("record", {})
    source = row["source"]["file"].rsplit("/", 1)[-1]
    if error in {"UnresolvedFieldCallback", "callback_effect_not_lowered"}:
        effect = error == "callback_effect_not_lowered"
        target = stop.get("callback_target")
        name = f"{source} 0x{target:08X}" if target is not None else f"{source} selector {stop.get('callback_selector', '?')}"
        if effect:
            return "callback effect", f"Callback {name} has no lowering", "Verify the effect and lower it with its continuation."
        if "callback" in stop:
            return "callback decoder", f"Native callback decoder rejects {name}", "Compare the native cursor contract with the independent cursor proof."
        return "callback research", f"Callback {name} has no verified cursor", "Trace operand consumption and retry/completion before lowering."
    if error == "unrecognized_initializer":
        shape = stop.get("action_shape") or "undecoded entry"
        if "callback_selector" in stop:
            target = stop.get("callback_target")
            shape += f" in {source}" + (f" at 0x{target:08X}" if target is not None else "")
        return "initializer", f"Initializer not admitted: {shape}", "Qualify the first pump together with its guard and actor/scenery bindings."
    if error == "unqualified_actor_position":
        host = stop.get("related_record", record)
        x, y = host.get("x_half"), host.get("y_half")
        form = "off-map sentinel" if x is not None and min(x, y) >= 254 else "zero coordinate" if 0 in (x, y) else "out-of-bounds coordinate"
        return "actor placement", f"Interaction actor has {form} and no qualified placement", "Resolve the constructor and prove where the actor is placed under this guard."
    if error == "unsupported_entity_flags":
        return "entity flags", f"Entity flag word 0x{record['flags']:04X} is not admitted", "Trace the flag combination and qualify the action it selects."
    if error == "flagged_actor_interaction":
        return "entity flags", f"Interaction on entity flag word 0x{record['flags']:04X} is not admitted", "Verify how the constructor flag affects interaction selection and the action it selects."
    if phase == "qualify_composition":
        title = COMPOSITION_STOPS.get(error, f"Room composition rejected: {error.replace('_', ' ')}")
        return "composition rule", title, "Audit the combination as a whole; this gate did not identify a failing opcode."
    if phase.endswith("predicate") or "Predicate" in error:
        guard = stop.get("predicate", {})
        flavor = stop.get("detail") or guard.get("shape") or guard.get("domain") or "no exact term reported"
        title = "Initializer predicate rejected" if error == "initializer_predicate_form" else "Predicate not lowered"
        return "predicate", f"{title}: {flavor}", "Preserve the selector in population and program data, or establish why it cannot run."
    if stop.get("opcode") == 3:
        warp = stop.get("warp", {})
        form = warp.get("form", "undecoded warp")
        if error == "same_room_destination":
            if any(cell >= 254 for cell in warp.get("half_cells", ())):
                return "same-room destination", "Same-room request has an off-map landing", "Trace the landing consumer before interpreting sentinel coordinates or choosing a tile."
            return "same-room destination", "Same-room request is not qualified as alignment or reload", "Determine whether constructors must rerun; verify the landing and all preceding effects."
        if error == "destination_not_in_census":
            return "missing destination", f"{form} points outside the destination census", "Reconcile the source target with the room directory; do not substitute a neighbor."
        return "warp form", f"{form}: {error.replace('_', ' ')}", "Qualify the source prelude, destination lookup, and landing together."
    if stop.get("opcode") is not None and phase.endswith("instruction"):
        return "instruction", f"Opcode {stop['opcode']:02X}: {error.replace('_', ' ')}", "Check the rejected operands and execution context."
    return "diagnostic gap", f"{phase.replace('_', ' ')}: {error.replace('_', ' ')}", "Identify the exact failed check before changing admission."


def predicate_evidence(data, pc, record):
    domain = "classification" if pc == record.get("classifier") and pc != record.get("event") else "event"
    try:
        _, proof = field.decode_predicate(data, pc, domain, coordinate_ranges=True, full=True)
    except ValueError as exc:
        return {"domain": domain, "error": str(exc)}
    terms = [t for t in proof["terms"] if t["kind"] not in {"accept", "nop"}]
    return {"domain": domain, "shape": " + ".join(f"{t['kind']} ({t['opcode']:02X})" for t in terms) or "empty",
            "terms": terms}


def warp_evidence(data, pc):
    _, _, args, _ = decode_stream(data, start=pc, max_insns=1)[0]
    if not args:
        return {}
    evidence = {"form": WARP_FORMS.get(args[0], "local 03"), "operands": args.hex(" ")}
    if len(args) == 3 and args[0] < 0x80:
        evidence.update(room=args[0], half_cells=list(args[1:]))
    elif args[0] == 0xFC and len(args) == 5:
        evidence.update(point=args[1], room=args[2], half_cells=list(args[3:]))
    elif args[0] == 0xFA and len(args) == 6:
        evidence.update(region=args[1], point=args[2], room=args[3], half_cells=list(args[4:]))
    elif args[0] == 0xFB and len(args) == 4:
        evidence.update(region=args[1], camera=list(args[2:]))
    elif args[0] == 0xFE and len(args) == 3:
        evidence.update(camera=list(args[1:]))
    return evidence


def build_report(native_bytes, reference, traces, load_source):
    native = json.loads(native_bytes)
    by_room = {r["room"]: r for r in reference["rooms"]}
    native_rooms = {r["room"]: r for r in native["rooms"]}
    if len(by_room) != len(reference["rooms"]) or len(native_rooms) != len(native["rooms"]):
        raise ValueError("duplicate room IDs")
    mismatches = [k for k, binding in native_rooms.items()
                  if k not in by_room or packet_bytes(binding) != packet_bytes(by_room[k])]
    if mismatches or native["schema"] != reference["schema"]:
        raise ValueError(f"native bindings do not match full Python export: {', '.join(mismatches)}")
    if native_bytes != packet_bytes({"schema": reference["schema"], "rooms": [by_room[k] for k in native_rooms]}):
        raise ValueError("native packet serialization differs from the full-export projection")
    missing = by_room.keys() - native_rooms.keys()
    if traces.keys() != missing or any(set(row) != {"graph", "fallback"} for row in traces.values()):
        raise ValueError(f"native report and Python census disagree: "
                         f"missing trace {sorted(missing - traces.keys())}; extra trace {sorted(traces.keys() - missing)}")

    rows = []
    for room, binding in by_room.items():
        if room not in missing:
            continue
        source = binding["population"]["source"]
        data, entities = load_source(room, source)
        programs = binding["content"]["programs"]
        projected = defaultdict(list)
        for program in programs:
            projected[program["entity"]].append(program)
        commands = Counter(c["kind"] for p in programs for c in p["commands"])
        frontiers, callbacks, families, enriched_entities = [], [], defaultdict(list), []
        action_shapes = {}
        for ent in entities:
            classifier, event, start = ent["stream_offsets"]
            idx = ent["index"]
            enriched_entities.append({"index": idx, "flags": ent["flags"], "id": ent["id"],
                                      "x_half": ent["x_half"], "y_half": ent["y_half"],
                                      "classifier": classifier, "event": event, "action": start})
            if start is None:
                continue
            instructions, stops = scan_entry(data, start)
            action_shapes[idx] = opcode_shape(instructions, bool(stops))
            frontiers.extend({"entity": idx, **row} for row in stops)
            callbacks.extend({"entity": idx, **row} for row in instructions if row["opcode"] == 0x3D)
            for family, ops in FAMILIES.items():
                site = next((row for row in instructions if row["opcode"] in ops), None)
                if site:
                    families[family].append({"entity": idx, **site})

        detail = {}
        for route, trace in traces[room].items():
            item = dict(trace)
            if "entity" in trace:
                item["record"] = enriched_entities[trace["entity"]]
                item["action_shape"] = action_shapes.get(trace["entity"], "")
            if "related_entity" in trace:
                related = trace["related_entity"]
                item["related_record"] = enriched_entities[related]
                item["related_action_shape"] = action_shapes.get(related, "")
            if "offset" in trace and 0 <= trace["offset"] < len(data):
                pc = trace["offset"]
                if "opcode" in trace and trace["opcode"] != data[pc]:
                    raise ValueError(f"{room}: native opcode does not match disc at {pc:#x}")
                item["source_window"] = data[pc:pc + 12].hex(" ")
                if trace["phase"].endswith("predicate"):
                    item["predicate"] = predicate_evidence(data, pc, item.get("record", {}))
                if trace.get("opcode") == 3:
                    item["warp"] = warp_evidence(data, pc)
                if trace.get("opcode") == 0x3D and pc + 1 < len(data):
                    item["callback_selector"] = data[pc + 1]
                    if (target := callback_target(data, pc)) is not None:
                        item["callback_target"] = target
                    callback = next((row for row in callbacks
                                     if row["offset"] == pc and row["entity"] == trace.get("entity")), None)
                    if callback and "callback" in callback:
                        item["callback"] = callback["callback"]
            detail[route] = item

        graph = detail["graph"]
        witness = graph.get("entity", graph.get("related_entity"))
        witnessed_programs = projected.get(witness, [])
        row = {
            "room": room, "choice_room": commands["choice"] > 0, "source": source,
            "native": detail, "python_programs": len(programs),
            "python_commands": dict(sorted(commands.items())), "entities": enriched_entities,
            "reference_at_witness": [{"id": p["id"], "commands": [c["kind"] for c in p["commands"]]}
                                     for p in witnessed_programs],
            "source_frontiers": frontiers, "callbacks": callbacks,
            "source_families": dict(families),
        }
        kind, title, next_check = blocker(row)
        key = hashlib.sha256(f"{kind}\0{title}".encode()).hexdigest()[:12]
        row["blocker"] = {"id": key, "kind": kind, "title": title, "next_check": next_check}
        rows.append(row)

    groups = defaultdict(list)
    for row in rows:
        groups[row["blocker"]["id"]].append(row)
    ranking = sorted((
        {**group[0]["blocker"], "rooms": [r["room"] for r in group],
         "choice_rooms": [r["room"] for r in group if r["choice_room"]]}
        for group in groups.values()
    ), key=lambda g: (-len(g["choice_rooms"]), -len(g["rooms"]), g["title"]))
    return {
        "schema": "suikoden-field-blocker-report/2",
        "native_sha256": hashlib.sha256(native_bytes).hexdigest(),
        "python_sha256": hashlib.sha256(packet_bytes(reference)).hexdigest(),
        "python_rooms": len(by_room), "native_rooms": len(native_rooms),
        "python_choice_rooms": sum(has_choice(binding) for binding in by_room.values()),
        "native_choice_rooms": sum(has_choice(binding) for binding in native_rooms.values()),
        "remaining": len(rows), "remaining_choice_rooms": sum(r["choice_room"] for r in rows),
        "ranking": ranking, "rooms": rows,
    }


def has_choice(binding):
    return any(c["kind"] == "choice" for p in binding["content"]["programs"] for c in p["commands"])


def markdown(report):
    def location(row):
        return "".join((f" e{row['entity']:02}" if "entity" in row else "",
                        f" `0x{row['offset']:X}`" if "offset" in row else "",
                        f" op `{row['opcode']:02X}`" if "opcode" in row else ""))

    def evidence(row):
        g = row["native"]["graph"]
        parts = []
        if "related_record" in g:
            r = g["related_record"]
            if g["result"] == "unqualified_actor_position":
                parts.append(f"actor e{r['index']:02} at half-cell ({r['x_half']}, {r['y_half']})")
            else:
                site = f"witness e{r['index']:02}"
                if r["action"] is not None:
                    site += f" at `0x{r['action']:X}`"
                if shape := g.get("related_action_shape"):
                    site += f" (`{shape}`)"
                parts.append(site)
        if warp := g.get("warp"):
            fields = [f"{k.replace('_', ' ')} {v}" for k, v in warp.items() if k not in {"form", "operands"}]
            if fields:
                parts.append(", ".join(fields))
        if predicate := g.get("predicate"):
            if shape := predicate.get("shape"):
                parts.append(shape)
        if window := g.get("source_window"):
            parts.append(f"bytes `{window}`")
        if row["source_frontiers"]:
            lead = row["source_frontiers"][0]
            parts.append(f"{len(row['source_frontiers'])} static scan frontiers; "
                         f"example e{lead['entity']:02} `0x{lead['offset']:X}`")
        return "; ".join(parts) or "—"

    def mix(row):
        witness = {c for p in row["reference_at_witness"] for c in p["commands"]} - PRESENTATION_COMMANDS
        whole = row["python_commands"].keys() - PRESENTATION_COMMANDS
        kinds = sorted(witness or whole)
        return ("witness: " if witness else "") + (", ".join(kinds[:7]) + (" …" if len(kinds) > 7 else "") or "dialogue / control only")

    out = [
        "# Native field compiler blocker report", "",
        f"**{report['native_rooms']}/{report['python_rooms']}** rooms match a fresh full Python export. "
        f"**{report['remaining']}** rooms are missing, including **{report['remaining_choice_rooms']}** choice rooms.", "",
        f"**Counting rule:** the choice column means the full export emits a `choice` command. "
        f"By that broader rule, {report['native_choice_rooms']}/{report['python_choice_rooms']} rooms with choices are "
        "compiled. This is not the denominator of the 113-room campaign target.", "",
        "Each room is grouped by the first observed graph rejection (fallback if the graph path did not run). "
        "Groups are sorted by choice-room count, then total room count. Counts are **not** predicted unlocks. "
        "A witness or Python command mix describes the room, not a second confirmed failure. "
        "Initializer groups share a displayed opcode shape, not necessarily the same behavior. "
        "Callback addresses are overlay-local; script offsets are file-relative.", "",
        "## Concrete stops", "",
        "| Observed stop | Rooms | With choice | Next check |", "|---|---:|---:|---|",
    ]
    for g in report["ranking"]:
        out.append(f"| [{g['title']}](#blocker-{g['id']}) | {len(g['rooms'])} | {len(g['choice_rooms'])} | {g['next_check']} |")
    out += ["", "## Room evidence", "",
            "Choice rooms are marked **yes**. Exact predicates, callbacks, and independent static scan frontiers "
            "are available in [report.json](report.json).", ""]
    by_room = {row["room"]: row for row in report["rooms"]}
    for group in report["ranking"]:
        out += [f"<a id=\"blocker-{group['id']}\"></a>", f"### {group['title']}", "",
                "| Room | Choice | Native graph stop | Native fallback stop | Evidence | Python command mix |",
                "|---|:---:|---|---|---|---|"]
        for room in sorted(group["rooms"], key=lambda k: (not by_room[k]["choice_room"], k)):
            row = by_room[room]
            g, f = (row["native"][route] for route in ("graph", "fallback"))
            out.append(f"| `{room}` | {'yes' if row['choice_room'] else '—'} | "
                       f"`{g['phase']}: {g['result']}`{location(g)} | `{f['phase']}: {f['result']}`{location(f)} | "
                       f"{evidence(row)} | {mix(row)} |")
        out.append("")
    return "\n".join(out) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUTPUT)
    args = parser.parse_args()
    out = args.output
    reference = field.build_package(ROOT / "kit/work/build/opening/canonical_field_art.json")
    sources = cache(field.source)

    @cache
    def load_overlay(filename):
        data, _ = sources(filename)
        return data, hashlib.sha256(data).hexdigest()

    def load_source(room, provenance):
        filename, number = field.ROOM_TO_SRC[room]
        data, digest = load_overlay(filename)
        if digest != provenance["sha256"] or number != provenance["room"]:
            raise ValueError(f"{room}: source does not match the reference binding")
        return data, field.scene.entities(data, field.scene.room_record(data, number))

    report = build_report((out / "field_events.json").read_bytes(), reference,
                          read_trace((out / "native.log").read_text().splitlines()), load_source)
    (out / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    (out / "report.md").write_text(markdown(report))
    print(f"Field blockers: {report['remaining']} rooms ({report['remaining_choice_rooms']} with choices), "
          f"{report['native_rooms']} prior bindings checked against the full Python export")
    print(f"  {len(report['ranking'])} concrete stop groups; see the room evidence in report.md.")
    print(f"Reports: {out / 'report.md'}, {out / 'report.json'}")


if __name__ == "__main__":
    main()
