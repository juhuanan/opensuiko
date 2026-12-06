//! Battle actor host tests.

comptime {
    _ = @import("battle_actor_camera.zig");
    _ = @import("battle_actor_commander.zig");
    _ = @import("battle_actor_effects.zig");
    _ = @import("battle_actor_lifecycle.zig");
    _ = @import("battle_actor_movement.zig");
    _ = @import("battle_actor_projectiles.zig");
    _ = @import("battle_actor_rabbit.zig");
    _ = @import("battle_actor_runes.zig");
    _ = @import("battle_actor_status.zig");
    _ = @import("battle_actor_unites.zig");
}

test "current enemy bindings reject actor schema versions 31 through 39" {
    const std = @import("std");
    const parsed = try @import("battle_fixtures.zig").loadUnitesActors();
    defer parsed.deinit();
    inline for (31..40) |version| {
        var bundle = parsed.value;
        bundle.schema = std.fmt.comptimePrint("suikoden-unite-actors/{d}", .{version});
        errdefer std.debug.print("actor schema version {d}\n", .{version});
        try std.testing.expectError(error.InvalidUniteBindings, bundle.validate());
    }
}
