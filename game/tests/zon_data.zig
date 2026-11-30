const std = @import("std");
const field = @import("field");

test "embedded ZON inn rules validate" {
    const inn = field.inn.embedded();
    try inn.validate();
}

test "native New Game seed cannot be attached to an unrelated field package" {
    const new_game = @import("new_game");
    const bytes = @import("new_game_data").zon;
    try new_game.verifyCanonical(bytes);
    try std.testing.expectError(error.CanonicalSeedMismatch, new_game.verifyCanonical(bytes[0 .. bytes.len - 1]));
    const allocator = std.testing.allocator;
    const fixture = try field.load(allocator, @embedFile("fixtures/journey_room.json"));
    defer fixture.deinit();
    try std.testing.expectError(error.NewGameEntryMismatch, new_game.load(allocator, bytes, fixture.value));
}

test "both source world rules load from native ZON with fixture parity" {
    const world = @import("world");
    const allocator = std.testing.allocator;
    for ([_][]const u8{ world.json, world.json_c }) |reference| {
        const legacy = try world.load(allocator, reference);
        defer legacy.deinit();
        const native = try std.fmt.allocPrint(allocator, "{f}", .{std.zon.fmt(legacy.value, .{})});
        defer allocator.free(native);
        const loaded = try world.load(allocator, native);
        defer loaded.deinit();
        try std.testing.expectEqualDeep(legacy.value, loaded.value);
    }
}
