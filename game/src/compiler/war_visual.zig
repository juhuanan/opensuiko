//! War presentation decoders. Descriptor offsets and original addresses stay
//! in producer provenance; no GPU residency or PS1 address model is exported.
const std = @import("std");
const war = @import("war_source.zig");
const lzss = @import("lzss.zig");
const identity = @import("identity.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");
const Allocator = std.mem.Allocator;
const read = war.read;

const page_size = 128 * 128;
const portrait_size = 64 * 64;
const clut_size = 256 * 2;
const terrain_code_max = 0x20;

pub const Page = struct {
    offset: usize,
    indices: []const u8,
};

pub const Descriptor = struct {
    offset: usize,
    width: u16,
    height: u16,
    clut_offset: usize,
    palette: []const u8,
    pages: []const Page,
};

pub const TileMap = struct {
    descriptor: Descriptor,
    cell_offset: usize,
    cells: []const u16,
};
pub const Pose = struct {
    script_offset: usize,
    frame: u8 = 0,
    width: u8 = 8,
    height: u8 = 8,
    secondary: u8,
    flags: u8 = 255,
};
pub const Atlas = struct { descriptor: Descriptor, poses: []const Pose };
pub const Portrait = struct { page: Page, palette_offset: usize, palette: []const u8 };
pub const Visual = struct {
    maps: [2]TileMap, // battlefield, sky
    atlases: [6]Atlas, // source descriptor order
    terrain: Descriptor,
    portraits: []const Portrait,
    portrait_table_offset: usize,
};

const Inventory = struct {
    maps: [2]Descriptor = undefined,
    atlases: [6]Descriptor = undefined,
    terrain: ?Descriptor = null,
};

fn pointer(raw: []const u8, at: usize) !usize {
    return war.offset(raw, try read(u32, raw, at));
}

fn readBlock(allocator: Allocator, raw: []const u8, at: usize) ![]const u8 {
    if (try read(u32, raw, at) == 0) return error.EmptyWarGraphic;
    return (try lzss.decodeContainer(allocator, raw, at)).output;
}

const PageProbe = std.AutoHashMap(usize, ?[]const u8);

fn probePage(allocator: Allocator, raw: []const u8, at: usize, cache: *PageProbe) !?[]const u8 {
    if (cache.get(at)) |result| return result;
    // Pointer arrays can run into adjacent metadata; a rejected candidate
    // is not a shipped decode. Cache both misses and fully consumed pages.
    const result = result: {
        const decoded = readBlock(allocator, raw, at) catch |err| switch (err) {
            error.OutOfMemory => return err,
            error.WarRecordOutsideSource, error.EmptyWarGraphic, error.Truncation, error.TrailingBytes => break :result null,
        };
        if (decoded.len == page_size) break :result decoded;
        allocator.free(decoded);
        break :result null;
    };
    try cache.put(at, result);
    return result;
}

fn discover(allocator: Allocator, raw: []const u8) !Inventory {
    var cache = PageProbe.init(allocator);
    defer cache.deinit();
    var resources: Inventory = .{};
    var atlas_count: usize = 0;
    var map_count: usize = 0;
    var off: usize = 0;
    while (off + 16 < raw.len) : (off += 4) {
        const width = try read(u16, raw, off);
        const height = try read(u16, raw, off + 2);
        const resource_id = try read(u32, raw, off + 4);
        if (width == 0 or height == 0 or width > 128 or height > 128 or resource_id == 0 or resource_id > 0xFFFF) continue;
        const list = pointer(raw, off + 8) catch continue;
        const palette_ref = pointer(raw, off + 12) catch continue;
        const palette_at = pointer(raw, palette_ref) catch continue;
        var pages: std.ArrayList(Page) = .empty;
        for (0..64) |i| {
            const block = pointer(raw, list + 4 * i) catch break;
            const indices = try probePage(allocator, raw, block, &cache) orelse continue;
            try pages.append(allocator, .{ .offset = block, .indices = indices });
        }
        if (pages.items.len == 0) continue;
        const descriptor: Descriptor = .{
            .offset = off,
            .width = width,
            .height = height,
            .clut_offset = palette_at,
            .palette = try war.bytes(raw, palette_at, clut_size),
            .pages = try pages.toOwnedSlice(allocator),
        };
        if (descriptor.pages.len == 1) {
            if (atlas_count == resources.atlases.len) return error.WarDescriptorInventoryChanged;
            resources.atlases[atlas_count] = descriptor;
            atlas_count += 1;
        } else if (isTerrain(descriptor.pages)) {
            if (resources.terrain != null) return error.WarDescriptorInventoryChanged;
            resources.terrain = descriptor;
        } else {
            if (map_count == resources.maps.len) return error.WarDescriptorInventoryChanged;
            resources.maps[map_count] = descriptor;
            map_count += 1;
        }
        // Don't admit other windows into the same four-word descriptor.
        off += 12;
    }
    if (atlas_count != resources.atlases.len or map_count != resources.maps.len or resources.terrain == null)
        return error.WarDescriptorInventoryChanged;
    if (resources.maps[0].width < 20 and resources.maps[1].width >= 20)
        std.mem.swap(Descriptor, &resources.maps[0], &resources.maps[1]);
    if (resources.maps[0].width < 20 or resources.maps[1].width >= 20) return error.WarMapRolesChanged;
    return resources;
}

fn isTerrain(pages: []const Page) bool {
    for (pages) |page| {
        for (page.indices) |index| if (index > terrain_code_max) return false;
    }
    return true;
}

fn tileMap(allocator: Allocator, raw: []const u8, descriptor: Descriptor) !TileMap {
    const at = try pointer(raw, descriptor.offset + 20);
    const cells = try allocator.alloc(u16, @as(usize, descriptor.width) * descriptor.height);
    for (cells, 0..) |*cell, i| {
        cell.* = try read(u16, raw, at + 2 * i);
        if (cell.* >> 6 >= descriptor.pages.len) return error.WarCellPageOutsideMap;
    }
    return .{ .descriptor = descriptor, .cell_offset = at, .cells = cells };
}

fn posePrefix(raw: []const u8, script: usize) !?Pose {
    // Parity-only: the zero-initialized MAIN 0x80146BB4 descriptor is
    // sampled until its first row/column stop, not a general interpreter.
    var secondary: u8 = 0;
    var cursor = script;
    while (cursor < raw.len) {
        const opcode = raw[cursor];
        cursor += 1;
        switch (opcode) {
            1, 3 => return .{ .script_offset = script, .secondary = secondary },
            0, 2, 16...255 => return null,
            4 => {
                secondary = try read(u8, raw, cursor);
                cursor += 1;
            },
            5 => {
                _ = try read(u8, raw, cursor);
                return null;
            },
            6, 7 => {
                const expected: []const u8 = if (opcode == 6) "\x03" else "\x03\x01";
                if (!std.mem.eql(u8, try war.bytes(raw, cursor, expected.len), expected)) {
                    // Twisted Phoenix re-compressed the adjacent war LZSS blocks,
                    // creating incidental in-range words in the width*height pose scan.
                    if (text.active_pal_translation == .german) return null;
                    return error.InvalidWarPoseText;
                }
                cursor += expected.len;
            },
            8 => {
                _ = try read(u8, raw, cursor);
                cursor += 1;
            },
            9...14 => {}, // uninterpreted one-byte prefix controls in v2
            15 => return error.UnsupportedWarPosePositioning,
        }
    }
    return error.UnterminatedWarPosePrefix;
}

fn atlas(allocator: Allocator, raw: []const u8, descriptor: Descriptor) !Atlas {
    const table = try pointer(raw, descriptor.offset + 20);
    const count = @as(usize, descriptor.width) * descriptor.height;
    _ = try war.bytes(raw, table, count * 8);
    var poses: std.ArrayList(Pose) = .empty;
    for (0..count) |i| {
        const script = pointer(raw, table + 8 * i) catch continue;
        if (try posePrefix(raw, script)) |pose| try poses.append(allocator, pose);
    }
    return .{ .descriptor = descriptor, .poses = try poses.toOwnedSlice(allocator) };
}

const PaletteBank = struct {
    start: usize = 0,
    count: usize = 0,

    fn contains(bank: PaletteBank, offset: usize) bool {
        if (offset < bank.start) return false;
        const byte = offset - bank.start;
        return byte % clut_size == 0 and byte / clut_size < bank.count;
    }
};

fn isPortraitPalette(raw: []const u8, at: usize) bool {
    const data = raw[at..][0..clut_size];
    if (data[0] != 0 or data[1] != 0) return false;
    var used: usize = 0;
    for (0..256) |i| {
        const word = std.mem.readInt(u16, data[i * 2 ..][0..2], .little);
        if (word & 0x8000 != 0) return false;
        if (word != 0) used += 1;
    }
    return used >= 240;
}

fn portraitBank(raw: []const u8) !PaletteBank {
    var bank: PaletteBank = .{};
    var cursor: usize = 0;
    while (cursor + clut_size <= raw.len) {
        const start = cursor;
        while (cursor + clut_size <= raw.len and isPortraitPalette(raw, cursor)) cursor += clut_size;
        const count = (cursor - start) / clut_size;
        if (count > bank.count) bank = .{ .start = start, .count = count };
        if (count == 0) cursor += 2;
    }
    if (bank.count != 9) return error.WarPortraitPaletteInventoryChanged;
    return bank;
}

const Table = struct { offset: usize = 0, count: usize = 0 };

fn portraitTable(raw: []const u8, bank: PaletteBank) !Table {
    var best: Table = .{};
    // Interleaved (blob, CLUT) pointers; the pair may start at either
    // alignment modulo eight. Keep only the longest palette-bank-backed run.
    for ([_]usize{ 0, 4 }) |alignment| {
        var at = alignment;
        var run: Table = .{};
        while (at + 8 <= raw.len) : (at += 8) {
            const palette = pointer(raw, at + 4) catch null;
            if (palette == null or !bank.contains(palette.?) or (pointer(raw, at) catch null) == null) {
                run.count = 0;
                continue;
            }
            if (run.count == 0) run.offset = at;
            run.count += 1;
            if (run.count > best.count) best = run;
        }
    }
    if (best.count < 108) return error.WarPortraitTableMissing;
    return best;
}

pub fn decode(allocator: Allocator, raw: []const u8) !Visual {
    const resources = try discover(allocator, raw);
    const bank = try portraitBank(raw);
    const table = try portraitTable(raw, bank);
    const portraits = try allocator.alloc(Portrait, table.count);
    for (portraits, 0..) |*portrait, i| {
        const row = table.offset + 8 * i;
        const block = try pointer(raw, row);
        const palette = try pointer(raw, row + 4);
        const indices = try readBlock(allocator, raw, block);
        if (indices.len != portrait_size) return error.InvalidWarPortraitSize;
        portrait.* = .{
            .page = .{ .offset = block, .indices = indices },
            .palette_offset = palette,
            .palette = try war.bytes(raw, palette, clut_size),
        };
    }
    var result: Visual = .{ .maps = undefined, .atlases = undefined, .terrain = resources.terrain.?, .portraits = portraits, .portrait_table_offset = table.offset };
    for (resources.maps, &result.maps) |d, *m| m.* = try tileMap(allocator, raw, d);
    for (resources.atlases, &result.atlases) |d, *a| a.* = try atlas(allocator, raw, d);
    return result;
}

// A projection for the independent decoder gate, not a runtime asset schema.
const PageWitness = struct { offset: usize, sha256: []const u8 };
const DescriptorWitness = struct {
    offset: usize,
    width: u16,
    height: u16,
    palette_offset: usize,
    palette_sha256: []const u8,
    pages: []const PageWitness,
};
const PortraitWitness = struct { page: PageWitness, palette_offset: usize, palette_sha256: []const u8 };
const VisualWitness = struct {
    selector: usize,
    maps: [2]struct { descriptor: DescriptorWitness, cell_offset: usize, cells: []const u16 },
    atlases: [6]struct { descriptor: DescriptorWitness, poses: []const Pose },
    terrain: DescriptorWitness,
    portrait_table_offset: usize,
    portraits: []const PortraitWitness,
};

fn digest(allocator: Allocator, data: []const u8) ![]const u8 {
    const hash = identity.sha256Hex(data);
    return allocator.dupe(u8, &hash);
}

fn witness(allocator: Allocator, descriptor: Descriptor) !DescriptorWitness {
    const pages = try allocator.alloc(PageWitness, descriptor.pages.len);
    for (descriptor.pages, pages) |page, *row| row.* = .{ .offset = page.offset, .sha256 = try digest(allocator, page.indices) };
    return .{
        .offset = descriptor.offset,
        .width = descriptor.width,
        .height = descriptor.height,
        .palette_offset = descriptor.clut_offset,
        .palette_sha256 = try digest(allocator, descriptor.palette),
        .pages = pages,
    };
}

pub fn compileWitness(io: std.Io, allocator: Allocator, image: anytype) ![]const u8 {
    const overlays = try war.load(io, allocator, image);
    var scenes: [war.selector_count]VisualWitness = undefined;
    for (overlays, &scenes) |overlay, *scene| {
        const visual = try decode(allocator, overlay.raw);
        scene.selector = overlay.selector;
        for (visual.maps, &scene.maps) |m, *row| row.* = .{
            .descriptor = try witness(allocator, m.descriptor),
            .cell_offset = m.cell_offset,
            .cells = m.cells,
        };
        for (visual.atlases, &scene.atlases) |a, *row| row.* = .{ .descriptor = try witness(allocator, a.descriptor), .poses = a.poses };
        scene.terrain = try witness(allocator, visual.terrain);
        scene.portrait_table_offset = visual.portrait_table_offset;
        const portraits = try allocator.alloc(PortraitWitness, visual.portraits.len);
        for (visual.portraits, portraits) |p, *row| row.* = .{
            .page = .{ .offset = p.page.offset, .sha256 = try digest(allocator, p.page.indices) },
            .palette_offset = p.palette_offset,
            .palette_sha256 = try digest(allocator, p.palette),
        };
        scene.portraits = portraits;
    }
    return zon.stringifyAlloc(allocator, scenes);
}

test "war sprite prefix distinguishes an extent from a literal and rejects unknown positioning" {
    try std.testing.expectEqual(@as(?Pose, .{ .script_offset = 0, .secondary = 9 }), try posePrefix(&.{ 4, 9, 1 }, 0));
    try std.testing.expectEqual(@as(?Pose, null), try posePrefix(&.{ 4, 9, 16 }, 0));
    try std.testing.expectError(error.UnsupportedWarPosePositioning, posePrefix(&.{15}, 0));
    try std.testing.expectError(error.WarRecordOutsideSource, posePrefix(&.{7}, 0));
}
