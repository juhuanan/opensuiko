"""Verify the record offsets, source checks and description boundaries of PPF."""
from pathlib import Path
import struct
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from with_disc_patch import apply_ppf, ips_records


class DiscPatchTest(unittest.TestCase):
    def apply(self, version, records, *, undo=False, footer=False):
        source = bytes(range(256)) * 200
        header = f"PPF{version}0".encode() + bytes([version - 1]) + bytes(50)
        if version == 2:
            header += struct.pack("<I", len(source)) + source[0x9320:0x9720]
        if version == 3:
            header += bytes([0, 1, int(undo), 0]) + source[0x9320:0x9720]
        suffix = b""
        if footer:
            suffix = b"@BEGIN_FILE_ID.DIZtest@END_FILE_ID.DIZ" + (4).to_bytes(4 if version == 2 else 2, "little")
        with tempfile.TemporaryFile() as image:
            image.write(source)
            image.flush()
            apply_ppf(image, header + records + suffix)
            image.seek(0)
            return image.read()

    def test_whole_disc_versions_and_metadata(self):
        for v in (1, 2, 3):
            with self.subTest(v=v):
                record = (42).to_bytes(8 if v == 3 else 4, "little") + b"\x02ok"
                result = self.apply(v, record + (b"*+" if v == 3 else b""), undo=v == 3, footer=v > 1)
                self.assertEqual(result[41:45], b")ok,")

    def test_french_executable_ips_records(self):
        records = b"PATCH" + bytes.fromhex("000010 0002 6162 000020 0000 0004 63") + b"EOF"
        self.assertEqual(list(ips_records(records)), [(16, b"ab"), (32, b"cccc")])
        for invalid in (records[:-1], records + b"x", b"PATCH" + bytes.fromhex("000010 0003 61")):
            with self.assertRaises(ValueError):
                list(ips_records(invalid))

    def test_wrong_source_and_truncated_record(self):
        with self.assertRaisesRegex(ValueError, "undo bytes"):
            self.apply(3, struct.pack("<QB", 42, 2) + b"okxx", undo=True)
        with self.assertRaisesRegex(ValueError, "outside image"):
            self.apply(1, struct.pack("<IB", 42, 2) + b"x")
        with self.assertRaisesRegex(ValueError, "Truncated"):
            self.apply(2, b"x")


if __name__ == "__main__":
    unittest.main()
