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
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_area = @import("s2_area.zig");
const s2_kdt2 = @import("s2_kdt2.zig");
const s2_play = @import("s2_play.zig");
const s2_release = @import("s2_release.zig");
const s2_tables = @import("s2_tables.zig");
const s2_text = @import("s2_text.zig");
const zon_fmt = @import("compiler_shared").zon_fmt;

const slus_region_table_ram: u32 = 0x800EBA70;
const loader_table_ram: u32 = 0x800EB7E0;
pub const world_region: u8 = 12;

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
    return loaderMatchesFileAt(exe, loader_table_ram, region, area, file);
}

pub fn loaderMatchesFileAt(exe: []const u8, table_ram: u32, region: u8, area: u8, file: catalog.CatalogEntry) bool {
    if (region >= 11 and (region != world_region or area >= 11)) return false;
    const row = exeOffset(exe, table_ram + 4 * @as(u32, region), 8) orelse return false;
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

pub const ActorMotionSeed = struct {
    kind: u8,
    speed: u8,
    facing: ?u8 = null,
    /// Original ordinary type-1 row+8 (live +14). Null for unknown/nonordinary
    /// rows, including initial activation bytes outside the simple 0/1 domain.
    direct_flags: ?u16 = null,
};

pub const ExtractedActor = struct {
    slot: u8,
    char_id: u16,
    x: i32,
    y: i32,
    facing: u8,
    visible: bool,
    native_motion: ?ActorMotionSeed = null,
};

pub const ExtractedEvent = struct {
    source_index: u16,
    source_offset: usize,
    predicate_offset: usize,
    script_offset: usize,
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
    source_offset: usize,
    declared_scene_count: u8,
    scene_index: u8,
    room_idx: u8,
    /// Original field logical descriptor +2 (80093B14). World is a
    /// different ABI even when its physical descriptor also has 24 bytes.
    encounter_gate: ?u16 = null,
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

fn hexAlloc(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const digits = "0123456789abcdef";
    const out = try arena.alloc(u8, bytes.len * 2);
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 0x0F];
    }
    return out;
}

// The source predicate table has 41 handlers (8006BAC0). P11 is
// unconditionally false; there is no success cursor to infer a width from.
fn slicePredicate(extent: []const u8) ![]const u8 {
    var cursor: usize = 0;
    while (cursor < extent.len) {
        const op = extent[cursor];
        cursor += 1;
        if (op == 0xFF) return extent[0..cursor];
        const n = switch (@import("s2_field_isa").width.predicate(extent[cursor - 1 ..])) {
            .exact => |size| size,
            .truncated => return error.TruncatedFieldPredicate,
            else => return error.UnboundFieldPredicateWidth,
        };
        cursor += n;
    }
    return error.UnterminatedFieldPredicate;
}

// This is opaque source transport, not instruction decoding. Preserve the
// last end-marker in this descriptor's object bounds: early FF FE pairs
// can close a fork child or an alternative, not the entire parent script.
fn sliceScript(extent: []const u8) ![]const u8 {
    const end = std.mem.lastIndexOf(u8, extent, &.{ 0xFF, 0xFE }) orelse return error.UnterminatedFieldScript;
    return extent[0 .. end + 2];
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
    return extractAreaRegistryForProfile(arena, slus_exe, entries, &s2_release.north_america_1_0_profile);
}

pub fn extractAreaRegistryForProfile(
    arena: std.mem.Allocator,
    slus_exe: []const u8,
    entries: []const catalog.CatalogEntry,
    profile: *const s2_release.Profile,
) ![]const AreaRegistryEntry {
    if (slus_exe.len < 2048 or !std.mem.eql(u8, slus_exe[0..8], "PS-X EXE")) return error.InvalidAreaRegistry;
    const t_addr = std.mem.readInt(u32, slus_exe[0x18..0x1C], .little);
    if (profile.area_table_ram < t_addr) return error.InvalidAreaRegistry;
    const rtbl_off: usize = 2048 + @as(usize, profile.area_table_ram - t_addr);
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
            const file = catalog.findEntry(entries, path) catch break;
            const area_id = try std.fmt.allocPrint(arena, "V{c}{d:0>2}", .{ letter, area_idx + 1 });
            const desc_off = reg_off + area_idx * 16;
            var def_room: u8 = 0;
            var def_x: u16 = 0;
            var def_y: u16 = 0;
            var bgm_id: u16 = 0;
            // A20/FA (8009EFEC..F028) reads the logical scene byte, not its
            // graphics selector, from +3 of a registered 16-byte default row.
            if (desc_off + 16 <= slus_exe.len and loaderMatchesFileAt(slus_exe, profile.loader_table_ram, @intCast(reg), @intCast(area_idx), file)) {
                def_room = slus_exe[desc_off + 3];
                def_x = std.mem.readInt(u16, slus_exe[desc_off + 4 ..][0..2], .little);
                def_y = std.mem.readInt(u16, slus_exe[desc_off + 6 ..][0..2], .little);
                bgm_id = std.mem.readInt(u16, slus_exe[desc_off + 14 ..][0..2], .little);
            }
            try out.append(arena, .{
                .region = @intCast(reg),
                .area = @intCast(area_idx),
                .area_id = area_id,
                .disc_path = path,
                .default_room = def_room,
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
    return extractAreaDialogueBanksWithEncoding(arena, data, .english);
}

pub fn extractAreaDialogueBanksWithEncoding(arena: std.mem.Allocator, data: []const u8, encoding: s2_text.Encoding) ![]const []const []const u8 {
    const mapped = try @import("s2_dialogue_source.zig").readWithEncoding(arena, data, try s2_area.detectLoadBase(data), encoding == .japanese);
    const decoded = try arena.alloc([]const []const u8, mapped.len);
    for (mapped, decoded) |bank, *result| {
        const lines = try arena.alloc([]const u8, bank.len);
        for (bank, lines) |source, *line| line.* = if (source) |bytes| try s2_text.decodeAlloc(arena, bytes, .{ .dialogue_controls = true, .encoding = encoding }) else "";
        result.* = lines;
    }
    return decoded;
}

/// Extract all `room_scenes` (actors + events + direct `0x0C` room warp zones)
/// from any `V*.BIN` area overlay using the exact `SLUS_009.58` layout.
pub fn extractAreaScenes(arena: std.mem.Allocator, data: []const u8) ![]const ExtractedScene {
    return extractScenes(arena, data, try s2_area.detectLoadBase(data), false, true);
}

/// WA..WK use the same overlay layout except the relocated compact WF.
pub fn extractWorldScenes(arena: std.mem.Allocator, data: []const u8) ![]const ExtractedScene {
    if (s2_area.detectLoadBase(data)) |base| {
        return extractScenes(arena, data, base, false, false);
    } else |_| {
        return extractScenes(arena, data, 0x80179800, true, false);
    }
}

const Extent = struct {
    start: usize,
    end: usize,

    fn contains(self: Extent, offset: usize) bool {
        return offset >= self.start and offset < self.end;
    }
};

fn offWord(data: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn sceneExtent(data: []const u8, base: u32, ram: u32, count: usize, width: usize) !?Extent {
    if (count == 0) return null;
    const start = ramToOff(data, base, ram) orelse return error.InvalidFieldTable;
    if (count > (data.len - start) / width) return error.InvalidFieldTable;
    return .{ .start = start, .end = start + count * width };
}

fn addProtected(areas: *std.ArrayList(Extent), arena: std.mem.Allocator, item: Extent) !void {
    for (areas.items) |old| {
        if (@max(old.start, item.start) < @min(old.end, item.end)) return error.OverlappingFieldTables;
    }
    try areas.append(arena, item);
}

fn streamStart(data: []const u8, base: u32, ram: u32, protected: []const Extent) !usize {
    const off = ramToOff(data, base, ram) orelse return error.InvalidFieldStreamPointer;
    for (protected) |span| if (span.contains(off)) return error.InvalidFieldStreamPointer;
    return off;
}

fn nextObject(bounds: []const StreamMark, start: usize) usize {
    var lo: usize = 0;
    var hi: usize = bounds.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (bounds[mid].offset <= start) lo = mid + 1 else hi = mid;
    }
    // data.len is always a member and start is strictly inside data.
    return bounds[lo].offset;
}

fn extractScenes(arena: std.mem.Allocator, data: []const u8, base: u32, compact: bool, field: bool) ![]const ExtractedScene {
    if (data.len < 4) return error.InvalidFieldSceneHeader;
    const header = ramToOff(data, base, offWord(data, 0)) orelse return error.InvalidFieldSceneHeader;
    if (data.len - header < 12) return error.InvalidFieldSceneHeader;
    const declared = offWord(data, header + 4);
    if (declared > 64) return error.InvalidFieldSceneHeader;
    const pair = ramToOff(data, base, offWord(data, header)) orelse return error.InvalidFieldSceneHeader;
    if (data.len - pair < 4) return error.InvalidFieldSceneHeader;
    const table = ramToOff(data, base, offWord(data, pair)) orelse return error.InvalidFieldSceneHeader;
    const stride: usize = if (compact) 20 else 24;
    if (table > pair or (pair - table) % stride != 0) return error.InvalidFieldSceneHeader;
    if (compact and (declared != 1 or pair - table != stride)) return error.InvalidFieldSceneHeader;
    // VJ14 has two nominal slots but only one physical descriptor before
    // the pointer pair. Preserve that distinction; never read a phantom row.
    const count = @min(@as(usize, declared), (pair - table) / stride);
    if (count == 0) {
        if (declared != 0 or pair != table) return error.InvalidFieldSceneHeader;
        return &.{};
    }

    const Row = struct {
        start: usize,
        actors: ?Extent,
        events: ?Extent,
    };
    var rows: [64]Row = undefined;
    var protected: std.ArrayList(Extent) = .empty;
    defer protected.deinit(arena);
    try addProtected(&protected, arena, .{ .start = 0, .end = 4 });
    try addProtected(&protected, arena, .{ .start = header, .end = header + 12 });
    try addProtected(&protected, arena, .{ .start = table, .end = pair + 4 });
    for (rows[0..count], 0..) |*row, si| {
        const sc = table + si * stride;
        const actor_count = if (compact) 0 else data[sc + 8];
        const event_count = std.mem.readInt(u16, data[sc + (if (compact) @as(usize, 8) else 10) ..][0..2], .little);
        const actor_ram = if (compact) 0 else offWord(data, sc + 16);
        const actor_table = try sceneExtent(data, base, actor_ram, actor_count, 20);
        const event_table = try sceneExtent(data, base, offWord(data, sc + stride - 4), event_count, 12);
        if (compact and (event_table == null or event_table.?.end != sc)) return error.InvalidFieldTable;
        if (actor_table) |span| try addProtected(&protected, arena, span);
        if (event_table) |span| try addProtected(&protected, arena, span);
        row.* = .{ .start = sc, .actors = actor_table, .events = event_table };
    }

    // The streams are packed across logical scenes. In particular, the
    // last action script of a scene is often immediately followed by the
    // first script of the next scene, well before the first event table.
    // Collect every physical PP/SP and structural fence before trimming any.
    var marks: std.ArrayList(StreamMark) = .empty;
    defer marks.deinit(arena);
    try marks.append(arena, .{ .offset = data.len, .kind = .fence });
    for (protected.items) |span| try marks.append(arena, .{ .offset = span.start, .kind = .fence });
    for (rows[0..count]) |row| {
        const span = row.events orelse continue;
        var eo = span.start;
        while (eo < span.end) : (eo += 12) {
            if (offWord(data, eo) > 0xFF) return error.InvalidFieldTriggerWord;
            const po = try streamStart(data, base, offWord(data, eo + 4), protected.items);
            const so = try streamStart(data, base, offWord(data, eo + 8), protected.items);
            try marks.append(arena, .{ .offset = po, .kind = .predicate });
            try marks.append(arena, .{ .offset = so, .kind = .script });
        }
    }
    std.mem.sort(StreamMark, marks.items, {}, StreamMark.lessThan);
    for (marks.items[1..], marks.items[0 .. marks.items.len - 1]) |mark, prev| {
        if (mark.offset == prev.offset and mark.kind != prev.kind) return error.OverlappingFieldStreams;
    }

    const scenes = try arena.alloc(ExtractedScene, count);
    for (rows[0..count], scenes, 0..) |row, *scene, si| {
        var actors: std.ArrayList(ExtractedActor) = .empty;
        if (row.actors) |span| {
            // Preserve the existing actor interpretation in this source
            // transport change; neither actor count nor graphics selects events.
            const limit = @min((span.end - span.start) / 20, 56);
            for (0..limit) |ai| {
                const ao = span.start + ai * 20;
                try actors.append(arena, .{
                    .slot = @intCast(8 + ai),
                    .char_id = std.mem.readInt(u16, data[ao + 6 ..][0..2], .little),
                    .x = @as(i32, std.mem.readInt(u16, data[ao + 12 ..][0..2], .little)) * 8,
                    .y = @as(i32, std.mem.readInt(u16, data[ao + 14 ..][0..2], .little)) * 8,
                    .facing = data[ao + 8] & 3,
                    .visible = data[ao + 1] != 0,
                    // Resident field actor constructor copies source kind and speed from this 20-byte descriptor.
                    .native_motion = .{
                        .kind = data[ao],
                        .speed = data[ao + 2],
                        .direct_flags = if (field and data[ao] == 1 and data[ao + 1] <= 1) std.mem.readInt(u16, data[ao + 8 ..][0..2], .little) else null,
                        .facing = if (data[ao] == 1 and data[ao + 4] < 4) data[ao + 4] else null,
                    },
                });
            }
        }
        const events: []const ExtractedEvent = if (row.events) |span| try readSceneEvents(arena, data, base, span, marks.items) else &.{};
        scene.* = .{
            .source_offset = row.start,
            .declared_scene_count = @intCast(declared),
            .scene_index = @intCast(si),
            .room_idx = data[row.start],
            .encounter_gate = if (field) std.mem.readInt(u16, data[row.start + 2 ..][0..2], .little) else null,
            .actors = try actors.toOwnedSlice(arena),
            .events = events,
        };
    }
    return scenes;
}

const StreamMark = struct {
    offset: usize,
    kind: enum { fence, predicate, script },

    fn lessThan(_: void, a: StreamMark, b: StreamMark) bool {
        return a.offset < b.offset;
    }
};

fn readSceneEvents(arena: std.mem.Allocator, data: []const u8, base: u32, table: Extent, bounds: []const StreamMark) ![]const ExtractedEvent {
    const count = (table.end - table.start) / 12;
    const events = try arena.alloc(ExtractedEvent, count);
    for (events, 0..) |*ev, i| {
        const eo = table.start + i * 12;
        // All three words were validated in the first pass.
        const trigger: u8 = @intCast(offWord(data, eo));
        const po: usize = offWord(data, eo + 4) - base;
        const so: usize = offWord(data, eo + 8) - base;
        const pred = try slicePredicate(data[po..nextObject(bounds, po)]);
        const script = try sliceScript(data[so..nextObject(bounds, so)]);
        ev.* = .{
            .source_index = @intCast(i),
            .source_offset = table.start + i * 12,
            .predicate_offset = po,
            .script_offset = so,
            .trigger_mask = trigger,
            .predicate_hex = try hexAlloc(arena, pred),
            .script_hex = try hexAlloc(arena, script),
            .warp_zone = if (trigger == 1 and script.len == 6) tryDecodeWarpZone(pred, script) else null,
            .cross_warp = if (trigger == 1 and script.len == 9 and script[7] == 0xFF and script[8] == 0xFE) tryDecodeCrossWarpZone(pred, script) else null,
        };
    }
    return events;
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
    return sweepAllAreaEventsForProfile(io, gpa, image, entries, &s2_release.north_america_1_0_profile, out_dir);
}

pub fn sweepAllAreaEventsForProfile(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    profile: *const s2_release.Profile,
    out_dir: ?std.Io.Dir,
) !EventsSweepSummary {
    var reg_arena = std.heap.ArenaAllocator.init(gpa);
    defer reg_arena.deinit();
    const ra = reg_arena.allocator();

    const slus_entry = try catalog.findEntry(entries, profile.boot_path);
    const slus_bytes = try image.extract(io, ra, slus_entry.lba, slus_entry.size);
    const registry = try extractAreaRegistryForProfile(ra, slus_bytes, entries, profile);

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
    const writes = [_][2]u32{ .{ loader_table_ram, list }, .{ loader_table_ram + 4, list + 4 }, .{ list, file }, .{ list + 4, file }, .{ file, 123 }, .{ file + 4, 999 }, .{ loader_table_ram + 48, list }, .{ loader_table_ram + 52, list + 48 } };
    for (writes) |pair| {
        const off = exeOffset(&exe, pair[0], 4) orelse return error.TestUnexpectedResult;
        std.mem.writeInt(u32, exe[off..][0..4], pair[1], .little);
    }
    const entry = catalog.CatalogEntry{ .path = "a", .lba = 999, .size = 123 };
    try std.testing.expect(loaderMatchesFile(&exe, 0, 0, entry));
    try std.testing.expect(loaderMatchesFile(&exe, world_region, 0, entry));
    try std.testing.expect(!loaderMatchesFile(&exe, world_region, 0, .{ .path = "a", .lba = 998, .size = 123 }));
    try std.testing.expect(!loaderMatchesFile(&exe, world_region, 11, entry));
    try std.testing.expect(!loaderMatchesFile(&exe, 11, 0, entry));
    // Even though the next region's file pointer happens to match!
    try std.testing.expect(!loaderMatchesFile(&exe, 0, 1, entry));
    try std.testing.expect(!loaderMatchesFile(&exe, 0, 0, .{ .path = "a", .lba = 998, .size = 123 }));
    try std.testing.expect(!loaderMatchesFile(&exe, 0, 0, .{ .path = "a", .lba = 999, .size = 124 }));
}

const SourceReaderFixture = struct {
    fn word(data: []u8, off: usize, value: u32) void {
        std.mem.writeInt(u32, data[off..][0..4], value, .little);
    }

    fn descriptor(data: []u8, off: usize, table: u32, graphics: u8, compact: bool) void {
        data[off] = graphics;
        data[off + (if (compact) @as(usize, 8) else 10)] = 1;
        word(data, off + (if (compact) @as(usize, 16) else 20), table);
    }

    fn event(data: []u8, off: usize, pred: u32, script: u32) void {
        word(data, off, 1);
        word(data, off + 4, pred);
        word(data, off + 8, script);
    }
};

test "native room events retain independent logical descriptors and long opaque scripts" {
    const f = SourceReaderFixture;
    var buf: [4800]u8 = @splat(0);
    const base: u32 = 0x8015dc50;
    f.word(&buf, 0, base + 12);
    f.word(&buf, 12, base + 80);
    f.word(&buf, 16, 2);
    f.word(&buf, 80, base + 32);
    f.descriptor(&buf, 32, base + 84, 200, false);
    f.descriptor(&buf, 56, base + 96, 200, false);
    // Same visual map, different logical descriptor gates (little endian).
    std.mem.writeInt(u16, buf[34..36], 0x4321, .little);
    std.mem.writeInt(u16, buf[58..60], 0, .little);
    f.event(&buf, 84, base + 108, base + 118);
    f.event(&buf, 96, base + 112, base + 4700);
    buf[32 + 8] = 1; // one authored resident, independent of event count
    f.word(&buf, 32 + 16, base + 4750);
    buf[4750] = 1;
    buf[4750 + 1] = 0; // visibility is not the native actor kind
    buf[4750 + 2] = 6;
    std.mem.writeInt(u16, buf[4758..4760], 0x1234, .little);
    buf[4750 + 4] = 3; // true native prior, distinct from legacy presentation facing
    @memcpy(buf[108..112], &[_]u8{ 0x27, 2, 8, 3 });
    buf[112] = 0xFF;
    // The first predicate is in this descriptor's own stream extent. Move
    // the other predicate so it can't own the first's FF marker.
    f.word(&buf, 100, base + 113);
    buf[113] = 0xFF;
    @memcpy(buf[118..122], &[_]u8{ 0x31, 1, 0xFF, 0xFE });
    @memcpy(buf[4698..4702], &[_]u8{ 0xFF, 0xFE, 0xFF, 0xFE });
    // A per-scene fence would include the second event's terminator.
    // The global source-directory fence at 4700 prevents that spill.
    var allocator = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer allocator.deinit();
    const a = allocator.allocator();
    const scenes = try extractAreaScenes(a, &buf);
    try std.testing.expectEqual(@as(usize, 2), scenes.len);
    try std.testing.expectEqual(@as(u8, 200), scenes[0].room_idx);
    try std.testing.expectEqual(@as(u8, 8), scenes[0].actors[0].slot);
    try std.testing.expect(!scenes[0].actors[0].visible);
    try std.testing.expectEqual(ActorMotionSeed{ .kind = 1, .speed = 6, .facing = 3, .direct_flags = 0x1234 }, scenes[0].actors[0].native_motion.?);
    try std.testing.expectEqual(scenes[0].room_idx, scenes[1].room_idx);
    try std.testing.expectEqual(@as(?u16, 0x4321), scenes[0].encounter_gate);
    try std.testing.expectEqual(@as(?u16, 0), scenes[1].encounter_gate);
    const worlds = try extractWorldScenes(a, &buf); // ordinary world stride, not WF
    try std.testing.expect(worlds[0].encounter_gate == null and worlds[1].encounter_gate == null);
    try std.testing.expectEqual(@as(u8, 1), scenes[1].scene_index);
    try std.testing.expectEqual(@as(usize, 56), scenes[1].source_offset);
    try std.testing.expectEqualStrings("27020803ff", scenes[0].events[0].predicate_hex);
    try std.testing.expectEqual(@as(usize, (4700 - 118) * 2), scenes[0].events[0].script_hex.len);
    try std.testing.expectEqualStrings("fffe", scenes[1].events[0].script_hex);

    buf[85] = 1;
    try std.testing.expectError(error.InvalidFieldTriggerWord, extractAreaScenes(a, &buf));
    buf[85] = 0;
    f.word(&buf, 92, base + 85);
    try std.testing.expectError(error.InvalidFieldStreamPointer, extractAreaScenes(a, &buf));
}

test "WF compact world keeps real rows and rejects an unterminated nonempty script" {
    const f = SourceReaderFixture;
    const base: u32 = 0x80179800;
    var buf: [128]u8 = @splat(0);
    f.word(&buf, 0, base + 8);
    f.word(&buf, 8, base + 64);
    f.word(&buf, 12, 1);
    f.word(&buf, 64, base + 44);
    f.descriptor(&buf, 44, base + 32, 0, true);
    f.event(&buf, 32, base + 70, base + 76);
    @memcpy(buf[70..76], &[_]u8{ 0x27, 0, 10, 0xFF, 30, 0xFF });
    @memcpy(buf[76..79], &[_]u8{ 0x2E, 0xFF, 0xFE });
    var allocator = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer allocator.deinit();
    const a = allocator.allocator();
    const scene = (try extractWorldScenes(a, &buf))[0];
    try std.testing.expect(scene.encounter_gate == null);
    try std.testing.expectEqual(@as(usize, 0), scene.actors.len);
    try std.testing.expectEqual(@as(usize, 1), scene.events.len);
    try std.testing.expectEqualStrings("27000aff1eff", scene.events[0].predicate_hex);
    try std.testing.expectEqualStrings("2efffe", scene.events[0].script_hex);
    buf[78] = 0;
    try std.testing.expectError(error.UnterminatedFieldScript, extractWorldScenes(a, &buf));
}
