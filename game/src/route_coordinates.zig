//! Field coordinates and the tagged coordinate domains in route packets.

pub const half_cell_pixels = 8;

pub const FieldPixel = struct { x: i32, y: i32 };

pub const HalfCell = struct {
    x: i32,
    y: i32,

    pub fn toPixels(self: HalfCell) FieldPixel {
        return .{ .x = halfCellsToPixels(self.x), .y = halfCellsToPixels(self.y) };
    }
};

pub fn halfCellsToPixels(cells: i32) i32 {
    return cells * half_cell_pixels;
}

/// For aligned field positions and dimensions.
pub fn pixelsToHalfCells(pixels: i32) i32 {
    return @divTrunc(pixels, half_cell_pixels);
}

pub const Domain = enum { half_cell, field_pixel, world_cell };
pub const Coordinate = struct { domain: Domain, x: i32, y: i32 };
pub const Rectangle = struct { domain: Domain, x: i32, y: i32, w: i32, h: i32 };

pub const Contracts = struct {
    half_cell: []const u8,
    field_pixel: []const u8,
    world_cell: []const u8,
};
