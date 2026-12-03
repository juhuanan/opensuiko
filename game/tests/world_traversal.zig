const std = @import("std");
const world = @import("world");
const allocator = std.testing.allocator;
const field = @import("field");
const content = @import("world_fixtures.zig").content;

test "scripted crossing consumes decoded route four" {
    const travel = @import("travel_modes");
    const hash: [64]u8 = @splat('0');
    var controller = try travel.Controller.open(.{ .id = "first_crossing", .content_sha256 = &hash, .location = "water_region", .position = .{ .x = 119, .y = 75 }, .heading = .west });
    try controller.startRoute(4);
    for (0..20 * 16) |_| try std.testing.expect(!try controller.tickRoute());
    try std.testing.expectEqual(travel.Point{ .x = 100, .y = 74 }, controller.state.position);
    try std.testing.expect(try controller.tickRoute());
    try std.testing.expect(controller.state.selector == null);
}

test "scripted crossing resumes at the same tick from ZON and legacy JSON checkpoints" {
    const travel = @import("travel_modes");
    const checkpoint = @import("travel_checkpoint");
    const packet = try @import("route_transitions").load(allocator, @import("route_data").zon);
    defer packet.deinit();
    var controller = try travel.Controller.open(.{ .id = "crossing", .content_sha256 = packet.value.content_sha256, .location = "water_region", .position = .{ .x = 119, .y = 75 }, .heading = .west });
    try controller.startRoute(4);
    _ = try controller.tickRoute();

    const zon = try checkpoint.encode(allocator, controller);
    defer allocator.free(zon);
    try std.testing.expect(std.mem.startsWith(u8, zon, ".{"));
    const legacy = try std.json.Stringify.valueAlloc(allocator, checkpoint.Data.capture(controller), .{});
    defer allocator.free(legacy);
    for ([_][]const u8{ zon, legacy }) |bytes| {
        var loaded = try checkpoint.decode(allocator, bytes, packet.value);
        defer loaded.deinit();
        var expected = controller;
        try std.testing.expectEqual(try expected.tickRoute(), try loaded.controller.tickRoute());
        try std.testing.expectEqualDeep(expected.state, loaded.controller.state);
    }
}

test "source world-B data validates named enemies, original holes and village spawn" {
    const data = try content();
    defer data.deinit();
    try std.testing.expectEqual(@as(usize, 8), data.value.encounters.len);
    const entry = data.value.encounters[1];
    try std.testing.expectEqualStrings("flying_squirrel", entry.enemies[0].?);
    try std.testing.expect(entry.enemies[1] == null);
    try std.testing.expectEqualStrings("flying_squirrel", entry.enemies[2].?);
    try std.testing.expectEqual(@as(u16, 22), entry.enemy_level_sum);
    var bad = data.value;
    bad.walkable = "1";
    try std.testing.expectError(error.InvalidWorldContent, bad.validate());
    bad = data.value;
    bad.field_exit.x = std.math.maxInt(i32);
    try std.testing.expectError(error.InvalidWorldEntrance, bad.validate());
    bad = data.value;
    bad.schema = "future";
    try std.testing.expectError(error.UnsupportedWorldContent, bad.validate());
}

test "world heading resolution matches256 original resolver cases and requested-axis guards" {
    const Case = struct { mask: u4, heading: u2, requested: u2, accepted: bool, facing: u2 };
    const cases = try std.json.parseFromSlice([]const Case, allocator, @embedFile("fixtures/world_resolvers.json"), .{});
    defer cases.deinit();
    for (cases.value) |case| {
        var passable: [4]bool = undefined;
        for (&passable, 0..) |*pass, i| pass.* = case.mask & (@as(u4, 1) << @intCast(i)) != 0;
        const decision = world.resolve(@fromBackingInt(case.requested), @fromBackingInt(case.heading), passable);
        try std.testing.expectEqual(case.accepted, decision.accepted);
        try std.testing.expectEqual(case.facing, @backingInt(decision.heading));
    }
    for (0..256) |value| {
        const v: i32 = @intCast(value);
        try std.testing.expectEqual(value > 0, world.requestedAxisAllowed(.{ .x = 60, .y = v }, .north));
        try std.testing.expectEqual(value < 105, world.requestedAxisAllowed(.{ .x = 60, .y = v }, .south));
        try std.testing.expectEqual(value < 140, world.requestedAxisAllowed(.{ .x = v, .y = 60 }, .east));
        try std.testing.expectEqual(value > 0, world.requestedAxisAllowed(.{ .x = v, .y = 60 }, .west));
    }
}

test "world eligibility, biased partition, rune suppression and draw consumption match original gate and picker" {
    const data = try content();
    defer data.deinit();
    const Case = struct { chance: u15, pick: u15, counter: u16, party: u16, rune: bool, enabled: bool, scripted: bool, boat: bool, ready: bool, pending: bool, table: bool, accepted: bool, draws: usize, next_pending: bool, selected: ?u8 };
    const cases = try std.json.parseFromSlice([]const Case, allocator, @embedFile("fixtures/world_encounters.json"), .{});
    defer cases.deinit();
    for (cases.value) |case| {
        var state: world.State = .{ .camera = .{ .x = 86, .y = 90 }, .heading = .south, .remaining = if (case.ready) 0 else 1, .encounters_enabled = case.enabled, .scripted = case.scripted, .boat = case.boat, .encounter_pending = case.pending, .travel_counter = case.counter };
        const values = [2]u15{ case.chance, case.pick };
        var draws: world.Draws = .{ .values = &values };
        var payload = data.value;
        if (!case.table) payload.encounters = &.{};
        const selected = try state.checkEncounter(payload, &draws, case.party, case.rune);
        try std.testing.expectEqual(case.accepted, selected != null);
        try std.testing.expectEqual(case.draws, draws.cursor);
        try std.testing.expectEqual(case.next_pending, state.encounter_pending);
        if (case.selected) |index| try std.testing.expectEqualStrings(data.value.encounters[index - 1].id, state.selected.?) else try std.testing.expect(state.selected == null);
    }
}

test "world foot walking completes16 updates, arms one source encounter and retains its return position" {
    const data = try content();
    defer data.deinit();
    var state: world.State = .{ .camera = data.value.return_camera, .heading = .south };
    var draws: world.Draws = .{ .values = &.{ 0, 4095 } };
    for (0..5) |step| {
        for (0..16) |frame| {
            const event = try state.tick(data.value, .{ .direction = .south }, &draws, .{ .level_sum = 30 });
            if (step == 4 and frame == 15) {
                try std.testing.expectEqualStrings("world_b_encounter_2", event.battle_requested.id);
            } else try std.testing.expect(event == .none);
            try std.testing.expectEqual(@as(u8, @intCast(15 - frame)), state.remaining);
            try std.testing.expectEqual(@as(i32, 86 * 16), state.originPixels().x);
            try std.testing.expectEqual(@as(i32, 85 * 16 + @as(i32, @intCast(step * 16 + frame + 1))), state.originPixels().y);
        }
    }
    try std.testing.expectEqual(.battle_pending, state.mode);
    const handoff = try state.tick(data.value, .{}, &draws, .{ .level_sum = 30 });
    try std.testing.expectEqualStrings("world_b_encounter_2", handoff.battle.id);
    try std.testing.expectEqual(.battle, state.mode);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    const camera = state.camera;
    try std.testing.expect((try state.tick(data.value, .{ .direction = .south }, &draws, .{ .level_sum = 30 })) == .none);
    try state.finishBattle(.defeated);
    try std.testing.expectEqual(.battle, state.mode);
    try state.finishBattle(.fled);
    try std.testing.expectEqualDeep(camera, state.camera);
    try std.testing.expectEqual(@as(u16, 0), state.travel_counter);
    try std.testing.expect((try state.tick(data.value, .{}, &draws, .{ .level_sum = 30 })) == .none);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
}

test "Stallion foot travel takes eight updates per cell with unchanged step encounter cadence and versioned checkpoints" {
    const data = try content();
    defer data.deinit();
    var state: world.State = .{ .camera = data.value.return_camera, .heading = .south, .speed = .stallion };
    var draws: world.Draws = .{ .values = &.{ 0, 4095 } };
    for (0..40) |frame| {
        const event = try state.tick(data.value, .{ .direction = .south }, &draws, .{ .level_sum = 30 });
        try std.testing.expectEqual(@as(i32, 85 * 16 + @as(i32, @intCast((frame + 1) * 2))), state.originPixels().y);
        try std.testing.expectEqual(@as(u16, @intCast((frame + 1) / 8)), state.travel_counter);
        if (frame == 39) try std.testing.expectEqualStrings("world_b_encounter_2", event.battle_requested.id) else try std.testing.expect(event == .none);
    }
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    const checkpoint = try world.Checkpoint.capture(state, data.value, draws);
    var restored: world.State = .{ .camera = .{ .x = 0, .y = 0 }, .heading = .north };
    try checkpoint.apply(data.value, &restored, &draws);
    try std.testing.expectEqualDeep(state, restored);
    var invalid = checkpoint;
    invalid.schema = "suikoden-world-checkpoint/1";
    try std.testing.expectError(error.UnsupportedWorldCheckpoint, invalid.apply(data.value, &restored, &draws));
    invalid = checkpoint;
    invalid.state.remaining = 8;
    try std.testing.expectError(error.InvalidWorldState, invalid.apply(data.value, &restored, &draws));
    invalid = checkpoint;
    invalid.state.schema = "suikoden-world-state/1";
    try std.testing.expectError(error.UnsupportedWorldState, invalid.apply(data.value, &restored, &draws));
    try std.testing.expectEqualDeep(state, restored);
}

test "village point takes precedence over encounter checks and returns to source world camera" {
    const data = try content();
    defer data.deinit();
    var state: world.State = .{ .camera = data.value.return_camera, .heading = .north, .travel_counter = 20, .encounter_pending = true };
    var draws: world.Draws = .{ .values = &.{} };
    const event = try state.tick(data.value, .{ .direction = .north }, &draws, .{ .level_sum = 30 });
    try std.testing.expectEqualStrings("village", event.entrance_requested.destination.?);
    try std.testing.expectEqual(@as(i32, 264), event.entrance_requested.spawn_x);
    try std.testing.expectEqual(@as(i32, 344), event.entrance_requested.spawn_y);
    try std.testing.expectEqual(@as(u8, 15), state.remaining);
    try std.testing.expectEqual(.field_pending, state.mode);
    const handoff = try state.tick(data.value, .{}, &draws, .{ .level_sum = 30 });
    try std.testing.expectEqualStrings("village", handoff.entrance.destination.?);
    try std.testing.expectEqual(.field, state.mode);
    try state.leaveField(data.value);
    try std.testing.expectEqualDeep(data.value.return_camera, state.camera);
    try std.testing.expectEqual(.world, state.mode);
    // Source preload proximity keeps encounters pending without drawing while outside activation.
    state.travel_counter = 20;
    state.encounter_pending = true;
    try std.testing.expect((try state.tick(data.value, .{}, &draws, .{ .level_sum = 30 })) == .none);
    try std.testing.expect(state.encounter_pending);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "exhausted external random input rolls back atomically and a suppressed arm still consumes both draws" {
    const data = try content();
    defer data.deinit();
    var state: world.State = .{ .camera = .{ .x = 86, .y = 90 }, .heading = .south, .travel_counter = 5, .encounter_pending = true };
    const initial = state;
    var draws: world.Draws = .{ .values = &.{0} };
    try std.testing.expectError(error.RandomInputExhausted, state.tick(data.value, .{}, &draws, .{ .level_sum = 30 }));
    try std.testing.expectEqualDeep(initial, state);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    draws = .{ .values = &.{ 0, 32767 } };
    try std.testing.expect((try state.tick(data.value, .{ .encounter_arm_suppressed = true }, &draws, .{ .level_sum = 30 })) == .none);
    try std.testing.expectEqual(.world, state.mode);
    try std.testing.expectEqualStrings("world_b_encounter_8", state.selected.?);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    try std.testing.expect(!state.encounter_pending);
}

test "world component checkpoints restore stable references and external draw cursor without real saves" {
    const data = try content();
    defer data.deinit();
    for ([_]world.Draws{ .{ .values = &.{ 0, 32767, 200 } }, .{ .bios_state = 17 }, .{ .prng = .init(17) } }) |initial| {
        var state: world.State = .{ .camera = .{ .x = 86, .y = 90 }, .heading = .south, .travel_counter = 5, .encounter_pending = true };
        var draws = initial;
        _ = try state.tick(data.value, .{}, &draws, .{ .level_sum = 30 });
        try std.testing.expect(draws.cursor > initial.cursor);
        const checkpoint = try world.Checkpoint.capture(state, data.value, draws);
        const bytes = try std.json.Stringify.valueAlloc(allocator, checkpoint, .{});
        defer allocator.free(bytes);
        var restored: world.State = .{ .camera = .{ .x = 0, .y = 0 }, .heading = .north };
        var restored_draws = initial;
        const parsed = try std.json.parseFromSlice(world.Checkpoint, allocator, bytes, .{ .allocate = .alloc_always });
        defer parsed.deinit();
        try parsed.value.apply(data.value, &restored, &restored_draws);
        try std.testing.expectEqualDeep(state, restored);
        try std.testing.expectEqualDeep(draws, restored_draws);
        try std.testing.expectEqual(try draws.next(), try restored_draws.next());

        var invalid = checkpoint;
        if (initial.values.len != 0) {
            invalid.random_cursor = 100;
            try std.testing.expectError(error.InvalidRandomCursor, invalid.apply(data.value, &restored, &restored_draws));
        } else if (initial.prng != null) {
            invalid.schema = "suikoden-world-checkpoint/3";
            try std.testing.expectError(error.InvalidRandomSource, invalid.apply(data.value, &restored, &restored_draws));
        }
        try std.testing.expectEqualDeep(state, restored);
        try std.testing.expectEqualDeep(draws, restored_draws);
    }
}

test "world completion applies shared healing and poison before the encounter draws, preserving party state on return" {
    const data = try content();
    defer data.deinit();
    var members = [_]field.game_state.Member{
        .{ .id = "hero", .name = "Hero", .hp = 80, .max_hp = 100, .status = .poisoned, .rune_charges = @splat(0), .max_rune_charges = @splat(0) },
        .{ .id = "gremio", .name = "Gremio", .hp = 16, .max_hp = 17, .status = .healthy, .rune_charges = @splat(0), .max_rune_charges = @splat(0) },
    };
    var state: world.State = .{ .camera = .{ .x = 86, .y = 90 }, .heading = .south, .remaining = 1, .travel_counter = 4 };
    const initial = state;
    const initial_members = members;
    var draws: world.Draws = .{ .values = &.{255} };
    const party: world.Party = .{ .members = .init(&members), .level_sum = 30, .step_healing_rune = true };
    try std.testing.expectError(error.RandomInputExhausted, state.tick(data.value, .{}, &draws, party));
    try std.testing.expectEqualDeep(initial, state);
    try std.testing.expectEqualDeep(initial_members, members);
    draws = .{ .values = &.{ 255, 0, 4095 } };
    const request = try state.tick(data.value, .{}, &draws, party);
    try std.testing.expectEqualStrings("world_b_encounter_2", request.battle_requested.id);
    try std.testing.expectEqual(@as(u16, 61), members[0].hp);
    try std.testing.expectEqual(@as(u16, 17), members[1].hp);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    _ = try state.tick(data.value, .{}, &draws, party);
    try state.finishBattle(.victory);
    try std.testing.expectEqual(@as(u16, 61), members[0].hp);
    try std.testing.expectEqual(.poisoned, members[0].status);
}

test "source step-healing restores a zero-HP member without an extra poison draw" {
    const data = try content();
    defer data.deinit();
    var members = [_]field.game_state.Member{.{ .id = "hero", .name = "Hero", .hp = 0, .max_hp = 100, .status = .unconscious, .rune_charges = @splat(0), .max_rune_charges = @splat(0) }};
    var state: world.State = .{ .camera = data.value.return_camera, .heading = .south, .remaining = 1 };
    var draws: world.Draws = .{ .values = &.{} };
    _ = try state.tick(data.value, .{}, &draws, .{ .members = .init(&members), .level_sum = 1, .step_healing_rune = true });
    try std.testing.expectEqual(@as(u16, 1), members[0].hp);
    try std.testing.expectEqual(.healthy, members[0].status);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

fn hero() @import("field").game_state.Member {
    return .{ .id = "hero", .name = "Hero", .hp = 17, .max_hp = 17, .status = .healthy, .rune_charges = @splat(0), .max_rune_charges = @splat(0) };
}

test "real village field controller links world entry, walking and source return without the old warning" {
    const data = try content();
    defer data.deinit();
    const package = try field.load(allocator, @embedFile("fixtures/journey_room.json"));
    defer package.deinit();
    var members = [_]field.game_state.Member{hero()};
    const initial = field.State.init(package.value, .{ .money = 1500, .party = .init(&members) });
    var session = try @import("world_field").Session.open(allocator, data.value, package.value, initial, .north);
    defer session.deinit();
    var draws: world.Draws = .{ .values = &.{} };
    _ = try session.tickWorld(.{ .direction = .north }, &draws, 1, false, false);
    const entry = try session.tickWorld(.{}, &draws, 1, false, false);
    try std.testing.expect(entry == .entrance);
    try std.testing.expectEqualStrings("vb6_village", session.package.rooms[session.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 264), session.field_state.x);
    try std.testing.expectEqual(@as(i32, 344), session.field_state.y);
    var updates: usize = 0;
    while (!(try session.tickField(.{ .direction = .down }, &draws, false))) : (updates += 1) {
        try std.testing.expect(updates < 16);
    }
    try std.testing.expectEqual(@as(usize, 7), updates);
    try std.testing.expectEqual(.world, session.travel.mode);
    try std.testing.expectEqualDeep(data.value.return_camera, session.travel.camera);
    try std.testing.expect(session.field_state.dialogue == null);
    try std.testing.expect(session.field_state.progress.story.village_south_exit_reached);
    try std.testing.expectEqual(@as(u32, 1500), session.field_state.progress.money);
    try std.testing.expectEqual(@as(u16, 17), members[0].hp);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    try std.testing.expectEqual(@as(usize, 2), package.value.rooms[session.village].events.len);
    try std.testing.expectEqual(@as(usize, 1), session.package.rooms[session.village].events.len);
}

test "field-to-world party and draw continuity survive a supplied battle result without healing or reseeding" {
    const data = try content();
    defer data.deinit();
    const package = try field.load(allocator, @embedFile("fixtures/journey_room.json"));
    defer package.deinit();
    var members = [_]field.game_state.Member{hero()};
    const initial = field.State.init(package.value, .{ .money = 1500, .party = .init(&members) });
    var session = try @import("world_field").Session.open(allocator, data.value, package.value, initial, .south);
    defer session.deinit();
    var draws: world.Draws = .{ .values = &.{ 0, 4095, 255, 8 } };
    for (0..5) |_| {
        for (0..16) |_| _ = try session.tickWorld(.{ .direction = .south }, &draws, 1, false, false);
    }
    const packet = try session.tickWorld(.{}, &draws, 1, false, false);
    try std.testing.expectEqualStrings("world_b_encounter_2", packet.battle.id);
    members[0].hp = 16;
    members[0].status = .poisoned;
    try session.finishBattle(.fled, session.field_state.progress);
    for (0..16) |_| _ = try session.tickWorld(.{ .direction = .south }, &draws, 1, false, false);
    try std.testing.expectEqual(@as(u16, 13), members[0].hp);
    try std.testing.expectEqual(@as(u32, 1500), session.field_state.progress.money);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
}
