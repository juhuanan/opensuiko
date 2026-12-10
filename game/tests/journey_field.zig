const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const SimulationClock = @import("journey_clock").SimulationClock;
const pause = @import("pause_menu");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const support = @import("journey_fixtures.zig");
const Fixtures = support.Fixtures;
const confirm = support.confirm;
const finishBattle = support.finishBattle;
const walkToRoom = support.walkToRoom;
const settle = support.settle;

test "scripted crossing owns Journey input and arrives before its final movement finishes" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const blocked: [19200]u8 = @splat('0');
    const land: [1536]u8 = @splat('1');
    var rooms = [_]field.Room{ fixtures.package.value.rooms[0], fixtures.package.value.rooms[0] };
    rooms[0].id = "world_j";
    rooms[0].width = 1280;
    rooms[0].height = 960;
    rooms[0].walkable = &blocked;
    rooms[0].boat_walkable = &blocked;
    rooms[1].id = "vb5i0_room_0";
    rooms[1].width = 256;
    rooms[1].height = 384;
    rooms[1].walkable = &land;
    state.package.rooms = &rooms;
    state.field_state.enterRoom(0, .{ .x = 952, .y = 600 });
    state.field_state.facing = .right;
    state.field_state.auto_route_id = 4;
    state.field_state.progress.story.scenario = .{ .world_mode = 1 };
    state.field_state.progress.story.scenario.?.scenario[12] = 1;
    state.field_state.progress.story.scenario.?.scenario[38] = 8;
    const events = field.game_state.event_runtime;
    const commands = [_]events.Command{ .{ .kind = .world_mode, .code = 12 }, .{ .kind = .world_mode, .code = 20 }, .{ .kind = .auto_route, .value = 4 }, .{ .kind = .world_transition, .destination = "world_j", .x = 119, .y = 75 } };
    const program: events.Program = .{ .id = "crossing", .entity = 21, .entry = .ordinary, .trigger = .interaction, .commands = &commands };
    const binding = .{ .population = .{ .source = .{ .file = "DATA/02_AREA.B/VB2.BIN", .sha256 = journey.travel.source.caller_sha256, .room = @as(u8, 0) } } };
    var wrong_caller = program;
    wrong_caller.entity = 20;
    try std.testing.expectError(error.UnsupportedCrossingCaller, journey.travel.Active.begin(state.package, state.field_state, binding, wrong_caller));
    state.auto_travel = try journey.travel.Active.begin(state.package, state.field_state, binding, program);
    try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(state));
    const scripted = try state.advanceSimulation(.{ .menu = .{ .menu = true, .field = .{ .direction = .right } } });
    try expect(scripted.crossing == .scripted);
    try equal(@as(f32, 951.5), state.field_state.position(state.package).x);
    for (0..304) |_| _ = try state.tickWithFieldEvents(.{ .menu = true, .field = .{ .direction = .right, .action = true } }, .{});
    try equal(@as(usize, 1), state.field_state.room);
    try equal(field.Point{ .x = 128, .y = 344 }, state.field_state.destination);
    try equal(field.Direction.right, state.field_state.facing);
    try equal(pause.Phase.closed, state.menu.phase);
    try expect(state.auto_travel == null and state.field_state.auto_route_id == null and state.field_state.step_duration == null);
    try equal(@as(u8, 0), state.combat.progress.story.scenario.?.world_mode);
    try equal(@as(u8, 0), state.combat.progress.story.scenario.?.scenario[38] & 8);

    const water = try journey.travel.loadBoatData(allocator, journey.travel.boat_zon);
    defer water.deinit();
    const shore: [19200]u8 = @splat('1');
    rooms[1].id = "vb2_room_0";
    rooms[1].width = 1280;
    rooms[1].height = 960;
    rooms[1].walkable = &shore;
    state.package.start_room = rooms[1].id;
    state.boat_data = &water.value;
    state.field_state.enterRoom(0, .{ .x = 800, .y = 600 });
    state.field_state.progress.story.scenario.?.world_mode = 1;
    state.field_state.facing = .right;
    state.combat.progress = state.field_state.progress;
    state.boat_travel = try journey.travel.Boat.begin(state.package, state.field_state, .left);
    const boat_rng = state.combat.random;
    const idle = try state.advanceSimulation(.{});
    try expect(idle.crossing == .steered and idle.crossing.steered == null);
    const paused_boat = state.boat_travel.?;
    const pause_open = try state.advanceSimulation(.{ .menu = .{ .menu = true } });
    try expect(pause_open.crossing == .none);
    try equal(pause.Phase.root, state.menu.phase);
    try expect(state.menu.isEnabled(.save) and state.menu.isEnabled(.load));
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
    try std.testing.expectEqualDeep(paused_boat, state.boat_travel.?);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try equal(pause.Phase.closed, state.menu.phase);
    for (0..18 * 16) |_| {
        const steered = try state.advanceSimulation(.{ .menu = .{ .field = .{ .direction = .right } } });
        try expect(steered.crossing == .steered and steered.crossing.steered == .east);
    }
    try equal(field.Point{ .x = 944, .y = 600 }, state.field_state.destination);
    const boat_save = try journey.Snapshot.capture(state);
    var invalid_boat = boat_save;
    invalid_boat.boat_travel.?.session.vessel.?.camera.x += 1;
    try std.testing.expectError(error.InvalidBoatState, invalid_boat.validate(state));
    invalid_boat = boat_save;
    invalid_boat.schema = "suikoden-journey-save/32";
    try std.testing.expectError(error.UnsupportedSaveVersion, invalid_boat.validate(state));
    var boat_slots = std.testing.tmpDir(.{});
    defer boat_slots.cleanup();
    defer state.releaseRestoredSave();
    const label = try pause.save_slots.Label.init("Lake");
    try journey.saveSlot(std.testing.io, allocator, boat_slots.dir, state, 0, label);
    state.boat_travel = null;
    try equal(.primary, try journey.restoreSlotWithSource(std.testing.io, allocator, boat_slots.dir, &state, 0));
    try std.testing.expectEqualDeep(boat_save.boat_travel.?.motion(), state.boat_travel.?.motion());
    try journey.saveSlot(std.testing.io, allocator, boat_slots.dir, state, 0, label);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    try std.testing.expectEqualStrings("vb2_room_0", state.package.rooms[state.field_state.room].id);
    try equal(field.Point{ .x = 144, .y = 544 }, state.field_state.destination);
    try equal(field.Direction.left, state.field_state.facing);
    try equal(@as(u8, 0), state.combat.progress.story.scenario.?.world_mode);
    try expect(state.boat_travel == null);
    try std.testing.expectEqualDeep(boat_rng, state.combat.random);
}

test "authored episode initialization is explicit and repeatable without canonical-start claims" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const baseline = try journey.Snapshot.capture(state);
    try equal(@as(u32, 1200), baseline.money);
    try equal(@as(u32, 900), baseline.experience[0]);
    try equal(@as(u8, 5), baseline.levels[0]);
    try std.testing.expectEqualStrings("vb6_inn", baseline.room);
    state.combat.progress.money = 0;
    state.combat.progress.story.complete(.forest_entered);
    members[0].inventory = .{};
    state.elapsed_ticks = 999;
    state = try fixtures.session(&members);
    try std.testing.expectEqualDeep(baseline, try journey.Snapshot.capture(state));
    var wrong = fixtures.content.value;
    wrong.initial_party = &.{ "maas", "gremio", "pahn", "viktor", "yam_koo", "tai_ho" };
    try std.testing.expectError(error.InvalidEpisodeParty, journey.State.init(fixtures.package.value, fixtures.data.value, wrong, fixtures.items.value, fixtures.inn, &members, .episode));
    try std.testing.expectEqualDeep(baseline, try journey.Snapshot.capture(state));
}

test "host frame cadence preserves journey movement battle animation and RNG" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();

    const Schedule = struct { frames: usize, deltas: []const f32 };
    const schedules = [_]Schedule{
        .{ .frames = 8 * 60, .deltas = &.{1.0 / 60.0} },
        .{ .frames = 8 * 30, .deltas = &.{1.0 / 30.0} },
        .{ .frames = 8 * 144, .deltas = &.{1.0 / 144.0} },
        .{ .frames = 8 * 120, .deltas = &.{ 1.0 / 240.0, 3.0 / 240.0 } },
    };
    const Sample = struct {
        phase: battle.Phase,
        camera_ticks: u32,
        animation_tick: u16,
        field_x: f32,
        field_y: f32,
        field_animation_ticks: u32,
        random: std.Random.DefaultPrng,
        hero_hp: u16,
    };
    var baseline: [480]Sample = undefined;
    for (schedules, 0..) |schedule, index| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try fixtures.session(&members);
        const initial_random = state.combat.random;
        const room = state.package.rooms[state.field_state.room];
        const direction: field.Direction = if (room.canStand(state.field_state.x + field.halfCellsToPixels(1), state.field_state.y)) .right else .left;
        const step_ticks = state.package.step_ticks;
        var simulation: SimulationClock = .{};
        var ticks: usize = 0;
        var menu_steps: usize = 0;
        for (0..schedule.frames) |frame| {
            simulation.addFrame(schedule.deltas[frame % schedule.deltas.len]);
            while (simulation.tickReady()) : (simulation.finishTick()) {
                if (ticks == step_ticks) {
                    try equal(@as(u64, step_ticks), state.field_state.movement_updates);
                    try state.beginEncounter(0);
                }
                const combat: battle.Input = if (state.combat.phase == .confirm_round)
                    .{ .confirm = true }
                else if (state.combat.phase != .battle_menu or menu_steps >= 4)
                    .{}
                else input: {
                    menu_steps += 1;
                    break :input if (menu_steps == 4) .{ .confirm = true } else .{ .down = true };
                };
                const input: field.Input = .{ .direction = if (ticks < step_ticks) direction else null };
                _ = try state.advanceSimulation(.{ .menu = .{ .field = input }, .combat = combat });
                const position = state.field_state.position(state.package);
                const sample: Sample = .{
                    .phase = state.combat.phase,
                    .camera_ticks = state.combat.camera_ticks,
                    .animation_tick = state.combat.animationTick(0),
                    .field_x = position.x,
                    .field_y = position.y,
                    .field_animation_ticks = state.field_state.animation_ticks,
                    .random = state.combat.random,
                    .hero_hp = state.combat.hp(0),
                };
                try expect(ticks < baseline.len);
                if (index == 0) baseline[ticks] = sample else try std.testing.expectEqualDeep(baseline[ticks], sample);
                ticks += 1;
            }
        }
        try equal(baseline.len, ticks);
        try expect(!std.meta.eql(initial_random, state.combat.random));
    }
}

fn walkTo(state: *journey.State, x: i32, y: i32) !void {
    return walkToRoom(state, state.package.rooms[state.field_state.room].id, x, y);
}

fn talkTo(state: *journey.State, npc_id: []const u8) !void {
    const room = state.package.rooms[state.field_state.room];
    for (room.npcs) |npc| if (std.mem.eql(u8, npc.id, npc_id)) {
        for (state.package.interaction_offsets, 0..) |offset, facing| {
            const x = npc.x - offset.x;
            const y = npc.y - offset.y;
            if (!room.canStand(x, y)) continue;
            try walkTo(state, x, y);
            state.field_state.facing = @fromBackingInt(@as(u2, @intCast(facing)));
            confirm(state);
            try expect(state.field_state.dialogue != null);
            try settle(state);
            return;
        }
    };
    return error.NoNpcApproach;
}

test "complete eight-scene episode walks the source route, conversations, encounters, treasure, return, rest and save" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    for (0..8) |seed| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try fixtures.session(&members);
        state.combat.random = .init(seed);
        try walkToRoom(&state, "vb6_village", 264, 296);
        try talkTo(&state, "forest_villager");
        try expect(state.combat.progress.story.heard_forest_warning);
        try walkTo(&state, 264, 296);
        try expect(state.combat.progress.story.forest_elf_seen);
        try walkToRoom(&state, "vb6_forest_paths", 136, 160);
        try talkTo(&state, "forest_chest_needle");
        try expect(state.combat.progress.story.forest_treasure_needle);
        try talkTo(&state, "forest_chest_water");
        try expect(state.combat.progress.story.forest_treasure_water);
        try walkToRoom(&state, "vb6_forest_clearing", 200, 192);
        try expect(state.combat.progress.story.forest_battle_one_won);
        try expect(state.combat.progress.story.forest_battle_two_won);
        try expect(state.combat.progress.story.forest_battle_three_won);
        try walkToRoom(&state, "vb6_village", 400, 256);
        try expect(state.combat.progress.story.forest_returned);
        const rewards = state.combat.progress.money;
        try walkToRoom(&state, "vb6_inn", 288, 120);
        state.field_state.facing = .up;
        confirm(&state);
        confirm(&state);
        confirm(&state);
        try equal(@as(u16, 60), state.field_state.rest_ticks);
        try settle(&state);
        try equal(rewards - 600, state.combat.progress.money);
        for (members[0..6]) |member| {
            try equal(member.max_hp, member.hp);
            try equal(.healthy, member.status);
        }
        var temp = std.testing.tmpDir(.{});
        defer temp.cleanup();
        try journey.save(std.testing.io, allocator, temp.dir, state);
        const saved = try journey.Snapshot.capture(state);
        state.combat.progress.story = .initial;
        state.combat.progress.money = 0;
        try journey.restore(std.testing.io, allocator, temp.dir, &state);
        try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
    }
}

test "forest scenery advances at exported frame boundaries while field menus pause its clock" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    const room = fixtures.package.value.rooms[fixtures.package.value.roomIndex("vb6_forest_crossing").?];
    var animated: usize = 0;
    for (room.draws) |piece| {
        if (piece.frames.len == 0) continue;
        animated += 1;
        try equal(@as(usize, 4), piece.frames.len);
        for ([_]u32{ 0, 7, 8, 15, 16, 23, 24, 31, 32, 0xFFFFFFFF }) |tick| {
            const expected = piece.frames[(tick % 32) / 8];
            const actual = piece.sample(tick);
            try std.testing.expectEqualDeep(expected.rect, actual.rect);
            try equal(expected.x, actual.x);
            try equal(expected.y, actual.y);
        }
    }
    try expect(animated > 0);
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    _ = state.tick(.{ .menu = true }, .{});
    const before = state.field_state.scene_ticks;
    for (0..60) |_| _ = state.tick(.{}, .{});
    try equal(before, state.field_state.scene_ticks);
}

test "controller neutral gate, edges, repeat and disconnect keep navigation predictable" {
    const controller = @import("pause_menu").controller;
    var input = controller.State{};
    try equal(controller.Output{}, input.update(.{ .connected = true, .confirm = true, .x = 0.9 }, 1.0 / 60.0));
    try expect(!input.ready);
    _ = input.update(.{ .connected = true }, 1.0 / 60.0);
    try expect(input.ready);
    var result = input.update(.{ .connected = true, .confirm = true, .dpad = .down }, 1.0 / 60.0);
    try expect(result.confirm);
    try equal(@as(?field.Direction, .down), result.navigation);
    result = input.update(.{ .connected = true, .confirm = true, .dpad = .down }, 0.1);
    try expect(!result.confirm);
    try equal(@as(?field.Direction, null), result.navigation);
    for (0..3) |_| result = input.update(.{ .connected = true, .dpad = .down }, 0.1);
    try equal(@as(?field.Direction, .down), result.navigation);
    try equal(@as(?field.Direction, .down), result.direction);
    result = input.update(.{}, 0.1);
    try equal(controller.Output{}, result);
    try expect(!input.ready);
    try equal(controller.Output{}, input.update(.{ .connected = true, .menu = true }, 0.1));
    _ = input.update(.{ .connected = true }, 0.1);
    result = input.update(.{ .connected = true, .cancel = true, .menu = true, .x = -0.8, .y = 0.2 }, 0.01);
    try expect(result.cancel and result.menu);
    try equal(@as(?field.Direction, .left), result.direction);
    result = input.update(.{ .connected = true, .x = std.math.nan(f32), .y = 0.29 }, std.math.nan(f32));
    try equal(@as(?field.Direction, null), result.direction);
    result = input.update(.{ .connected = true, .x = 0.4, .y = -0.9 }, 0.01);
    try equal(@as(?field.Direction, .up), result.navigation);
}

test "controller outputs drive the connected field, Setup and battle command menu" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var controller = @import("pause_menu").controller.State{};
    _ = controller.update(.{ .connected = true }, 0.01);
    var pad = controller.update(.{ .connected = true, .menu = true }, 0.01);
    _ = state.tick(.{ .menu = pad.menu }, .{});
    try equal(.root, state.menu.phase);
    state.menu.selected = .setup;
    pad = controller.update(.{ .connected = true, .confirm = true }, 0.01);
    _ = state.tick(.{ .field = .{ .action = pad.confirm } }, .{});
    try equal(.setup, state.menu.phase);
    state.menu.phase = .closed;
    try state.beginEncounter(0);
    _ = controller.update(.{ .connected = true }, 0.01);
    for (0..battle.entrance.cursor_at + 1) |_| {
        pad = controller.update(.{ .connected = true, .confirm = true }, 1.0 / 60.0);
        _ = state.tick(.{}, .{ .confirm = pad.confirm });
    }
    try equal(.battle_menu, state.combat.phase);
    _ = controller.update(.{ .connected = true }, 0.01);
    pad = controller.update(.{ .connected = true, .confirm = true }, 0.01);
    _ = state.tick(.{}, .{ .confirm = pad.confirm });
    try equal(.command, state.combat.phase);
}

test "field poison advances on every moving update and settings survive battle return" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    members[0].status = .poisoned;
    members[0].balloons = 2;
    var expected_members = members[0..6].*;
    var expected = state.combat;
    expected.progress.party = .init(&expected_members);
    for (0..20) |_| _ = state.tick(.{}, .{});
    try equal(members[0].max_hp, members[0].hp);
    const room = state.package.rooms[state.field_state.room];
    var movement: ?field.Direction = null;
    for ([_]field.Direction{ .up, .down, .left, .right }) |direction_value| {
        const x = state.field_state.x + @as(i32, if (direction_value == .left) -8 else if (direction_value == .right) 8 else 0);
        const y = state.field_state.y + @as(i32, if (direction_value == .up) -8 else if (direction_value == .down) 8 else 0);
        if (room.canStand(x, y)) {
            movement = direction_value;
            break;
        }
    }
    try expect(movement != null);
    _ = state.tick(.{ .field = .{ .direction = movement } }, .{});
    expected.applyFieldStatuses();
    try equal(expected_members[0].hp, members[0].hp);
    try std.testing.expectEqualDeep(expected.random, state.combat.random);
    for (1..state.package.step_ticks) |_| {
        _ = state.tick(.{}, .{});
        expected.applyFieldStatuses();
        try equal(expected_members[0].hp, members[0].hp);
        try equal(expected_members[0].status, members[0].status);
        try std.testing.expectEqualDeep(expected.random, state.combat.random);
    }
    for (0..20) |_| _ = state.tick(.{}, .{});
    try equal(expected_members[0].hp, members[0].hp);
    try equal(expected_members[0].status, members[0].status);
    try equal(@as(u8, 2), members[0].balloons);
    try std.testing.expectEqualDeep(expected.random, state.combat.random);
    state.menu.preferences.music = 3;
    state.menu.preferences.effects = 5;
    try state.beginEncounter(0);
    try finishBattle(&state);
    try equal(@as(u8, 3), state.menu.preferences.music);
    try equal(@as(u8, 5), state.menu.preferences.effects);
}

test "field poison agrees with original consumers including nonlethal thresholds and zero HP" {
    const Vector = struct { maximum: u16, hp: u16, roll: u15, result_hp: u16, poisoned: bool, draws: usize };
    const rows = try @import("zon_load").parseFromSlice([]const Vector, allocator, @embedFile("fixtures/synthetic/field_poison.zon"), .{});
    defer rows.deinit();
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    for (rows.value) |row| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try fixtures.session(&members);
        members[0].max_hp = row.maximum;
        members[0].hp = row.hp;
        members[0].status = .poisoned;
        const others = members[1..6].*;
        var draws: battle.systems.Draws = .{ .values = &.{row.roll} };
        state.combat.replay_draws = &draws;
        state.combat.applyFieldStatuses();
        state.combat.replay_draws = null;
        try equal(row.result_hp, members[0].hp);
        try equal(row.poisoned, members[0].status == .poisoned);
        try equal(row.draws, draws.cursor);
        try std.testing.expectEqualDeep(others, members[1..6].*);
    }
}

test "idle blocked and paused movement preserve poison draws and save restores the next moving update" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    members[0].status = .poisoned;
    members[0].balloons = 2;
    state.field_state.x = 0;
    state.field_state.y = 0;
    state.field_state.destination = .{ .x = 0, .y = 0 };
    const random = state.combat.random;
    const owned = members[0..6].*;
    for (0..8) |_| _ = state.tick(.{ .field = .{ .direction = .left } }, .{});
    try equal(@as(u64, 0), state.field_state.movement_updates);
    try std.testing.expectEqualDeep(owned, members[0..6].*);
    try std.testing.expectEqualDeep(random, state.combat.random);
    // Pause in the middle of an existing step; remaining interpolation is not a moving update.
    state.field_state.remaining = 2;
    state.field_state.destination = .{ .x = 8, .y = 0 };
    state.menu.phase = .root;
    for (0..8) |_| _ = state.tick(.{}, .{});
    try equal(@as(u16, 2), state.field_state.remaining);
    try equal(@as(u64, 0), state.field_state.movement_updates);
    try std.testing.expectEqualDeep(owned, members[0..6].*);
    try std.testing.expectEqualDeep(random, state.combat.random);
    state = try fixtures.session(&members);
    members[0].status = .poisoned;
    const snapshot = try journey.Snapshot.capture(state);
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    try journey.save(std.testing.io, allocator, directory.dir, state);
    members[0].hp = 1;
    members[0].status = .healthy;
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try std.testing.expectEqualDeep(snapshot, try journey.Snapshot.capture(state));
    // Snapshot application is the same validated state boundary used by disk restore.
    try snapshot.apply(&state);
    const saved_random = state.combat.random;
    const hp = members[0].hp;
    const room = state.package.rooms[state.field_state.room];
    const direction: field.Direction = if (room.canStand(state.field_state.x, state.field_state.y - 8)) .up else .down;
    _ = state.tick(.{ .field = .{ .direction = direction } }, .{});
    try equal(@as(u64, 1), state.field_state.movement_updates);
    try expect(members[0].hp <= hp);
    try expect(!std.meta.eql(saved_random, state.combat.random));
}

test "the source forest exit reaches Kobold village and returns with party and saved room intact" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try walkToRoom(&state, "vb6_kobold_village", 24, 176);
    try std.testing.expectEqualStrings("vb6_kobold_village", state.package.rooms[state.field_state.room].id);
    try equal(@as(usize, 0), state.package.rooms[state.field_state.room].npcs.len);
    const money = state.combat.progress.money;
    const levels = state.combat.activeCharacters().levels;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try journey.save(std.testing.io, allocator, temp.dir, state);
    try walkToRoom(&state, "vb6_forest_clearing", 352, 144);
    try journey.restore(std.testing.io, allocator, temp.dir, &state);
    try std.testing.expectEqualStrings("vb6_kobold_village", state.package.rooms[state.field_state.room].id);
    try equal(money, state.combat.progress.money);
    try equal(levels, state.combat.activeCharacters().levels);
    try walkToRoom(&state, "vb6_inn", 168, 192);
    try std.testing.expectEqualStrings("vb6_inn", state.package.rooms[state.field_state.room].id);
}

test "canonical palace start seeds the completed opening milestones" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var package = fixtures.package.value;
    package.start_room = "vaa_room_1";
    const route = journey.initialRoute(package);
    try equal(.palace, route.stage);
    try equal(@as(u8, 2), route.completed);
    try expect(!route.milestones.opening_battles);
    try expect(!route.milestones.initial_party);
}

test "journey modalOwner follows strict modal and traversal priority" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);

    try expect(state.modalOwner(.{}) == .world_or_event);

    state.menu.phase = .root;
    try expect(state.modalOwner(.{}) == .field_menu);

    state.party_selection = @as(journey.party_selection.Active, undefined);
    try expect(state.modalOwner(.{}) == .party_selection);

    state.dice_game = @as(journey.dice.Active, undefined);
    try expect(state.modalOwner(.{}) == .dice);

    state.boat_travel = @as(journey.travel.Boat, undefined);
    state.menu.phase = .closed;
    try expect(state.modalOwner(.{}) == .boat_travel);
    try expect(state.modalOwner(.{ .menu = true }) == .dice);

    state.auto_travel = @as(journey.travel.Active, undefined);
    try expect(state.modalOwner(.{}) == .auto_travel);

    state.item_overload = @as(journey.overload.Active, undefined);
    try expect(state.modalOwner(.{}) == .item_overload);

    state.side_game = @as(journey.side_games.Active, undefined);
    try expect(state.modalOwner(.{}) == .side_game);

    state.teleport_session = @as(journey.travel.teleport.Session, undefined);
    try expect(state.modalOwner(.{}) == .teleport);
}

test "journey single-owner progress API keeps combat and field_state synchronized" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);

    try expect(state.progressInSync());
    try equal(state.combat.progress.money, state.progress().money);

    state.field_state.progress.money += 250;
    try expect(!state.progressInSync());
    state.syncProgressToField();
    try expect(state.progressInSync());

    state.field_state.progress.money += 100;
    try expect(!state.progressInSync());
    state.syncProgressFromField();
    try expect(state.progressInSync());
    try equal(state.combat.progress.money, state.progress().money);

    state.completeStoryFlag(.forest_entered);
    try expect(state.progressInSync());
    try expect(state.field_state.progress.story.has(.forest_entered));

    var story: field.game_state.event_runtime.StoryState = .{};
    story.scenario[10] = 0x55;
    state.setScenarioStory(story);
    try expect(state.progressInSync());
    try equal(@as(u8, 0x55), state.field_state.progress.story.scenario.?.scenario[10]);

    var staged = state.stageField();
    staged.progress.money += 75;
    staged.progress.story.complete(.forest_returned);
    state.commitFieldTransaction(staged);
    try expect(state.progressInSync());
    try expect(state.progress().story.has(.forest_returned));
    try equal(staged.progress.money, state.progress().money);

    state.field_state.progress.story.complete(.vaa_dungeon_rumor);
    try expect(!state.progressInSync());
    state.commitStoryFromField();
    try expect(state.progressInSync());
    try expect(state.progress().story.has(.vaa_dungeon_rumor));

    state.recordPahnDuel(2);
    try expect(state.progressInSync());
    try equal(@as(u8, 2), state.progress().story.scenario.?.scenario[34] & 2);

    const prior = state.progress().*;
    var reduced = prior;
    while (reduced.party.len > 1) reduced.party.remove(reduced.party.len - 1);
    state.commitProgress(reduced);
    try expect(state.progressInSync());
    try equal(@as(usize, 1), state.progress().party.len);
    state.commitProgress(prior);
    try expect(state.progressInSync());
    try equal(prior.party.len, state.progress().party.len);
}
