#!/usr/bin/env python3
"""export_disc_parity.py -- reference-oracle manifest for the native disc reader.

Sweeps every non-directory entry of kit/data/catalogs/extracted/iso_files.json,
extracts it with disc.extract() (the Python reference implementation; disc.py
stays the oracle) and records the sha256 of the extracted bytes per file.

Output: kit/work/build/disc-parity/oracle.json (schema
suikoden-disc-parity/1), consumed by the native verifier:

    cd game && zig build compile-inn -- --verify-disc ../kit/work/build/disc-parity/oracle.json

The native reader must match this oracle byte-for-byte (AGENTS.md
independent-verification rule). This tool is the oracle's writer; it never
reads native output. Run via `make disc-parity-oracle`.
"""
import argparse
import hashlib
import json
import sys
from pathlib import Path

TOOLS_DIR = Path(__file__).resolve().parent
KIT_DIR = TOOLS_DIR.parent
ROOT = KIT_DIR.parent
sys.path.insert(0, str(TOOLS_DIR))

from disc import extract  # noqa: E402
from export_common import atomic_write, serialize  # noqa: E402

CATALOG = KIT_DIR / "data" / "catalogs" / "extracted" / "iso_files.json"
DEFAULT_OUT = ROOT / "kit" / "work" / "build" / "disc-parity" / "oracle.json"
SCHEMA = "suikoden-disc-parity/1"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--catalog", type=Path, default=CATALOG,
                    help="ISO file catalog (default: %(default)s)")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT,
                    help="oracle manifest destination (default: %(default)s)")
    args = ap.parse_args(argv)

    entries = [e for e in json.loads(args.catalog.read_text()) if not e["dir"]]
    rows = []
    total = 0
    for e in entries:
        data = extract(e["lba"], e["size"])
        rows.append({
            "path": e["path"],
            "lba": e["lba"],
            "size": e["size"],
            "sha256": hashlib.sha256(data).hexdigest(),
        })
        total += e["size"]
    manifest = {"schema": SCHEMA, "entries": rows}
    atomic_write(args.out, serialize(manifest))
    print("disc-parity oracle: %d files, %d bytes -> %s"
          % (len(rows), total, args.out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
