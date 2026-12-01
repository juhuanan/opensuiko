const std = @import("std");
const h = @import("battle_systems/helpers.zig");
const scene_fixtures = @import("battle_systems/unite_scene_fixtures.zig");
const loadSpellScenes = @import("battle_fixtures.zig").loadSpellScenes;
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const battle = h.battle;
const field = h.field;
const Tape = h.Tape;

test "Fisherman action camera inherits the selected round block for either owner" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try h.journeyScenes(arena.allocator(), effects.value);
    var view = content.value;
    view.initial_party = &.{ "tai_ho", "gremio", "pahn", "viktor", "yam_koo", "hero" };
    const encounter = for (view.encounters, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.id, "area_b_3")) break index;
    } else return error.MissingViewportFixture;
    const target = 3;
    try std.testing.expectEqualDeep(battle.Position{ .x = -168, .y = 60, .z = 0 }, view.encounters[encounter].positions[target]);

    const round_scales = [_]i32{ 2816, 4096, 5376 };
    const round_angles = [_][3]i32{ .{ -704, 0, 640 }, .{ -768, 0, 608 }, .{ -864, 0, 800 } };
    for ([_]usize{ 0, 4 }) |owner| for (round_scales, round_angles, 0..) |scale, angles, choice| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.encounter = encounter;
        combat.startEncounter();
        combat.round = 2;
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&packet);
        combat.choose(owner);
        combat.queue(.{ .unite = target });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        while (combat.phase == .command) combat.queue(.defend);
        var tape: Tape = .{};
        var draws = tape.init();
        tape.values[0] = @intCast(choice);
        try combat.tickReplay(.{ .confirm = true }, &draws);
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(?u8, @intCast(choice)), combat.round_camera_choice);
        try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        try std.testing.expectEqual([4]u16{ 29, 29, 29, 29 }, combat.actor_camera.?.remaining);
        combat.acted = @splat(true);
        combat.acted[owner] = false;
        const next_actor = combat.partyCount();
        for (0..180) |_| {
            try combat.tickReplay(.{}, &draws);
            if (!combat.hasLiveUniteActors()) continue;
            if (combat.effectTicks() == 0) combat.acted[next_actor] = false;
            if (combat.effectTicks() == 12) {
                var without_request = combat;
                without_request.actor_camera = null;
                const action_camera = battle.layout.currentCamera(without_request);
                without_request.active = null;
                try std.testing.expectEqual(battle.layout.currentCamera(without_request), action_camera);
            }
            if (combat.effectTicks() == 83) break;
        } else return error.MissingUniteImpact;

        const camera = battle.layout.currentCamera(combat);
        try std.testing.expectEqual([3]i32{ -168, 60, 0 }, camera.focus);
        try std.testing.expectEqual(angles, camera.angles);
        try std.testing.expectEqual([3]i32{ scale, scale, scale }, camera.scale);
        if (choice == 0) for ([_]usize{ 0, 4 }) |member| {
            const layout = battle.layout.actorLayout(combat, member);
            const left = layout.point.x - @as(f32, @floatFromInt(layout.sprite.anchor_x)) * layout.scale;
            const right = left + @as(f32, @floatFromInt(layout.sprite.rect.w)) * layout.scale;
            const top = layout.point.y - @as(f32, @floatFromInt(layout.sprite.anchor_y)) * layout.scale;
            const bottom = top + @as(f32, @floatFromInt(layout.sprite.rect.h)) * layout.scale;
            try std.testing.expect(left >= 8 and right <= 632);
            try std.testing.expect(top >= battle.layout.viewport_top and bottom <= battle.layout.viewport_top + battle.layout.viewport_height);
        };

        for (0..40) |_| {
            try combat.tickReplay(.{}, &draws);
            if (combat.coordinator.?.stage == .check) break;
        } else return error.MissingFollowingAction;
        try std.testing.expectEqual(next_actor, combat.coordinator.?.cached.?.actor);
        try std.testing.expect(combat.active == null and combat.hasUniteReturns());
        try std.testing.expect(combat.coordinator.?.cross_side_pending and combat.coordinator.?.completed);
        const before = combat.actor_camera.?;
        try std.testing.expectEqual([4]u16{ 0, 0, 0, 0 }, before.remaining);
        const round_x = if (choice == 0) @as(i32, -32 * 4096) else 0;
        const cursor = draws.cursor;

        combat.coordinator.?.completed = false;
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(.check, combat.coordinator.?.stage);
        try std.testing.expectEqualDeep(before, combat.actor_camera.?);

        combat.coordinator.?.completed = true;
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(.dispatch, combat.coordinator.?.stage);
        try std.testing.expectEqual(next_actor, combat.coordinator.?.current_actor);
        try std.testing.expect(combat.hasUniteReturns());
        try std.testing.expectEqual(cursor, draws.cursor);
        try std.testing.expectEqual([4]u16{ 19, 19, 19, 19 }, combat.actor_camera.?.remaining);
        try std.testing.expectEqual([3]i32{ round_x, 0, 0 }, combat.actor_camera.?.target[0]);
        try std.testing.expectEqual(before.current[0][0] + @divTrunc(round_x - before.current[0][0], 20), combat.actor_camera.?.current[0][0]);
    };
}

test "ordinary journey export runs Flash Master pupil and Couple with its own actor library" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const packet = try scene_fixtures.withArt(effects, .{
        .schema = "suikoden-spell-scenes/48",
        .spell = try scene_fixtures.flashScene(effects),
        .impact = scene_fixtures.couple_impact,
    });
    const parties = [_][6][]const u8{
        .{ "liukan", "fukien", "kai", "hero", "gremio", "pahn" },
        .{ "hero", "kai", "gremio", "pahn", "viktor", "yam_koo" },
        .{ "eileen", "lepant", "hero", "gremio", "pahn", "viktor" },
        .{ "eileen", "lepant", "hero", "gremio", "pahn", "viktor" },
    };
    for (parties, [_]u8{ 10, 31, 16, 16 }, [_]usize{ 0, 0, 0, 1 }) |party, record, owner| {
        var view = content.value;
        view.initial_party = &party;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        combat.encounter = 1;
        combat.startEncounter();
        for (0..combat.enemyCount()) |enemy| combat.enemy_hp[enemy] = 5000;
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&packet);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = record;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        combat.action_ticks = 100;
        var tape = Tape{};
        var draws = tape.init();
        var hit = false;
        for (0..700) |_| {
            try combat.tickReplay(.{}, &draws);
            if (combat.enemy_hp[0] < 5000) hit = true;
            if (combat.uniteBoundaryFor(owner) == null) break;
        }
        try std.testing.expect(hit and combat.uniteBoundaryFor(owner) == null);
    }
}
