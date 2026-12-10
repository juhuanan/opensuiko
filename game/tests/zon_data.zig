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
    const fixture = try field.load(allocator, @embedFile("fixtures/synthetic/room.zon"));
    defer fixture.deinit();
    try std.testing.expectError(error.NewGameEntryMismatch, new_game.load(allocator, bytes, fixture.value));
}

test "both source world rules load from native ZON with fixture parity" {
    const world = @import("world");
    const allocator = std.testing.allocator;
    const canonical = @import("canonical_fixtures.zig");
    for ([_][]const u8{ "world_b.json", "world_c.json" }, [_][]const u8{ world.zon, world.zon_c }) |subpath, native| {
        const legacy = try world.load(allocator, try canonical.readOptionalGameReference(subpath));
        defer legacy.deinit();
        const loaded = try world.load(allocator, native);
        defer loaded.deinit();
        try std.testing.expectEqualDeep(legacy.value, loaded.value);
    }
}
