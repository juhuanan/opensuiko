"""Separate reviewed service and boat evidence from historical output rows.

This one-time curation tool prints metadata only. It is not a disc decoder or a
production dependency; `world_teleport_packet.zig` regenerates the null fields.
"""
import argparse
import json
from pathlib import Path
import sys


def qualification(kind, packet):
    if kind == "water":
        if packet["schema"] != "suikoden-campaign-boat-water/1":
            raise ValueError("unexpected boat packet schema")
        for field in ("water", "points", "point_rules"):
            packet[field] = None
        return packet
    if packet["schema"] != f"suikoden-{kind}-destinations/2":
        raise ValueError("unexpected service packet schema")
    for field in ("sources", "coverage", "content_sha256"):
        packet[field] = None
    if kind == "viki":
        packet["witnesses"] = packet["destinations"] = None
        packet["labels"]["names"] = None
        packet["table"]["first_record"] = packet["table"]["last_record"] = None
        packet["unlock"]["bytes"] = packet["unlock"]["coverage"] = None
    else:
        packet["tiers"] = packet["tier_table"]["bytes"] = None
        packet["write_audit"]["stores"] = None
        for item in packet["items"]:
            for field in ("item_id", "label", "category", "record_address", "record_hex", "handler", "handler_address"):
                item[field] = None
            item["gate"]["world_mode_required"] = None
    return packet


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=("viki", "mirror", "water"))
    parser.add_argument("input", type=Path)
    args = parser.parse_args()
    json.dump(qualification(args.kind, json.loads(args.input.read_text())), sys.stdout, indent=2)
    print()
