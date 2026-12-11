//! Whole-game Suikoden II area/event registry & universal multi-area compiler.
//!
//! Hardware-verified against `SLUS_009.58`:
//! - Region/Area registry table at `0x800EBA70` (11 regions `010_ARA..110_ARK`,
//!   16-byte area descriptors with default spawn `(x, y)` and BGM ID).
//! - Area `room_scenes` (`hdr+0x00 -> ptr -> 24 B records`):
//!     +0x00 u8 room_idx, +0x08 u8 actor_count, +0x0A u16 event_count,
//!     +0x10 u32 actors_ptr (20 B records, runtime slot = 8 + i),
//!     +0x14 u32 events_ptr (12 B records: u32 trigger, u32 pred_ptr, u32 scr_ptr).
//! - Event VM room warps (`0x0C <room> <hx> <hy>`) and cross-area warps
//!   (`0x0D`/`0x20`/`0x23`) + 41-opcode predicates (`0x00..0x28`, `0xFF` end).
//!
//! Pure compiler module (zero runtime imports; respects
//! `kit/tests/test_runtime_boundaries.py`).

const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const rgba_png = @import("rgba_png.zig");
const s2_area = @import("s2_area.zig");
const s2_kdt2 = @import("s2_kdt2.zig");
const s2_play = @import("s2_play.zig");
const s2_release = @import("s2_release.zig");
const s2_tables = @import("s2_tables.zig");
const s2_text = @import("s2_text.zig");
const zon_fmt = @import("zon_fmt.zig");

const slus_region_table_ram: u32 = 0x800EBA70;
const loader_table_ram: u32 = 0x800EB7E0;

fn exeOffset(exe: []const u8, address: u32, count: usize) ?usize {
    if (exe.len < 2048) return null;
    const load = std.mem.readInt(u32, exe[0x18..0x1c], .little);
    if (address < load) return null;
    const off: usize = 2048 + @as(usize, address - load);
    if (off > exe.len or count > exe.len - off) return null;
    return off;
}

/// 0x80092928 indexes the region's pointer list, then loads the referenced
/// file record. Its length and LBA must match the ISO entry, not just a name.
/// In particular, H's pointer list ends before VH13. Reading five more rows
/// would silently assign VI01..VI05 to VH13..VH17.
pub fn loaderMatchesFile(exe: []const u8, region: u8, area: u8, file: catalog.CatalogEntry) bool {
    if (region >= 11) return false;
    const row = exeOffset(exe, loader_table_ram + 4 * @as(u32, region), 8) orelse return false;
    const ptr = std.mem.readInt(u32, exe[row..][0..4], .little);
    const next_ptr = std.mem.readInt(u32, exe[row + 4 ..][0..4], .little);
    const delta = @as(u32, area) * 4;
    if (next_ptr <= ptr or delta + 4 > next_ptr - ptr) return false;
    const slot = exeOffset(exe, ptr + delta, 4) orelse return false;
    const record = exeOffset(exe, std.mem.readInt(u32, exe[slot..][0..4], .little), 8) orelse return false;
    return file.size == std.mem.readInt(u32, exe[record..][0..4], .little) and
        file.lba == std.mem.readInt(u32, exe[record + 4 ..][0..4], .little);
}

pub const AreaRegistryEntry = struct {
    region: u8,
    area: u8,
    area_id: []const u8,
    disc_path: []const u8,
    default_room: u8 = 0,
    default_x: u16 = 0,
    default_y: u16 = 0,
    bgm_id: u16 = 0,
};

pub const ExtractedActor = struct {
    slot: u8,
    char_id: u16,
    x: i32,
    y: i32,
    facing: u8,
    visible: bool,
};

pub const ExtractedEvent = struct {
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
    /// When the event is a direct room-warp trigger (`pred(0x01, 0x02)` + `scr(0x0C)`),
    /// decoded directly from bytecode so static exits match hardware VM warps 1:1.
    warp_zone: ?WarpZone = null,
    /// When the event is a direct cross-area warp (`pred(0x01, 0x02)` + `scr(0x0D|0x23, 0x05, ...)`).
    cross_warp: ?CrossWarpZone = null,
};

pub const WarpZone = struct {
    min_hx: u8,
    max_hx: u8,
    min_hy: u8,
    max_hy: u8,
    facing: ?u8 = null,
    target_scene: u8,
    spawn_hx: u8,
    spawn_hy: u8,
};

pub const CrossWarpZone = struct {
    min_hx: u8,
    max_hx: u8,
    min_hy: u8,
    max_hy: u8,
    facing: ?u8 = null,
    target_region: u8,
    target_area: u8,
    target_scene: u8,
    spawn_hx: u8,
    spawn_hy: u8,
};

pub const ExtractedScene = struct {
    scene_index: u8,
    room_idx: u8,
    actors: []const ExtractedActor,
    events: []const ExtractedEvent,
};

pub const EventsSweepSummary = struct {
    schema: []const u8 = "suikoden2-events-sweep/1",
    registry_areas: usize,
    areas_swept: usize,
    scenes_total: usize,
    actors_total: usize,
    events_total: usize,
    room_warp_events: usize,
    cross_area_warp_events: usize,
    dialogue_events: usize,
};

fn ramToOff(data: []const u8, base: u32, ram: u32) ?usize {
    if (ram < base) return null;
    const off: usize = ram - base;
    if (off >= data.len) return null;
    return off;
}

fn readU32(data: []const u8, base: u32, ram: u32) ?u32 {
    const off = ramToOff(data, base, ram) orelse return null;
    if (off + 4 > data.len) return null;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn readU16(data: []const u8, base: u32, ram: u32) ?u16 {
    const off = ramToOff(data, base, ram) orelse return null;
    if (off + 2 > data.len) return null;
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn hexAlloc(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const digits = "0123456789abcdef";
    const out = try arena.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0F];
    }
    return out;
}

fn slicePredicate(data: []const u8, off: usize) []const u8 {
    const max_len = @min(data.len - off, 128);
    var pos: usize = 0;
    while (pos < max_len) {
        const op = data[off + pos];
        pos += 1;
        if (op == 0xFF) break;
        const n_args: usize = switch (op) {
            0x00 => 0,
            0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x13, 0x14, 0x15, 0x16, 0x19 => 1,
            0x01, 0x02, 0x03, 0x04, 0x10, 0x12, 0x17, 0x18, 0x1B, 0x1C, 0x1D, 0x1E, 0x21, 0x22, 0x23, 0x26, 0x28 => 2,
            0x0E, 0x0F, 0x24 => 3,
            0x1F, 0x20, 0x27 => 4,
            0x1A, 0x25 => 5,
            else => 0,
        };
        if (pos + n_args > max_len) break;
        pos += n_args;
    }
    return data[off .. off + pos];
}

fn sliceScript(data: []const u8, off: usize, max_end: usize) []const u8 {
    const limit = @min(@min(data.len, max_end), off + 4096);
    if (limit <= off) return &.{ 0xFF, 0xFE };
    // Trim to the LAST `0xFF 0xFE` within `[off, limit)` so inner `0x31..0x32` fork
    // sub-scripts and `0x28/0x29` choice branches stay intact while trailing `0x00`
    // alignment padding before the next script is stripped cleanly.
    var last_end: ?usize = null;
    var pos: usize = off;
    while (pos + 1 < limit) : (pos += 1) {
        if (data[pos] == 0xFF and data[pos + 1] == 0xFE) {
            last_end = pos + 2;
        }
    }
    if (last_end) |end_off| return data[off..end_off];
    return data[off..limit];
}

fn tryDecodeWarpZone(pred: []const u8, scr: []const u8) ?WarpZone {
    // Only recognize unconditional or simple step-on warps: predicate contains
    // 0x01 (X range) + 0x02 (Y range) and optional 0x09 (facing), with no story-flag gates,
    // and script is a direct `0x0C <scene> <hx> <hy> 0xFF 0xFE` room warp.
    if (scr.len < 6 or scr[0] != 0x0C or scr[4] != 0xFF or scr[5] != 0xFE) return null;
    var min_hx: ?u8 = null;
    var max_hx: u8 = 0;
    var min_hy: ?u8 = null;
    var max_hy: u8 = 0;
    var facing: ?u8 = null;
    var pos: usize = 0;
    while (pos < pred.len) {
        const op = pred[pos];
        pos += 1;
        if (op == 0xFF) break;
        switch (op) {
            0x01 => {
                if (pos + 2 > pred.len) return null;
                min_hx = pred[pos];
                max_hx = pred[pos + 1];
                pos += 2;
            },
            0x02 => {
                if (pos + 2 > pred.len) return null;
                min_hy = pred[pos];
                max_hy = pred[pos + 1];
                pos += 2;
            },
            0x09 => {
                if (pos + 1 > pred.len) return null;
                facing = pred[pos];
                pos += 1;
            },
            else => return null,
        }
    }
    if (min_hx == null or min_hy == null) return null;
    return .{
        .min_hx = min_hx.?,
        .max_hx = max_hx,
        .min_hy = min_hy.?,
        .max_hy = max_hy,
        .facing = facing,
        .target_scene = scr[1],
        .spawn_hx = scr[2],
        .spawn_hy = scr[3],
    };
}

fn tryDecodeCrossWarpZone(pred: []const u8, scr: []const u8) ?CrossWarpZone {
    // Recognize unconditional step-on cross-area warps: predicate contains 0x01 + 0x02
    // (and optional 0x09 facing) and script begins with `(0x0D|0x23) 0x05 <reg> <area> <scene> <hx> <hy>`.
    if (scr.len < 7 or (scr[0] != 0x0D and scr[0] != 0x23) or scr[1] != 0x05) return null;
    var min_hx: ?u8 = null;
    var max_hx: u8 = 0;
    var min_hy: ?u8 = null;
    var max_hy: u8 = 0;
    var facing: ?u8 = null;
    var pos: usize = 0;
    while (pos < pred.len) {
        const op = pred[pos];
        pos += 1;
        if (op == 0xFF) break;
        switch (op) {
            0x01 => {
                if (pos + 2 > pred.len) return null;
                min_hx = pred[pos];
                max_hx = pred[pos + 1];
                pos += 2;
            },
            0x02 => {
                if (pos + 2 > pred.len) return null;
                min_hy = pred[pos];
                max_hy = pred[pos + 1];
                pos += 2;
            },
            0x09 => {
                if (pos + 1 > pred.len) return null;
                facing = pred[pos];
                pos += 1;
            },
            else => return null,
        }
    }
    if (min_hx == null or min_hy == null) return null;
    return .{
        .min_hx = min_hx.?,
        .max_hx = max_hx,
        .min_hy = min_hy.?,
        .max_hy = max_hy,
        .facing = facing,
        .target_region = scr[2],
        .target_area = scr[3],
        .target_scene = scr[4],
        .spawn_hx = scr[5],
        .spawn_hy = scr[6],
    };
}

/// Parse the complete 11-region area registry from `SLUS_009.58 @ 0x800EBA70`
/// paired with the disc's `CDROM/0X0_AR*/V*.BIN` files.
pub fn extractSlusAreaRegistry(
    arena: std.mem.Allocator,
    slus_exe: []const u8,
    entries: []const catalog.CatalogEntry,
) ![]const AreaRegistryEntry {
    if (slus_exe.len < 2048 or !std.mem.eql(u8, slus_exe[0..8], "PS-X EXE")) return error.InvalidAreaRegistry;
    const t_addr = std.mem.readInt(u32, slus_exe[0x18..0x1C], .little);
    if (slus_region_table_ram < t_addr) return error.InvalidAreaRegistry;
    const rtbl_off: usize = 2048 + @as(usize, slus_region_table_ram - t_addr);
    if (rtbl_off + 11 * 4 > slus_exe.len) return error.InvalidAreaRegistry;

    var out: std.ArrayList(AreaRegistryEntry) = .empty;
    for (0..11) |reg| {
        const reg_ptr = std.mem.readInt(u32, slus_exe[rtbl_off + reg * 4 ..][0..4], .little);
        if (reg_ptr < t_addr) continue;
        const reg_off: usize = 2048 + @as(usize, reg_ptr - t_addr);
        const letter: u8 = @intCast('A' + reg);
        const dir_prefix = try std.fmt.allocPrint(arena, "CDROM/{d:0>3}_AR{c}/V{c}", .{ (reg + 1) * 10, letter, letter });

        var area_idx: usize = 0;
        while (area_idx < 64) : (area_idx += 1) {
            const path = try std.fmt.allocPrint(arena, "{s}{d:0>2}.BIN", .{ dir_prefix, area_idx + 1 });
            _ = catalog.findEntry(entries, path) catch break;
            const area_id = try std.fmt.allocPrint(arena, "V{c}{d:0>2}", .{ letter, area_idx + 1 });
            const desc_off = reg_off + area_idx * 16;
            var def_x: u16 = 0;
            var def_y: u16 = 0;
            var bgm_id: u16 = 0;
            if (desc_off + 16 <= slus_exe.len) {
                def_x = std.mem.readInt(u16, slus_exe[desc_off + 4 ..][0..2], .little);
                def_y = std.mem.readInt(u16, slus_exe[desc_off + 6 ..][0..2], .little);
                bgm_id = std.mem.readInt(u16, slus_exe[desc_off + 14 ..][0..2], .little);
            }
            try out.append(arena, .{
                .region = @intCast(reg),
                .area = @intCast(area_idx),
                .area_id = area_id,
                .disc_path = path,
                .default_room = 0,
                .default_x = def_x,
                .default_y = def_y,
                .bgm_id = bgm_id,
            });
        }
    }
    return out.toOwnedSlice(arena);
}

/// Extract the original field's physical, two-level dialogue table. Repeat
/// aliased bank slots; never use an area id, a fixed bank count, or a callback
/// pattern to decide which original text exists.
pub fn extractAreaDialogueBanks(arena: std.mem.Allocator, data: []const u8) ![]const []const []const u8 {
    const mapped = try @import("s2_dialogue_source.zig").read(arena, data, try s2_area.detectLoadBase(data));
    const decoded = try arena.alloc([]const []const u8, mapped.len);
    for (mapped, decoded) |bank, *result| {
        const lines = try arena.alloc([]const u8, bank.len);
        for (bank, lines) |source, *line| line.* = if (source) |bytes| try s2_text.decodeAlloc(arena, bytes, .{ .dialogue_controls = true }) else "";
        result.* = lines;
    }
    return decoded;
}

/// Extract all `room_scenes` (actors + events + direct `0x0C` room warp zones)
/// from any `V*.BIN` area overlay using the exact `SLUS_009.58` layout.
pub fn extractAreaScenes(
    arena: std.mem.Allocator,
    data: []const u8,
) ![]const ExtractedScene {
    const base = try s2_area.detectLoadBase(data);
    const hdr_ram = std.mem.readInt(u32, data[0..4], .little);
    const room_count: usize = readU32(data, base, hdr_ram + 4) orelse return &.{};
    const sc_ptr_ptr = readU32(data, base, hdr_ram + 0) orelse return &.{};
    const sc_tbl = readU32(data, base, sc_ptr_ptr) orelse return &.{};

    var scenes: std.ArrayList(ExtractedScene) = .empty;
    var si: usize = 0;
    while (si < @max(room_count, 1) and si < 32) : (si += 1) {
        const sc_ram = sc_tbl + @as(u32, @intCast(si * 24));
        const sc_off = ramToOff(data, base, sc_ram) orelse break;
        if (sc_off + 24 > data.len) break;
        const room_idx = data[sc_off + 0];
        if (room_idx >= room_count) break;
        const n_act: usize = data[sc_off + 8];
        const n_ev: usize = readU16(data, base, sc_ram + 10) orelse 0;
        const act_ram = readU32(data, base, sc_ram + 16) orelse 0;
        const ev_ram = readU32(data, base, sc_ram + 20) orelse 0;

        var actors: std.ArrayList(ExtractedActor) = .empty;
        if (act_ram >= base and n_act > 0) {
            const clamped_act = @min(n_act, 56);
            for (0..clamped_act) |ai| {
                const ao = ramToOff(data, base, act_ram + @as(u32, @intCast(ai * 20))) orelse break;
                if (ao + 20 > data.len) break;
                const vis = data[ao + 1] != 0;
                const cid = std.mem.readInt(u16, data[ao + 6 ..][0..2], .little);
                const dir = data[ao + 8] & 3;
                const hx = std.mem.readInt(u16, data[ao + 12 ..][0..2], .little);
                const hy = std.mem.readInt(u16, data[ao + 14 ..][0..2], .little);
                try actors.append(arena, .{
                    .slot = @intCast(8 + ai),
                    .char_id = cid,
                    .x = @as(i32, hx) * 8,
                    .y = @as(i32, hy) * 8,
                    .facing = dir,
                    .visible = vis,
                });
            }
        }

        var events: std.ArrayList(ExtractedEvent) = .empty;
        if (ev_ram >= base and n_ev > 0) {
            const clamped_ev = @min(n_ev, 256);
            // Collect all valid script offsets in this scene so each script's exact upper bound
            // is the next script's start offset (preserving `0x31..0x32` forks and `0x28` choices).
            var sp_offs: [256]usize = undefined;
            var sp_count: usize = 0;
            for (0..clamped_ev) |ei| {
                const eo = ramToOff(data, base, ev_ram + @as(u32, @intCast(ei * 12))) orelse break;
                if (eo + 12 > data.len) break;
                const sp = std.mem.readInt(u32, data[eo + 8 ..][0..4], .little);
                if (ramToOff(data, base, sp)) |so| {
                    sp_offs[sp_count] = so;
                    sp_count += 1;
                }
            }
            for (0..clamped_ev) |ei| {
                const eo = ramToOff(data, base, ev_ram + @as(u32, @intCast(ei * 12))) orelse break;
                if (eo + 12 > data.len) break;
                const trig = data[eo];
                const pp = std.mem.readInt(u32, data[eo + 4 ..][0..4], .little);
                const sp = std.mem.readInt(u32, data[eo + 8 ..][0..4], .little);
                const pred_bytes: []const u8 = if (ramToOff(data, base, pp)) |po| slicePredicate(data, po) else &.{0xFF};
                const scr_bytes: []const u8 = if (ramToOff(data, base, sp)) |so| blk: {
                    var next_so: usize = data.len;
                    for (sp_offs[0..sp_count]) |other| {
                        if (other > so and other < next_so) next_so = other;
                    }
                    break :blk sliceScript(data, so, next_so);
                } else &.{ 0xFF, 0xFE };
                try events.append(arena, .{
                    .trigger_mask = trig,
                    .predicate_hex = try hexAlloc(arena, pred_bytes),
                    .script_hex = try hexAlloc(arena, scr_bytes),
                    .warp_zone = tryDecodeWarpZone(pred_bytes, scr_bytes),
                    .cross_warp = tryDecodeCrossWarpZone(pred_bytes, scr_bytes),
                });
            }
        }

        try scenes.append(arena, .{
            .scene_index = @intCast(si),
            .room_idx = room_idx,
            .actors = try actors.toOwnedSlice(arena),
            .events = try events.toOwnedSlice(arena),
        });
    }
    return scenes.toOwnedSlice(arena);
}

/// Sweep EVERY `V*.BIN` area in the `SLUS_009.58` registry across all 11
/// regions, validating every scene, actor, predicate, and Event VM stream.
pub fn sweepAllAreaEvents(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: ?std.Io.Dir,
) !EventsSweepSummary {
    var reg_arena = std.heap.ArenaAllocator.init(gpa);
    defer reg_arena.deinit();
    const ra = reg_arena.allocator();

    const slus_entry = try catalog.findEntry(entries, "SLUS_009.58");
    const slus_bytes = try image.extract(io, ra, slus_entry.lba, slus_entry.size);
    const registry = try extractSlusAreaRegistry(ra, slus_bytes, entries);

    var areas_swept: usize = 0;
    var scenes_total: usize = 0;
    var actors_total: usize = 0;
    var events_total: usize = 0;
    var room_warps: usize = 0;
    var cross_warps: usize = 0;
    var dialogue_events: usize = 0;

    for (registry) |area| {
        const entry = catalog.findEntry(entries, area.disc_path) catch continue;
        var a_arena = std.heap.ArenaAllocator.init(gpa);
        defer a_arena.deinit();
        const a = a_arena.allocator();
        const bytes = try image.extract(io, a, entry.lba, entry.size);
        const scenes = try extractAreaScenes(a, bytes);
        areas_swept += 1;
        scenes_total += scenes.len;
        for (scenes) |sc| {
            actors_total += sc.actors.len;
            events_total += sc.events.len;
            for (sc.events) |ev| {
                if (ev.warp_zone != null) room_warps += 1;
                if (ev.script_hex.len >= 2) {
                    const op0 = std.fmt.parseInt(u8, ev.script_hex[0..2], 16) catch 0xFF;
                    if (op0 == 0x0D or op0 == 0x20 or op0 == 0x23) cross_warps += 1;
                    if (op0 == 0x17 or op0 == 0x18 or op0 == 0x19 or op0 == 0x1A) dialogue_events += 1;
                }
            }
        }
    }

    const summary = EventsSweepSummary{
        .registry_areas = registry.len,
        .areas_swept = areas_swept,
        .scenes_total = scenes_total,
        .actors_total = actors_total,
        .events_total = events_total,
        .room_warp_events = room_warps,
        .cross_area_warp_events = cross_warps,
        .dialogue_events = dialogue_events,
    };
    if (out_dir) |dir| {
        const zon = try zon_fmt.stringifyAlloc(ra, summary);
        try dir.writeFile(io, .{ .sub_path = "events_sweep.zon", .data = zon });
    }
    return summary;
}

test "tryDecodeWarpZone recognizes VA01 tent doorway 0x0C warps and ignores story-gated scripts" {
    const pred = [_]u8{ 0x01, 0x2C, 0x2C, 0x02, 0x52, 0x53, 0x09, 0x01, 0xFF };
    const scr = [_]u8{ 0x0C, 0x01, 0x13, 0x1D, 0xFF, 0xFE };
    const wz = tryDecodeWarpZone(&pred, &scr).?;
    try std.testing.expectEqual(@as(u8, 0x2C), wz.min_hx);
    try std.testing.expectEqual(@as(u8, 0x52), wz.min_hy);
    try std.testing.expectEqual(@as(u8, 0x53), wz.max_hy);
    try std.testing.expectEqual(@as(?u8, 1), wz.facing);
    try std.testing.expectEqual(@as(u8, 1), wz.target_scene);
    try std.testing.expectEqual(@as(u8, 0x13), wz.spawn_hx);
    try std.testing.expectEqual(@as(u8, 0x1D), wz.spawn_hy);

    const gated_pred = [_]u8{ 0x03, 0x00, 0x02, 0x01, 0x0F, 0x17, 0x02, 0x20, 0x21, 0xFF };
    try std.testing.expect(tryDecodeWarpZone(&gated_pred, &scr) == null);

    const xscr = [_]u8{ 0x0D, 0x05, 0x00, 0x04, 0x00, 0x18, 0x22, 0xFF, 0xFE };
    const xwz = tryDecodeCrossWarpZone(&pred, &xscr).?;
    try std.testing.expectEqual(@as(u8, 0), xwz.target_region);
    try std.testing.expectEqual(@as(u8, 4), xwz.target_area);
    try std.testing.expectEqual(@as(u8, 0), xwz.target_scene);
    try std.testing.expectEqual(@as(u8, 0x18), xwz.spawn_hx);
    try std.testing.expectEqual(@as(u8, 0x22), xwz.spawn_hy);
}

test "SLUS loader slot requires the correct region bounds, LBA and length" {
    var exe: [8192]u8 = @splat(0);
    const load: u32 = 0x800EB000;
    const list = load + 0x100;
    const file = load + 0x200;
    std.mem.writeInt(u32, exe[0x18..0x1c], load, .little);
    const writes = [_][2]u32{ .{ loader_table_ram, list }, .{ loader_table_ram + 4, list + 4 }, .{ list, file }, .{ list + 4, file }, .{ file, 123 }, .{ file + 4, 999 } };
    for (writes) |pair| {
        const off = exeOffset(&exe, pair[0], 4) orelse return error.TestUnexpectedResult;
        std.mem.writeInt(u32, exe[off..][0..4], pair[1], .little);
    }
    const entry = catalog.CatalogEntry{ .path = "a", .lba = 999, .size = 123 };
    try std.testing.expect(loaderMatchesFile(&exe, 0, 0, entry));
    // Even though the next region's file pointer happens to match!
    try std.testing.expect(!loaderMatchesFile(&exe, 0, 1, entry));
    try std.testing.expect(!loaderMatchesFile(&exe, 0, 0, .{ .path = "a", .lba = 998, .size = 123 }));
    try std.testing.expect(!loaderMatchesFile(&exe, 0, 0, .{ .path = "a", .lba = 999, .size = 124 }));
}
