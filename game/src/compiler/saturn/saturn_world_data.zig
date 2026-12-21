//! Standalone Sega Saturn World Map Portals, Monsters & Encounter Formations
//! extractor (`SOTO.BIN`, all 11 active world regions).
//!
//! Hardware-proven layout of each `SOTO.BIN` VFS entry (load base `0x00270000`):
//!   - `[0..24)`: 6 u32 BE pointers:
//!       [0] map_meta_va (`0x00270008`)
//!       [1] tilemap_header_va (`0x0027001C`)
//!       [2] battle_package_va (`0x00278388` in region 0, 0 if safe region)
//!   - `+0x3C`: `portal_table_va` -> sequential `(x, y)` tile coordinate pairs
//!     terminated by `0xFF` (town & dungeon entrances on the 160x120 overworld).
//!   - `battle_package_va`:
//!       +0x08: `formation_table_va` -> `[count u32 BE]` + `count` pointers to
//!              24-byte encounter group records (`enemy_count u32 BE`,
//!              `monster_slots[6] u8`, `weight u16 BE` @ +14, `layout_va` @ +20).
//!       +0x0C: `monster_table_va` -> `[count u32 BE]` + `count` pointers to
//!              64-byte monster stat records:
//!                [0..16)  `.compact` Japanese monster name
//!                [16]     level (u8)
//!                [18..20] hp (u16 BE)
//!                [20..22] attack (u16 BE)
//!                [22..24] defense (u16 BE)
//!                [24..26] speed (u16 BE)
//!                [26..28] skill (u16 BE)
//!                [28..30] magic (u16 BE)
//!                [30..32] luck (u16 BE)
//!                [52..54] potch (u16 BE)
//!                [54..60] 3 x `(item_id u8, drop_rate u8)` drops
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const soto_base: u32 = 0x00270000;

fn vaOff(len: usize, va: u32) ?usize {
    if (va < soto_base) return null;
    const off: usize = @intCast(va - soto_base);
    if (off >= len) return null;
    return off;
}

pub const WorldPortal = struct { x: u8, y: u8 };
pub const MonsterDrop = struct { item_id: u8, rate: u8 };

pub const WorldMonster = struct {
    index: u8,
    name_jp: []const u8,
    level: u8,
    hp: u16,
    attack: u16,
    defense: u16,
    speed: u16,
    skill: u16,
    magic: u16,
    luck: u16,
    potch: u16,
    drops: []const MonsterDrop,
};

pub const EncounterGroup = struct {
    enemy_count: u8,
    monster_slots: []const u16,
    weight: u16,
};

pub const WorldFormation = struct {
    index: u8,
    groups: []const EncounterGroup,
};

pub const WorldRegionData = struct {
    region_index: u8,
    vfs_id: u16,
    portals: []const WorldPortal,
    monsters: []const WorldMonster,
    formations: []const WorldFormation,
};

pub const WorldDataSummary = struct {
    regions: usize,
    total_portals: usize,
    total_monsters: usize,
    total_formations: usize,
};

pub fn parseRegion(allocator: std.mem.Allocator, region_index: u8, vfs_id: u16, sl: []const u8) !WorldRegionData {
    // 1. Town/dungeon portals at ptr stored at +0x3C.
    var portals: std.ArrayList(WorldPortal) = .empty;
    if (sl.len >= 0x40) {
        if (vaOff(sl.len, std.mem.readInt(u32, sl[0x3C..0x40], .big))) |po_start| {
            var po = po_start;
            while (po + 1 < sl.len and sl[po] != 0xFF and portals.items.len < 32) : (po += 2) {
                try portals.append(allocator, .{ .x = sl[po], .y = sl[po + 1] });
            }
        }
    }

    // 2. World battle package at hdr[2] (+0x08).
    var monsters: std.ArrayList(WorldMonster) = .empty;
    var formations: std.ArrayList(WorldFormation) = .empty;
    if (sl.len >= 12) {
        if (vaOff(sl.len, std.mem.readInt(u32, sl[8..12], .big))) |bo| {
            if (bo + 16 <= sl.len) {
                // Monsters (+0x0C)
                if (vaOff(sl.len, std.mem.readInt(u32, sl[bo + 12 ..][0..4], .big))) |mo| {
                    if (mo + 4 <= sl.len) {
                        const mcnt = @min(std.mem.readInt(u32, sl[mo..][0..4], .big), 32);
                        for (0..mcnt) |mi| {
                            if (mo + 4 + (mi + 1) * 4 > sl.len) break;
                            const mva = std.mem.readInt(u32, sl[mo + 4 + mi * 4 ..][0..4], .big);
                            const moff = vaOff(sl.len, mva) orelse continue;
                            if (moff + 64 > sl.len) continue;
                            const rec = sl[moff..][0..64];
                            var drops: std.ArrayList(MonsterDrop) = .empty;
                            for (0..3) |di| {
                                const iid = rec[54 + di * 2];
                                const rate = rec[55 + di * 2];
                                if (iid != 0 and rate != 0) try drops.append(allocator, .{ .item_id = iid, .rate = rate });
                            }
                            try monsters.append(allocator, .{
                                .index = @intCast(mi + 1),
                                .name_jp = try saturn_gameplay.decodeSaturnCompactName(allocator, rec[0..16]),
                                .level = rec[16],
                                .hp = std.mem.readInt(u16, rec[18..20], .big),
                                .attack = std.mem.readInt(u16, rec[20..22], .big),
                                .defense = std.mem.readInt(u16, rec[22..24], .big),
                                .speed = std.mem.readInt(u16, rec[24..26], .big),
                                .skill = std.mem.readInt(u16, rec[26..28], .big),
                                .magic = std.mem.readInt(u16, rec[28..30], .big),
                                .luck = std.mem.readInt(u16, rec[30..32], .big),
                                .potch = std.mem.readInt(u16, rec[52..54], .big),
                                .drops = try drops.toOwnedSlice(allocator),
                            });
                        }
                    }
                }

                // Formations (+0x08)
                if (vaOff(sl.len, std.mem.readInt(u32, sl[bo + 8 ..][0..4], .big))) |fo| {
                    if (fo + 4 <= sl.len) {
                        const fcnt = @min(std.mem.readInt(u32, sl[fo..][0..4], .big), 32);
                        for (0..fcnt) |fi| {
                            if (fo + 4 + (fi + 1) * 4 > sl.len) break;
                            const fva = std.mem.readInt(u32, sl[fo + 4 + fi * 4 ..][0..4], .big);
                            const foff = vaOff(sl.len, fva) orelse continue;
                            const next_off: usize = if (fi + 1 < fcnt and fo + 4 + (fi + 2) * 4 <= sl.len)
                                (vaOff(sl.len, std.mem.readInt(u32, sl[fo + 4 + (fi + 1) * 4 ..][0..4], .big)) orelse fo)
                            else
                                fo;
                            const span = if (next_off > foff and next_off - foff <= 24 * 8) next_off - foff else 24;
                            const gcnt = @max(@as(usize, 1), span / 24);
                            var groups: std.ArrayList(EncounterGroup) = .empty;
                            for (0..gcnt) |gi| {
                                const go = foff + gi * 24;
                                if (go + 24 > sl.len) break;
                                const ec_raw = std.mem.readInt(u32, sl[go..][0..4], .big);
                                if (ec_raw == 0 or ec_raw > 6) break;
                                const ec: usize = @intCast(ec_raw);
                                const slots = try allocator.alloc(u16, ec);
                                for (0..ec) |si| slots[si] = sl[go + 4 + si];
                                try groups.append(allocator, .{
                                    .enemy_count = @intCast(ec),
                                    .monster_slots = slots,
                                    .weight = std.mem.readInt(u16, sl[go + 14 ..][0..2], .big),
                                });
                            }
                            try formations.append(allocator, .{
                                .index = @intCast(fi),
                                .groups = try groups.toOwnedSlice(allocator),
                            });
                        }
                    }
                }
            }
        }
    }

    return .{
        .region_index = region_index,
        .vfs_id = vfs_id,
        .portals = try portals.toOwnedSlice(allocator),
        .monsters = try monsters.toOwnedSlice(allocator),
        .formations = try formations.toOwnedSlice(allocator),
    };
}

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !WorldDataSummary {
    const soto_entries = saturn_vfs.sliceForContainer(vfs, "SOTO.BIN");
    var regions: std.ArrayList(WorldRegionData) = .empty;
    var tot_p: usize = 0;
    var tot_m: usize = 0;
    var tot_f: usize = 0;

    for (soto_entries, 0..) |entry, idx| {
        if (entry.byte_size == 0) continue;
        const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, entry);
        defer allocator.free(raw);
        const reg = try parseRegion(allocator, @intCast(idx), entry.id, raw);
        tot_p += reg.portals.len;
        tot_m += reg.monsters.len;
        tot_f += reg.formations.len;
        try regions.append(allocator, reg);
    }

    const bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-world-data/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "SOTO.BIN",
        .total_portals = tot_p,
        .total_monsters = tot_m,
        .total_formations = tot_f,
        .regions = regions.items,
    });
    defer allocator.free(bytes);
    try out_dir.writeFile(io, .{ .sub_path = "world_data.zon", .data = bytes });

    return .{
        .regions = regions.items.len,
        .total_portals = tot_p,
        .total_monsters = tot_m,
        .total_formations = tot_f,
    };
}

test "vaOff validates SOTO 0x00270000 Low Work RAM addresses" {
    try std.testing.expectEqual(@as(?usize, 0x48), vaOff(0x1000, soto_base + 0x48));
    try std.testing.expectEqual(@as(?usize, null), vaOff(0x1000, 0));
}
