//! Suikoden II (`CDROM/280_GAME/*.BIN`) static RPG table extractor.
//!
//! Verified fixed-stride layouts on `SLUS_009.58`:
//!   NAME.BIN     180 x  9 B  character short names
//!   FNAME.BIN     16 x 20 B  character full names
//!   KOTEI.BIN     83 x 18 B  fixed growth nibbles, affinities, rune unlock flags
//!   VARIA.BIN     85 x 36 B  initial level, HP, MP, 7 stats, weapon/runes/gear
//!   ARMSD.BIN     84 x 66 B  3 B header + 3 x 21 B weapon tier names
//!   DOGU.BIN      92 x 64 B  consumable items & scrolls (21 B name, 33 B desc, 10 B stats)
//!   BOGU.BIN     105 x 76 B  armor/helms/shields/accessories (21 B name, 33 B desc, 22 B stats)
//!   EMBL.BIN     107 x 62 B  runes/emblems (21 B name, 33 B desc, 8 B flags/4 spell IDs/price)
//!   MAGI.BIN     106 x 64 B  spells (21 B name, 33 B desc, 10 B targeting/element/power)
//!   DISH.BIN     241 x 64 B  cooking dishes
//!   EX_ITEM.BIN   79 x 56 B  key/library/HQ items
//!   TRADE.BIN     51 x 56 B  trade goods & antiques
//!   FOOD.BIN      13 x 56 B  farm seeds & livestock

const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const s2_text = @import("s2_text.zig");
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const NamedEntry = struct {
    id: u16,
    name: []const u8,
    desc: []const u8,
    price_raw: u16,
    tail_hex: []const u8,
};

pub const WeaponNamesEntry = struct {
    id: u16,
    tier1: []const u8,
    tier2: []const u8,
    tier3: []const u8,
};

pub const InitialCharStats = struct {
    id: u16,
    level: u8,
    max_hp: u16,
    cur_hp: u16,
    stats: [7]u8,
    weapon_level: u8,
    runes: [4]u8,
};

pub const TablesManifest = struct {
    schema: []const u8 = "suikoden2-tables/1",
    origin: []const u8 = "s2-extracted-tables/1",
    character_names: []const []const u8,
    full_names: []const []const u8,
    kotei_count: usize,
    varia_initial: []const InitialCharStats,
    weapons: []const WeaponNamesEntry,
    items: []const NamedEntry,
    armor: []const NamedEntry,
    runes: []const NamedEntry,
    spells: []const NamedEntry,
    dishes: []const NamedEntry,
    key_items: []const NamedEntry,
    trade_goods: []const NamedEntry,
    farm_items: []const NamedEntry,
};

pub const ExtractSummary = struct {
    character_names: usize,
    items: usize,
    armor: usize,
    runes: usize,
    spells: usize,
    dishes: usize,
    weapons: usize,
    sha256: []const u8,
};

pub fn parseFixedStrings(allocator: std.mem.Allocator, raw: []const u8, stride: usize) ![]const []const u8 {
    return parseFixedStringsWithEncoding(allocator, raw, stride, .english);
}

pub fn parseFixedStringsWithEncoding(allocator: std.mem.Allocator, raw: []const u8, stride: usize, encoding: s2_text.Encoding) ![]const []const u8 {
    if (stride == 0 or raw.len % stride != 0) return error.InvalidTableStride;
    const count = raw.len / stride;
    const out = try allocator.alloc([]const u8, count);
    for (0..count) |i| {
        out[i] = try s2_text.decodeAlloc(allocator, raw[i * stride ..][0..stride], .{ .encoding = encoding });
    }
    return out;
}

pub fn parseNamedTable(
    allocator: std.mem.Allocator,
    raw: []const u8,
    stride: usize,
    name_len: usize,
    desc_end: usize,
) ![]const NamedEntry {
    return parseNamedTableWithEncoding(allocator, raw, stride, name_len, desc_end, .english);
}

pub fn parseNamedTableWithEncoding(
    allocator: std.mem.Allocator,
    raw: []const u8,
    stride: usize,
    name_len: usize,
    desc_end: usize,
    encoding: s2_text.Encoding,
) ![]const NamedEntry {
    if (stride < desc_end + 2 or raw.len % stride != 0) return error.InvalidTableStride;
    const count = raw.len / stride;
    const out = try allocator.alloc(NamedEntry, count);
    for (0..count) |i| {
        const rec = raw[i * stride ..][0..stride];
        const tail = rec[desc_end..];
        const price_raw = std.mem.readInt(u16, rec[stride - 2 ..][0..2], .little);
        out[i] = .{
            .id = @intCast(i),
            .name = try s2_text.decodeAlloc(allocator, rec[0..name_len], .{ .encoding = encoding }),
            .desc = try s2_text.decodeAlloc(allocator, rec[name_len..desc_end], .{ .encoding = encoding }),
            .price_raw = price_raw,
            .tail_hex = try hexAlloc(allocator, tail),
        };
    }
    return out;
}

pub fn parseWeaponNames(allocator: std.mem.Allocator, raw: []const u8) ![]const WeaponNamesEntry {
    return parseWeaponNamesWithEncoding(allocator, raw, .english);
}

pub fn parseWeaponNamesWithEncoding(allocator: std.mem.Allocator, raw: []const u8, encoding: s2_text.Encoding) ![]const WeaponNamesEntry {
    const stride = 66;
    if (raw.len % stride != 0) return error.InvalidTableStride;
    const count = raw.len / stride;
    const out = try allocator.alloc(WeaponNamesEntry, count);
    for (0..count) |i| {
        const rec = raw[i * stride ..][0..stride];
        out[i] = .{
            .id = @intCast(i),
            .tier1 = try s2_text.decodeAlloc(allocator, rec[3..24], .{ .encoding = encoding }),
            .tier2 = try s2_text.decodeAlloc(allocator, rec[24..45], .{ .encoding = encoding }),
            .tier3 = try s2_text.decodeAlloc(allocator, rec[45..66], .{ .encoding = encoding }),
        };
    }
    return out;
}

/// SLUS 8007473C selects the 36-byte CURRENT record. 80074C48..54
/// restores HP by copying +6 (maximum) into +4 (current).
pub fn actorVitals(id: u16, rec: *const [36]u8) InitialCharStats {
    return .{
        .id = id,
        .level = rec[0],
        .cur_hp = std.mem.readInt(u16, rec[4..6], .little),
        .max_hp = std.mem.readInt(u16, rec[6..8], .little),
        .stats = rec[12..19].*,
        .weapon_level = rec[19],
        .runes = rec[20..24].*,
    };
}

pub fn parseVariaInitial(allocator: std.mem.Allocator, raw: []const u8) ![]const InitialCharStats {
    const stride = 36;
    if (raw.len % stride != 0) return error.InvalidTableStride;
    const count = raw.len / stride;
    const out = try allocator.alloc(InitialCharStats, count);
    for (0..count) |i| {
        const rec = raw[i * stride ..][0..stride];
        out[i] = actorVitals(@intCast(i), rec);
    }
    return out;
}

fn hexAlloc(allocator: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const alphabet = "0123456789abcdef";
    const out = try allocator.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = alphabet[b >> 4];
        out[i * 2 + 1] = alphabet[b & 0x0F];
    }
    return out;
}

fn readDiscFile(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, path: []const u8) ![]u8 {
    const entry = try catalog.findEntry(entries, path);
    return image.extract(io, allocator, entry.lba, entry.size);
}

pub fn extractToDir(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) !ExtractSummary {
    return extractToDirWithEncoding(io, arena, image, entries, .english, out_dir);
}

pub fn extractToDirWithEncoding(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    encoding: s2_text.Encoding,
    out_dir: std.Io.Dir,
) !ExtractSummary {
    const name_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/NAME.BIN");
    const fname_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/FNAME.BIN");
    const kotei_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/KOTEI.BIN");
    const varia_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/VARIA.BIN");
    const armsd_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/ARMSD.BIN");
    const dogu_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/DOGU.BIN");
    const bogu_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/BOGU.BIN");
    const embl_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/EMBL.BIN");
    const magi_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/MAGI.BIN");
    const dish_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/DISH.BIN");
    const ex_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/EX_ITEM.BIN");
    const trade_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/TRADE.BIN");
    const food_raw = try readDiscFile(io, arena, image, entries, "CDROM/280_GAME/FOOD.BIN");

    if (kotei_raw.len % 18 != 0) return error.InvalidTableStride;

    const manifest = TablesManifest{
        .character_names = try parseFixedStringsWithEncoding(arena, name_raw, 9, encoding),
        .full_names = try parseFixedStringsWithEncoding(arena, fname_raw, 20, encoding),
        .kotei_count = kotei_raw.len / 18,
        .varia_initial = try parseVariaInitial(arena, varia_raw),
        .weapons = try parseWeaponNamesWithEncoding(arena, armsd_raw, encoding),
        .items = try parseNamedTableWithEncoding(arena, dogu_raw, 64, 21, 54, encoding),
        .armor = try parseNamedTableWithEncoding(arena, bogu_raw, 76, 21, 54, encoding),
        .runes = try parseNamedTableWithEncoding(arena, embl_raw, 62, 21, 54, encoding),
        .spells = try parseNamedTableWithEncoding(arena, magi_raw, 64, 21, 54, encoding),
        .dishes = try parseNamedTableWithEncoding(arena, dish_raw, 64, 21, 54, encoding),
        .key_items = try parseNamedTableWithEncoding(arena, ex_raw, 56, 21, 54, encoding),
        .trade_goods = try parseNamedTableWithEncoding(arena, trade_raw, 56, 21, 54, encoding),
        .farm_items = try parseNamedTableWithEncoding(arena, food_raw, 56, 21, 54, encoding),
    };

    const zon_bytes = try zon_fmt.stringifyAlloc(arena, manifest);
    try out_dir.writeFile(io, .{ .sub_path = "tables.zon", .data = zon_bytes });

    return .{
        .character_names = manifest.character_names.len,
        .items = manifest.items.len,
        .armor = manifest.armor.len,
        .runes = manifest.runes.len,
        .spells = manifest.spells.len,
        .dishes = manifest.dishes.len,
        .weapons = manifest.weapons.len,
        .sha256 = try arena.dupe(u8, &catalog.sha256Hex(zon_bytes)),
    };
}

test "parseNamedTable and parseVariaInitial decode verified S2 binary records" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var dogu: [64]u8 = @splat(0);
    // "Medicine" + "Heals 100 HP" + price_raw=10
    @memcpy(dogu[0..8], &[_]u8{ 0x47, 0x15, 0x14, 0x19, 0x13, 0x19, 0x1E, 0x15 });
    @memcpy(dogu[21..33], &[_]u8{ 0x42, 0x15, 0x11, 0x1C, 0x23, 0x10, 0x99, 0x98, 0x98, 0x10, 0x42, 0x4A });
    std.mem.writeInt(u16, dogu[62..64], 10, .little);
    const items = try parseNamedTable(a, &dogu, 64, 21, 54);
    try std.testing.expectEqual(@as(usize, 1), items.len);
    try std.testing.expectEqualStrings("Medicine", items[0].name);
    try std.testing.expectEqualStrings("Heals 100 HP", items[0].desc);
    try std.testing.expectEqual(@as(u16, 10), items[0].price_raw);

    var varia: [36]u8 = @splat(0);
    varia[0] = 1;
    std.mem.writeInt(u16, varia[4..6], 7, .little);
    std.mem.writeInt(u16, varia[6..8], 24, .little);
    varia[19] = 1;
    const stats = try parseVariaInitial(a, &varia);
    try std.testing.expectEqual(@as(u8, 1), stats[0].level);
    try std.testing.expectEqual(@as(u16, 7), stats[0].cur_hp);
    try std.testing.expectEqual(@as(u16, 24), stats[0].max_hp);
}
