"""Prepare a private, temporary PS1 image for an OpenSuiko make target."""
import argparse
import hashlib
import gzip
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import zipfile

# Pyriell's NAV10 patcher targets logical files. Only these released
# fixed-size replacements have a verified target file and raw disc layout.
NA10_SHA = "ea120f670d08bc2e1e5564a7c625230c546261f6b4daf8ac9388f5fc8c3c1d54"
FILE_TARGETS = {
    "99622ddb69dc4703482cf0f76307275d5d5e8be229bfa206563ccd1be369f933": (17976, 772096),  # bribe.ppf
    "3de89ded19783788b38747984782589f4de26f1e3aa2c73687afe720ff93c41b": (17976, 772096),  # clay_guardian_base.ppf
    "f5a5cfae01edf1bc6dd6c7e321b9457b69f834333747e0aedbcfe44d936ec106": (17976, 772096),  # clay_guardian_total.ppf
    "9a00e332ba66a596376137b077bfe9db10a0b1c8e5e79cb638ac356166dee178": (18353, 600064),  # escape_talisman_krin.ppf
    "bb0debeb371cc64534780ece243e137a37e5e81d767c0b503fe0cd2b8dfcaacf": (18353, 600064),  # escape_talisman_stallion.ppf
    "1b3333782a7028603d59d7fb8a625900d81a8a469280b368d56e435ecc3a8950": (17976, 772096),  # guardian_of_earth_base.ppf
    "7605396601346419362c7fc744eeaadd43f034e7b06333c6e6350a51eb9772a4": (17976, 772096),  # guardian_of_earth_total.ppf
}


def form1_checks(sector):
    """Mode 2 Form 1 EDC, then Reed-Solomon P and Q over the zeroed address."""
    if len(sector) != 2352 or sector[15] != 2 or sector[18] & 0x20 or sector[16:20] != sector[20:24]:
        raise ValueError("Expected a Mode 2 Form 1 sector")
    crc = 0
    for byte in sector[16:2072]:
        crc ^= byte
        for _ in range(8):
            crc = (crc >> 1) ^ (0xD8018001 if crc & 1 else 0)
    sector[2072:2076] = crc.to_bytes(4, "little")
    forward = [(i << 1) ^ (0x11D if i & 128 else 0) for i in range(256)]
    backward = [0] * 256
    for i, doubled in enumerate(forward):
        backward[i ^ doubled] = i

    def parity(data, major_count, minor_count, major_mult, minor_inc):
        result = bytearray(2 * major_count)
        for major in range(major_count):
            index = (major // 2) * major_mult + major % 2
            a = b = 0
            for _ in range(minor_count):
                byte = data[index]
                a = forward[a ^ byte]
                b ^= byte
                index = (index + minor_inc) % len(data)
            a = backward[forward[a] ^ b]
            result[major] = a
            result[major + major_count] = a ^ b
        return result

    data = bytes(4) + sector[16:2076]
    p = parity(data, 86, 24, 2, 86)
    sector[2076:] = p + parity(data + p, 52, 43, 86, 88)


def ips_records(data):
    if not data.startswith(b"PATCH"):
        raise ValueError("Invalid IPS signature")
    cursor = 5
    while cursor + 3 <= len(data):
        key = data[cursor:cursor + 3]
        cursor += 3
        if key == b"EOF":
            if cursor != len(data):
                raise ValueError("Unexpected IPS size change")
            return
        if cursor + 2 > len(data):
            break
        offset = int.from_bytes(key, "big")
        count = int.from_bytes(data[cursor:cursor + 2], "big")
        cursor += 2
        if count:
            if cursor + count > len(data):
                break
            chunk = data[cursor:cursor + count]
            cursor += count
        else:
            if cursor + 3 > len(data):
                break
            count = int.from_bytes(data[cursor:cursor + 2], "big")
            chunk = data[cursor + 2:cursor + 3] * count
            cursor += 3
        if not count:
            raise ValueError("Empty IPS record")
        yield offset, chunk
    raise ValueError("Truncated IPS patch")


def french_translation_sources(image, paq, include_field):
    """Patch the private copies of the logical files consumed by the requested exporter."""
    if hashlib.sha256(paq).hexdigest() != "4c25d56dd7b15a2c7771709f85b0b6cd1c39965b2227dac539b37ee2713502b1":
        raise ValueError("Expected Chaos Romhack's original Suikoden_v1.2.paq")
    if hashlib.file_digest(image, "sha1").hexdigest() != "7654c3040813c737472445e4d9ef046a1d7af76a":
        raise ValueError("French 1.2 extraction needs the original European raw BIN")
    catalogue = Path(__file__).resolve().parents[1] / "data" / "catalogs" / "french_1_2_patch_sources.txt"
    for line in catalogue.read_text(encoding="ascii").splitlines():
        if line.startswith("#"):
            continue
        name, start, length, lba, size, expected = line.split()
        if not include_field and name not in ("MAIN.EXE", "SLES_005.27"):
            continue
        start, length, lba, size = map(int, (start, length, lba, size))
        image.seek(lba * 2352)
        sectors = image.read((size + 2047) // 2048 * 2352)
        before = b"".join(sectors[i + 24:i + 2072] for i in range(0, len(sectors), 2352))
        after = bytearray(before)
        for offset, chunk in ips_records(gzip.decompress(paq[start:start + length])):
            if offset + len(chunk) > size:
                raise ValueError(f"French IPS exceeds {name}")
            after[offset:offset + len(chunk)] = chunk
        if hashlib.sha256(after[:size]).hexdigest() != expected:
            raise ValueError(f"Patched French digest mismatch for {name}")
        for i in range(0, size, 2048):
            if before[i:i + 2048] == after[i:i + 2048]:
                continue
            sec = i // 2048
            raw = bytearray(sectors[sec * 2352:(sec + 1) * 2352])
            raw[24:2072] = after[i:i + 2048]
            form1_checks(raw)
            image.seek((lba + sec) * 2352)
            image.write(raw)


def apply_file_patch(image, patch):
    target = FILE_TARGETS.get(hashlib.sha256(patch).hexdigest())
    if target is None:
        raise ValueError("Unknown file-scoped PPF40 patch. Supply its author's pre-patched disc.")
    image.seek(0)
    if hashlib.file_digest(image, "sha256").hexdigest() != NA10_SHA:
        raise ValueError("This file-scoped NAV10 patch needs the original North America 1.0 raw BIN")
    lba, file_size = target
    cursor = 60
    sectors = {}
    while cursor < len(patch):
        command, offset, count = struct.unpack_from("<BIB", patch, cursor)
        cursor += 6
        if command != 0 or count == 0 or cursor + count > len(patch) or offset + count > file_size:
            raise ValueError("Invalid NAV10 file patch record")
        for i, byte in enumerate(patch[cursor:cursor + count]):
            sector_index, pos = divmod(offset + i, 2048)
            address = (lba + sector_index) * 2352
            if address not in sectors:
                image.seek(address)
                original = image.read(2352)
                sector = bytearray(original)
                form1_checks(sector)
                if sector != original:
                    raise ValueError("Source sector check bytes disagree")
                sectors[address] = sector
            sectors[address][24 + pos] = byte
        cursor += count
    for address, sector in sectors.items():
        form1_checks(sector)
        image.seek(address)
        image.write(sector)


def apply_ppf(image, raw):
    if raw.startswith(b"PPF40\xff"):
        return apply_file_patch(image, raw)
    version = {b"PPF10\0": 1, b"PPF20\1": 2, b"PPF30\2": 3}.get(raw[:6])
    if version is None or len(raw) < (56 if version == 1 else 1084 if version == 2 else 60):
        raise ValueError("Invalid PPF header")
    size = os.fstat(image.fileno()).st_size
    cursor = 56
    undo = False
    if version == 2 and struct.unpack_from("<I", raw, 56)[0] != size:
        raise ValueError("PPF2 source size mismatch")
    if version == 3:
        if raw[56] != 0 or raw[57] > 1 or raw[58] > 1:
            raise ValueError("Expected a BIN-targeted PPF3 patch")
        undo = bool(raw[58])
    if version > 1:
        cursor = 60
        if version == 2 or raw[57]:
            image.seek(0x9320)
            if len(raw) < 1084 or image.read(1024) != raw[60:1084]:
                raise ValueError("PPF source validation block mismatch")
            cursor = 1084
    end = len(raw)
    if version > 1:
        n = 4 if version == 2 else 2
        footer = b"@END_FILE_ID.DIZ"
        if raw[:-n].endswith(footer):
            header = b"@BEGIN_FILE_ID.DIZ"
            length = int.from_bytes(raw[-n:], "little")
            end -= len(header) + length + len(footer) + n
            if end < cursor or not raw.startswith(header, end):
                raise ValueError("Invalid PPF description")
    width = 8 if version == 3 else 4
    while cursor < end:
        if end - cursor < width + 1:
            raise ValueError("Truncated PPF record")
        offset = int.from_bytes(raw[cursor:cursor + width], "little")
        count = raw[cursor + width]
        cursor += width + 1
        following = cursor + count * (2 if undo else 1)
        if count == 0 or following > end or offset + count > size:
            raise ValueError("PPF record outside image or patch")
        image.seek(offset)
        if undo and image.read(count) != raw[cursor + count:following]:
            raise ValueError("PPF undo bytes disagree with source")
        image.seek(offset)
        image.write(raw[cursor:cursor + count])
        cursor = following


def run():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("disc", type=Path)
    parser.add_argument("patch", type=Path)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    if not args.command or not args.disc.is_file():
        parser.error("Supply the original disc, one patch and a make command")
    scratch = Path(__file__).resolve().parents[1] / "work" / "scratch"
    scratch.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=scratch, prefix="patched-disc.") as work:
        output = Path(work) / ("disc" + args.disc.suffix)
        with args.patch.open("rb") as patch:
            magic = patch.read(4)
            patch.seek(0)
            if magic == bytes.fromhex("d6c3c400"):
                subprocess.run([os.environ.get("XDELTA3", "xdelta3"), "-D", "-R", "-d", "-s",
                                args.disc, args.patch, output], check=True)
            elif magic in (b"NPAQ", b"PK\x03\x04"):
                if args.command[-1] not in ("inspect-disc", "canonical-native-candidate", "export-item-translation", "export-translation"):
                    raise ValueError("French PAQ import is available for inspect-disc, canonical-native-candidate, and language pack export")
                if magic == b"NPAQ":
                    paq = patch.read(1446053)
                else:
                    with zipfile.ZipFile(patch) as archive:
                        name = "Suikoden_v1.2.paq"
                        if name not in archive.namelist() or archive.getinfo(name).file_size != 1446052:
                            raise ValueError("Expected the French 1.2 patch ZIP")
                        paq = archive.read(name)
                shutil.copyfile(args.disc, output)
                with output.open("r+b") as image:
                    french_translation_sources(image, paq, args.command[-1] in ("canonical-native-candidate", "export-translation"))
            elif magic.startswith(b"PPF"):
                shutil.copyfile(args.disc, output)
                with output.open("r+b") as image:
                    apply_ppf(image, patch.read())
            else:
                raise ValueError("Expected an xdelta/VCDIFF or PPF patch")
        subprocess.run([*args.command, f"DISC={output}", "ALLOW_PATCHED_DISC=1", "PATCH="], check=True)


if __name__ == "__main__":
    try:
        run()
    except (OSError, ValueError, struct.error, zipfile.BadZipFile, subprocess.CalledProcessError) as exc:
        raise SystemExit(str(exc)) from exc
