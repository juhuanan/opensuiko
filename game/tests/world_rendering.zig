const std = @import("std");
const world = @import("world");
const allocator = std.testing.allocator;
const world_view = @import("world_view");
const content = @import("world_fixtures.zig").content;

test "world presentation schema validates terrain, exact world Hero poses and image bounds" {
    const data = try world_view.load(allocator, world_view.zon);
    defer data.deinit();
    try std.testing.expectEqual(@as(usize, 36), data.value.poses.len);
    try data.value.validateAtlas(256, 368);
    try std.testing.expectError(error.InvalidWorldAtlas, data.value.validateAtlas(255, 368));
    var bad = data.value;
    bad.schema = "future";
    try std.testing.expectError(error.UnsupportedWorldArt, bad.validate());
    bad = data.value;
    bad.hero_y = 120;
    try std.testing.expectError(error.InvalidWorldArt, bad.validate());
    var cells: [19200]u16 = undefined;
    @memcpy(&cells, data.value.cells);
    cells[0] = 320;
    bad = data.value;
    bad.cells = &cells;
    try std.testing.expectError(error.InvalidWorldTile, bad.validate());
}

test "world viewport, idle and start-step double clock, visible water sweep and wrap match155 original frames" {
    const art = try world_view.load(allocator, world_view.zon);
    defer art.deinit();
    const map = try content();
    defer map.deinit();
    const Step = struct { key: u16, camera: world.Cell, origin: world.PixelPoint, heading: u2, remaining: u8, travel_counter: u16, clip: u8, frame: u8, ticks: u16, counter: u32, water: u16, cells_sha256: ?[]const u8, pixels_sha256: ?[]const u8 };
    const Case = struct { name: []const u8, x: i32, y: i32, counter: u32, speed: u8, steps: []const Step };
    const cases = try @import("zon_load").parseFromSlice([]const Case, allocator, @embedFile("fixtures/synthetic/world_visual_steps.zon"), .{});
    defer cases.deinit();
    for (cases.value) |case| {
        var travel: world.State = .{ .camera = .{ .x = case.x, .y = case.y }, .heading = .east, .encounters_enabled = false, .speed = if (case.speed == 2) .stallion else .normal };
        var visual = world_view.State.init(art.value);
        visual.counter = @bitCast(case.counter);
        var draws: world.Draws = .{ .values = &.{} };
        for (case.steps) |expected| {
            const input: world.Input = .{ .direction = switch (expected.key) {
                0 => null,
                0x1000 => .north,
                0x2000 => .east,
                0x4000 => .south,
                0x8000 => .west,
                else => unreachable,
            } };
            const before = travel;
            _ = try travel.tick(map.value, input, &draws, .{ .level_sum = 0 });
            try visual.step(art.value, before, travel, input);
            try std.testing.expectEqualDeep(expected.camera, travel.camera);
            try std.testing.expectEqualDeep(expected.origin, travel.originPixels());
            try std.testing.expectEqual(expected.heading, @backingInt(travel.heading));
            try std.testing.expectEqual(expected.remaining, travel.remaining);
            try std.testing.expectEqual(expected.travel_counter, travel.travel_counter);
            try std.testing.expectEqual(expected.clip, visual.clip);
            try std.testing.expectEqual(expected.frame, visual.frame);
            try std.testing.expectEqual(expected.ticks, visual.remaining);
            try std.testing.expectEqual(expected.counter, @as(u32, @bitCast(visual.counter)));
            try std.testing.expectEqual(expected.water, visual.water_tile);
            if (expected.cells_sha256) |hash| {
                var bytes: [38400]u8 = undefined;
                for (visual.cells, 0..) |cell, i| std.mem.writeInt(u16, bytes[i * 2 ..][0..2], cell, .little);
                var digest: [32]u8 = undefined;
                std.crypto.hash.sha2.Sha256.hash(&bytes, &digest, .{});
                try std.testing.expectEqualStrings(hash, &std.fmt.bytesToHex(digest, .lower));
            }
            var list: world_view.List = .{};
            try world_view.compose(art.value, travel, &visual, &list);
            try std.testing.expect(list.length >= 601 and list.length <= 673);
            try std.testing.expectEqual(@as(i32, 160), list.sprites[list.length - 1].x);
            try std.testing.expectEqual(@as(i32, 128), list.sprites[list.length - 1].y);
        }
    }
}

test "world composition draws repeating water first, clips fractional tiles and resets source reload state" {
    const art = try world_view.load(allocator, world_view.zon);
    defer art.deinit();
    const map = try content();
    defer map.deinit();
    var visual = world_view.State.init(art.value);
    visual.counter = 29;
    visual.cells[0] = 1;
    visual.cells[1] = 0;
    visual.cells[2] = 11;
    const travel: world.State = .{ .camera = .{ .x = 0, .y = 0 }, .heading = .south };
    try visual.step(art.value, travel, travel, .{});
    try std.testing.expectEqual(@as(u16, 20), visual.water_tile);
    try std.testing.expectEqualSlices(u16, &.{ 11, 0, 1 }, visual.cells[0..3]);
    var list: world_view.List = .{};
    try world_view.compose(art.value, travel, &visual, &list);
    try std.testing.expectEqual(@as(usize, 601), list.length);
    try std.testing.expectEqualDeep(art.value.tiles[20], list.sprites[0].rect);
    try std.testing.expectEqualDeep(art.value.tiles[11], list.sprites[300].rect);
    var partial = travel;
    partial.remaining = 15;
    partial.heading = .east;
    try world_view.compose(art.value, partial, &visual, &list);
    try std.testing.expectEqual(@as(usize, 631), list.length);
    try std.testing.expectEqual(@as(i32, -1), list.sprites[0].x);
    visual.reload(art.value);
    try std.testing.expectEqual(@as(i32, 1), visual.counter);
    try std.testing.expectEqual(@as(u8, 0), visual.clip);
    try std.testing.expectEqual(@as(u16, 20), visual.water_tile);
    try std.testing.expectEqualSlices(u16, art.value.cells, &visual.cells);
    var returning: world.State = .{ .camera = .{ .x = 86, .y = 84 }, .heading = .north, .mode = .field, .pending_entrance = "vb6_village" };
    try returning.leaveField(map.value);
    try std.testing.expectEqual(.east, returning.heading);
    var boat_art = art.value;
    boat_art.schema = "suikoden-crossing-art/1";
    boat_art.anchors = &.{.{ .x = 0, .y = 0 }};
    const boat_clip: [4]world_view.Frame = @splat(.{ .pose = 0, .ticks = 9 });
    boat_art.clips = @splat(&boat_clip);
    var boat_visual = world_view.State.init(boat_art);
    var boat = travel;
    boat.camera = .{ .x = 100, .y = 75 };
    boat.boat = true;
    try boat_visual.step(boat_art, boat, boat, .{});
    try std.testing.expectEqual(@as(u16, 8), boat_visual.remaining);
    var moving_boat = boat;
    moving_boat.remaining = 15;
    try boat_visual.step(boat_art, boat, moving_boat, .{ .direction = .south });
    try std.testing.expectEqual(@as(u16, 6), boat_visual.remaining);
    try world_view.compose(boat_art, moving_boat, &boat_visual, &list);
}
