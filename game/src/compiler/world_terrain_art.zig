//! Canonical static world scenery (terrain only). The Lake Toran renderer
//! instead consumes indexed terrain and boat clips from its crossing atlas.
const std = @import("std");
const maps = @import("world_maps.zig");
const png = @import("rgba_png.zig");

const Pixel = png.Pixel;
pub const Tile = [maps.cell_pixels][maps.cell_pixels]Pixel;

pub const Placement = union(enum) {
    shared_atlas: struct { x: u32, y: u32 },
    scenery_atlas: []const u8,
};

pub fn placement(region: maps.Region) ?Placement {
    return switch (region) {
        .a => .{ .shared_atlas = .{ .x = 2816, .y = 1908 } },
        .j => null,
        inline else => |r| .{ .scenery_atlas = "field/world_" ++ @tagName(r) ++ ".png" },
    };
}

pub const Draw = struct {
    rect: struct { x: u32, y: u32, w: u32, h: u32 },
    x: i32 = 0,
    y: i32 = 0,
    depth: i32 = -1000,
    hidden_by: ?u32 = null,
    frames: [0]u32 = .{},
};

pub fn drawFor(region: maps.Region, image: Image) ?Draw {
    const target = placement(region) orelse return null;
    const origin = switch (target) {
        .shared_atlas => |point| .{ point.x, point.y },
        .scenery_atlas => .{ 0, 0 },
    };
    return .{ .rect = .{ .x = origin[0], .y = origin[1], .w = image.width, .h = image.height } };
}

pub const Image = struct {
    width: u32,
    height: u32,
    pixels: []const Pixel,

    pub fn deinit(self: Image, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }

    pub fn encode(self: Image, allocator: std.mem.Allocator) ![]u8 {
        return png.encode(allocator, self.width, self.height, self.pixels);
    }
};

pub const ZeroColor = enum { draw_black, skip_zero };

pub fn pixel555(word: u16, zero: ZeroColor) Pixel {
    return .{
        @intCast((word & 31) * 255 / 31),
        @intCast(((word >> 5) & 31) * 255 / 31),
        @intCast(((word >> 10) & 31) * 255 / 31),
        if (word == 0 and zero == .skip_zero) 0 else 255,
    };
}

pub fn terrainTile(map: maps.Map, code: maps.TileCode, zero: ZeroColor) Tile {
    const page = map.pages[code.page()];
    const palette = &map.palettes[page.palette_by_tile[code.tile()]].words;
    const tiles_per_axis = maps.page_pixels / maps.cell_pixels;
    const x = (code.tile() % tiles_per_axis) * maps.cell_pixels;
    const y = (code.tile() / tiles_per_axis) * maps.cell_pixels;
    var tile: Tile = undefined;
    for (&tile, 0..) |*row, dy| {
        for (row, 0..) |*pixel, dx| {
            const index = page.texels[(y + dy) * maps.page_pixels + x + dx];
            pixel.* = pixel555(palette[index], zero);
        }
    }
    return tile;
}

const precision = 22;
const unit = 1 << precision;
const round_bias = unit >> 1;
const Weights = struct {
    start: usize,
    values: [8]i32,
    len: usize,

    fn halfScale(output: usize, input_len: usize) Weights {
        // Keys cubic (a = -0.5), at offsets ±1/4, ±3/4, ±5/4, ±7/4.
        // The exact ratios share a denominator of 128. At the borders
        // Pillow clips the taps and renormalizes before Q22 quantization.
        const taps = [_]i32{ -3, -9, 29, 111, 111, 29, -9, -3 };
        const left = 2 * @as(isize, @intCast(output)) - 3;
        const start: usize = @intCast(@max(left, 0));
        const first: usize = @intCast(@as(isize, @intCast(start)) - left);
        const len = @min(input_len - start, taps.len - first);
        var total: i32 = 0;
        for (taps[first..][0..len]) |tap| total += tap;
        var result: Weights = .{ .start = start, .len = len, .values = @splat(0) };
        for (taps[first..][0..len], result.values[0..len]) |tap, *value| {
            const rounded = @divTrunc(@as(i32, @intCast(@abs(tap))) * unit + @divTrunc(total, 2), total);
            value.* = if (tap < 0) -rounded else rounded;
        }
        return result;
    }

    fn apply(self: Weights, pixels: []const Pixel, stride: usize) Pixel {
        var channels = [3]i32{ round_bias, round_bias, round_bias };
        for (self.values[0..self.len], 0..) |weight, tap| {
            const pixel = pixels[(self.start + tap) * stride];
            inline for (0..3) |c| channels[c] += weight * @as(i32, pixel[c]);
        }
        var result: Pixel = @splat(255);
        inline for (0..3) |c| result[c] = @intCast(std.math.clamp(channels[c] >> precision, 0, 255));
        return result;
    }
};

/// Exactly the canonical `compose(plane).resize((1280, 960))` pipeline:
/// opaque RGB terrain, separable 2:1 bicubic with rounding between passes.
/// The returned RGBA8 pixels are opaque, including black source texels.
pub fn compileStatic(allocator: std.mem.Allocator, resource: maps.Resource) !Image {
    if (placement(resource.region) == null) return error.NoStaticWorldTerrain;
    const map = resource.map;
    const dimensions = map.header.dimensions;
    const width = @as(usize, dimensions.columns) * maps.cell_pixels;
    const height = @as(usize, dimensions.rows) * maps.cell_pixels;
    const half_width = width / 2;
    const half_height = height / 2;

    const tiles = try allocator.alloc(Tile, map.pages.len * maps.tiles_per_page);
    defer allocator.free(tiles);
    for (tiles, 0..) |*tile, code| tile.* = terrainTile(map, @fromBackingInt(@intCast(code)), .draw_black);
    const x_weights = try allocator.alloc(Weights, half_width);
    defer allocator.free(x_weights);
    for (x_weights, 0..) |*weights, x| weights.* = .halfScale(x, width);

    // Expand one source row at a time, then retain only the filtered rows
    // for the vertical pass. No full-sized intermediate raster is needed.
    const row_pixels = try allocator.alloc(Pixel, width);
    defer allocator.free(row_pixels);
    const horizontal = try allocator.alloc(Pixel, half_width * height);
    defer allocator.free(horizontal);
    for (0..height) |y| {
        const first = (y / maps.cell_pixels) * dimensions.columns;
        const cells = map.cells[first..][0..dimensions.columns];
        for (cells, 0..) |code, x| {
            @memcpy(row_pixels[x * maps.cell_pixels ..][0..maps.cell_pixels], &tiles[@backingInt(code)][y % maps.cell_pixels]);
        }
        for (x_weights, horizontal[y * half_width ..][0..half_width]) |weights, *pixel| {
            pixel.* = weights.apply(row_pixels, 1);
        }
    }

    const output = try allocator.alloc(Pixel, half_width * half_height);
    for (0..half_height) |y| {
        const weights: Weights = .halfScale(y, height);
        for (output[y * half_width ..][0..half_width], 0..) |*pixel, x| {
            pixel.* = weights.apply(horizontal[x..], half_width);
        }
    }
    return .{ .width = @intCast(half_width), .height = @intCast(half_height), .pixels = output };
}

test "canonical half-scale filter preserves a solid opaque input at the borders" {
    const row: [16]Pixel = @splat(.{ 16, 95, 215, 255 });
    for (0..row.len / 2) |x| {
        const weights: Weights = .halfScale(x, row.len);
        try std.testing.expectEqual(row[0], weights.apply(&row, 1));
    }
}
