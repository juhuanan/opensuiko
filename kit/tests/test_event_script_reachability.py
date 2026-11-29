#!/usr/bin/env python3
"""Branch arithmetic, strict graph frontiers, and independent stream lifecycle anchors."""
import hashlib
import json
from pathlib import Path
import struct
import sys

KIT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(KIT / 'tools'))
import disc
import event_script_reachability as R
import build_script_corpus as C


def check():
    assert R.first_room_stream_candidate(b'') is None
    sample = bytearray(256)
    for off, value in [(0, 4), (12, 64), (24, 32), (64, 128), (140, 96)]:
        struct.pack_into('<I', sample, off, 0x80010000 + value)
    sample[68] = 1
    assert R.first_room_stream_candidate(sample)['room_slots'] == 2
    for target in [0, 0x80010000 + 95, 0x80010000 + 256]:
        struct.pack_into('<I', sample, 140, target)
        assert R.first_room_stream_candidate(sample) is None
    sample[68] = 255
    assert R.first_room_stream_candidate(sample) is None
    assert R.successors(bytes.fromhex('14 03'), 0, 0x14, b'\x03') == [4]
    assert R.successors(bytes.fromhex('f8 f8 23 02'), 2, 0x23, b'\x02') == [1]
    assert R.successors(bytes.fromhex('15 03 05 07'), 0, 0x15, b'\x03\x05\x07') == [4, 8, 10]
    assert R.successors(bytes.fromhex('15 01'), 0, 0x15, b'\x01') == [2]
    assert R.successors(bytes.fromhex('fc f8 2d fc'), 2, 0x2D, b'\xfc') == [1]
    assert R.successors(bytes.fromhex('2e fc f8 fc'), 0, 0x2E, b'\xfc') == [4]
    assert R.successors(bytes.fromhex('2d 2d'), 0, 0x2D, b'\x2d') == [1]
    assert R.successors(bytes.fromhex('2f 82 fc fe fc fd'), 0, 0x2F, b'\x82\xfc') == [3, 4]
    g = R.walk(bytes.fromhex('23 01'), [0, 0])
    assert len(g['nodes']) == 1 and g['nodes'][0]['next'] == [0]
    # A frame yield is not a stream terminator; the subsequent FD is a boundary.
    g = R.walk(bytes.fromhex('31 fd 52'), [0])
    assert [n['offset'] for n in g['nodes']] == [0, 1] and g['inline_exits'] == 1
    assert R.walk(bytes.fromhex('03 ff 52'), [0])['inline_exits'] == 1
    assert len(R.walk(bytes.fromhex('52 fd'), [0])['nodes']) == 1
    assert R.walk(bytes.fromhex('14 ff'), [0])['frontier'][0]['reason'] == 'outside source file'
    assert 'label not found' in R.walk(bytes.fromhex('2d fc'), [0])['frontier'][0]['reason']
    assert 'zero switch' in R.walk(bytes.fromhex('15 00'), [0])['frontier'][0]['reason']
    assert R.walk(b'\xfd', [0], [(0, 1, 'known data')])['frontier'][0]['reason'] == 'known data'

    assert R.walk(bytes.fromhex('3d 01 fd'), [0])['frontier'] == [
        {'offset': 0, 'reason': 'overlay callback continuation unresolved'}]
    assert 'truncated' in R.walk(b'\x3d', [0])['frontier'][0]['reason']

    files = json.loads((KIT / 'extracted/iso_files.json').read_text())
    def read(name):
        rec = next(r for r in files if r['path'].rsplit('/', 1)[-1] == name)
        return disc.extract(rec['lba'], rec['size'])

    alternate = read('VB5B1.BIN')
    for offset, word in {
        0x2C14: 0x24420001, 0x2C38: 0x90440000, 0x2C4C: 0xAC620000,
        0x2C90: 0xAC620000, 0x2C98: 0x0046102B,
        0x2D2C: 0x2442FFFF, 0x2D30: 0xAC620000,
        0x2D50: 0x2442FFFF, 0x2D54: 0xAC620000,
    }.items():
        assert struct.unpack_from('<I', alternate, offset)[0] == word
    for count in (0, 2, 4):
        start = len(alternate)
        tail = bytes((0x3D, 0x12, 3, count)) + bytes(range(count)) + b'\x3d\x14\xfd'
        wait = start + 4 + count
        graph = R.walk(alternate + tail, [start])
        assert not graph['frontier']
        assert [node['next'] for node in graph['nodes']] == [[wait], [wait, wait + 2], []]
        changed = bytearray(alternate + tail)
        changed[0x2C90] ^= 1
        assert R.callback_cursor(changed, start) is None
    tier = read('VD6.BIN')
    for offset, word in {0x20C4: 0x90638034, 0x2110: 0x8C830008, 0x2154: 0x03E00008, 0x2158: 0xA0620000}.items():
        assert struct.unpack_from('<I', tier, offset)[0] == word
    assert R.callback_cursor(tier + b'\x3d\x17\xfd', len(tier)) == {
        'target': 0x800120C0, 'operands': 0, 'retry': False,
    }

    for name, cast, routine, actor, member, count in (
        ('VB5B3.BIN', 0x2E836, 0x4D6C, 11, (0x2E91B, 0x4BE0), (0x2E924, 0x4ABC)),
        ('VB5C4.BIN', 0x3C3B5, 0x05B8, 10, (0x3C496, 0x042C), (0x3C49F, 0x0308)),
    ):
        data = read(name)
        # Independent instruction anchors: both read the three header
        # fields, advance the update/snap triples, then rewind on retry.
        for offset, word in {
            0xE0: 0x90430000, 0xE8: 0xAC820000, 0x110: 0x90420000,
            0x12C: 0xAC620000, 0x19C: 0x90520000, 0x1A4: 0xAC620000,
            0x204: 0xAC620000, 0x28C: 0xAC620000, 0x2B0: 0xAC620000,
            0x320: 0xAC620000, 0x370: 0xAC830000, 0x3C4: 0xAC620000,
            0x460: 0xAC620000, 0x4E0: 0xAC620000, 0x5C4: 0xAC620000,
            0x5E8: 0xAC620000, 0x60C: 0xAC620000, 0x6D0: 0xAC620000,
        }.items():
            assert struct.unpack_from('<I', data, routine + offset)[0] == word, (name, hex(offset))
        assert data[cast:cast + 9] == bytes((0x3D, 5, 40, 26, 1, actor, 1, 0, 0x17))
        graph = R.walk(data, [cast])
        nodes = {node['offset']: node for node in graph['nodes']}
        assert nodes[cast]['callback'] == {'target': R.RAM_BASE + routine, 'operands': 6}
        assert nodes[cast]['next'] == [cast, cast + 8]
        assert nodes[cast + 8]['opcode'] == 0x17 and cast + 2 not in nodes
        for (site, target), args in ((member, b'\x03\x23'), (count, b'\x01\x05')):
            assert data[site:site + 4] == b'\x3d' + args + b'\x2f'
            assert nodes[site]['callback'] == {'target': R.RAM_BASE + target, 'operands': 1, 'retry': False}
            assert nodes[site]['next'] == [site + 3]
        assert not graph['frontier']
        for phase, actors in ((0, 0), (0, 2), (1, 2), (26, 6)):
            start = len(data)
            payload = bytes((0x3D, 5, 40, phase, actors)) + b'\x0b\x02\x01' * actors
            walk = R.walk(data + payload + b'\xfd', [start])
            assert not walk['frontier']
            assert walk['nodes'][0]['next'] == ([start] if phase else []) + [start + len(payload)]
            assert R.walk(data + payload[:-1], [start])['frontier']
        altered = bytearray(data)
        altered[routine + 0x320] ^= 1
        assert R.callback_cursor(altered, cast) is None
        assert R.callback_cursor(data + b'\x3d\x05\x28\x1a\x07', len(data)) is None

    vb4 = read('VB4.BIN')
    vf3 = read('VF3.BIN')
    # Independently compare the membership bodies. Differing instructions
    # are the saved-context address and one relocated internal jump.
    words = lambda data, start, end: [word for word, in struct.iter_unpack('<I', data[start:end])]
    a = words(vb4, 0x40C, 0x598)
    b = words(vf3, 0x394, 0x520)
    assert [i for i, (x, y) in enumerate(zip(a, b, strict=True)) if x != y] == [9, 10, 16, 17, 26, 27, 32, 33, 55, 56, 59, 61, 62, 71, 72, 80, 81]
    assert a[23:26] == [0x90540000, 0x24420001, 0xAC620000]
    assert R.callback_cursor(vb4, 0x1AC0F) == {'target': 0x8001040C, 'operands': 1, 'retry': False}
    for pc in (0x1AC18, 0x1AC80, 0x1ADD9):
        assert vb4[pc:pc + 6] == bytes.fromhex('3d 01 05 2f 02 fa')
        assert R.callback_cursor(vb4, pc) == {'target': 0x800102E8, 'operands': 1, 'retry': False}
    vd5 = read('VD5.BIN')
    vd6 = read('VD6.BIN')
    a = words(vd5, 0x2040, 0x20DC)
    b = words(vd6, 0x20C0, 0x215C)
    assert [i for i, (x, y) in enumerate(zip(a, b, strict=True)) if x != y] == [3, 11, 18, 21, 24, 27, 30, 33]
    assert a[:2] == [0x3C03801C, 0x90638034] and a[-2:] == [0x03E00008, 0xA0620000]
    assert R.callback_cursor(vd5, 0x4AE69) == {'target': 0x80012040, 'operands': 0, 'retry': False}
    changed = bytearray(vd5)
    changed[0x2044] ^= 1
    assert R.callback_cursor(changed, 0x4AE69) is None

    for name, start, pc in (
        ('VE3.BIN', 0x1C08, 0x5C39A),
        ('VE6.BIN', 0x1B7C, 0x42612),
        ('VE1.BIN', 0x1BD8, 0x3897B),
        ('VI1.BIN', 0x1C14, 0x399EB),
    ):
        data = read(name)
        # Setup reads three bytes then rewinds; completion advances three.
        for increments, amount in (
            ((0xF0, 0x180, 0x1C0, 0x390, 0x3B4, 0x3D8), 1),
            ((0x1E4, 0x208, 0x22C), -1),
        ):
            for offset in increments:
                assert words(data, start + offset, start + offset + 8) == [
                    0x24420000 | (amount & 0xFFFF), 0xAC620000,
                ]
        assert data[pc:pc + 4] == b'\x3d\x10\x00\xff'
        graph = R.walk(data, [pc])
        assert graph['nodes'][0]['callback'] == {'target': R.RAM_BASE + start, 'operands': 3}
        assert graph['nodes'][0]['next'] == [pc, pc + 5]
        changed = bytearray(data)
        changed[start + 0x3DC] ^= 1
        assert R.callback_cursor(changed, pc) is None

    va1 = read('VA1.BIN')
    # The setup consumes all three operands, and the completion suffix
    # advances past all three after the state machine's rewind.
    for site in (0x268, 0x2AC, 0x2F0, 0xA40, 0xA64, 0xA88):
        assert words(va1, site, site + 8) == [0x24420001, 0xAC620000]
    for site in (0x504, 0x528, 0x54C):
        assert words(va1, site, site + 8) == [0x2442FFFF, 0xAC620000]
    assert va1[0x3C99C:0x3C9A2] == bytes.fromhex('3d 00 10 0a 0b 0a')
    rune = R.walk(va1, [0x3C99C])['nodes'][0]
    assert rune['callback'] == {'target': 0x80010188, 'operands': 3}
    assert rune['next'] == [0x3C99C, 0x3C9A1]
    changed = bytearray(va1)
    changed[0xA40] ^= 1
    assert R.callback_cursor(changed, 0x3C99C) is None

    ve6 = read('VE6.BIN')
    # Operand 2 publishes a party-count mode; the switch is not a text menu.
    assert words(ve6, 0x284, 0x290) == [0x90440000, 0x24420001, 0xAC620000]
    assert words(ve6, 0x2F4, 0x30C) == [
        0x3C03801C, 0x90638003, 0x8C420008, 0x00641823, 0x24630100, 0xA0430000,
    ]
    for site in (0x426B8, 0x4274B, 0x428A3, 0x42935):
        assert ve6[site:site + 8] == bytes.fromhex('3d 01 02 2f 04 f8 f9 fb')
        assert R.callback_cursor(ve6, site) == {'target': 0x80010270, 'operands': 1, 'retry': False}
    for site in (0x2174, 0x219C):
        assert words(ve6, site + 4, site + 12) == [0x24420001, 0xAC620000]
    assert words(ve6, 0x21D0, 0x21DC) == [0x8C620064, 0x24C601E0, 0x0040F809]
    for site in (0x42D29, 0x42D31, 0x42D39, 0x42D44):
        assert R.callback_cursor(ve6, site) == {'target': 0x80012158, 'operands': 2, 'retry': False}

    vi1 = read('VI1.BIN')
    # Relocated FF-prefixed motion routine: the first byte may extend the
    # operand span by one. It rewinds that same span on retry.
    assert words(vi1, 0x53CC + 0x27C, 0x53CC + 0x280) == [0x90430000]
    assert words(vi1, 0x53CC + 0x2E8, 0x53CC + 0x2EC) == [0xAC620000]
    assert words(vi1, 0x53CC + 0x32C, 0x53CC + 0x330) == [0xAC620000]
    for args, operands in ((b'\x26\x22', 2), (b'\xff\x26\x22', 3)):
        start = len(vi1)
        graph = R.walk(vi1 + b'\x3d\x0f' + args + b'\xfd', [start])
        assert graph['nodes'][0]['callback'] == {'target': 0x800153CC, 'operands': operands}
        assert graph['nodes'][0]['next'] == [start, start + 2 + operands]

    vg3 = read('VG3.BIN')
    assert words(vg3, 0xA4 + 0x48, 0xA4 + 0x54) == [0x90640000, 0x24630001, 0xACA30000]
    assert words(vg3, 0xA4 + 0x70, 0xA4 + 0x7C) == [0x90700000, 0x24630001, 0xACA30000]
    for pc, args in ((0x15646, b'\x00\x02'), (0x15696, b'\x01\x03')):
        assert vg3[pc:pc + 5] == b'\x3d\x00' + args + b'\x2f'
        assert R.callback_cursor(vg3, pc) == {'target': 0x800100A4, 'operands': 2, 'retry': False}

    ve3 = read('VE3.BIN')
    # This initializer reads two CLUT row bytes before the vtable call.
    assert words(ve3, 0x2200, 0x220C) == [0x90460000, 0x24420001, 0xAC620000]
    assert words(ve3, 0x2228, 0x2234) == [0x90450000, 0x24420001, 0xAC620000]
    assert words(ve3, 0x2254, 0x2268) == [0x24A501E0, 0xA7A50012, 0x8C620064, 0x24C601E0, 0x0040F809]
    assert ve3[0x5BD80:0x5BD85] == b'\x3d\x1b\x0a\x0e\xfd'
    assert R.callback_cursor(ve3, 0x5BD80) == {'target': 0x800121E4, 'operands': 2, 'retry': False}

    cast_words = (0xE0, 0xE8, 0x110, 0x12C, 0x19C, 0x1A4, 0x204, 0x28C,
                  0x2B0, 0x320, 0x370, 0x3C4, 0x460, 0x4E0, 0x5C4, 0x5E8, 0x60C, 0x6D0)
    toran = read('VB5C4.BIN')
    for name, start, sites in (
        ('VA9.BIN', 0x540, [(0x154CC, 1, 0x0B)]),
        ('VF1.BIN', 0x54C, [(0x489CF, 3, 0x0A)]),
        ('VI1.BIN', 0x5B8, [(0x396B8, 3, 0x3D), (0x3973C, 1, 0x0A)]),
    ):
        data = read(name)
        for offset in cast_words:
            assert words(data, start + offset, start + offset + 4) == words(toran, 0x5B8 + offset, 0x5BC + offset)
        for pc, count, next_opcode in sites:
            assert data[pc:pc + 2] == b'\x3d\x05' and data[pc + 4] == count
            resume = pc + 5 + 3 * count
            assert data[resume] == next_opcode, (name, hex(resume), data[resume])
            graph = R.walk(data, [pc])
            assert graph['nodes'][0]['callback'] == {'target': R.RAM_BASE + start, 'operands': 3 + 3 * count}
            assert graph['nodes'][0]['next'] == [pc, resume]

    vi1 = read('VI1.BIN')
    for offset, delta in ((0xB0, 1), (0xEC, 1), (0x12C, 1), (0x150, 1), (0x1E0, -1), (0x204, -1)):
        assert words(vi1, 0x1404 + offset, 0x140C + offset) == [
            0x24420000 | (delta & 0xFFFF), 0xAC620000,
        ]
    assert R.callback_cursor(vi1, 0x399A9) == {'target': 0x80011404, 'operands': 2}
    ve6 = read('VE6.BIN')
    assert words(ve6, 0x284, 0x290) == [0x90440000, 0x24420001, 0xAC620000]
    assert R.callback_cursor(ve6, 0x426B8) == {'target': 0x80010270, 'operands': 1, 'retry': False}

    for name, start, pc in (('VI1.BIN', 0x1680, 0x396C6), ('VF1.BIN', 0x1614, 0x489DF)):
        data = read(name)
        assert words(data, start + 0x24C, start + 0x264) == [
            0x8C430004, 0, 0x8C620000, 0, 0x2442FFFF, 0xAC620000,
        ]
        assert words(data, start + 0x270, start + 0x288) == [
            0x8C430004, 0, 0x8C620000, 0, 0x2442FFFF, 0xAC620000,
        ]
        assert data[pc:pc + 2] == b'\x3d\x09'
        graph = R.walk(data, [pc])
        assert graph['nodes'][0]['next'] == [pc, pc + 2]
        assert graph['nodes'][0]['callback'] == {'target': R.RAM_BASE + start, 'operands': 0}

    main = read('MAIN.EXE')[2048:]
    base = 0x800C0800
    # Guard the full selector and prefix scanner, including their delay slots.
    for start, end, digest in [
            (0x8013F1BC, 0x8013F2A4, '4db7aede2434499dc42779af0e3646a822c5b88a69da97f48bfdd93e5e8cb007'),
            (0x801372CC, 0x80137304, '97995f7f99b9fe4eab4bb0e428203df14fb79579ea1ab99ad7acb03c1cf325c8')]:
        assert hashlib.sha256(main[start - base:end - base]).hexdigest() == digest, hex(start)
    anchors = {
        0x8013F11C: 0x0C04FC30, 0x8013F12C: 0x0C04F80A,
        0x8013F124: 0x14400004, 0x8013E1C0: 0xA020A180,
        0x8013F24C: 0x0C04F85F, 0x8013F31C: 0x0C04F85F,
        0x8013D230: 0xA022A180, 0x8013D240: 0xA020A180,
        0x8013E158: 0x9042A180, 0x8013E160: 0x1440FFB4,
        0x8013E0D0: 0x0C04EFE5, 0x8013E0D8: 0x00408021,
        0x8013E0DC: 0x3C028018, 0x8013E108: 0xAC22AF84,
        0x8013E118: 0xA0201C28, 0x8013E130: 0x0804F85B,
        0x80132B80: 0x90421C28, 0x80132B90: 0x10400007,
        0x80142C78: 0x3C028018, 0x80142C7C: 0x2442AF84,
        0x80142C84: 0xAC22DA44, 0x801440C8: 0x8C420010,
        0x801440D8: 0x8E020000, 0x801440EC: 0x0040F809,
        0x8013B918: 0x8CC60014,
        # Room table, room byte, shift by four, and entity pointer/count.
        0x8013F1DC: 0x8C430008, 0x8013F1F0: 0x90420001, 0x8013F1F8: 0x00021100,
        0x8013F200: 0x8C430000, 0x8013F214: 0xAC23A120, 0x8013F218: 0x90420004,
        0x8013F2D0: 0x90420001, 0x8013F2D8: 0x00021100,
        0x8013DBBC: 0x30420010, 0x8013DBC0: 0x14400008,
        0x8013DBD8: 0x30420010, 0x8013DBDC: 0x1440010E,
        0x8013E004: 0x92030000, 0x8013E008: 0x34020006,
        0x8013E00C: 0x1462FEFB, 0x8013E014: 0x34020001,
        # Zero count exits. Rejection steps by 24 until count, acceptance exits.
        0x8013F22C: 0x10400015, 0x8013F238: 0x0C04F6DB, 0x8013F23C: 0x02602021,
        0x8013F244: 0x10400005, 0x8013F248: 0x26100001, 0x8013F254: 0x0804FCA2,
        0x8013F268: 0x24420018, 0x8013F278: 0x0052102B, 0x8013F27C: 0x1440FFEE,
        0x8013E1F0: 0x8C42A120, 0x8013E1F8: 0x8C420014, 0x8013E204: 0xAC22AF84,
        0x8013F334: 0x3C028018, 0x8013F340: 0x24420018,
        0x8013F354: 0x1440FFEC,
        # Byte 6 may occur immediately. The loop undoes its final delay-slot increment.
        0x801372D0: 0x34020006, 0x801372D4: 0x10620008, 0x801372E0: 0x24840003,
        0x801372EC: 0x1443FFFD, 0x801372F0: 0x24840003, 0x801372F4: 0x2484FFFD,
        0x801372F8: 0x90820001, 0x80137584: 0x8E240000, 0x80137588: 0x0C04DCB3,
        0x8013A3F0: 0x34020001, 0x8013A3F4: 0xA3A20000,
        0x8013A458: 0x2463FFFF, 0x8013A468: 0x9042FFFF,
        0x8013A598: 0x2443FFFF, 0x8013A5A4: 0x9043FFFF,
        0x8013A610: 0x24430001, 0x8013A61C: 0x90430001,
    }
    for va, value in anchors.items():
        assert struct.unpack_from('<I', main, va - base)[0] == value, hex(va)
    # Independent raw direct-call census, rather than the semantic scanner.
    target = 0x8013E17C
    sites = []
    for off in range(0, len(main) - 3, 4):
        word = struct.unpack_from('<I', main, off)[0]
        va = base + off
        if word >> 26 == 3 and ((va & 0xF0000000) | ((word & 0x3FFFFFF) << 2)) == target:
            sites.append(va)
    assert sites == [0x8013F24C, 0x8013F31C]
    # Specifically the ordinary pump's call instructions: no reset call there.
    calls = [struct.unpack_from('<I', main, va - base)[0]
             for va in range(0x8013F110, 0x8013F1BC, 4)]
    assert not any(w >> 26 == 3 and (w & 0x3FFFFFF) << 2 == (target & 0x0FFFFFFF)
                   for w in calls)

    table = C.load_dialogue()
    reports = KIT / 'data/reports'
    summaries = json.loads((reports / 'script_reachability_summary.json').read_text())['overlays']
    for name, count, nodes, exits, room_count in [
            ('VAAD.BIN', 60, 394, 13, 2), ('VB7D.BIN', 35, 596, 12, 2),
            ('VA7.BIN', 68, 634, 60, 14), ('VAC.BIN', 82, 421, 53, 18),
            ('VB1.BIN', 68, 1241, 63, 6), ('VAD.BIN', 102, 1038, 75, 11)]:
        data = read(name)
        # The text root marks the neighboring object: these source room
        # intervals end at that object; no 64-record heuristic is needed here.
        ptr = lambda off: struct.unpack_from('<I', data, off)[0] - 0x80010000
        root = ptr(0); rooms = ptr(root + 8); text = ptr(root + 20)
        assert text - rooms == 16 * room_count
        assert R.room_source_bound(data)['upper_bound'] == text
        expected = []
        for room in range(room_count):
            off = rooms + 16 * room; entries = ptr(off)
            for index in range(data[off + 4]):
                expected.append(ptr(entries + index * 24 + 20))
        entries = R.entry_roots(data)
        assert len(entries) == count and [e['offset'] for e in entries] == expected
        for entry in entries:
            record = entry['record']
            flags = struct.unpack_from('<H', data, record + 4)[0]
            assert entry['selection_mode'] == ('initialization' if flags & 16 else 'ordinary')
            classifier = ptr(record + 16)
            assert entry['unconditional_classifier'] == (data[classifier] == 6)
        contexts = C.data_ranges(data, name, table)
        if name == 'VAC.BIN':
            assert not any(lo <= 0x4164E < hi and 'entity records' in label for lo, hi, label in contexts)
        graph = R.walk(data, expected, contexts)
        assert graph['frontier'] == [] and len(graph['nodes']) == nodes
        assert graph['inline_exits'] == exits
        summary = next(r for r in summaries if r['file'].endswith('/' + name))
        assert (summary['entries'], summary['nodes'], summary['inline_exits']) == (count, nodes, exits)
        assert summary['unique_streams'] == len(set(expected))
        assert summary['frontier'] == graph['frontier']
        assert summary['dialogue_sites'] == [n['offset'] for n in graph['nodes'] if n.get('opcode') == 0x1C]
        for node in graph['nodes']:
            if node.get('opcode') == 0x1C:
                pc = node['offset']
                assert (name, data[pc + 2], data[pc + 3]) in table
        if name == 'VAAD.BIN':
            phase = R.walk(data, [0x7FB0])
            assert [n['offset'] for n in phase['nodes']] == [0x7FB0, 0x7FB1, 0x7FB5, 0x7FB9, 0x7FBC, 0x7FBD]
        elif name == 'VB1.BIN':
            assert data[0x20C06:0x20C09] == bytes.fromhex('20 1e fd')
            by_pc = {n['offset']: n for n in graph['nodes']}
            assert by_pc[0x20C06]['next'] == [0x20C08]
            assert by_pc[0x20C08]['stop'] == 'inline wait/stream exit'
        elif name == 'VAD.BIN':
            by_pc = {n['offset']: n for n in graph['nodes']}
            assert by_pc[0x4CC24]['next'] == [0x4CC24, 0x4CC2A]
            assert by_pc[0x4CC24]['callback'] == {'target': 0x8001426C, 'operands': 4}
            assert by_pc[0x4CC2A]['next'] == [0x4CC2A, 0x4CC2F]
            assert by_pc[0x4CC2A]['callback'] == {'target': 0x80017BB4, 'operands': 3}
            assert by_pc[0x4CD0F]['next'] == [0x4CD0F, 0x4CD13]
            assert by_pc[0x4CD0F]['callback'] == {'target': 0x80016434, 'operands': 2}
            assert by_pc[0x4CD13]['next'] == [0x4CD1B]
            assert by_pc[0x4CD13]['callback'] == {'target': 0x800157A0, 'operands': 6, 'retry': False}
            for site in [0x4CD39, 0x4CD61, 0x4CD89, 0x4CDB1]:
                assert by_pc[site]['next'] == [site, site + 5]
                assert by_pc[site]['callback'] == {'target': 0x8001AC90, 'operands': 3}
            assert by_pc[0x4CDE3]['next'] == [0x4CDE3, 0x4CDED]
            assert by_pc[0x4CDE3]['callback'] == {'target': 0x8001CF34, 'operands': 8}
            assert by_pc[0x4CDED]['next'] == [0x4CDF0]
            assert by_pc[0x4CDED]['callback'] == {'target': 0x80015934, 'operands': 1, 'retry': False}
            assert by_pc[0x4CE0E]['next'] == [0x4CE0E, 0x4CE12]
            for first in range(256):
                payload = bytes([255, 19, 33]) if first == 255 else bytes([first, 33])
                optional = R.walk(data + bytes([0x3D, 15]) + payload + b'\xfd', [len(data)])
                assert optional['frontier'] == []
                assert [n['offset'] for n in optional['nodes']] == [len(data), len(data) + 2 + len(payload)]
            for selector, body in [(28, 0xAC90), (2, 0xCF34), (19, 0x5934), (15, 0x9290)]:
                script = data + bytes([0x3D, selector]) + bytes(8)
                altered = bytearray(script); altered[body] ^= 1
                assert R.callback_cursor(altered, len(data)) is None
            assert R.walk(data + bytes([0x3D, 15, 255]), [len(data)])['frontier'][0]['reason'] == 'truncated overlay callback operands'
            for size in range(256):
                script = data + bytes([0x3D, 18, 4, size]) + bytes(range(size)) + b'\xfd'
                counted = R.walk(script, [len(data)])
                assert counted['frontier'] == []
                assert [n['offset'] for n in counted['nodes']] == [len(data), len(data) + 4 + size]
                assert counted['nodes'][0]['next'] == [len(data) + 4 + size]
            assert R.walk(data + bytes([0x3D, 18, 4]), [len(data)])['frontier'][0]['reason'] == 'truncated overlay callback operands'
            for size in (1, 255):
                short = data + bytes([0x3D, 18, 4, size]) + bytes(size - 1)
                assert R.walk(short, [len(data)])['frontier'][0]['reason'] == 'truncated overlay callback operands'
            for site, body in [(0x4CD0F, 0x1759C - 0x10000), (0x4CD13, 0x57A0)]:
                altered = bytearray(data); altered[body] ^= 1
                assert R.callback_cursor(altered, site) is None
            for site in [0x4CCE9, 0x4CCF0, 0x4CCF7, 0x4CCFE]:
                assert by_pc[site]['next'] == [site, site + 7]
                assert by_pc[site]['callback'] == {'target': 0x8001C818, 'operands': 5}
            for site, body in [(0x4CC2A, 0x7BB4), (0x4CCE9, 0xC818)]:
                altered = bytearray(data); altered[body] ^= 1
                assert R.callback_cursor(altered, site) is None
            # A changed callback body or import slot cannot inherit the contract.
            altered = bytearray(data); altered[0x426C] ^= 1
            assert R.callback_cursor(altered, 0x4CC24) is None
            altered = bytearray(data); struct.pack_into('<I', altered, ptr(root + 16) + 4*17, 0x800134C8)
            assert R.callback_cursor(altered, 0x4CC24) is None
            assert 'truncated overlay callback operands' == R.walk(data + b'\x3d\x07', [len(data)])['frontier'][0]['reason']
            functions = ptr(root + 16)
            assert ptr(functions + 4 * 11) == 0xC818
            callback_words = {
                0xC850: 0xAC2490BC, 0xC8F4: 0x8C620004,
                0xC928: 0x8C420000, 0xC930: 0x90420000,
                0xC940: 0x8C620000, 0xC948: 0x24420001,
                0xC94C: 0xAC620000, 0xC964: 0x8C420000,
                0xC96C: 0x90420000, 0xC984: 0x24420001,
                0xC988: 0xAC620000,
            }
            for offset, word in callback_words.items():
                assert struct.unpack_from('<I', data, offset)[0] == word
        elif name == 'VB7D.BIN':
            by_pc = {n['offset']: n for n in graph['nodes']}
            assert by_pc[0xC70C]['next'] == [0xC70C, 0xC711]
            assert by_pc[0xC70C]['callback'] == {'target': 0x800134C8, 'operands': 3}
            assert by_pc[0xC711]['opcode'] == 0x2A
            assert by_pc[0xC0F4]['next'] == [0xC081]
            assert by_pc[0xC5E7]['next'] == [0xC5EA, 0xC601]
    data = read('VD4.BIN')
    # The command reads a mode, then advances once for each of two actor lookups.
    for offset, word in {0x19C4: 0x90530000, 0x19D0: 0x24420001,
                         0x19F4: 0x90440000, 0x19F8: 0x24420001,
                         0x1A30: 0x2C420002, 0x1A34: 0x1440FFE8}.items():
        assert struct.unpack_from('<I', data, offset)[0] == word
    graph = R.walk(data, [0x411A0], C.data_ranges(data, 'VD4.BIN', table))
    assert graph['frontier'] == []
    by_pc = {node['offset']: node for node in graph['nodes']}
    for site in (0x412CC, 0x4137A):
        assert by_pc[site]['callback'] == {'target': 0x80011994, 'operands': 3, 'retry': False}
        assert by_pc[site]['next'] == [site + 5]
    assert by_pc[0x413DB]['stop'] == 'inline wait/stream exit'
    assert all(node.get('opcode') not in (0x43, 0x47) for node in graph['nodes'])
    altered = bytearray(data)
    altered[0x19F8] ^= 1
    assert R.callback_cursor(altered, 0x412CC) is None
    # Independently walk every physical room record in all18 following-text bounds.
    # The selector visits the full byte count when its predicate rejects;
    # classifier feasibility and whether the supplied room occurs in play remain open.
    bounded = physical_rooms = raw_entries = candidate_prefixes = 0
    prefix_results = bytearray()
    for name in R.CLUSTERS:
        data = read(name)
        ptr = lambda off: struct.unpack_from('<I', data, off)[0] - 0x80010000
        root = ptr(0); rooms = ptr(root + 8); text = ptr(root + 20)
        if not 0 <= rooms < text < len(data):
            # Prefix structure supports a neighboring stream, not an exhaustive room bound.
            entries = ptr(rooms); count = data[rooms + 4]
            targets = [(ptr(entries + 24*i + 12), i) for i in range(count)]
            target, index = min((off, i) for off, i in targets if rooms < off < len(data))
            assert (target - rooms) % 16 == 0
            proposed = R.first_room_stream_candidate(data)
            assert proposed == {
                'offset': target,
                'entry_index': index,
                'pointer_field_offset': entries + 24 * index + 12,
                'room_slots': (target - rooms) // 16,
                'status': 'inferred, not a canonical bound',
            }, name
            assert R.room_source_bound(data)['upper_bound'] is None
            step = data[target:-1:3].find(b'\x06')
            assert step >= 0, name
            terminator = target + 3 * step
            prefix_results.extend(struct.pack('<IIB', target, terminator, data[terminator + 1]))
            candidate_prefixes += 1
            continue
        assert (text - rooms) % 16 == 0
        expected_roots = []
        for room, off in enumerate(range(rooms, text, 16)):
            entry_start = ptr(off)
            count = data[off + 4]
            assert not count or 0 <= entry_start <= len(data) - 24 * count, (name, room)
            for index in range(count):
                record = entry_start + 24 * index
                expected_roots.append((room, index, record, ptr(record + 20)))
            physical_rooms += 1
        actual_roots = [(e['room'], e['entry'], e['record'], e['offset']) for e in R.entry_roots(data)]
        assert actual_roots == expected_roots, name
        raw_entries += len(expected_roots)
        bounded += 1
    assert (bounded, physical_rooms, raw_entries) == (18, 216, 1663)
    assert candidate_prefixes == 21
    # Each retained observation includes the candidate, terminator and returned byte.
    assert hashlib.sha256(prefix_results).hexdigest() == '9cecfe1389b9bc0fa502322c0c0bf831fc98eb7e26512fb7e8908bc0afce5f34'
    assert R.source_summary() == json.loads((reports / 'script_source_census.json').read_text())
    print(f'PASS: callback contracts/seven graphs; {bounded} physical intervals, '
          f'{physical_rooms} rooms, {raw_entries} entry pointers; '
          f'{candidate_prefixes} inferred neighboring prefixes checked statically')


if __name__ == '__main__':
    check()
