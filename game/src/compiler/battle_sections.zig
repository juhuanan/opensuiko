//! Native decoder for the shared battle sprite-section contract.
//!
//! Python reference oracles:
//!   kit/tools/export_battle_sprite_sections.py  (04_PLAY pages/poses/animations)
//!   kit/tools/battle_bin.py                     (BATTLE.BIN section inventory)
//!
//! A section starts with a 24-byte header:
//!
//!     u16 e_count; u16 f_count; u8 c_count; u8 d_flags;
//!     u8 slot_base; u8 palette_base; u32 c_table, d_table, e_table, f_table
//!
//! `c_table` points at `c_count` pointers to `[u32 compressed_length][LZSS]`
//! blobs of 16,384 bytes. 04_PLAY samples them as 128x128 indexed8 pages;
//! this does not establish the sampling depth of the shared BATTLE.BIN bank.
//! `d_table` points at `d_flags & 0x3F` RGB555 palettes
//! (32 words on the 32-colour path, 256 otherwise). `e_table` holds pose
//! records and `f_table` animation records.
//!
//! Pointer values are runtime addresses in BATTLE.BIN (base 0x800AA000) and
//! file offsets in the 04_PLAY character files (base 0). The decoder resolves
//! them into file offsets and retains the raw header words for provenance.
//!
//! The inclusive pose footprint (`wm + 1`, `hm + 1`) is the production
//! interpretation. Five 04_PLAY sections reach one texel past their last page
//! under it; the Python exporter retries those with the zero-rotation
//! exclusive footprint (`wm`, `hm`). The report reproduces that fallback and
//! refuses every other failure.

const std = @import("std");
const catalog = @import("catalog.zig");
const actor_script = @import("actor_script.zig");
const lzss = @import("lzss.zig");

const page_dimension = 128;
const page_bytes = page_dimension * page_dimension;
pub const battle_bin_path = "DATA/00_INIT/BATTLE.BIN";
const battle_bin_base: u32 = 0x800AA000;

pub const Page = struct {
    index: usize,
    slot: u8,
    blob: Blob,
    vram_x_words: u16,
    vram_y: u16,
};

pub const Blob = struct {
    source_offset: usize,
    compressed_length: u32,
    bytes: []const u8,
};

pub const Palette = struct {
    index: usize,
    source_offset: usize,
    words: []const u16,
};

pub const EdgeSample = struct {
    u: u16,
    v: u16,
    row: u16,
    col: u16,
};

pub const Piece = struct {
    source_offset: usize,
    x: u8,
    y: u8,
    page: u8,
    tile: u8,
    u: u16,
    v: u16,
    width: u16,
    height: u16,
    palette: u8,
    flip_x: bool,
    flip_y: bool,
    edges: []const EdgeSample = &.{},
};

pub const Pose = struct {
    index: usize,
    source_offset: usize,
    header_width: u8,
    header_height: u8,
    anchor_x: u8,
    anchor_y: u8,
    width: u16,
    height: u16,
    pieces: []const Piece,
    rgba: []const u8,
};

pub const AnimationPair = struct {
    pose: u8,
    ticks: u8,
};

pub const Animation = struct {
    index: usize,
    source_offset: usize,
    flags: u8,
    draw_capacity: u8,
    reserved: u8,
    pairs: []const AnimationPair,
    ticks_total: u32,
    missing_poses: []const u16,
};

pub const Header = struct {
    section_offset: usize,
    e_count: u16,
    f_count: u16,
    c_count: u8,
    d_flags: u8,
    slot_base: u8,
    palette_base: u8,
    pointer_values: [4]u32,
};

/// Table offsets and entries in c, d, e, f order. An absent table is not
/// represented by a manufactured file offset.
pub const Table = struct {
    offset: usize,
    entries: []const usize,
};

pub const Layout = struct {
    header: Header,
    tables: [4]?Table,
};

pub const Footprint = enum { inclusive, axis_aligned_exclusive };

pub const ScriptReference = struct {
    index: usize,
    source_offset: usize,
    animations: []const i16,
};

pub const ScriptInspection = union(enum) {
    resolved: []const ScriptReference,
    unsupported_control_flow: struct {
        script_index: usize,
        source_offset: usize,
        opcode: i16,
    },
};

pub const Section = struct {
    layout: Layout,
    footprint: Footprint,
    pages: []const Page,
    palettes: []const Palette,
    poses: []const Pose,
    animations: []const Animation,
    script_table: ?usize = null,
    script_inspection: ScriptInspection,
};

fn hasBytes(data: []const u8, offset: usize, len: usize) bool {
    return offset <= data.len and len <= data.len - offset;
}

fn readTable(arena: std.mem.Allocator, data: []const u8, pointer: u32, count: usize, base: u32) !Table {
    const offset = try catalog.toOffset(base, pointer, data.len);
    if (count > 4096) return error.InvalidTableCount;
    if (!hasBytes(data, offset, 4 * count)) return error.TruncatedTable;
    const entries = try arena.alloc(usize, count);
    for (entries, 0..) |*entry, i| {
        entry.* = try catalog.toOffset(base, try catalog.readU32(data, offset + 4 * i), data.len);
    }
    return .{ .offset = offset, .entries = entries };
}

fn readHeader(data: []const u8, offset: usize) !Header {
    if (!hasBytes(data, offset, 24)) return error.TruncatedSection;
    return .{
        .section_offset = offset,
        .e_count = try catalog.readU16(data, offset),
        .f_count = try catalog.readU16(data, offset + 2),
        .c_count = data[offset + 4],
        .d_flags = data[offset + 5],
        .slot_base = data[offset + 6],
        .palette_base = data[offset + 7],
        .pointer_values = .{
            try catalog.readU32(data, offset + 8),
            try catalog.readU32(data, offset + 12),
            try catalog.readU32(data, offset + 16),
            try catalog.readU32(data, offset + 20),
        },
    };
}

fn readLayout(arena: std.mem.Allocator, data: []const u8, header: Header, base: u32) !Layout {
    const d_count = header.d_flags & 0x3f;
    const p = header.pointer_values;
    return .{ .header = header, .tables = .{
        try readTable(arena, data, p[0], header.c_count, base),
        if (d_count == 0 and p[1] == 0) null else try readTable(arena, data, p[1], d_count, base),
        try readTable(arena, data, p[2], header.e_count, base),
        try readTable(arena, data, p[3], header.f_count, base),
    } };
}

fn rgb555(word: u16) [3]u8 {
    const r: u8 = @intCast(((word & 0x1F) * 255) / 31);
    const g: u8 = @intCast((((word >> 5) & 0x1F) * 255) / 31);
    const b: u8 = @intCast((((word >> 10) & 0x1F) * 255) / 31);
    return .{ r, g, b };
}

fn decodeBlob(arena: std.mem.Allocator, data: []const u8, offset: usize) !Blob {
    const length = try catalog.readU32(data, offset);
    if (length == 0 or !hasBytes(data, offset + 4, length)) return error.TruncatedPage;
    const bytes = (try lzss.decodeContainer(arena, data, offset)).output;
    if (bytes.len != page_bytes) return error.PageSize;
    return .{ .source_offset = offset, .compressed_length = length, .bytes = bytes };
}

fn makePage(blob: Blob, index: usize, slot_base: u8) Page {
    const slot = slot_base +% @as(u8, @intCast(index));
    const slot_index: usize = slot;
    const x_words: u16 = @intCast(64 * (5 * (slot_index / 20) + (slot_index % 5)) + 0x140);
    const y: u16 = @intCast(128 * ((slot_index % 20) / 5));
    return .{
        .index = index,
        .slot = slot,
        .blob = blob,
        .vram_x_words = x_words,
        .vram_y = y,
    };
}

fn decodePalette(arena: std.mem.Allocator, data: []const u8, offset: usize, index: usize, words: usize) !Palette {
    if (!hasBytes(data, offset, words * 2)) return error.TruncatedPalette;
    const values = try arena.alloc(u16, words);
    for (0..words) |i| values[i] = try catalog.readU16(data, offset + 2 * i);
    return .{ .index = index, .source_offset = offset, .words = values };
}

const Sample = struct {
    page: usize,
    value: u8,
};

fn samplePixel(pages: []const Page, page_index: u8, u: u16, v: u16) !Sample {
    var page: usize = page_index;
    var x: usize = u;
    var y: usize = v;
    if (x >= page_dimension) {
        if (page % 5 == 4) return error.UnavailableAdjacentPage;
        page += 1;
        x -= page_dimension;
    }
    if (y >= page_dimension) {
        page += 5;
        y -= page_dimension;
    }
    if (page >= pages.len or x >= page_dimension or y >= page_dimension) return error.UnavailableAdjacentPage;
    return .{ .page = page, .value = pages[page].blob.bytes[y * page_dimension + x] };
}

fn decodePose(
    arena: std.mem.Allocator,
    data: []const u8,
    offset: usize,
    index: usize,
    pages: []const Page,
    palettes: []const Palette,
    axis_aligned: bool,
) !Pose {
    if (!hasBytes(data, offset, 8)) return error.TruncatedPose;
    const count = data[offset];
    if (count == 0) return error.EmptyPose;
    if (!hasBytes(data, offset, 8 + 8 * @as(usize, count))) return error.TruncatedPose;
    const header_width = data[offset + 2];
    const header_height = data[offset + 3];
    const anchor_x = data[offset + 4];
    const anchor_y = data[offset + 5];

    const pieces = try arena.alloc(Piece, count);
    var width: u16 = header_width;
    var height: u16 = header_height;
    for (pieces, 0..) |*piece, k| {
        const at = offset + 8 + 8 * k;
        const x = data[at];
        const y = data[at + 1];
        const page = data[at + 2];
        const tile = data[at + 3];
        const wm = data[at + 4];
        const hm = data[at + 5];
        const palette = data[at + 6];
        const flags = data[at + 7];
        if (page >= pages.len) return error.PiecePageOutOfRange;
        if (palette >= palettes.len) return error.PiecePaletteOutOfRange;
        if (flags & ~@as(u8, 0x83) != 0) return error.UnsupportedPieceFlags;
        if (flags & 0x80 != 0) return error.UnsupportedPageReflection;
        if (axis_aligned and (flags & 3 != 0 or wm == 0 or hm == 0)) return error.UnsupportedPacketFootprint;
        const piece_width: u16 = if (axis_aligned) wm else @as(u16, wm) + 1;
        const piece_height: u16 = if (axis_aligned) hm else @as(u16, hm) + 1;
        const u: u16 = @as(u16, tile & 15) * 8;
        const v: u16 = @as(u16, tile >> 4) * 8;
        width = @max(width, @as(u16, x) + piece_width);
        height = @max(height, @as(u16, y) + piece_height);
        piece.* = .{
            .source_offset = at,
            .x = x,
            .y = y,
            .page = page,
            .tile = tile,
            .u = u,
            .v = v,
            .width = piece_width,
            .height = piece_height,
            .palette = palette,
            .flip_x = flags & 0x02 != 0,
            .flip_y = flags & 0x01 != 0,
        };
    }

    const image = try arena.alloc(u8, @as(usize, width) * height * 4);
    @memset(image, 0);
    for (pieces) |*piece| {
        const words = palettes[piece.palette].words;
        var edges: std.ArrayList(EdgeSample) = .empty;
        for (0..piece.height) |py| {
            for (0..piece.width) |px| {
                const sample = try samplePixel(pages, piece.page, piece.u + @as(u16, @intCast(px)), piece.v + @as(u16, @intCast(py)));
                if (sample.page != piece.page) {
                    try edges.append(arena, .{
                        .u = piece.u + @as(u16, @intCast(px)),
                        .v = piece.v + @as(u16, @intCast(py)),
                        .row = @intCast(py),
                        .col = @intCast(px),
                    });
                }
                if (sample.value >= words.len) return error.PaletteIndexOutOfRange;
                const word = words[sample.value];
                if (word == 0) continue;
                const color = rgb555(word);
                const x = if (piece.flip_x) piece.width - 1 - px else px;
                const y = if (piece.flip_y) piece.height - 1 - py else py;
                const target = ((@as(usize, piece.y) + y) * width + @as(usize, piece.x) + x) * 4;
                image[target..][0..4].* = .{ color[0], color[1], color[2], 255 };
            }
        }
        piece.edges = edges.items;
    }
    return .{
        .index = index,
        .source_offset = offset,
        .header_width = header_width,
        .header_height = header_height,
        .anchor_x = anchor_x,
        .anchor_y = anchor_y,
        .width = width,
        .height = height,
        .pieces = pieces,
        .rgba = image,
    };
}

fn decodeAnimation(arena: std.mem.Allocator, data: []const u8, offset: usize, index: usize, pose_count: usize) !Animation {
    if (!hasBytes(data, offset, 4)) return error.TruncatedAnimation;
    const count: usize = data[offset];
    if (!hasBytes(data, offset, 4 + 2 * count)) return error.TruncatedAnimation;
    const pairs = try arena.alloc(AnimationPair, count);
    var ticks_total: u32 = 0;
    var missing: std.ArrayList(u16) = .empty;
    for (0..count) |k| {
        const pose = data[offset + 4 + 2 * k];
        const ticks = data[offset + 5 + 2 * k];
        pairs[k] = .{ .pose = pose, .ticks = ticks };
        ticks_total += if (ticks == 0) 256 else @as(u32, ticks);
        if (pose >= pose_count) try missing.append(arena, pose);
    }
    std.mem.sort(u16, missing.items, {}, std.sort.asc(u16));
    var unique: usize = 0;
    for (missing.items) |pose| {
        if (unique == 0 or missing.items[unique - 1] != pose) {
            missing.items[unique] = pose;
            unique += 1;
        }
    }
    return .{
        .index = index,
        .source_offset = offset,
        .flags = data[offset + 1],
        .draw_capacity = data[offset + 2],
        .reserved = data[offset + 3],
        .pairs = pairs,
        .ticks_total = ticks_total,
        .missing_poses = missing.items[0..unique],
    };
}

fn decodeScriptReferences(arena: std.mem.Allocator, data: []const u8, table: usize) !ScriptInspection {
    if (!hasBytes(data, table, 4)) return error.TruncatedScriptTable;
    var storage: [16]usize = undefined;
    var count: usize = 0;
    for (&storage, 0..) |*pointer, index| {
        const entry = table + 4 * index;
        if (!hasBytes(data, entry, 4)) break;
        const offset = try catalog.readU32(data, entry);
        if (offset == 0 or offset >= data.len) break;
        pointer.* = offset;
        count += 1;
    }
    const pointers = storage[0..count];
    const scripts = try arena.alloc(ScriptReference, count);
    var seen: std.AutoHashMapUnmanaged(usize, void) = .empty;
    defer seen.deinit(arena);
    for (pointers, scripts, 0..) |offset, *script, index| {
        seen.clearRetainingCapacity();
        var cursor: usize = offset;
        var animations: std.ArrayList(i16) = .empty;
        for (0..512) |_| {
            if ((try seen.getOrPut(arena, cursor)).found_existing) return error.ScriptCycle;
            const op = try catalog.readU16(data, cursor);
            if (op <= 1) break;
            // The original handler indexes the actor's script table and
            // dispatches the new descriptor without resuming this stream.
            if (op == 36) {
                if (!hasBytes(data, cursor, 4)) return error.TruncatedScript;
                const slot = try catalog.readI16(data, cursor + 2);
                if (slot < 0 or @as(usize, @intCast(slot)) >= pointers.len) return error.InvalidScriptTailTarget;
                const target = pointers[@intCast(slot)];
                if (!hasBytes(data, target, 2)) return error.InvalidScriptTailTarget;
                cursor = target;
                continue;
            }
            const length: ?usize = if (op == 42) blk: {
                const inline_count = try catalog.readI16(data, cursor + 2);
                break :blk if (inline_count < 0) null else 2 + @as(usize, @intCast(inline_count));
            } else if (op < actor_script.op_len_hw.len) blk: {
                break :blk if (actor_script.op_len_hw[op]) |length| @as(usize, length) else null;
            } else null;
            const size = 2 * (length orelse return .{ .unsupported_control_flow = .{
                .script_index = index,
                .source_offset = cursor,
                .opcode = @bitCast(op),
            } });
            if (!hasBytes(data, cursor, size)) return error.TruncatedScript;
            if (op == 4) try animations.append(arena, try catalog.readI16(data, cursor + 2));
            cursor += size;
        } else return error.RunawayScript;
        script.* = .{ .index = index, .source_offset = offset, .animations = animations.items };
    }
    return .{ .resolved = scripts };
}

fn decodePoses(
    arena: std.mem.Allocator,
    data: []const u8,
    entries: []const usize,
    pages: []const Page,
    palettes: []const Palette,
    footprint: Footprint,
) ![]const Pose {
    const poses = try arena.alloc(Pose, entries.len);
    for (entries, poses, 0..) |offset, *pose, i| {
        pose.* = try decodePose(arena, data, offset, i, pages, palettes, footprint == .axis_aligned_exclusive);
    }
    return poses;
}

const PoseSet = struct {
    poses: []const Pose,
    footprint: Footprint,
};

fn decodePoseSet(
    arena: std.mem.Allocator,
    data: []const u8,
    entries: []const usize,
    pages: []const Page,
    palettes: []const Palette,
) !PoseSet {
    const poses = decodePoses(arena, data, entries, pages, palettes, .inclusive) catch |err| switch (err) {
        error.UnavailableAdjacentPage => return .{
            .poses = try decodePoses(arena, data, entries, pages, palettes, .axis_aligned_exclusive),
            .footprint = .axis_aligned_exclusive,
        },
        else => return err,
    };
    return .{ .poses = poses, .footprint = .inclusive };
}

/// Decode an inspected 04_PLAY resource. The caller owns the arena and must
/// separately qualify any animations required by a production profile.
pub fn decodePlay(arena: std.mem.Allocator, data: []const u8) !Section {
    const header = try readHeader(data, try catalog.readU32(data, 36));
    if (header.slot_base != 0 or header.palette_base != 0) return error.UnsupportedBase;
    if (header.c_count == 0) return error.NoPages;
    if (header.d_flags & 0x3f == 0) return error.NoPalettes;
    const layout = try readLayout(arena, data, header, 0);
    const c = layout.tables[0].?.entries;
    const d = layout.tables[1].?.entries;
    const e = layout.tables[2].?.entries;
    const f = layout.tables[3].?.entries;

    const pages = try arena.alloc(Page, c.len);
    for (c, pages, 0..) |offset, *page, i| page.* = makePage(try decodeBlob(arena, data, offset), i, header.slot_base);
    const words: usize = if (header.d_flags & 0xc0 != 0) 32 else 256;
    const palettes = try arena.alloc(Palette, d.len);
    for (d, palettes, 0..) |offset, *palette, i| palette.* = try decodePalette(arena, data, offset, i, words);

    const pose_set = try decodePoseSet(arena, data, e, pages, palettes);
    const script_table = try catalog.readU32(data, 32);
    const script_inspection: ScriptInspection = if (script_table == 0) .{ .resolved = &.{} } else try decodeScriptReferences(arena, data, script_table);
    const animations = try arena.alloc(Animation, f.len);
    for (f, animations, 0..) |offset, *animation, i| animation.* = try decodeAnimation(arena, data, offset, i, pose_set.poses.len);
    return .{
        .layout = layout,
        .footprint = pose_set.footprint,
        .pages = pages,
        .palettes = palettes,
        .poses = pose_set.poses,
        .animations = animations,
        .script_table = if (script_table == 0) null else script_table,
        .script_inspection = script_inspection,
    };
}

pub const InventorySection = struct {
    layout: Layout,
    palettes: []const Palette,
};

pub const Inventory = struct {
    sections: [8]InventorySection,
    // First occurrence in master/table order; c entries link by source offset.
    blobs: []const Blob,
};

/// BATTLE.BIN residency and sampling are deliberately not inferred here.
pub fn inventoryBattle(arena: std.mem.Allocator, data: []const u8) !Inventory {
    var result: Inventory = undefined;
    var seen: std.AutoHashMapUnmanaged(usize, void) = .empty;
    defer seen.deinit(arena);
    var blobs: std.ArrayList(Blob) = .empty;
    for (&result.sections, 0..) |*section, i| {
        const offset = try catalog.toOffset(battle_bin_base, try catalog.readU32(data, 4 * i), data.len);
        const header = try readHeader(data, offset);
        if (header.c_count == 0) return error.NoPages;
        const layout = try readLayout(arena, data, header, battle_bin_base);
        for (layout.tables[0].?.entries) |entry| {
            if (!(try seen.getOrPut(arena, entry)).found_existing) {
                try blobs.append(arena, try decodeBlob(arena, data, entry));
            }
        }
        const palettes = if (layout.tables[1]) |table| blk: {
            const words: usize = if (header.d_flags & 0xc0 != 0) 32 else 256;
            const palettes = try arena.alloc(Palette, table.entries.len);
            for (table.entries, palettes, 0..) |entry, *palette, index| {
                palette.* = try decodePalette(arena, data, entry, index, words);
            }
            break :blk palettes;
        } else &.{};
        section.* = .{ .layout = layout, .palettes = palettes };
    }
    result.blobs = blobs.items;
    return result;
}

fn testPage(bytes: *const [page_bytes]u8, index: usize) Page {
    return makePage(.{ .source_offset = 0, .compressed_length = 0, .bytes = bytes }, index, 0);
}

test "battle pose mirrors both axes, composites in record order, and preserves anchor" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    var pixels: [page_bytes]u8 = @splat(0);
    pixels[0..2].* = .{ 1, 2 };
    pixels[128] = 3;
    const page = testPage(&pixels, 0);
    const palette: Palette = .{ .index = 0, .source_offset = 0, .words = &.{ 0, 0x001f, 0x03e0, 0x8000 } };
    const record = [_]u8{
        2, 0, 3, 2, 7, 9, 0, 0,
        0, 0, 0, 0, 1, 1, 0, 0,
        0, 0, 0, 0, 1, 1, 0, 3,
    };
    const pose = try decodePose(alloc, &record, 0, 0, &.{page}, &.{palette}, false);
    try std.testing.expectEqual(@as(u8, 7), pose.anchor_x);
    try std.testing.expectEqual(@as(u8, 9), pose.anchor_y);
    try std.testing.expectEqual(@as(u16, 3), pose.width);
    // The transparent upper-left from the later piece must not erase the
    // earlier red pixel. Nonzero 0x8000 has opaque black in this contract.
    try std.testing.expectEqualSlices(u8, &.{
        255, 0,   0, 255, 0,   0, 0, 255, 0, 0, 0, 0,
        0,   255, 0, 255, 255, 0, 0, 255, 0, 0, 0, 0,
    }, pose.rgba);
}

test "battle pose samples a neighbor and only retries unavailable adjacency" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    const empty: [page_bytes]u8 = @splat(0);
    const filled: [page_bytes]u8 = @splat(1);
    const pages = [_]Page{ testPage(&empty, 0), testPage(&filled, 1) };
    const palette: Palette = .{ .index = 0, .source_offset = 0, .words = &.{ 0, 0x7c00 } };
    var record = [_]u8{ 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 15, 8, 1, 0, 0 };
    const inclusive = try decodePoseSet(alloc, &record, &.{0}, &pages, &.{palette});
    try std.testing.expectEqual(Footprint.inclusive, inclusive.footprint);
    try std.testing.expectEqualSlices(EdgeSample, &.{
        .{ .u = 128, .v = 0, .row = 0, .col = 8 },
        .{ .u = 128, .v = 1, .row = 1, .col = 8 },
    }, inclusive.poses[0].pieces[0].edges);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 255, 255 }, inclusive.poses[0].rgba[32..36]);
    const exclusive = try decodePoseSet(alloc, &record, &.{0}, pages[0..1], &.{palette});
    try std.testing.expectEqual(Footprint.axis_aligned_exclusive, exclusive.footprint);
    try std.testing.expectEqual(@as(u16, 8), exclusive.poses[0].width);
    try std.testing.expectError(error.PaletteIndexOutOfRange, decodePoseSet(alloc, &record, &.{0}, &pages, &.{.{
        .index = 0,
        .source_offset = 0,
        .words = &.{0},
    }}));
    record[15] = 2; // Adjacent residency still fails; the exclusive path refuses flips.
    try std.testing.expectError(error.UnsupportedPacketFootprint, decodePoseSet(alloc, &record, &.{0}, pages[0..1], &.{palette}));
    try std.testing.expectError(error.UnavailableAdjacentPage, samplePixel(&(@as([5]Page, @splat(pages[0]))), 4, 128, 0));
}

test "battle record framing checks bounds and keeps raw animation timing" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    const data = [_]u8{ 4, 0, 0, 0, 9, 0, 1, 2, 7, 1, 9, 0 };
    try std.testing.expectError(error.TruncatedSection, readHeader(&data, std.math.maxInt(usize)));
    try std.testing.expectError(error.InvalidTableCount, readTable(alloc, &data, 0, 4097, 0));
    try std.testing.expectError(error.TruncatedTable, readTable(alloc, &data, 9, 1, 0));
    try std.testing.expectError(error.PointerOutsideSource, readTable(alloc, &data, 4, 1, 0));
    try std.testing.expectError(error.TruncatedPalette, decodePalette(alloc, &data, 0, 0, 32));
    try std.testing.expectError(error.TruncatedPose, decodePose(alloc, &data, 0, 0, &.{}, &.{}, false));
    try std.testing.expectError(error.TruncatedPage, decodeBlob(alloc, data[0..7], 0));
    try std.testing.expectError(error.TruncatedAnimation, decodeAnimation(alloc, data[0..11], 0, 0, 2));
    const animation = try decodeAnimation(alloc, &data, 0, 0, 2);
    try std.testing.expectEqual(@as(u32, 515), animation.ticks_total);
    try std.testing.expectEqual(@as(u8, 0), animation.pairs[0].ticks);
    try std.testing.expectEqualSlices(u16, &.{ 7, 9 }, animation.missing_poses);
}

test "battle script inspection follows bounded tails without falling through" {
    var scratch = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    var data = [_]u8{
        12, 0, 0, 0, 30, 0, 0, 0, 0, 0, 0, 0,
        42, 0, 1, 0, 36, 0, // inline operand, not a tail
        4,  0, 255, 255, // retain the signed source operand
        36, 0, 1,   0,
        4, 0, 99, 0, // unreachable after the tail
        4, 0, 10, 0,
        0, 0,
    };
    const inspected = try decodeScriptReferences(alloc, &data, 0);
    try std.testing.expectEqualSlices(i16, &.{ -1, 10 }, inspected.resolved[0].animations);
    try std.testing.expectEqualSlices(i16, &.{10}, inspected.resolved[1].animations);
    try std.testing.expectError(error.TruncatedScript, decodeScriptReferences(alloc, data[0..24], 0));
    data[24] = 0;
    try std.testing.expectError(error.ScriptCycle, decodeScriptReferences(alloc, &data, 0));
    data[24] = 2;
    try std.testing.expectError(error.InvalidScriptTailTarget, decodeScriptReferences(alloc, &data, 0));
    data[24..26].* = .{ 255, 255 };
    try std.testing.expectError(error.InvalidScriptTailTarget, decodeScriptReferences(alloc, &data, 0));
    data[24..26].* = .{ 1, 0 };
    data[4] = 35;
    try std.testing.expectError(error.InvalidScriptTailTarget, decodeScriptReferences(alloc, &data, 0));
    data[22] = 45;
    const rejected = (try decodeScriptReferences(alloc, &data, 0)).unsupported_control_flow;
    try std.testing.expectEqual(@as(usize, 22), rejected.source_offset);
    try std.testing.expectEqual(@as(i16, 45), rejected.opcode);
}
