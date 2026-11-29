//! Source collision grid used by qualified field-event safe-exit lowering.
//!
//! This ports the ground-footprint half of `export_first_room.walkable_grid`:
//! section terrain nibbles plus static scenery masks, combined exactly as
//! MAIN 0x8012DB9C. It does not compose or export room art. The multi-level
//! spiral/bridge reachability extensions are not needed by VA8 room 5 and are
//! deliberately not guessed here.

const std = @import("std");

const overlay_base: u32 = 0x80010000;

pub const Error = error{
    SourceShort,
    InvalidCollision,
    OutOfMemory,
};

pub const Point = struct { x: i64, y: i64 };

pub const Grid = struct {
    width: usize,
    height: usize,
    /// Row-major half-cell occupancy: 1 is walkable, 0 is solid.
    cells: []u8,

    pub fn deinit(self: Grid, allocator: std.mem.Allocator) void {
        allocator.free(self.cells);
    }

    /// Canonical fallback: minimum Manhattan distance, with row-major ties.
    pub fn nearestWalkable(self: Grid, x: u8, y: u8) ?Point {
        return self.nearestWalkablePixels(@as(i64, x) * 8, @as(i64, y) * 8);
    }

    pub fn nearestWalkablePixels(self: Grid, x: i64, y: i64) ?Point {
        const hx = @divFloor(x, 8);
        const hy = @divFloor(y, 8);
        if (hx >= 0 and hy >= 0) {
            const cx: usize = @intCast(hx);
            const cy: usize = @intCast(hy);
            if (cx < self.width and cy < self.height and self.cells[cy * self.width + cx] == 1) return .{ .x = x, .y = y };
        }
        var best: ?Point = null;
        var distance: u64 = std.math.maxInt(u64);
        for (self.cells, 0..) |cell, i| {
            if (cell != 1) continue;
            const cx: i64 = @intCast(i % self.width);
            const cy: i64 = @intCast(i / self.width);
            const d = @abs(cx - hx) + @abs(cy - hy);
            if (d >= distance) continue;
            distance = d;
            best = .{ .x = cx * 8, .y = cy * 8 };
        }
        return best;
    }
};

pub const SceneryRecord = struct {
    index: usize,
    offset: usize,
    x_half: u8,
    y_half: u8,
    kind: u8,
    order: u8,
    b4: u8,
};

pub const Object = struct {
    index: usize = 0,
    offset: usize = 0,
    x_half: u8,
    y_half: u8,
    kind: u8 = 0,
    width: usize,
    height: usize,
    order: u8,
    level: u8,
    mask: []const u8,
};

fn readU16(data: []const u8, offset: usize) !u16 {
    if (offset + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

fn readU32(data: []const u8, offset: usize) !u32 {
    if (offset + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}

fn pointerAt(data: []const u8, offset: usize) !?usize {
    const address = try readU32(data, offset);
    if (address < overlay_base) return null;
    const target: usize = @intCast(address - overlay_base);
    if (target >= data.len) return null;
    return target;
}

pub fn sceneryRecord(data: []const u8, offset: usize, index: usize) !SceneryRecord {
    if (offset + 5 > data.len) return error.InvalidCollision;
    return .{
        .index = index,
        .offset = offset,
        .x_half = data[offset],
        .y_half = data[offset + 1],
        .kind = data[offset + 2],
        .order = data[offset + 3],
        .b4 = data[offset + 4],
    };
}

pub fn sceneryRecords(allocator: std.mem.Allocator, data: []const u8, section: usize) ![]SceneryRecord {
    const count = try readU16(data, section + 0x24);
    if (count == 0) return &.{};
    if (count > 1024) return error.InvalidCollision;
    const records = (try pointerAt(data, section + 0x28)) orelse return &.{};
    if (records + @as(usize, count) * 5 > data.len) return error.InvalidCollision;
    const out = try allocator.alloc(SceneryRecord, count);
    for (out, 0..) |*slot, i| {
        slot.* = try sceneryRecord(data, records + i * 5, i);
    }
    return out;
}

pub fn sceneryTemplate(data: []const u8, section: usize, template: u8) !SceneryRecord {
    if (section + 0x2c > data.len) return error.InvalidCollision;
    const count = try readU16(data, section + 0x24);
    if (count > 1024) return error.InvalidCollision;
    const table = (try pointerAt(data, section + 0x28)) orelse return error.InvalidCollision;
    const index = @as(usize, count) + template;
    return sceneryRecord(data, table + index * 5, index);
}

pub fn terrainQuery(data: []const u8, section: usize, x: usize, y: usize) !u16 {
    const tile_width = try readU16(data, section);
    const tiles = (try pointerAt(data, section + 0x14)) orelse return error.InvalidCollision;
    const terrain_packed = (try pointerAt(data, section + 0x30)) orelse return error.InvalidCollision;
    var result: u16 = 0;
    for (0..4) |bit| {
        const dx: usize = if (bit & 1 != 0) 1 else 0;
        const dy: usize = if (bit & 2 != 0) 1 else 0;
        const cx = x + dx;
        const cy = y + dy;
        const tile_index = (cy / 2) * @as(usize, tile_width) + cx / 2;
        const code = try readU16(data, tiles + 2 * tile_index);
        const packed_index = @as(usize, code) / 2;
        if (packed_index >= data.len - terrain_packed) return error.InvalidCollision;
        const nibble_shift: u3 = if (code & 1 == 0) 4 else 0;
        const nibble = (data[terrain_packed + packed_index] >> nibble_shift) & 15;
        const solid_shift: u3 = @intCast((cy & 1) * 2 + (cx & 1));
        const solid = (nibble >> solid_shift) & 1;
        result |= @as(u16, solid) << @intCast(bit);
    }
    return result;
}

pub const SceneryQuery = struct { query: u16, surface: usize };

pub fn sceneryQueryAtLevel(objects: []const Object, x: usize, y: usize, height: u8) SceneryQuery {
    var result: u16 = 0;
    var surface: usize = 0;
    for (objects, 0..) |object, index| {
        const ox_origin = @as(i64, @intCast(x)) - @as(i64, object.x_half);
        const oy_origin = @as(i64, @intCast(y)) - @as(i64, object.y_half);
        // The query includes objects at `height` and `height + 1`.
        if ((object.level != height and object.level != height + 1) or object.order == 0 or object.order == 1 or
            ox_origin < -1 or ox_origin >= @as(i64, @intCast(object.width)) or
            oy_origin < -1 or oy_origin >= @as(i64, @intCast(object.height)) or
            result & 255 != 0) continue;
        result = 0;
        for (0..4) |bit| {
            const dx: i64 = if (bit & 1 != 0) 1 else 0;
            const dy: i64 = if (bit & 2 != 0) 1 else 0;
            const ox = ox_origin + dx;
            const oy = oy_origin + dy;
            if (ox < 0 or oy < 0 or ox >= object.width or oy >= object.height) continue;
            const value = object.mask[@as(usize, @intCast(oy)) * object.width + @as(usize, @intCast(ox))];
            result |= (@as(u16, 1) << @intCast(8 + bit)) |
                (@as(u16, value & 1) << @intCast(bit)) |
                (@as(u16, value & 2) << @intCast(3 + bit));
        }
        surface = if (result & 15 == 0) index + 1 else 0;
    }
    return .{ .query = result, .surface = surface };
}

fn sceneryQuery(objects: []const Object, x: usize, y: usize) SceneryQuery {
    return sceneryQueryAtLevel(objects, x, y, 0);
}

/// MAIN 0x8012DB9C collision combination for any level.
pub fn combineGroundAtLevel(terrain: u16, query: u16, surface: usize, level: u8) u16 {
    const low = query & 15;
    const upper = (query >> 4) & 15;
    const coverage = query >> 8;
    if (level == 0) {
        if (surface != 0 and upper & ~low != 0) return low | (terrain & ~coverage);
        return (low & ~upper) | terrain;
    }
    if (surface != 0) return (low & coverage) | (terrain & ~coverage);
    return low | (terrain & ~coverage);
}

pub fn supportAfterStep(objects: []const Object, query: u16, surface: usize, level: u8) u8 {
    if (surface != 0) {
        if (query & 0xF0 != 0) {
            const support = (surface - 1) & 255;
            return objects[support].level;
        }
        return level;
    }
    if (query == 0) return 0;
    return level;
}

pub fn loadSceneryForRecords(allocator: std.mem.Allocator, data: []const u8, section: usize, records: []const SceneryRecord) ![]Object {
    if (records.len == 0) return &.{};
    const context_count = try readU32(data, section + 0x1c);
    if (context_count == 0 or context_count > 32) return error.InvalidCollision;
    const contexts = (try pointerAt(data, section + 0x20)) orelse return error.InvalidCollision;
    const context = (try pointerAt(data, contexts)) orelse return error.InvalidCollision;
    const descriptor_table = (try pointerAt(data, context + 0x14)) orelse return error.InvalidCollision;
    const sheet_table = (try pointerAt(data, context + 0x10)) orelse return error.InvalidCollision;

    var objects: std.ArrayList(Object) = .empty;
    errdefer objects.deinit(allocator);
    for (records) |rec| {
        const descriptor = (try pointerAt(data, descriptor_table + 4 * @as(usize, rec.kind))) orelse return error.InvalidCollision;
        if (descriptor + 6 > data.len) return error.InvalidCollision;
        const sheet_index = data[descriptor + 4];
        const sheet = (try pointerAt(data, sheet_table + 4 * @as(usize, sheet_index))) orelse return error.InvalidCollision;
        if (sheet + 8 > data.len) return error.InvalidCollision;
        const pixel_width: usize = data[sheet + 2];
        const pixel_height: usize = data[sheet + 3];
        const width = pixel_width / 8;
        const height = pixel_height / 8;
        const mask_start = sheet + 8 + @as(usize, data[sheet]) * 8;
        const mask_len = width * height;
        if (mask_start + mask_len > data.len) return error.InvalidCollision;
        const mask = data[mask_start .. mask_start + mask_len];
        for (mask) |value| if (value > 3) return error.InvalidCollision;
        try objects.append(allocator, .{
            .index = rec.index,
            .offset = rec.offset,
            .x_half = rec.x_half,
            .y_half = rec.y_half,
            .kind = rec.kind,
            .width = width,
            .height = height,
            .order = rec.order,
            .level = rec.b4,
            .mask = mask,
        });
    }
    return objects.toOwnedSlice(allocator);
}

fn loadScenery(allocator: std.mem.Allocator, data: []const u8, section: usize) ![]Object {
    const records = try sceneryRecords(allocator, data, section);
    defer if (records.len > 0) allocator.free(records);
    return loadSceneryForRecords(allocator, data, section, records);
}

/// Bake the native ground footprint into row-major half-cell occupancy.
pub fn loadGroundGrid(allocator: std.mem.Allocator, data: []const u8, section: usize) !Grid {
    const width = @as(usize, try readU16(data, section)) * 2;
    const height = @as(usize, try readU16(data, section + 2)) * 2;
    if (width == 0 or height == 0 or width > 512 or height > 512) return error.InvalidCollision;
    const objects = try loadScenery(allocator, data, section);
    defer if (objects.len > 0) allocator.free(objects);
    const cells = try allocator.alloc(u8, width * height);
    errdefer allocator.free(cells);
    for (0..height) |y| {
        for (0..width) |x| {
            if (x == width - 1 or y == height - 1) {
                cells[y * width + x] = 0;
                continue;
            }
            const terrain = try terrainQuery(data, section, x, y);
            const scenery = sceneryQuery(objects, x, y);
            cells[y * width + x] = if (combineGroundAtLevel(terrain, scenery.query, scenery.surface, 0) == 0) 1 else 0;
        }
    }
    return .{ .width = width, .height = height, .cells = cells };
}

/// Bake reachable support levels for spiral stairs and static bridges (`export_first_room.area_room_walkable_grid`).
pub fn loadAreaRoomWalkableGrid(allocator: std.mem.Allocator, data: []const u8, section: usize, area_name: []const u8, room_num: u8) !Grid {
    const grid = try loadGroundGrid(allocator, data, section);
    errdefer grid.deinit(allocator);
    const base_name = if (std.mem.lastIndexOfScalar(u8, area_name, '/')) |slash| area_name[slash + 1 ..] else area_name;
    const spiral = std.mem.eql(u8, base_name, "VA4.BIN") and room_num == 6;
    const bridge_origin: ?Cell = if (std.mem.eql(u8, base_name, "VA8.BIN") and room_num == 2)
        .{ .x = 65, .y = 39 }
    else if (std.mem.eql(u8, base_name, "VA8.BIN") and room_num == 4)
        .{ .x = 49, .y = 39 }
    else if (std.mem.eql(u8, base_name, "VC1.BIN") and room_num == 7)
        .{ .x = 7, .y = 40 }
    else if (std.mem.eql(u8, base_name, "VC2.BIN") and room_num == 0)
        .{ .x = 40, .y = 92 }
    else
        null;
    if (!spiral and bridge_origin == null) return grid;

    const objects = try loadScenery(allocator, data, section);
    defer if (objects.len > 0) allocator.free(objects);
    const max_y: usize = if (spiral) 10 else grid.height - 2;
    const State = struct { x: usize, y: usize, lvl: u8 };
    var vis = std.AutoHashMap(State, void).init(allocator);
    defer vis.deinit();
    var q: std.ArrayList(State) = .empty;
    defer q.deinit(allocator);

    if (spiral) {
        if (9 < grid.height) {
            for (0..grid.width) |x| {
                if (grid.cells[9 * grid.width + x] == 1) {
                    const s: State = .{ .x = x, .y = 9, .lvl = 0 };
                    try vis.put(s, {});
                    try q.append(allocator, s);
                }
            }
        }
    } else if (bridge_origin) |origin| {
        const s: State = .{ .x = origin.x, .y = origin.y, .lvl = 0 };
        try vis.put(s, {});
        try q.append(allocator, s);
    }

    var head: usize = 0;
    const dirs = [_][2]i64{ .{ 1, 0 }, .{ -1, 0 }, .{ 0, 1 }, .{ 0, -1 } };
    while (head < q.items.len) {
        const cur = q.items[head];
        head += 1;
        for (dirs) |dir| {
            const nx_i = @as(i64, @intCast(cur.x)) + dir[0];
            const ny_i = @as(i64, @intCast(cur.y)) + dir[1];
            if (nx_i < 0 or ny_i < 0) continue;
            const nx: usize = @intCast(nx_i);
            const ny: usize = @intCast(ny_i);
            if (nx >= grid.width - 1 or ny > max_y) continue;
            const terrain = try terrainQuery(data, section, nx, ny);
            const scenery = sceneryQueryAtLevel(objects, nx, ny, cur.lvl);
            if (combineGroundAtLevel(terrain, scenery.query, scenery.surface, cur.lvl) != 0) continue;
            const nl = supportAfterStep(objects, scenery.query, scenery.surface, cur.lvl);
            const next_state: State = .{ .x = nx, .y = ny, .lvl = nl };
            if (!vis.contains(next_state)) {
                try vis.put(next_state, {});
                try q.append(allocator, next_state);
                grid.cells[ny * grid.width + nx] = 1;
            }
        }
    }
    return grid;
}

const Cell = struct { x: usize, y: usize };

/// `export_opening_field_package.outside_box_walkable`: seed inside the
/// trigger box in row-major order, then BFS in down/up/right/left order until
/// the first walkable cell outside the box. The ordering is observable because
/// it chooses the hero's post-dialogue alignment.
pub fn outsideBoxWalkable(allocator: std.mem.Allocator, grid: Grid, x0: usize, x1: usize, y0: usize, y1: usize) !?Point {
    if (x0 > x1 or y0 > y1 or x1 >= grid.width or y1 >= grid.height) return null;
    const cell_count = grid.width * grid.height;
    const seen = try allocator.alloc(bool, cell_count);
    defer allocator.free(seen);
    @memset(seen, false);
    const queue = try allocator.alloc(Cell, cell_count);
    defer allocator.free(queue);
    var head: usize = 0;
    var tail: usize = 0;
    for (y0..y1 + 1) |y| {
        for (x0..x1 + 1) |x| {
            if (grid.cells[y * grid.width + x] != 1) continue;
            seen[y * grid.width + x] = true;
            queue[tail] = .{ .x = x, .y = y };
            tail += 1;
        }
    }
    if (tail == 0) return null;
    const directions = [_][2]i64{ .{ 0, 1 }, .{ 0, -1 }, .{ 1, 0 }, .{ -1, 0 } };
    while (head < tail) {
        const cell = queue[head];
        head += 1;
        for (directions) |direction| {
            const nx = @as(i64, @intCast(cell.x)) + direction[0];
            const ny = @as(i64, @intCast(cell.y)) + direction[1];
            if (nx < 0 or ny < 0 or nx >= grid.width or ny >= grid.height) continue;
            const x: usize = @intCast(nx);
            const y: usize = @intCast(ny);
            if (grid.cells[y * grid.width + x] != 1) continue;
            if (x < x0 or x > x1 or y < y0 or y > y1) {
                return .{ .x = @as(i64, @intCast(x)) * 8, .y = @as(i64, @intCast(y)) * 8 };
            }
            if (!seen[y * grid.width + x]) {
                seen[y * grid.width + x] = true;
                queue[tail] = .{ .x = x, .y = y };
                tail += 1;
            }
        }
    }
    return null;
}

test "nearest walkable uses row-major ties and reports an empty grid" {
    var cells = [_]u8{ 0, 1, 0, 1, 0, 0 };
    const grid: Grid = .{ .width = 3, .height = 2, .cells = &cells };
    try std.testing.expectEqual(Point{ .x = 8, .y = 0 }, grid.nearestWalkable(0, 0).?);
    try std.testing.expectEqual(Point{ .x = 0, .y = 8 }, grid.nearestWalkable(0, 1).?);
    @memset(&cells, 0);
    try std.testing.expect(grid.nearestWalkable(0, 1) == null);
}

test "ground scenery query includes the next level but not higher objects" {
    const base: Object = .{ .x_half = 0, .y_half = 0, .width = 1, .height = 1, .order = 2, .level = 1, .mask = &.{1} };
    try std.testing.expectEqual(@as(u16, 0x101), sceneryQuery(&.{base}, 0, 0).query);
    var high = base;
    high.level = 2;
    try std.testing.expectEqual(@as(u16, 0), sceneryQuery(&.{high}, 0, 0).query);
}

test "safe exit preserves reference BFS ordering" {
    const allocator = std.testing.allocator;
    const cells = try allocator.alloc(u8, 25);
    defer allocator.free(cells);
    @memset(cells, 1);
    const grid = Grid{ .width = 5, .height = 5, .cells = cells };
    const point = (try outsideBoxWalkable(allocator, grid, 1, 3, 1, 3)).?;
    try std.testing.expectEqual(@as(i64, 8), point.x);
    try std.testing.expectEqual(@as(i64, 0), point.y);
}

test "one-row door exits south when north is solid" {
    const allocator = std.testing.allocator;
    const cells = try allocator.alloc(u8, 20 * 20);
    defer allocator.free(cells);
    @memset(cells, 1);
    cells[14 * 20 + 15] = 0;
    cells[14 * 20 + 16] = 0;
    cells[14 * 20 + 17] = 0;
    const grid = Grid{ .width = 20, .height = 20, .cells = cells };
    const point = (try outsideBoxWalkable(allocator, grid, 15, 17, 15, 15)).?;
    try std.testing.expectEqual(@as(i64, 120), point.x);
    try std.testing.expectEqual(@as(i64, 128), point.y);
}

test "safe exit rejects a box with no walkable seed" {
    const allocator = std.testing.allocator;
    const cells = try allocator.alloc(u8, 9);
    defer allocator.free(cells);
    @memset(cells, 0);
    const grid = Grid{ .width = 3, .height = 3, .cells = cells };
    try std.testing.expect((try outsideBoxWalkable(allocator, grid, 0, 1, 0, 1)) == null);
}

test "multi-level combineGroundAtLevel and supportAfterStep match MAIN rules" {
    const obj: Object = .{ .x_half = 0, .y_half = 0, .width = 1, .height = 1, .order = 2, .level = 1, .mask = &.{2} };
    const sq = sceneryQueryAtLevel(&.{obj}, 0, 0, 0);
    // mask 2 sets upper bit (0x10) and coverage bit (0x100), low bit is 0, so surface = 1
    try std.testing.expectEqual(@as(usize, 1), sq.surface);
    try std.testing.expectEqual(@as(u16, 0x110), sq.query);
    // level 0 with surface != 0 and upper & ~low != 0 clears covered terrain
    try std.testing.expectEqual(@as(u16, 0), combineGroundAtLevel(1, sq.query, sq.surface, 0));
    try std.testing.expectEqual(@as(u8, 1), supportAfterStep(&.{obj}, sq.query, sq.surface, 0));
    // level 1 with surface != 0 checks (low & coverage) | (terrain & ~coverage)
    try std.testing.expectEqual(@as(u16, 0), combineGroundAtLevel(1, sq.query, sq.surface, 1));
    // Stepping off scenery onto empty ground drops support level back to 0
    try std.testing.expectEqual(@as(u8, 0), supportAfterStep(&.{obj}, 0, 0, 1));
}
