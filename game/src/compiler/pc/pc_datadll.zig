//! Pure-Zig PE export-table reader for Suikoden PC `DATADLL.DLL` gameplay tables
//! (works uniformly across JP `_SETUP.1`, CN `_SETUP.1`, and KR loose `DATADLL.DLL`
//! with zero hardcoded RVAs).
//!
//! Extracted tables (verified by PE export names and struct strides):
//! - `?arItemConstData@@3PAUItemConstData@@A`     (179 x 16 B)
//! - `?arBukiConstData@@3PAUBukiConstData@@A`     (79 x 28 B)
//! - `?arPersonConstData@@3PAUPersonConstData@@A` (129 x 16 B)
//! - `?arPersonInitData@@3PAUPersonInitData@@A`   (129 x 24 B)
//! - `?arMonsterConstData@@3PAUMonsterConstData@@A` (63+ x 136 B, carries ASCII `.ZAC` stem at +0x76)
const std = @import("std");
const pc_iso = @import("pc_iso.zig");
const pc_text = @import("pc_text.zig");
const zon = @import("compiler_shared").zon_fmt;

const PeSection = struct {
    va: u32,
    vsize: u32,
    raw_ptr: u32,
    raw_size: u32,
};

const PeImage = struct {
    data: []const u8,
    image_base: u32,
    sections: []PeSection,

    fn parse(allocator: std.mem.Allocator, data: []const u8) !PeImage {
        if (data.len < 0x40 or !std.mem.eql(u8, data[0..2], "MZ")) return error.InvalidPeMagic;
        const pe_off = std.mem.readInt(u32, data[0x3C..0x40], .little);
        if (pe_off + 24 + 96 > data.len or !std.mem.eql(u8, data[pe_off .. pe_off + 4], "PE\x00\x00")) {
            return error.InvalidPeSignature;
        }
        const nsec = std.mem.readInt(u16, data[pe_off + 6 ..][0..2], .little);
        const opt_sz = std.mem.readInt(u16, data[pe_off + 20 ..][0..2], .little);
        const image_base = std.mem.readInt(u32, data[pe_off + 24 + 28 ..][0..4], .little);
        const sec_off: usize = pe_off + 24 + opt_sz;
        if (sec_off + @as(usize, nsec) * 40 > data.len) return error.TruncatedPeSections;

        const sections = try allocator.alloc(PeSection, nsec);
        for (0..nsec) |i| {
            const s = data[sec_off + i * 40 ..][0..40];
            sections[i] = .{
                .vsize = std.mem.readInt(u32, s[8..12], .little),
                .va = std.mem.readInt(u32, s[12..16], .little),
                .raw_size = std.mem.readInt(u32, s[16..20], .little),
                .raw_ptr = std.mem.readInt(u32, s[20..24], .little),
            };
        }
        return .{ .data = data, .image_base = image_base, .sections = sections };
    }

    fn rvaToOff(self: PeImage, rva: u32) ?usize {
        for (self.sections) |s| {
            const span = @max(s.vsize, s.raw_size);
            if (rva >= s.va and rva < s.va + span) {
                const off = @as(usize, s.raw_ptr) + (rva - s.va);
                if (off < self.data.len) return off;
            }
        }
        return null;
    }

    fn vaToOff(self: PeImage, va: u32) ?usize {
        if (va < self.image_base) return null;
        return self.rvaToOff(va - self.image_base);
    }

    fn readCstrVa(self: PeImage, va: u32) ?[]const u8 {
        const off = self.vaToOff(va) orelse return null;
        const end = std.mem.indexOfScalarPos(u8, self.data, off, 0) orelse return null;
        return self.data[off..end];
    }

    fn findExportVa(self: PeImage, symbol: []const u8) !u32 {
        const pe_off = std.mem.readInt(u32, self.data[0x3C..0x40], .little);
        const exp_rva = std.mem.readInt(u32, self.data[pe_off + 24 + 96 ..][0..4], .little);
        if (exp_rva == 0) return error.MissingExportTable;
        const eo = self.rvaToOff(exp_rva) orelse return error.InvalidExportTable;
        if (eo + 40 > self.data.len) return error.InvalidExportTable;

        const nnames = std.mem.readInt(u32, self.data[eo + 24 ..][0..4], .little);
        const funcs_rva = std.mem.readInt(u32, self.data[eo + 28 ..][0..4], .little);
        const names_rva = std.mem.readInt(u32, self.data[eo + 32 ..][0..4], .little);
        const ords_rva = std.mem.readInt(u32, self.data[eo + 36 ..][0..4], .little);

        const funcs_o = self.rvaToOff(funcs_rva) orelse return error.InvalidExportTable;
        const names_o = self.rvaToOff(names_rva) orelse return error.InvalidExportTable;
        const ords_o = self.rvaToOff(ords_rva) orelse return error.InvalidExportTable;

        for (0..nnames) |i| {
            const nrva = std.mem.readInt(u32, self.data[names_o + i * 4 ..][0..4], .little);
            const no = self.rvaToOff(nrva) orelse continue;
            const end = std.mem.indexOfScalarPos(u8, self.data, no, 0) orelse continue;
            if (std.mem.eql(u8, self.data[no..end], symbol)) {
                const ord = std.mem.readInt(u16, self.data[ords_o + i * 2 ..][0..2], .little);
                const frva = std.mem.readInt(u32, self.data[funcs_o + @as(usize, ord) * 4 ..][0..4], .little);
                return self.image_base + frva;
            }
        }
        return error.MissingDataDllSymbol;
    }
};

pub const ItemRow = struct {
    index: usize,
    price: u32,
    flags_a: u8,
    equip_class: u8,
    flags_b: u16,
    name: []const u8,
    desc: []const u8,
};

pub const WeaponRow = struct {
    index: usize,
    tier2_level: u8,
    tier3_level: u8,
    range: u32,
    element: i32,
    weapon_type: u32,
    tier1_name: []const u8,
    tier2_name: []const u8,
    tier3_name: []const u8,
};

pub const CharacterRow = struct {
    index: usize,
    growth: [7]u8,
    class_flags: u8,
    const_flags: u32,
    init_level: u8,
    init_weapon_level: u8,
    init_stats: [8]u8,
    init_rune: i32,
    name: []const u8,
};

pub const MonsterRow = struct {
    index: usize,
    level: u16,
    hp: u16,
    stats: [6]u16,
    potch: u16,
    sprite_stem: []const u8,
    name: []const u8,
};

pub const ShopStockRow = struct {
    village_id: usize,
    items: []const u32,
};

pub const Tables = struct {
    items: []ItemRow,
    weapons: []WeaponRow,
    characters: []CharacterRow,
    monsters: []MonsterRow,
    item_shops: []ShopStockRow,
    armor_shops: []ShopStockRow,
};

pub fn parseTables(allocator: std.mem.Allocator, dll_bytes: []const u8, encoding: pc_text.Encoding) !Tables {
    const pe = try PeImage.parse(allocator, dll_bytes);

    // 1. arItemConstData (stride 16, stops at end of pointer table / string pool)
    const item_va = try pe.findExportVa("?arItemConstData@@3PAUItemConstData@@A");
    const item_off = pe.vaToOff(item_va) orelse return error.InvalidDataDllOffset;
    var items: std.ArrayList(ItemRow) = .empty;
    var idx: usize = 0;
    while (item_off + (idx + 1) * 16 <= dll_bytes.len and idx < 256) : (idx += 1) {
        const rec = dll_bytes[item_off + idx * 16 ..][0..16];
        const p_name = std.mem.readInt(u32, rec[0..4], .little);
        const price = std.mem.readInt(u32, rec[4..8], .little);
        const p_desc = std.mem.readInt(u32, rec[8..12], .little);
        const name = pe.readCstrVa(p_name) orelse break;
        const desc = pe.readCstrVa(p_desc) orelse break;
        try items.append(allocator, .{
            .index = idx,
            .price = price,
            .flags_a = rec[12],
            .equip_class = rec[13],
            .flags_b = std.mem.readInt(u16, rec[14..16], .little),
            .name = std.mem.trimEnd(u8, try pc_text.decodeToUtf8(allocator, name, encoding), " "),
            .desc = std.mem.trimEnd(u8, try pc_text.decodeToUtf8(allocator, desc, encoding), " "),
        });
    }

    // 2. arBukiConstData (stride 28)
    const buki_va = try pe.findExportVa("?arBukiConstData@@3PAUBukiConstData@@A");
    const buki_off = pe.vaToOff(buki_va) orelse return error.InvalidDataDllOffset;
    var weapons: std.ArrayList(WeaponRow) = .empty;
    idx = 0;
    while (buki_off + (idx + 1) * 28 <= dll_bytes.len and idx < 128) : (idx += 1) {
        const rec = dll_bytes[buki_off + idx * 28 ..][0..28];
        const p0 = std.mem.readInt(u32, rec[0..4], .little);
        const p1 = std.mem.readInt(u32, rec[4..8], .little);
        const p2 = std.mem.readInt(u32, rec[8..12], .little);
        const n0 = pe.readCstrVa(p0) orelse break;
        const n1 = pe.readCstrVa(p1) orelse break;
        const n2 = pe.readCstrVa(p2) orelse break;
        try weapons.append(allocator, .{
            .index = idx,
            .tier2_level = rec[12],
            .tier3_level = rec[13],
            .range = std.mem.readInt(u32, rec[16..20], .little),
            .element = std.mem.readInt(i32, rec[20..24], .little),
            .weapon_type = std.mem.readInt(u32, rec[24..28], .little),
            .tier1_name = std.mem.trimEnd(u8, try pc_text.decodeToUtf8(allocator, n0, encoding), " "),
            .tier2_name = std.mem.trimEnd(u8, try pc_text.decodeToUtf8(allocator, n1, encoding), " "),
            .tier3_name = std.mem.trimEnd(u8, try pc_text.decodeToUtf8(allocator, n2, encoding), " "),
        });
    }

    // 3. arPersonConstData (stride 16) + arPersonInitData (stride 24)
    const pconst_va = try pe.findExportVa("?arPersonConstData@@3PAUPersonConstData@@A");
    const pinit_va = try pe.findExportVa("?arPersonInitData@@3PAUPersonInitData@@A");
    const pconst_off = pe.vaToOff(pconst_va) orelse return error.InvalidDataDllOffset;
    const pinit_off = pe.vaToOff(pinit_va) orelse return error.InvalidDataDllOffset;
    var chars: std.ArrayList(CharacterRow) = .empty;
    idx = 0;
    while (pconst_off + (idx + 1) * 16 <= dll_bytes.len and pinit_off + (idx + 1) * 24 <= dll_bytes.len and idx < 256) : (idx += 1) {
        const crec = dll_bytes[pconst_off + idx * 16 ..][0..16];
        const irec = dll_bytes[pinit_off + idx * 24 ..][0..24];
        const p_name = std.mem.readInt(u32, crec[0..4], .little);
        const name = pe.readCstrVa(p_name) orelse break;
        try chars.append(allocator, .{
            .index = idx,
            .growth = crec[4..11].*,
            .class_flags = crec[11],
            .const_flags = std.mem.readInt(u32, crec[12..16], .little),
            .init_level = irec[0],
            .init_weapon_level = irec[1],
            .init_stats = irec[2..10].*,
            .init_rune = std.mem.readInt(i32, irec[12..16], .little),
            .name = std.mem.trimEnd(u8, try pc_text.decodeToUtf8(allocator, name, encoding), " "),
        });
    }

    // 4. arMonsterConstData (stride 68 = 0x44; 126 monsters)
    const mon_va = try pe.findExportVa("?arMonsterConstData@@3PAUMonsterConstData@@A");
    const mon_off = pe.vaToOff(mon_va) orelse return error.InvalidDataDllOffset;
    var monsters: std.ArrayList(MonsterRow) = .empty;
    idx = 0;
    while (mon_off + (idx + 1) * 68 <= dll_bytes.len and idx < 256) : (idx += 1) {
        const rec = dll_bytes[mon_off + idx * 68 ..][0..68];
        const p_name = std.mem.readInt(u32, rec[0..4], .little);
        // Stop once we enter the string pool immediately following the array.
        if (p_name < pe.image_base or (pe.vaToOff(p_name) orelse 0) <= mon_off + idx * 68) break;
        const name = pe.readCstrVa(p_name) orelse break;
        var stats: [6]u16 = undefined;
        stats[0] = std.mem.readInt(u16, rec[8..10], .little);
        stats[1] = std.mem.readInt(u16, rec[10..12], .little);
        stats[2] = std.mem.readInt(u16, rec[12..14], .little);
        stats[3] = std.mem.readInt(u16, rec[14..16], .little);
        stats[4] = std.mem.readInt(u16, rec[16..18], .little);
        stats[5] = std.mem.readInt(u16, rec[16..18], .little);
        const stem_slice = rec[0x32..0x3A];
        const stem_end = std.mem.indexOfScalar(u8, stem_slice, 0) orelse stem_slice.len;
        try monsters.append(allocator, .{
            .index = idx,
            .level = std.mem.readInt(u16, rec[4..6], .little),
            .hp = std.mem.readInt(u16, rec[6..8], .little),
            .stats = stats,
            .potch = std.mem.readInt(u16, rec[0x12..0x14], .little),
            .sprite_stem = try allocator.dupe(u8, stem_slice[0..stem_end]),
            .name = std.mem.trimEnd(u8, try pc_text.decodeToUtf8(allocator, name, encoding), " "),
        });
    }

    // 5. arDouguyaData (24 village item shops) + arBouguyaData (24 village armor shops)
    const parseShopTable = struct {
        fn run(alloc: std.mem.Allocator, p: PeImage, raw_bytes: []const u8, sym: []const u8) ![]ShopStockRow {
            const va = p.findExportVa(sym) catch return &.{};
            const off = p.vaToOff(va) orelse return &.{};
            var rows: std.ArrayList(ShopStockRow) = .empty;
            for (0..24) |vid| {
                if (off + (vid + 1) * 4 > raw_bytes.len) break;
                const ptr = std.mem.readInt(u32, raw_bytes[off + vid * 4 ..][0..4], .little);
                const po = p.vaToOff(ptr) orelse continue;
                var list: std.ArrayList(u32) = .empty;
                for (0..16) |k| {
                    if (po + (k + 1) * 4 > raw_bytes.len) break;
                    const id = std.mem.readInt(i32, raw_bytes[po + k * 4 ..][0..4], .little);
                    if (id < 0 or id >= 179) break;
                    try list.append(alloc, @intCast(id));
                }
                if (list.items.len > 0) {
                    try rows.append(alloc, .{ .village_id = vid, .items = try list.toOwnedSlice(alloc) });
                }
            }
            return rows.toOwnedSlice(alloc);
        }
    }.run;

    const item_shops = try parseShopTable(allocator, pe, dll_bytes, "?arDouguyaData@@3PAPAW4ItemNo@@A");
    const armor_shops = try parseShopTable(allocator, pe, dll_bytes, "?arBouguyaData@@3PAPAW4ItemNo@@A");

    return .{
        .items = try items.toOwnedSlice(allocator),
        .weapons = try weapons.toOwnedSlice(allocator),
        .characters = try chars.toOwnedSlice(allocator),
        .monsters = try monsters.toOwnedSlice(allocator),
        .item_shops = item_shops,
        .armor_shops = armor_shops,
    };
}

pub const TableCounts = struct {
    items: usize,
    weapons: usize,
    characters: usize,
    monsters: usize,
    item_shops: usize,
    armor_shops: usize,
};

pub fn verify(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso) !TableCounts {
    const raw = try iso.read(io, allocator, "DATADLL.DLL");
    defer allocator.free(raw);
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const enc = pc_text.Encoding.fromRelease(iso.info.release);
    const t = try parseTables(arena.allocator(), raw, enc);
    if (t.items.len != 179) return error.UnexpectedItemCount;
    if (t.monsters.len != 126) return error.UnexpectedMonsterCount;
    return .{
        .items = t.items.len,
        .weapons = t.weapons.len,
        .characters = t.characters.len,
        .monsters = t.monsters.len,
        .item_shops = t.item_shops.len,
        .armor_shops = t.armor_shops.len,
    };
}

pub fn exportTables(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso, out_dir: std.Io.Dir) !TableCounts {
    const raw = try iso.read(io, allocator, "DATADLL.DLL");
    defer allocator.free(raw);
    const sha = pc_iso.sha256Hex(raw);
    const enc = pc_text.Encoding.fromRelease(iso.info.release);
    const t = try parseTables(allocator, raw, enc);

    try out_dir.createDirPath(io, "tables");
    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-pc-datadll/1",
        .release = @tagName(iso.info.release),
        .datadll_sha256 = &sha,
        .item_count = t.items.len,
        .weapon_count = t.weapons.len,
        .character_count = t.characters.len,
        .monster_count = t.monsters.len,
        .items = t.items,
        .weapons = t.weapons,
        .characters = t.characters,
        .monsters = t.monsters,
        .item_shops = t.item_shops,
        .armor_shops = t.armor_shops,
    });
    try out_dir.writeFile(io, .{ .sub_path = "tables/datadll.zon", .data = manifest });
    return .{
        .items = t.items.len,
        .weapons = t.weapons.len,
        .characters = t.characters.len,
        .monsters = t.monsters.len,
        .item_shops = t.item_shops.len,
        .armor_shops = t.armor_shops.len,
    };
}

test "parseTables requires valid MZ/PE header" {
    try std.testing.expectError(error.InvalidPeMagic, parseTables(std.testing.allocator, "NOPE", .cp932));
}
