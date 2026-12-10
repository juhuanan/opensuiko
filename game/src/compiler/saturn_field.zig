//! Standalone Sega Saturn Field Rooms, Entities, Dialogue & Event Bytecode
//! extractor (`MURA_*1.BIN` across all 89 sub-areas and 1,148 rooms, including
//! Saturn-exclusive Area `N`).
//!
//! Hardware-proven container layout (load base `0x00200000`, structural twin of
//! PS1 `VA*.BIN`):
//!   - Header (32 B):
//!       [0] room_count (u32 BE)
//!       [1] room_ptrs_va (0x0020001C)
//!       [2] room_event_table_va (array of 16 B room descriptors)
//!       [3] callbacks_va
//!       [4] cast_table_va
//!       [5] dialogue_pool_va
//!       [6] encounter_area_id (i32 BE, -1 = no random encounters)
//!   - Each 16 B room event descriptor:
//!       [0..4]  entities_va (array of 24 B entity records)
//!       [4]     entity_count (u8)
//!       [8..10] bgm_selector / room flags
//!       [12..16] dialogue_ptr_table_va
//!   - Each 24 B entity record (identical to PS1 `VA*.BIN`!):
//!       [0..2]  x (u16 BE)
//!       [2..4]  y (u16 BE)
//!       [4..6]  sprite_id (u16 BE)
//!       [6..8]  flags (u16 BE)
//!       [12..16] step_script_va  (exact PS1 field VM opcodes!)
//!       [16..20] init_script_va
//!       [20..24] talk_script_va
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("zon_fmt.zig");

pub const area_base: u32 = 0x00200000;

fn vaOff(len: usize, va: u32) ?usize {
    if (va < area_base) return null;
    const off: usize = @intCast(va - area_base);
    if (off >= len) return null;
    return off;
}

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
    entity_count: u8,
    dialogue_table_off: ?u32,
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
    entities: usize,
    entities_with_scripts: usize,
};

pub fn parseSubArea(
    allocator: std.mem.Allocator,
    container: []const u8,
    vfs_id: u16,
    sub_index: u16,
    buf: []const u8,
) !struct { area: FieldSubArea, entities: usize, scripted: usize } {
    if (buf.len < 32) return error.FieldSubAreaTooShort;
    const room_count = std.mem.readInt(u32, buf[0..4], .big);
    const room_ptrs_va = std.mem.readInt(u32, buf[4..8], .big);
    const ev_tbl_va = std.mem.readInt(u32, buf[8..12], .big);
    const enc_id = std.mem.readInt(i32, buf[24..28], .big);

    const rptrs_off = vaOff(buf.len, room_ptrs_va);
    const ev_off_opt = vaOff(buf.len, ev_tbl_va);

    const rooms = try allocator.alloc(FieldRoom, room_count);
    var total_ent: usize = 0;
    var scripted_ent: usize = 0;

    for (0..room_count) |ri| {
        var rw: u16 = 0;
        var rh: u16 = 0;
        if (rptrs_off) |rp| {
            if (rp + (ri + 1) * 4 <= buf.len) {
                const r_va = std.mem.readInt(u32, buf[rp + ri * 4 ..][0..4], .big);
                if (vaOff(buf.len, r_va)) |ro| {
                    if (ro + 4 <= buf.len) {
                        rw = std.mem.readInt(u16, buf[ro..][0..2], .big);
                        rh = std.mem.readInt(u16, buf[ro + 2 ..][0..2], .big);
                    }
                }
            }
        }

        var bgm_hi: u8 = 0;
        var bgm_lo: u8 = 0;
        var ent_cnt: u8 = 0;
        var dlg_off: ?u32 = null;
        var ents: []FieldEntity = &.{};

        if (ev_off_opt) |ev_off| {
            if (ev_off + (ri + 1) * 16 <= buf.len) {
                const rec = buf[ev_off + ri * 16 ..][0..16];
                const ent_va = std.mem.readInt(u32, rec[0..4], .big);
                ent_cnt = rec[4];
                bgm_hi = rec[8];
                bgm_lo = rec[9];
                const dlg_va = std.mem.readInt(u32, rec[12..16], .big);
                if (vaOff(buf.len, dlg_va)) |do| dlg_off = @intCast(do);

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
            .entity_count = ent_cnt,
            .dialogue_table_off = dlg_off,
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
        .entities = total_ent,
        .scripted = scripted_ent,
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
        entity_count: usize,
        scripted_entities: usize,
        file: []const u8,
    };
    var index_rows: std.ArrayList(IndexRow) = .empty;
    var sub_counts = std.StringHashMap(u16).init(allocator);
    defer sub_counts.deinit();

    var total_rooms: usize = 0;
    var total_entities: usize = 0;
    var total_scripted: usize = 0;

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

        // Filename: e.g. `mura_a1_09.zon`
        const stem_len = entry.container.len - 4; // strip ".BIN"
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
        total_entities += parsed.entities;
        total_scripted += parsed.scripted;

        try index_rows.append(allocator, .{
            .container = entry.container,
            .vfs_id = entry.id,
            .sub_index = sub_idx,
            .encounter_area_id = parsed.area.encounter_area_id,
            .room_count = parsed.area.room_count,
            .entity_count = parsed.entities,
            .scripted_entities = parsed.scripted,
            .file = fname,
        });
    }

    const idx_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-field-index/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .sub_area_count = index_rows.items.len,
        .total_rooms = total_rooms,
        .total_entities = total_entities,
        .scripted_entities = total_scripted,
        .sub_areas = index_rows.items,
    });
    defer allocator.free(idx_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "field_index.zon", .data = idx_bytes });

    return .{
        .sub_areas = index_rows.items.len,
        .rooms = total_rooms,
        .entities = total_entities,
        .entities_with_scripts = total_scripted,
    };
}

test "vaOff maps 0x00200000 Low Work RAM pointers cleanly" {
    try std.testing.expectEqual(@as(?usize, 0x1c), vaOff(0x1000, area_base + 0x1c));
    try std.testing.expectEqual(@as(?usize, null), vaOff(0x1000, 0));
    try std.testing.expectEqual(@as(?usize, null), vaOff(0x1000, area_base + 0x1000));
}
