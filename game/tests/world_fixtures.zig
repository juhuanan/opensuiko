const std = @import("std");
const world = @import("world");
const allocator = std.testing.allocator;
const battle = @import("battle");
const world_battle = @import("world_battle");
const field = @import("field");
const world_field = @import("world_field");
const canonical = @import("canonical_fixtures.zig");

pub fn content() !world.ParsedContent {
    return world.load(allocator, world.zon);
}

pub const CombatFixture = struct {
    map: world.ParsedContent,
    overlay: world_battle.ParsedData,
    base: battle.ParsedContent,
    rooms: field.ParsedPackage,
    items: field.items.ParsedRules,
    pub fn open() !CombatFixture {
        const map = try content();
        errdefer map.deinit();
        const overlay = try world_battle.load(allocator, world_battle.zon);
        errdefer overlay.deinit();
        const base = try battle.load(allocator, @embedFile("fixtures/journey_battle.zon"));
        errdefer base.deinit();
        const rooms = try field.load(allocator, try canonical.episodeRoom());
        errdefer rooms.deinit();
        const items = try field.items.load(allocator, field.items.zon);
        return .{ .map = map, .overlay = overlay, .base = base, .rooms = rooms, .items = items };
    }
    pub fn deinit(self: CombatFixture) void {
        self.map.deinit();
        self.overlay.deinit();
        self.base.deinit();
        self.rooms.deinit();
        self.items.deinit();
    }
};

pub fn finishEntrance(adapter: *world_battle.Adapter, session: *world_field.Session, combat: *battle.State, draws: *world.Draws, receipt: *u64) !void {
    const before = draws.*;
    for (0..100) |_| {
        if (combat.phase != .entering) break;
        _ = try adapter.tickTransactional(session, combat, .{}, draws, receipt);
    }
    try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
    try std.testing.expectEqualDeep(before, draws.*);
}
