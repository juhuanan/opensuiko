//! Standalone Sega Saturn RPG gameplay data compiler (`boot '0'` + `FUKU.PCK`
//! + `STONE.BIN`).
//!
//! Extracts engine-native gameplay rules directly from the Saturn disc with
//! zero PS1 disc dependency:
//!   - `growth.zon` + `exp_award.zon`: `growth_content.GrowthTables`
//!     (`hp_table` @ boot `0x0605D3D4`, `stat_table` @ boot `0x0605D494`,
//!      `xp_table` @ decompressed `FUKU.PCK` `0x0606E0F8`) — validated via
//!     `GrowthTables.validate()`.
//!   - `roster_templates.zon`: `character_content.RosterTemplates`
//!     (all 78 x `0x50` big-endian new-game templates @ boot `0x060515C8`,
//!      joined with canonical engine keys, decoded Japanese names from
//!      `0x0605F04C`, `MENTS.BIN` sprite slots, and `STONE.BIN+0x23404`
//!      portrait indices) — validated via `RosterTemplates.validate()`.
//!   - `items.zon`: all 181 items (`0x06055FA8`, prices, flags, equip masks,
//!     stats, and decoded Japanese names via `japanese_text.zig`).
//!   - `magic.zon`: all 34 runes (`0x06055814`), 31-entry rune-to-item map
//!     (`0x0605E9C8`), 37-byte magic MP threshold table (`0x06055E74`), and
//!     all 40 spells (`0x0605FD24`).
//!   - `weapons.zon`: all 79 character weapon upgrade progressions
//!     (`0x06052F30`, 3 tiers per character: name + base power).
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const character_content = @import("character_content");
const character_ids = @import("character_ids");
const disc = @import("compiler_shared").disc;
const growth_content = @import("growth_content");
const japanese_text = @import("compiler_shared").japanese_text;
const lzss = @import("compiler_shared").lzss;
const saturn_portraits = @import("saturn_portraits.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const boot_base: u32 = 0x06004000;
pub const fuku_base: u32 = 0x0606E000;

// Hardware-proven Saturn boot '0' & FUKU.PCK gameplay table virtual addresses.
pub const new_game_seed_va: u32 = 0x06051334;
pub const roster_templates_va: u32 = 0x060515C8; // 78 * 0x50 bytes
pub const weapon_ptr_table_va: u32 = 0x06052F30; // 87 ptrs (79 non-null x 124 B)
pub const rune_ptr_table_va: u32 = 0x06055814; // 34 ptrs x 44 B
pub const magic_thresholds_va: u32 = 0x06055E74; // 37 bytes
pub const item_ptr_table_va: u32 = 0x06055FA8; // 181 ptrs x 48 B
pub const hp_table_va: u32 = 0x0605D3D4; // 48 * u32 BE
pub const stat_table_va: u32 = 0x0605D494; // 48 * u32 BE
pub const rune_item_map_va: u32 = 0x0605E9C8; // 31 * (rune_id u16, item_id u16)
pub const char_name_ptr_table_va: u32 = 0x0605F04C; // 126 ptrs (compact JP terminated by 0x0F)
pub const spell_ptr_table_va: u32 = 0x0605FD24; // 40 ptrs x 40 B
pub const xp_table_lo_va: u32 = 0x0606E0F8; // 30 * u32 BE in decompressed FUKU.PCK

pub const item_count: usize = 181;
pub const rune_count: usize = 34;
pub const rune_map_count: usize = 31;
pub const spell_count: usize = 40;
pub const weapon_ptr_count: usize = 87;
pub const char_name_count: usize = 126;

fn bootSlice(boot: []const u8, va: u32, len: usize) ![]const u8 {
    if (va < boot_base) return error.AddressOutOfRange;
    const off: usize = @intCast(va - boot_base);
    if (off + len > boot.len) return error.BootBinaryTooShort;
    return boot[off..][0..len];
}

fn fukuSlice(fuku: []const u8, va: u32, len: usize) ![]const u8 {
    if (va < fuku_base) return error.AddressOutOfRange;
    const off: usize = @intCast(va - fuku_base);
    if (off + len > fuku.len) return error.FukuBinaryTooShort;
    return fuku[off..][0..len];
}

/// Extra Saturn glyph overrides for cells marked unverified (`_`) in PS1
/// `japanese_text.zig` or Saturn-only extended codes (`0x00F0` = "＋",
/// `0x0317`/`0x0318` Saturn-exclusive rune/armor kanji).
fn saturnExtraGlyph(id: u16) ?[]const u8 {
    return switch (id) {
        0x00F0 => "＋",
        0x0288 => "人",
        0x0289 => "主",
        0x028A => "公",
        0x02B7 => "弓",
        0x02F5 => "矢",
        0x02FF => "節",
        0x0300 => "棍",
        0x0301 => "極",
        0x0302 => "楽",
        0x0303 => "斬",
        0x0304 => "鞭",
        0x0305 => "封",
        0x0306 => "球",
        0x0307 => "音",
        0x0308 => "片",
        0x030D => "烈",
        0x030E => "旋",
        0x030F => "鳴",
        0x0311 => "壺",
        0x0313 => "晶",
        0x0317 => "覇",
        0x0318 => "狼",
        else => null,
    };
}

fn appendSaturnGlyph(allocator: std.mem.Allocator, out: *std.ArrayList(u8), id: u16) !void {
    if (id < japanese_text.glyphs.len) {
        if (japanese_text.glyphs[id]) |ch| {
            try out.appendSlice(allocator, ch);
            return;
        }
    }
    if (saturnExtraGlyph(id)) |ch| {
        try out.appendSlice(allocator, ch);
        return;
    }
    try out.append(allocator, '?');
}

/// Decode a Saturn 16-bit big-endian name field (up to `max_words` u16 BE units,
/// where each unit is a `.compact` glyph byte or bank prefix 0x0001..0x0003,
/// terminated by 0x000F or 0x0000) via `japanese_text.glyphs` + Saturn extra glyphs.
pub fn decodeSaturnWideName(allocator: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i + 1 < raw.len) : (i += 2) {
        const w = std.mem.readInt(u16, raw[i..][0..2], .big);
        if (w == 0x000F or w == 0x0000) break;
        if (w >= 1 and w <= 3) {
            if (i + 3 >= raw.len) break;
            const trail = std.mem.readInt(u16, raw[i + 2 ..][0..2], .big);
            i += 2;
            const id: u16 = 0xF8 + ((w - 1) << 8) + (trail & 0xFF);
            try appendSaturnGlyph(allocator, &out, id);
        } else if (w <= 0x00FF) {
            if (w == 0x0E) {
                try out.append(allocator, '\n');
            } else {
                try appendSaturnGlyph(allocator, &out, w);
            }
        } else {
            try appendSaturnGlyph(allocator, &out, w);
        }
    }
    return out.toOwnedSlice(allocator);
}

/// Decode a Saturn big-endian direct u16 glyph string (used by `WAR.BIN`
/// commander names, where each u16 BE is a direct glyph cell index, terminated
/// by 0x000F or 0x0000).
pub fn decodeSaturnDirectU16Name(allocator: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i + 1 < raw.len) : (i += 2) {
        const w = std.mem.readInt(u16, raw[i..][0..2], .big);
        if (w == 0x000F or w == 0x0000) break;
        try appendSaturnGlyph(allocator, &out, w);
    }
    return out.toOwnedSlice(allocator);
}

/// Decode a Saturn compact byte string terminated by `0x0F` or `0x00`.
pub fn decodeSaturnCompactName(allocator: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len) {
        const b = raw[i];
        if (b == 0x0F or b == 0x00) break;
        if (b >= 1 and b <= 3) {
            if (i + 1 >= raw.len) break;
            const id: u16 = 0xF8 + ((@as(u16, b) - 1) << 8) + raw[i + 1];
            try appendSaturnGlyph(allocator, &out, id);
            i += 2;
        } else {
            if (b == 0x0E) {
                try out.append(allocator, '\n');
            } else {
                try appendSaturnGlyph(allocator, &out, b);
            }
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}

/// Extract engine-native `growth_content.GrowthTables` directly from Saturn
/// `boot '0'` and decompressed `FUKU.PCK`.
pub fn extractGrowth(boot: []const u8, fuku: []const u8) !growth_content.GrowthTables {
    const hp_raw = try bootSlice(boot, hp_table_va, growth_content.table_entries * 4);
    const stat_raw = try bootSlice(boot, stat_table_va, growth_content.table_entries * 4);
    const xp_raw = try fukuSlice(fuku, xp_table_lo_va, growth_content.xp_entries * 4);

    var hp_table: [growth_content.table_entries]u32 = undefined;
    var stat_table: [growth_content.table_entries]u32 = undefined;
    var xp_table: [growth_content.xp_entries]u32 = undefined;

    for (0..growth_content.table_entries) |i| {
        hp_table[i] = std.mem.readInt(u32, hp_raw[i * 4 ..][0..4], .big);
        stat_table[i] = std.mem.readInt(u32, stat_raw[i * 4 ..][0..4], .big);
    }
    for (0..growth_content.xp_entries) |i| {
        xp_table[i] = std.mem.readInt(u32, xp_raw[i * 4 ..][0..4], .big);
    }

    const tables: growth_content.GrowthTables = .{
        .stat_table = stat_table,
        .hp_table = hp_table,
        .xp_table = xp_table,
    };
    try tables.validate();
    return tables;
}

pub fn emitGrowthZon(allocator: std.mem.Allocator, tables: growth_content.GrowthTables) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .schema = tables.schema,
        .exp_per_level = tables.exp_per_level,
        .max_level = tables.max_level,
        .stat_rand_bits = tables.stat_rand_bits,
        .hp_rand_bits = tables.hp_rand_bits,
        .stat_table_va = "0x0605d494",
        .hp_table_va = "0x0605d3d4",
        .stat_table = tables.stat_table,
        .hp_table = tables.hp_table,
        .stat_tier_bands = .{
            .@"rate<9" = [2]u8{ tables.stat_band_lt9.first, tables.stat_band_lt9.second },
            .@"9..10" = [2]u8{ tables.stat_band_9_10.first, tables.stat_band_9_10.second },
            .@"11..13" = [2]u8{ tables.stat_band_11_13.first, tables.stat_band_11_13.second },
            .@"rate==14" = [2]u8{ tables.stat_band_14.first, tables.stat_band_14.second },
        },
        .hp_tier_bands = [2]u8{ tables.hp_band.first, tables.hp_band.second },
    });
}

pub fn emitExpAwardZon(allocator: std.mem.Allocator, tables: growth_content.GrowthTables) ![]const u8 {
    return zon.stringifyAlloc(allocator, .{
        .xp_table_base = "0x0606e130",
        .dl_range = [2]i32{ growth_content.xp_diff_min, growth_content.xp_diff_max },
        .entries = tables.xp_table,
        .min_award = tables.min_battle_award,
        .double_class = tables.fortune_rune_id,
    });
}

/// Extract engine-native `character_content.RosterTemplates` (78 x 0x50 new-game
/// records) directly from Saturn `boot '0'` + `STONE.BIN` portrait map.
pub fn extractRosterTemplates(
    allocator: std.mem.Allocator,
    boot: []const u8,
    stone: []const u8,
) !character_content.RosterTemplates {
    const raw_all = try bootSlice(boot, roster_templates_va, character_content.template_count * 0x50);
    const portrait_cids = try saturn_portraits.parseStoneCharacterIds(stone);

    const templates = try allocator.alloc(character_content.SourceTemplate, character_content.template_count);
    for (0..character_content.template_count) |i| {
        const raw = raw_all[i * 0x50 ..][0..0x50];
        const cid = std.mem.readInt(u32, raw[0..4], .big);

        var key_name: ?[]const u8 = null;
        for (character_ids.entries) |entry| {
            if (entry.id == cid) {
                key_name = entry.key;
                break;
            }
        }
        const name = key_name orelse try std.fmt.allocPrint(allocator, "cid_{d}", .{cid});
        const sprite_file = try std.fmt.allocPrint(allocator, "MENTS.BIN#cid_{d:0>3}", .{cid});

        var portrait_index: ?u16 = null;
        for (portrait_cids, 0..) |pcid, pidx| {
            if (pcid == cid) {
                portrait_index = @intCast(pidx);
                break;
            }
        }

        var inv: [character_content.inventory_capacity]character_content.InventorySeed = undefined;
        for (0..character_content.inventory_capacity) |k| {
            inv[k] = .{
                .id = std.mem.readInt(u16, raw[0x20 + 4 * k ..][0..2], .big),
                .slot_flags = raw[0x22 + 4 * k],
                .uses = raw[0x23 + 4 * k],
            };
        }

        var charges: [4]u8 = undefined;
        @memcpy(&charges, raw[9..13]);
        var stats: [6]u8 = undefined;
        @memcpy(&stats, raw[0x10..0x16]);
        var growth: [6]u8 = undefined;
        @memcpy(&growth, raw[0x18..0x1E]);
        var elem_coeff: [5]u8 = undefined;
        @memcpy(&elem_coeff, raw[0x47..0x4C]);
        var tail: [2]u8 = undefined;
        @memcpy(&tail, raw[0x4E..0x50]);

        templates[i] = .{
            .row = @intCast(i),
            .id = cid,
            .name = name,
            .sprite_file = sprite_file,
            .portrait_index = portrait_index,
            .hp_max = std.mem.readInt(u16, raw[0x04..0x06], .big),
            .hp_current = std.mem.readInt(u16, raw[0x06..0x08], .big),
            .spell_index0 = raw[0x08],
            .spell_charges = charges,
            .level = raw[0x0D],
            .experience = std.mem.readInt(u16, raw[0x0E..0x10], .big),
            .stats = stats,
            .status = raw[0x16],
            .opaque_17 = raw[0x17],
            .growth = growth,
            .opaque_1e = raw[0x1E],
            .inventory_count = raw[0x1F],
            .inventory = inv,
            .weapon_id = raw[0x44],
            .weapon_level = raw[0x45],
            .element_type = raw[0x46],
            .element_coefficients = elem_coeff,
            .rune_id = raw[0x4C],
            .rune_locked = raw[0x4D],
            .opaque_tail = tail,
        };
    }

    const roster: character_content.RosterTemplates = .{ .templates = templates };
    try roster.validate();
    return roster;
}

pub const SaturnItem = struct {
    id: u16,
    name_jp: []const u8,
    price: u32,
    flags: u16,
    param0: u8,
    param1: u8,
    stat_tail: [8]u8,
};

pub const SaturnRune = struct {
    id: u8,
    name_jp: []const u8,
    rune_type: u32,
    spell_ids: [4]u8,
};

pub const SaturnRuneItemMap = struct {
    rune_id: u16,
    item_id: u16,
};

pub const SaturnSpell = struct {
    id: u8,
    name_jp: []const u8,
    target_flags: u16,
};

pub const SaturnWeaponTier = struct {
    name_jp: []const u8,
    base_power: u8,
};

pub const SaturnWeapon = struct {
    slot: u8,
    tiers: [3]SaturnWeaponTier,
};

pub const GameplaySummary = struct {
    growth_entries: usize,
    roster_templates: usize,
    items: usize,
    runes: usize,
    spells: usize,
    weapons: usize,
    char_names_jp: usize,
};

pub fn extractWeapons(allocator: std.mem.Allocator, boot: []const u8) ![]SaturnWeapon {
    const weap_ptrs = try bootSlice(boot, weapon_ptr_table_va, weapon_ptr_count * 4);
    var weapons: std.ArrayList(SaturnWeapon) = .empty;
    for (0..weapon_ptr_count) |i| {
        const va = std.mem.readInt(u32, weap_ptrs[i * 4 ..][0..4], .big);
        if (va == 0) continue;
        const rec = try bootSlice(boot, va, 124);
        var tiers: [3]SaturnWeaponTier = undefined;
        for (0..3) |t| {
            const off = t * 40;
            tiers[t] = .{
                .name_jp = try decodeSaturnWideName(allocator, rec[off..][0..32]),
                .base_power = rec[off + 32],
            };
        }
        try weapons.append(allocator, .{ .slot = @intCast(i), .tiers = tiers });
    }
    return weapons.toOwnedSlice(allocator);
}

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    boot: []const u8,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !GameplaySummary {
    _ = vfs;
    // Decompress FUKU.PCK for XP table.
    const fuku_comp = try saturn_release.readFile(io, allocator, image, iso_entries, "FUKU.PCK");
    defer allocator.free(fuku_comp);
    const fuku_dec = try lzss.decodeContainer(allocator, fuku_comp, 0);
    defer allocator.free(fuku_dec.output);

    const stone = try saturn_release.readFile(io, allocator, image, iso_entries, "STONE.BIN");
    defer allocator.free(stone);

    // 1. Engine-validated GrowthTables (`growth.zon` + `exp_award.zon`)
    const growth = try extractGrowth(boot, fuku_dec.output);
    const growth_bytes = try emitGrowthZon(allocator, growth);
    defer allocator.free(growth_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "growth.zon", .data = growth_bytes });

    const exp_bytes = try emitExpAwardZon(allocator, growth);
    defer allocator.free(exp_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "exp_award.zon", .data = exp_bytes });

    // 2. Engine-validated RosterTemplates (`roster_templates.zon`) + 126 Japanese names (`names_jp.zon`)
    const roster = try extractRosterTemplates(allocator, boot, stone);
    const roster_bytes = try zon.stringifyAlloc(allocator, roster);
    defer allocator.free(roster_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "roster_templates.zon", .data = roster_bytes });

    const name_ptrs = try bootSlice(boot, char_name_ptr_table_va, char_name_count * 4);
    var jp_names = try allocator.alloc([]const u8, char_name_count);
    for (0..char_name_count) |i| {
        const va = std.mem.readInt(u32, name_ptrs[i * 4 ..][0..4], .big);
        const slice = try bootSlice(boot, va, @min(32, boot.len - @as(usize, @intCast(va - boot_base))));
        jp_names[i] = try decodeSaturnCompactName(allocator, slice);
    }
    const names_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-names-jp/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .names = jp_names,
    });
    defer allocator.free(names_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "names_jp.zon", .data = names_bytes });

    // 3. All 181 Items (`items.zon`)
    const item_ptrs = try bootSlice(boot, item_ptr_table_va, item_count * 4);
    var items = try allocator.alloc(SaturnItem, item_count);
    for (0..item_count) |i| {
        const va = std.mem.readInt(u32, item_ptrs[i * 4 ..][0..4], .big);
        const rec = try bootSlice(boot, va, 48);
        var tail: [8]u8 = undefined;
        @memcpy(&tail, rec[40..48]);
        items[i] = .{
            .id = @intCast(i + 1),
            .name_jp = try decodeSaturnWideName(allocator, rec[0..32]),
            .price = std.mem.readInt(u32, rec[32..36], .big),
            .flags = std.mem.readInt(u16, rec[36..38], .big),
            .param0 = rec[38],
            .param1 = rec[39],
            .stat_tail = tail,
        };
    }
    const items_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-items/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .items = items,
    });
    defer allocator.free(items_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "items.zon", .data = items_bytes });

    // 4. All 34 Runes + 31 Rune-Item Maps + 37B MP Thresholds + 40 Spells (`magic.zon`)
    const rune_ptrs = try bootSlice(boot, rune_ptr_table_va, rune_count * 4);
    var runes = try allocator.alloc(SaturnRune, rune_count);
    for (0..rune_count) |i| {
        const va = std.mem.readInt(u32, rune_ptrs[i * 4 ..][0..4], .big);
        const rec = try bootSlice(boot, va, 44);
        var spells4: [4]u8 = undefined;
        @memcpy(&spells4, rec[37..41]);
        runes[i] = .{
            .id = @intCast(i + 1),
            .name_jp = try decodeSaturnWideName(allocator, rec[0..32]),
            .rune_type = std.mem.readInt(u32, rec[32..36], .big),
            .spell_ids = spells4,
        };
    }

    const rmap_raw = try bootSlice(boot, rune_item_map_va, rune_map_count * 4);
    var rmap = try allocator.alloc(SaturnRuneItemMap, rune_map_count);
    for (0..rune_map_count) |i| {
        rmap[i] = .{
            .rune_id = std.mem.readInt(u16, rmap_raw[i * 4 ..][0..2], .big),
            .item_id = std.mem.readInt(u16, rmap_raw[i * 4 + 2 ..][0..2], .big),
        };
    }

    const thresh_raw = try bootSlice(boot, magic_thresholds_va, 37);
    var thresholds: [37]u8 = undefined;
    @memcpy(&thresholds, thresh_raw);

    const spell_ptrs = try bootSlice(boot, spell_ptr_table_va, spell_count * 4);
    var spells: std.ArrayList(SaturnSpell) = .empty;
    for (0..spell_count) |i| {
        const va = std.mem.readInt(u32, spell_ptrs[i * 4 ..][0..4], .big);
        if (va == 0) continue;
        const rec = try bootSlice(boot, va, 40);
        try spells.append(allocator, .{
            .id = @intCast(i + 1),
            .name_jp = try decodeSaturnWideName(allocator, rec[0..32]),
            .target_flags = std.mem.readInt(u16, rec[32..34], .big),
        });
    }

    const magic_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-magic/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .mp_thresholds = thresholds,
        .runes = runes,
        .rune_item_map = rmap,
        .spells = spells.items,
    });
    defer allocator.free(magic_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "magic.zon", .data = magic_bytes });

    // 5. All 79 Character Weapons (`weapons.zon`, 3 tiers per slot)
    const weap_ptrs = try bootSlice(boot, weapon_ptr_table_va, weapon_ptr_count * 4);
    var weapons: std.ArrayList(SaturnWeapon) = .empty;
    for (0..weapon_ptr_count) |i| {
        const va = std.mem.readInt(u32, weap_ptrs[i * 4 ..][0..4], .big);
        if (va == 0) continue;
        const rec = try bootSlice(boot, va, 124);
        var tiers: [3]SaturnWeaponTier = undefined;
        for (0..3) |t| {
            const off = t * 40;
            tiers[t] = .{
                .name_jp = try decodeSaturnWideName(allocator, rec[off..][0..32]),
                .base_power = rec[off + 32],
            };
        }
        try weapons.append(allocator, .{ .slot = @intCast(i), .tiers = tiers });
    }
    const weapons_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-weapons/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .weapons = weapons.items,
    });
    defer allocator.free(weapons_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "weapons.zon", .data = weapons_bytes });

    return .{
        .growth_entries = growth_content.table_entries,
        .roster_templates = roster.templates.len,
        .items = items.len,
        .runes = runes.len,
        .spells = spells.items.len,
        .weapons = weapons.items.len,
        .char_names_jp = jp_names.len,
    };
}

test "decodeSaturnWideName and decodeSaturnCompactName decode Konami JP glyphs" {
    const a = std.testing.allocator;
    // "火の紋章" in Saturn u16 BE compact tokens: 01 6a, 5e, 01 1e, 01 1f, 0f
    const fire_rune_raw = [_]u8{ 0x00, 0x01, 0x00, 0x6a, 0x00, 0x5e, 0x00, 0x01, 0x00, 0x1e, 0x00, 0x01, 0x00, 0x1f, 0x00, 0x0f };
    const decoded = try decodeSaturnWideName(a, &fire_rune_raw);
    defer a.free(decoded);
    try std.testing.expectEqualStrings("火の紋章", decoded);

    // Compact Gremio ("グレミオ"): c5 c1 b5 9a 0f
    const gremio_raw = [_]u8{ 0xc5, 0xc1, 0xb5, 0x9a, 0x0f };
    const gremio = try decodeSaturnCompactName(a, &gremio_raw);
    defer a.free(gremio);
    try std.testing.expectEqualStrings("グレミオ", gremio);
}
