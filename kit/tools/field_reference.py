"""Frozen opening field packet used by the Python research tools."""
import gzip
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACKET = ROOT / "kit/data/reports/opening/field_events.json.gz"


def read_packet(path=PACKET):
    data = path.read_bytes()
    return gzip.decompress(data) if path.suffix == ".gz" else data


def write_packet(path, data):
    if path.suffix == ".gz":
        with path.open("wb") as raw:
            with gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0) as stream:
                stream.write(data)
    else:
        path.write_bytes(data)


def witness_path(root, relative):
    """Resolve a frozen field packet while keeping its historical evidence ID."""
    prefix = "game/assets/"
    if str(relative).startswith(prefix) and root.resolve() == ROOT:
        return root / "kit/data/reports/game_reference" / str(relative)[len(prefix):]
    return root / relative
