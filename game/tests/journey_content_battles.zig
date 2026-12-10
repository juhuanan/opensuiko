const std = @import("std");
const content = @import("journey_content");
const journey = @import("journey");
const battle = @import("battle");
const field = @import("field");
const support = @import("journey_content_fixtures.zig");
const field_events_path = support.field_events_path;
const fixtures = support.fixtures;
const writeFieldBattle = support.writeFieldBattle;
const waitForBattleMenu = support.waitForBattleMenu;

test "package field battle admits a room event after a real step and resumes it after escape" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    var diagnostic: content.Diagnostic = .{};
    try writeFieldBattle(io, temp.dir, "missing_encounter", .silent);
    try std.testing.expectError(error.UnknownEncounter, content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic));
    try std.testing.expectEqualStrings(field_events_path, diagnostic.path);
    try writeFieldBattle(io, temp.dir, "area_a_1", .escape_branch);
    var loaded = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer loaded.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot: @import("journey_boot").Boot = .{
        .allocator = std.testing.allocator,
        .path = @constCast(""),
        .save_path = null,
        .bundle = loaded,
        .party = null,
        .members = &members,
        .state = undefined,
    };
    var state = try boot.newFixtureState(.episode);
    const world = &state.field_state;
    const rooms = try std.testing.allocator.dupe(field.Room, state.package.rooms);
    defer std.testing.allocator.free(rooms);
    rooms[world.room].exits = &.{.{
        .x = 256,
        .y = 208,
        .w = 8,
        .h = 8,
        .room = "vb6_village",
        .spawn_x = 400,
        .spawn_y = 264,
        .direction = .right,
    }};
    state.package.rooms = rooms;
    const balance = world.progress.money;
    const fallback = [_]journey.Trigger{.{ .id = "overlapping_fallback", .room = "vb6_inn", .x = 256, .y = 208, .w = 8, .h = 8, .encounter = "area_a_2", .flag = .forest_battle_one_won }};
    state.data.encounters = &fallback;
    for (0..state.package.step_ticks) |step| {
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right }, .menu = step + 1 == state.package.step_ticks }, .{});
        try std.testing.expectEqual(.field, state.mode);
        try std.testing.expectEqual(step + 1 == state.package.step_ticks, state.field_event != null);
    }
    try std.testing.expectEqual(@as(i32, 256), world.x);
    try std.testing.expect(!world.walking);
    try std.testing.expectEqual(.closed, state.menu.phase);
    try std.testing.expect(!state.menu.pending);
    try std.testing.expectEqual(@as(u8, 4), world.progress.story.scenario.?.scenario[1]);
    const before_scene = world.scene_ticks;
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(before_scene +% 1, world.scene_ticks);
    for (0..8) |_| {
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
        if (state.mode == .battle) break;
    }
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqualStrings("area_a_1", state.combat.content.encounters[state.combat.encounter].id);
    try std.testing.expectEqual(@as(i32, 256), world.x);
    try std.testing.expectEqual(@as(u8, 6), world.progress.story.scenario.?.scenario[1]);
    try std.testing.expect(state.combat.canLetGo());
    const before_combat = world.scene_ticks;
    try waitForBattleMenu(&state);
    _ = try state.tickWithFieldEvents(.{}, .{ .down = true });
    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.escaped, state.combat.phase);
    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.field, state.mode);
    try std.testing.expectEqual(before_combat, world.scene_ticks);
    try std.testing.expectEqual(@as(u8, 6), world.progress.story.scenario.?.scenario[1]);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(before_combat +% 1, world.scene_ticks);
    try std.testing.expectEqual(@as(u8, 6), world.progress.story.scenario.?.scenario[1]);
    const snapshot = try journey.Snapshot.capture(state);
    try snapshot.apply(&state);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event == null);
    try std.testing.expectEqual(balance, world.progress.money);
    try std.testing.expectEqual(@as(u8, 6), world.progress.story.scenario.?.scenario[1]);
    try std.testing.expectEqual(@as(u64, 1), loaded.room_battles.?.serial);

    world.progress.story.scenario.?.scenario[1] = 0;
    state.combat.progress.story.scenario.?.scenario[1] = 0;
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event == null);
    try std.testing.expectEqual(@as(u64, 1), loaded.room_battles.?.serial);
    for (0..state.package.step_ticks) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .left } }, .{});
    for (0..state.package.step_ticks) |step| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right }, .menu = step + 1 == state.package.step_ticks }, .{});
    try std.testing.expectEqualStrings("vb6_village", state.package.rooms[world.room].id);
    try std.testing.expect(state.field_event == null);
    try std.testing.expectEqual(.root, state.menu.phase);
    try snapshot.apply(&state);

    world.progress.story.scenario.?.scenario[1] = 4;
    state.combat.progress.story.scenario.?.scenario[1] = 4;
    state.data.field_encounters = .{
        .schema = "suikoden-field-movement-encounters/1",
        .rooms = &.{.{ .room = "vb6_inn", .rate = 1, .counter_threshold = 1, .candidates = &.{.{ .id = "area_a_2", .enemy_level_sum = 15 }} }},
    };
    state.field_encounter_clock = .{ .ready = true, .updates = 2 };
    const before_encounter = state.combat.random;
    for (0..8) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.mode == .battle) break;
    } else return error.MissingScriptedBattle;
    try std.testing.expectEqualStrings("area_a_1", state.combat.content.encounters[state.combat.encounter].id);
    try std.testing.expectEqualDeep(before_encounter, state.combat.random);
    for (state.combat.progress.party.items()) |member| {
        member.hp = 0;
        member.status = .unconscious;
    }
    state.combat.phase = .defeat;
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(.defeat, state.mode);
    try std.testing.expect(state.defeatContinuesScene());
    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.field, state.mode);
    try std.testing.expect(state.checkpoint == null and state.scripted_battle == null);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqual(@as(u8, 14), world.progress.story.scenario.?.scenario[1]);
    try std.testing.expectEqual(@as(i32, 256), world.x);
    try std.testing.expectEqual(balance, world.progress.money);
    try std.testing.expectEqual(@as(u16, 0), world.progress.party.at(0).hp);

    try writeFieldBattle(io, temp.dir, "area_a_1", .terminal_defeat);
    var terminal = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer terminal.deinit();
    boot.bundle = terminal;
    state = try boot.newFixtureState(.episode);
    for (0..state.package.step_ticks + 8) |_| {
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
        if (state.mode == .battle) break;
    } else return error.MissingScriptedBattle;
    try std.testing.expect(!state.scripted_battle.?.opening and state.defeatEndsRun());
    state.combat.phase = .defeat;
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.game_over, state.mode);
    try std.testing.expect(state.checkpoint == null and state.field_event == null and state.scripted_battle == null);
    try std.testing.expectEqual(@as(u8, 6), world.progress.story.scenario.?.scenario[1]);
}

test "scripted duel outcomes and war completion resume field branches and persist" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const cases = [_]struct { encounter: []const u8, duel_result_mask: u8 }{
        .{ .encounter = "duel:pahn_teo", .duel_result_mask = 1 },
        .{ .encounter = "duel:pahn_teo", .duel_result_mask = 2 },
        .{ .encounter = "war:teo_before_fire_spear", .duel_result_mask = 0 },
    };
    for (cases) |case| {
        errdefer std.debug.print("Returning from {s} with duel result mask {d}\n", .{ case.encounter, case.duel_result_mask });
        var temp = std.testing.tmpDir(.{});
        defer temp.cleanup();
        try fixtures(io, temp.dir);
        try writeFieldBattle(io, temp.dir, case.encounter, .escape_branch);
        var diag: content.Diagnostic = .{};
        var loaded = try content.Bundle.load(allocator, io, temp.dir, &diag);
        defer loaded.deinit();
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var boot: @import("journey_boot").Boot = .{
            .allocator = allocator,
            .path = @constCast(""),
            .save_path = null,
            .bundle = loaded,
            .party = null,
            .members = &members,
            .state = undefined,
        };
        var state = try boot.newFixtureState(.episode);
        defer state.releaseRestoredSave();
        defer state.deinitActiveModes();
        if (case.duel_result_mask == 1) {
            for (state.combat.progress.party.items(), 0..) |member, index| {
                if (!std.mem.eql(u8, member.id, "pahn")) continue;
                state.combat.characterMut(index).stats.attack = 999;
                state.combat.characterMut(index).stats.defense = 999;
            }
        }
        const expected_mode: journey.Mode = if (case.duel_result_mask != 0) .duel else .war;
        for (0..state.package.step_ticks + 8) |_| {
            _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
            if (state.mode != .field) break;
        }
        try std.testing.expectEqual(expected_mode, state.mode);
        const expected_audio: @TypeOf(state.audioScene()) = if (expected_mode == .duel) .duel else .war;
        try std.testing.expectEqual(expected_audio, state.audioScene());
        try std.testing.expect(state.defeatContinuesScene());
        for (0..4000) |_| {
            if (state.mode != expected_mode) break;
            if (state.active_duel) |*active| {
                const selecting = active.state.phase == .choosing;
                const defend = case.duel_result_mask == 2 and selecting and active.state.selected != .defend;
                _ = try state.tickWithFieldEvents(.{}, .{
                    .down = defend,
                    .confirm = (selecting and !defend) or active.state.phase == .finished,
                });
            } else if (state.active_war) |*active| {
                const engine = &active.session.engine;
                const confirm = switch (engine.phase) {
                    .scripted => if (engine.script) |script| script.phase == engine.scenario.lifecycle.wait_phase else false,
                    .result => true,
                    else => false,
                };
                _ = try state.tickWithFieldEvents(.{}, .{ .confirm = confirm });
            }
        }
        try std.testing.expectEqual(.field, state.mode);
        try std.testing.expectEqual(.field, state.audioScene());
        try std.testing.expect(state.active_duel == null and state.active_war == null);
        try std.testing.expect(state.scripted_battle == null);
        for (0..8) |_| {
            if (state.field_event == null) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
        }
        try std.testing.expect(state.field_event == null);
        const story = state.field_state.progress.story.scenario.?;
        try std.testing.expectEqual(@as(u8, if (case.duel_result_mask == 2) 14 else 7), story.scenario[1]);
        try std.testing.expectEqual(case.duel_result_mask, story.scenario[34] & 3);
        try std.testing.expectEqualDeep(story, state.combat.progress.story.scenario.?);
        try journey.save(io, allocator, temp.dir, state);
        var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
        boot.members = &fresh_members;
        var restored = try boot.newFixtureState(.episode);
        defer restored.releaseRestoredSave();
        try journey.restore(io, allocator, temp.dir, &restored);
        try std.testing.expectEqualDeep(story, restored.field_state.progress.story.scenario.?);
    }
}

test "journey Unite bundle reaches new battle state and saves refuse changed content" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try fixtures(io, temp.dir);
    try temp.dir.writeFile(io, .{ .sub_path = "battle/unites.zon", .data = try @import("canonical_fixtures.zig").read("battle/unites.zon") });
    var diagnostic: content.Diagnostic = .{};
    var bundle = try content.Bundle.load(std.testing.allocator, io, temp.dir, &diagnostic);
    defer bundle.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot = @import("journey_boot").Boot{ .allocator = std.testing.allocator, .path = @constCast(""), .save_path = null, .bundle = bundle, .party = null, .members = &members, .state = undefined };
    var fresh = try boot.newFixtureState(.episode);
    try std.testing.expect(fresh.combat.unite_actors == bundle.unite_actors);
    try std.testing.expectEqual(@as(usize, 32), fresh.combat.unite_actors.?.unites.len);
    const snapshot = try journey.Snapshot.capture(fresh);
    try std.testing.expectEqualStrings("suikoden-journey-save/43", snapshot.schema);
    try std.testing.expect(snapshot.spell_scene_hash == null and snapshot.unite_actor_hash != null);
    try std.testing.expectEqual(try bundle.unite_actors.?.digest(), snapshot.unite_actor_hash.?);
    try journey.save(io, std.testing.allocator, temp.dir, fresh);
    const saved = try temp.dir.readFileAlloc(io, journey.filename, std.testing.allocator, .limited(256 * 1024));
    defer std.testing.allocator.free(saved);
    const decoded = try journey.decodeSnapshot(std.testing.allocator, saved, fresh);
    defer decoded.deinit();
    try decoded.value.apply(&fresh);
    try std.testing.expect(fresh.combat.unite_actors == bundle.unite_actors);
    var wrong = snapshot;
    wrong.unite_actor_hash.?[0] ^= 1;
    try std.testing.expectError(error.UniteActorContentMismatch, wrong.apply(&fresh));
    fresh.combat.unite_actors = null;
    try std.testing.expectError(error.UniteActorContentMismatch, snapshot.apply(&fresh));
    try std.testing.expectError(error.UniteActorContentMismatch, journey.save(io, std.testing.allocator, temp.dir, fresh));
    const retained = try temp.dir.readFileAlloc(io, journey.filename, std.testing.allocator, .limited(256 * 1024));
    defer std.testing.allocator.free(retained);
    try std.testing.expectEqualStrings(saved, retained);
    try std.testing.expect(diagnostic.cause == null);
}
