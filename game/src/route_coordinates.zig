//! Coordinate domains and activation bounds for field and world travel.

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
pub const Coordinate = struct {
    domain: Domain,
    x: i32,
    y: i32,

    pub fn inBounds(self: Coordinate, world_max: i32) bool {
        const limit: i32 = switch (self.domain) {
            .half_cell => 255,
            .field_pixel => halfCellsToPixels(255),
            .world_cell => world_max,
        };
        return self.x >= 0 and self.y >= 0 and self.x <= limit and self.y <= limit;
    }
};

pub const Destination = struct {
    location_id: []const u8,
    source_spawn: Coordinate,
    spawn: Coordinate,

    pub fn hasDomains(self: Destination, world: bool) bool {
        return if (world)
            self.source_spawn.domain == .world_cell and self.spawn.domain == .world_cell
        else
            self.source_spawn.domain == .half_cell and self.spawn.domain == .field_pixel;
    }

    pub fn matchesSource(self: Destination) bool {
        const scale: i64 = if (self.source_spawn.domain == .half_cell) half_cell_pixels else 1;
        return self.spawn.x == self.source_spawn.x * scale and self.spawn.y == self.source_spawn.y * scale;
    }
};

pub const Rectangle = struct { domain: Domain, x: i32, y: i32, w: i32, h: i32 };

pub const Contracts = struct {
    half_cell: []const u8,
    field_pixel: []const u8,
    world_cell: []const u8,
};

/// The two route catalogues use different enum ordinals for up and down.
pub fn Trigger(comptime Direction: type) type {
    return struct {
        kind: enum { field_rectangle, world_point, ordinary_event },
        rectangle: ?Rectangle = null,
        point: ?Coordinate = null,
        direction: ?Direction = null,

        pub const FieldInput = struct { position: Coordinate, direction: ?Direction = null };
        pub const Input = union(enum) { field_rectangle: FieldInput, world_point: Coordinate, ordinary_event: void };

        pub fn matches(self: @This(), input: Input) bool {
            return switch (input) {
                .field_rectangle => |field| blk: {
                    if (self.kind != .field_rectangle or field.position.domain != .field_pixel) return false;
                    if (self.direction != null and self.direction != field.direction) return false;
                    const rect = self.rectangle orelse return false;
                    break :blk field.position.x >= rect.x and field.position.x < rect.x + rect.w and
                        field.position.y >= rect.y and field.position.y < rect.y + rect.h;
                },
                .world_point => |cell| blk: {
                    if (self.kind != .world_point or cell.domain != .world_cell) return false;
                    const anchor = self.point orelse return false;
                    // A world point activates from any cell in its 2x2 footprint.
                    break :blk cell.x >= anchor.x and cell.x <= anchor.x + 1 and
                        cell.y >= anchor.y and cell.y <= anchor.y + 1;
                },
                .ordinary_event => self.kind == .ordinary_event,
            };
        }
    };
}
