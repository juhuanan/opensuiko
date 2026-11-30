//! Navigation definitions for the world-room contribution to room.zon.
//! This module does not move actors, consume RNG, or mutate story flags.
const std = @import("std");
const catalog = @import("catalog.zig");
const main_base = @import("items.zig").main_base;
const maps = @import("world_maps.zig");
const zon = @import("zon_fmt.zig");

/// Compiler-owned wire documents are emitted as ZON. During the asset cutover
/// an input may still be the legacy JSON form, so every reader accepts both
/// without caring which module owns the schema.
pub const WireFormat = enum { zon, json };

/// One compatibility rule for the whole world layer: the first non-whitespace
/// byte decides the format. ZON documents are anonymous struct literals and
/// therefore start with `.`; legacy JSON documents start with `{` (or `[`).
/// Anything else is reported instead of being guessed at.
pub fn wireFormat(bytes: []const u8) !WireFormat {
    const trimmed = std.mem.trimStart(u8, bytes, " \t\r\n");
    if (trimmed.len == 0) return error.EmptyWireDocument;
    return switch (trimmed[0]) {
        '.' => .zon,
        '{', '[' => .json,
        else => error.InvalidWireDocumentPrefix,
    };
}

/// Parse a compiler-owned document into `T` in either format, ignoring fields
/// the reader does not model yet. Both branches return a value allocated in
/// `arena`, so callers free nothing.
pub fn parseWire(comptime T: type, arena: std.mem.Allocator, bytes: []const u8) !T {
    return switch (try wireFormat(bytes)) {
        .zon => zon.parseFromSliceLeaky(T, arena, bytes, .{ .ignore_unknown_fields = true }),
        .json => std.json.parseFromSliceLeaky(T, arena, bytes, .{ .allocate = .alloc_always, .ignore_unknown_fields = true }),
    };
}

pub const package_cell_pixels = maps.cell_pixels / 2;

pub const PackagePoint = struct { x: u32, y: u32 };

pub fn packageSize(dimensions: maps.Dimensions) PackagePoint {
    return .{
        .x = @as(u32, dimensions.columns) * package_cell_pixels,
        .y = @as(u32, dimensions.rows) * package_cell_pixels,
    };
}

pub const FootRule = struct {
    region: maps.Region,
    threshold: u16,

    pub fn admits(self: FootRule, tile: maps.TileCode) bool {
        const code = @backingInt(tile);
        if (self.region == .a or self.region == .z) {
            // MAIN uses signed16 for the threshold branch in these regions.
            // For all decoded disc cells this is also the legacy package mask.
            return code == 0x4c or code == 0xa1 or
                @as(i16, @bitCast(code)) >= @as(i16, @bitCast(self.threshold));
        }
        return code >= self.threshold;
    }
};

pub const BoatRule = enum {
    lake,
    river,

    pub fn classify(self: BoatRule, tile: maps.TileCode) BoatCell {
        const code = @backingInt(tile);
        if (self == .river and code >= 306 and code <= 313) return .rapids;
        if (code < 21) return .open_water;
        return .blocked;
    }
};

pub const BoatCell = enum(u8) { blocked = '0', open_water = '1', rapids = '2' };

const StoryMask = struct { id: []const u8, mask: u8 };
pub const Rapids = struct {
    // Required runtime-visible fields; no defaults so compact ZON keeps them.
    requires: StoryMask,
    warned: StoryMask,
    pages: [1][]const u8,
};

/// Field names match the existing room schema; the caller adds draws, exits,
/// and other package-owned fields. Strings contain one ASCII code per cell.
pub const Projection = struct {
    width: u32,
    height: u32,
    walkable: []const u8,
    boat_walkable: ?[]const u8 = null,
    boat_rapids: ?Rapids = null,

    pub fn deinit(self: Projection, allocator: std.mem.Allocator) void {
        if (self.boat_walkable) |mask| allocator.free(mask);
        allocator.free(self.walkable);
    }
};

// Source anchors checked by export_world_points.bind_river_navigation.
const river_anchors = [_]struct { u32, u32 }{
    .{ 0x80127040, 0x3402000a }, .{ 0x80127080, 0x2482fece },
    .{ 0x80127088, 0x2c420008 }, .{ 0x80127094, 0x90a20251 },
    .{ 0x8012709c, 0x30420004 }, .{ 0x801271b0, 0x2a020015 },
    .{ 0x80126ed0, 0x34420040 }, .{ 0x80126ed4, 0xa0620251 },
};

pub fn project(allocator: std.mem.Allocator, region: maps.Region, map: maps.Map, main_body: []const u8) !Projection {
    return projectForLayout(allocator, region, map, main_body, .{});
}

pub fn projectForLayout(allocator: std.mem.Allocator, region: maps.Region, map: maps.Map, main_body: []const u8, layout: @import("ps1_release.zig").RoomLayout) !Projection {
    const dimensions = map.header.dimensions;
    if (map.cells.len != dimensions.count()) return error.InvalidNavigationDimensions;
    const boat: ?BoatRule = switch (region) {
        .j => .lake,
        .k => .river,
        else => null,
    };
    if (region == .k) {
        for (river_anchors) |anchor| {
            if ((catalog.vword(main_body, main_base, anchor[0] + layout.river_code_shift) catch return error.InvalidRiverNavigationSource) != anchor[1])
                return error.InvalidRiverNavigationSource;
        }
    }
    const foot: FootRule = .{ .region = region, .threshold = map.header.movement_threshold };
    const land = try allocator.alloc(u8, map.cells.len);
    errdefer allocator.free(land);
    for (map.cells, land) |tile, *permission| permission.* = if (foot.admits(tile)) '1' else '0';

    const water = if (boat) |rule| water: {
        const mask = try allocator.alloc(u8, map.cells.len);
        for (map.cells, mask) |tile, *permission| permission.* = @backingInt(rule.classify(tile));
        break :water mask;
    } else null;
    const size = packageSize(dimensions);
    return .{
        .width = size.x,
        .height = size.y,
        .walkable = land,
        .boat_walkable = water,
        .boat_rapids = if (region == .k) Rapids{
            .requires = .{ .id = "scenario_0193", .mask = 4 },
            .warned = .{ .id = "scenario_0193", .mask = 64 },
            .pages = .{"The current is too strong for this boat. Head back to Rikon."},
        } else null,
    };
}

test "source foot rule preserves A/Z bridges and signed comparison" {
    const a: FootRule = .{ .region = .a, .threshold = 215 };
    const b: FootRule = .{ .region = .b, .threshold = 207 };
    try std.testing.expect(a.admits(@fromBackingInt(@intCast(0x4c))));
    try std.testing.expect(a.admits(@fromBackingInt(@intCast(0xa1))));
    try std.testing.expect(!b.admits(@fromBackingInt(@intCast(0x4c))));
    try std.testing.expect(!a.admits(@fromBackingInt(@intCast(214))));
    try std.testing.expect(a.admits(@fromBackingInt(@intCast(215))));
    try std.testing.expect(!a.admits(@fromBackingInt(@intCast(0x8000))));
    try std.testing.expect(b.admits(@fromBackingInt(@intCast(0x8000))));
}

test "source boat classification distinguishes lake water from river rapids" {
    try std.testing.expectEqual(.open_water, BoatRule.lake.classify(@fromBackingInt(@intCast(20))));
    try std.testing.expectEqual(.blocked, BoatRule.lake.classify(@fromBackingInt(@intCast(21))));
    try std.testing.expectEqual(.blocked, BoatRule.lake.classify(@fromBackingInt(@intCast(306))));
    try std.testing.expectEqual(.blocked, BoatRule.river.classify(@fromBackingInt(@intCast(305))));
    try std.testing.expectEqual(.rapids, BoatRule.river.classify(@fromBackingInt(@intCast(306))));
    try std.testing.expectEqual(.rapids, BoatRule.river.classify(@fromBackingInt(@intCast(313))));
    try std.testing.expectEqual(.blocked, BoatRule.river.classify(@fromBackingInt(@intCast(314))));
}
