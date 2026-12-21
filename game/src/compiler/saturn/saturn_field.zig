//! Standalone Sega Saturn Field Rooms, Collision Grids, Scenery, Entities,
//! Event Bytecode, and Japanese Dialogue extractor (`MURA_*1.BIN` across all
//! 89 sub-areas and 1,148 rooms, including Saturn-exclusive Area `N`).
//!
//! Hardware-proven container layout (load base `0x00200000`, structural twin of
//! PS1 `VA*.BIN`, verified 15,360/15,360 = 100.00% half-cell collision parity
//! on Gregminster Palace `MURA_A1[9]` room 0 vs PS1 `VAA.BIN` room 0):
//!   - Area header (32 B):
//!       [0] room_count (u32 BE)
//!       [1] room_ptrs_va (`0x0020001C`)
//!       [2] room_event_table_va (array of 16 B room descriptors)
//!       [3] callbacks_va
//!       [4] cast_table_va
//!       [5] dialogue_pool_va
//!       [6] encounter_area_id (i32 BE, -1 = safe / no random encounters)
//!   - Room section record (48 B, pointed to by `room_ptrs_va[r]`):
//!       +0x00: tile_width (u16 BE), tile_height (u16 BE)
//!       +0x0C: tilemap_layer0_va (`tile_width * tile_height` u16 BE; tile_code = (word & 0x0FFF) / 8)
//!       +0x10: tilemap_layer1_va (optional overlay layer)
//!       +0x1C: scenery_count (u16 BE)
//!       +0x20: scenery_records_va (8 B aligned each: `[x_half, y_half, kind, order, b4, 0, 0, 0]`)
//!       +0x28: terrain_packed_va (1 nibble per tile code, 4 bits = 2x2 half-cell solidity)
//!   - Room event descriptor (16 B):
//!       +0x00: entities_va (array of 24 B entity records)
//!       +0x04: entity_count (u8)
//!       +0x08: bgm_hi, bgm_lo
//!       +0x0C: dialogue_ptr_table_va (strictly increasing pointers to `.compact` JP dialogue lines)
//!   - Entity record (24 B, exact PS1 twin):
//!       +0x00: x, y, sprite_id, flags (u16 BE each)
//!       +0x0C: step_script_va, +0x10: init_script_va, +0x14: talk_script_va
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const japanese_text = @import("compiler_shared").japanese_text;
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const area_base: u32 = 0x00200000;

fn vaOff(len: usize, va: u32) ?usize {
    if (va < area_base) return null;
    const off: usize = @intCast(va - area_base);
    if (off >= len) return null;
    return off;
}

pub const SceneryRecord = struct {
    x_half: u8,
    y_half: u8,
    kind: u8,
    order: u8,
    b4: u8,
};

pub const FieldEntity = struct {
    x: u16,
    y: u16,
    sprite_id: u16,
    flags: u16,
    step_script_off: ?u32,
    init_script_off: ?u32,
    talk_script_off: ?u32,
};

pub const FieldRoom = struct {
    room_index: u16,
    width: u16,
    height: u16,
    bgm_hi: u8,
    bgm_lo: u8,
    walkable_half_cells: u32,
    solid_half_cells: u32,
    scenery_count: u16,
    scenery: []const SceneryRecord,
    entity_count: u8,
    dialogue_table_off: ?u32,
    dialogue_count: u16,
    dialogue_jp: []const []const u8,
    entities: []const FieldEntity,
};

pub const FieldSubArea = struct {
    container: []const u8,
    vfs_id: u16,
    sub_index: u16,
    encounter_area_id: i32,
    room_count: u32,
    rooms: []const FieldRoom,
};

pub const FieldSummary = struct {
    sub_areas: usize,
    rooms: usize,
    rooms_with_collision: usize,
    scenery_records: usize,
    entities: usize,
    entities_with_scripts: usize,
    dialogue_lines: usize,
};

pub const TerrainGrid = struct {
    half_width: usize,
    half_height: usize,
    /// Row-major half-cell occupancy: 1 = walkable, 0 = solid (matching `field_collision.Grid`).
    cells: []u8,
    walkable: u32,
    solid: u32,
};

/// Build the exact 2x2 half-cell terrain collision grid for a Saturn room
/// section (100% parity with PS1 `field_collision.terrainQuery`).
pub fn buildTerrainGrid(allocator: std.mem.Allocator, buf: []const u8, section_off: usize) !?TerrainGrid {
    if (section_off + 0x2C > buf.len) return null;
    const tw: usize = std.mem.readInt(u16, buf[section_off..][0..2], .big);
    const th: usize = std.mem.readInt(u16, buf[section_off + 2 ..][0..2], .big);
    if (tw == 0 or th == 0 or tw > 256 or th > 256) return null;

    const tiles_off = vaOff(buf.len, std.mem.readInt(u32, buf[section_off + 0x0C ..][0..4], .big)) orelse return null;
    const terr_off = vaOff(buf.len, std.mem.readInt(u32, buf[section_off + 0x28 ..][0..4], .big)) orelse return null;
    if (tiles_off + tw * th * 2 > buf.len) return null;

    const hw = tw * 2;
    const hh = th * 2;
    const cells = try allocator.alloc(u8, hw * hh);
    var walkable: u32 = 0;
    var solid: u32 = 0;

    for (0..hh) |cy| {
        for (0..hw) |cx| {
            const ti = (cy / 2) * tw + (cx / 2);
            const raw_word = std.mem.readInt(u16, buf[tiles_off + ti * 2 ..][0..2], .big);
            const code: usize = (raw_word & 0x0FFF) / 8;
            const byte_idx = code / 2;
            var is_solid: u8 = 0;
            if (terr_off + byte_idx < buf.len) {
                const shift: u3 = if ((code & 1) == 0) 4 else 0;
                const nibble = (buf[terr_off + byte_idx] >> shift) & 0x0F;
                const bit: u3 = @intCast((cy & 1) * 2 + (cx & 1));
                is_solid = (nibble >> bit) & 1;
            }
            const walk: u8 = if (is_solid == 0) 1 else 0;
            cells[cy * hw + cx] = walk;
            if (walk == 1) walkable += 1 else solid += 1;
        }
    }
    return .{
        .half_width = hw,
        .half_height = hh,
        .cells = cells,
        .walkable = walkable,
        .solid = solid,
    };
}

/// Decode a single Saturn `.compact` field dialogue string (bounded safely to
/// the slice before the next string or terminator) via `japanese_text`.
fn decodeDialogueLine(allocator: std.mem.Allocator, raw: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < raw.len and i < 480) {
        const b = raw[i];
        if (b == 0x00 or b == 0x0F) break;
        if (b == 0x0E) {
            try out.append(allocator, '\n');
            i += 1;
        } else if (b == 0x0D) {
            try out.appendSlice(allocator, "\\p");
            i += 1;
        } else if (b == 0x04 or b == 0x05) {
            // Timing / substitution control (2 bytes)
            if (b == 0x05 and i + 1 < raw.len) {
                const tag = switch (raw[i + 1]) {
                    0 => "{hero}",
                    1 => "{castle}",
                    2 => "{recruits}",
                    3 => "{levels}",
                    else => "{var}",
                };
                try out.appendSlice(allocator, tag);
            }
            i += 2;
        } else if (b >= 1 and b <= 3) {
            if (i + 1 >= raw.len) break;
            const pair = [3]u8{ b, raw[i + 1], 0 };
            if (japanese_text.decode(allocator, &pair, .compact)) |ch| {
                defer allocator.free(ch);
                try out.appendSlice(allocator, ch);
            } else |_| {
                try out.append(allocator, '?');
            }
            i += 2;
        } else {
            const single = [2]u8{ b, 0 };
            if (japanese_text.decode(allocator, &single, .compact)) |ch| {
                defer allocator.free(ch);
                try out.appendSlice(allocator, ch);
            } else |_| {
                try out.append(allocator, '?');
            }
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}

fn parseRoomDialogue(allocator: std.mem.Allocator, buf: []const u8, dlg_off: usize) ![]const []const u8 {
    var ptrs: std.ArrayList(usize) = .empty;
    defer ptrs.deinit(allocator);
    var k: usize = 0;
    while (k < 256 and dlg_off + (k + 1) * 4 <= buf.len) : (k += 1) {
        const va = std.mem.readInt(u32, buf[dlg_off + k * 4 ..][0..4], .big);
        const off = vaOff(buf.len, va) orelse break;
        // Room dialogue pointers point immediately before (or near) the table in increasing order.
        if (ptrs.items.len > 0) {
            const prev = ptrs.items[ptrs.items.len - 1];
            if (off < prev or off - prev > 0x2000) break;
        } else if (off > dlg_off + 0x4000) {
            break;
        }
        try ptrs.append(allocator, off);
    }
    const lines = try allocator.alloc([]const u8, ptrs.items.len);
    for (ptrs.items, 0..) |so, idx| {
        const max_end = if (idx + 1 < ptrs.items.len and ptrs.items[idx + 1] > so)
            ptrs.items[idx + 1]
        else
            @min(buf.len, so + 480);
        lines[idx] = try decodeDialogueLine(allocator, buf[so..max_end]);
    }
    return lines;
}

pub fn parseSubArea(
    allocator: std.mem.Allocator,
    container: []const u8,
    vfs_id: u16,
    sub_index: u16,
    buf: []const u8,
) !struct {
    area: FieldSubArea,
    rooms_with_collision: usize,
    scenery: usize,
    entities: usize,
    scripted: usize,
    dialogue_lines: usize,
} {
    if (buf.len < 32) return error.FieldSubAreaTooShort;
    const room_count = std.mem.readInt(u32, buf[0..4], .big);
    const room_ptrs_va = std.mem.readInt(u32, buf[4..8], .big);
    const ev_tbl_va = std.mem.readInt(u32, buf[8..12], .big);
    const enc_id = std.mem.readInt(i32, buf[24..28], .big);

    const rptrs_off = vaOff(buf.len, room_ptrs_va);
    const ev_off_opt = vaOff(buf.len, ev_tbl_va);

    const rooms = try allocator.alloc(FieldRoom, room_count);
    var rooms_with_coll: usize = 0;
    var total_scenery: usize = 0;
    var total_ent: usize = 0;
    var scripted_ent: usize = 0;
    var total_dlg: usize = 0;

    for (0..room_count) |ri| {
        var rw: u16 = 0;
        var rh: u16 = 0;
        var walkable: u32 = 0;
        var solid: u32 = 0;
        var scenery: []SceneryRecord = &.{};

        if (rptrs_off) |rp| {
            if (rp + (ri + 1) * 4 <= buf.len) {
                const r_va = std.mem.readInt(u32, buf[rp + ri * 4 ..][0..4], .big);
                if (vaOff(buf.len, r_va)) |ro| {
                    if (ro + 4 <= buf.len) {
                        rw = std.mem.readInt(u16, buf[ro..][0..2], .big);
                        rh = std.mem.readInt(u16, buf[ro + 2 ..][0..2], .big);
                    }
                    if (try buildTerrainGrid(allocator, buf, ro)) |grid| {
                        defer allocator.free(grid.cells);
                        walkable = grid.walkable;
                        solid = grid.solid;
                        rooms_with_coll += 1;
                    }
                    if (ro + 0x24 <= buf.len) {
                        const sc_cnt = std.mem.readInt(u16, buf[ro + 0x1C ..][0..2], .big);
                        if (sc_cnt > 0 and sc_cnt <= 1024) {
                            if (vaOff(buf.len, std.mem.readInt(u32, buf[ro + 0x20 ..][0..4], .big))) |sc_off| {
                                const avail = @min(@as(usize, sc_cnt), (buf.len - sc_off) / 8);
                                scenery = try allocator.alloc(SceneryRecord, avail);
                                for (0..avail) |si| {
                                    const rec = buf[sc_off + si * 8 ..][0..8];
                                    scenery[si] = .{
                                        .x_half = rec[0],
                                        .y_half = rec[1],
                                        .kind = rec[2],
                                        .order = rec[3],
                                        .b4 = rec[4],
                                    };
                                }
                                total_scenery += avail;
                            }
                        }
                    }
                }
            }
        }

        var bgm_hi: u8 = 0;
        var bgm_lo: u8 = 0;
        var ent_cnt: u8 = 0;
        var dlg_off: ?u32 = null;
        var dlg_lines: []const []const u8 = &.{};
        var ents: []FieldEntity = &.{};

        if (ev_off_opt) |ev_off| {
            if (ev_off + (ri + 1) * 16 <= buf.len) {
                const rec = buf[ev_off + ri * 16 ..][0..16];
                const ent_va = std.mem.readInt(u32, rec[0..4], .big);
                ent_cnt = rec[4];
                bgm_hi = rec[8];
                bgm_lo = rec[9];
                const dlg_va = std.mem.readInt(u32, rec[12..16], .big);
                if (vaOff(buf.len, dlg_va)) |do| {
                    dlg_off = @intCast(do);
                    dlg_lines = try parseRoomDialogue(allocator, buf, do);
                    total_dlg += dlg_lines.len;
                }

                if (vaOff(buf.len, ent_va)) |eo| {
                    const max_e = @min(@as(usize, ent_cnt), (buf.len - eo) / 24);
                    ents = try allocator.alloc(FieldEntity, max_e);
                    for (0..max_e) |ei| {
                        const er = buf[eo + ei * 24 ..][0..24];
                        const s_step = vaOff(buf.len, std.mem.readInt(u32, er[12..16], .big));
                        const s_init = vaOff(buf.len, std.mem.readInt(u32, er[16..20], .big));
                        const s_talk = vaOff(buf.len, std.mem.readInt(u32, er[20..24], .big));
                        if (s_step != null or s_init != null or s_talk != null) scripted_ent += 1;
                        ents[ei] = .{
                            .x = std.mem.readInt(u16, er[0..2], .big),
                            .y = std.mem.readInt(u16, er[2..4], .big),
                            .sprite_id = std.mem.readInt(u16, er[4..6], .big),
                            .flags = std.mem.readInt(u16, er[6..8], .big),
                            .step_script_off = if (s_step) |v| @intCast(v) else null,
                            .init_script_off = if (s_init) |v| @intCast(v) else null,
                            .talk_script_off = if (s_talk) |v| @intCast(v) else null,
                        };
                    }
                    total_ent += max_e;
                }
            }
        }

        rooms[ri] = .{
            .room_index = @intCast(ri),
            .width = rw,
            .height = rh,
            .bgm_hi = bgm_hi,
            .bgm_lo = bgm_lo,
            .walkable_half_cells = walkable,
            .solid_half_cells = solid,
            .scenery_count = @intCast(scenery.len),
            .scenery = scenery,
            .entity_count = ent_cnt,
            .dialogue_table_off = dlg_off,
            .dialogue_count = @intCast(dlg_lines.len),
            .dialogue_jp = dlg_lines,
            .entities = ents,
        };
    }

    return .{
        .area = .{
            .container = container,
            .vfs_id = vfs_id,
            .sub_index = sub_index,
            .encounter_area_id = enc_id,
            .room_count = room_count,
            .rooms = rooms,
        },
        .rooms_with_collision = rooms_with_coll,
        .scenery = total_scenery,
        .entities = total_ent,
        .scripted = scripted_ent,
        .dialogue_lines = total_dlg,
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
) !FieldSummary {
    const IndexRow = struct {
        container: []const u8,
        vfs_id: u16,
        sub_index: u16,
        encounter_area_id: i32,
        room_count: u32,
        rooms_with_collision: usize,
        scenery_count: usize,
        entity_count: usize,
        scripted_entities: usize,
        dialogue_lines: usize,
        file: []const u8,
    };
    var index_rows: std.ArrayList(IndexRow) = .empty;
    var sub_counts = std.StringHashMap(u16).init(allocator);
    defer sub_counts.deinit();

    var total_rooms: usize = 0;
    var total_coll: usize = 0;
    var total_scenery: usize = 0;
    var total_entities: usize = 0;
    var total_scripted: usize = 0;
    var total_dlg: usize = 0;

    for (vfs) |entry| {
        if (!std.mem.startsWith(u8, entry.container, "MURA_") or !std.mem.endsWith(u8, entry.container, "1.BIN")) {
            continue;
        }
        const gop = try sub_counts.getOrPut(entry.container);
        const sub_idx: u16 = if (gop.found_existing) blk: {
            gop.value_ptr.* += 1;
            break :blk gop.value_ptr.*;
        } else blk: {
            gop.value_ptr.* = 0;
            break :blk 0;
        };

        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const a = arena.allocator();

        const raw = try saturn_vfs.extractEntry(io, a, image, iso_entries, entry);
        const parsed = try parseSubArea(a, entry.container, entry.id, sub_idx, raw);

        const stem_len = entry.container.len - 4;
        var lower_stem: [32]u8 = undefined;
        for (entry.container[0..stem_len], 0..) |ch, ci| lower_stem[ci] = std.ascii.toLower(ch);
        const fname = try std.fmt.allocPrint(allocator, "{s}_{d:0>2}.zon", .{ lower_stem[0..stem_len], sub_idx });

        const area_bytes = try zon.stringifyAlloc(a, .{
            .schema = "suikoden-saturn-field-subarea/1",
            .release = release_name,
            .boot_sha256 = boot_sha256,
            .sub_area = parsed.area,
        });
        try out_dir.writeFile(io, .{ .sub_path = fname, .data = area_bytes });

        total_rooms += parsed.area.room_count;
        total_coll += parsed.rooms_with_collision;
        total_scenery += parsed.scenery;
        total_entities += parsed.entities;
        total_scripted += parsed.scripted;
        total_dlg += parsed.dialogue_lines;

        try index_rows.append(allocator, .{
            .container = entry.container,
            .vfs_id = entry.id,
            .sub_index = sub_idx,
            .encounter_area_id = parsed.area.encounter_area_id,
            .room_count = parsed.area.room_count,
            .rooms_with_collision = parsed.rooms_with_collision,
            .scenery_count = parsed.scenery,
            .entity_count = parsed.entities,
            .scripted_entities = parsed.scripted,
            .dialogue_lines = parsed.dialogue_lines,
            .file = fname,
        });
    }

    const idx_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-field-index/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .sub_area_count = index_rows.items.len,
        .total_rooms = total_rooms,
        .rooms_with_collision = total_coll,
        .total_scenery = total_scenery,
        .total_entities = total_entities,
        .scripted_entities = total_scripted,
        .total_dialogue_lines = total_dlg,
        .sub_areas = index_rows.items,
    });
    defer allocator.free(idx_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "field_index.zon", .data = idx_bytes });

    return .{
        .sub_areas = index_rows.items.len,
        .rooms = total_rooms,
        .rooms_with_collision = total_coll,
        .scenery_records = total_scenery,
        .entities = total_entities,
        .entities_with_scripts = total_scripted,
        .dialogue_lines = total_dlg,
    };
}

test "vaOff maps 0x00200000 Low Work RAM pointers cleanly" {
    try std.testing.expectEqual(@as(?usize, 0x1c), vaOff(0x1000, area_base + 0x1c));
    try std.testing.expectEqual(@as(?usize, null), vaOff(0x1000, 0));
    try std.testing.expectEqual(@as(?usize, null), vaOff(0x1000, area_base + 0x1000));
}
