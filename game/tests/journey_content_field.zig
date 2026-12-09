const std = @import("std");
const content = @import("journey_content");
const journey = @import("journey");
const battle = @import("battle");
const field = @import("field");
const pause = @import("pause_menu");
const compact_room_width = 304;
const compact_room_height = 224;
const support = @import("journey_content_fixtures.zig");
const field_events_path = support.field_events_path;
const fixtures = support.fixtures;
const writeFieldBattle = support.writeFieldBattle;

fn expectHeroTrackResume(compact: bool) !void {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try fixtures(io, temp.dir);
    if (compact) {
        const parsed = try field.load(allocator, @embedFile("fixtures/journey_room.zon"));
        defer parsed.deinit();
        var package = parsed.value;
        const rooms = try allocator.dupe(field.Room, package.rooms);
        defer allocator.free(rooms);
        const start = &rooms[package.roomIndex(package.start_room).?];
        start.width = compact_room_width;
        start.height = compact_room_height;
        start.walkable = &(@as([compact_room_width * compact_room_height / 64]u8, @splat('1')));
        start.draws = &.{};
        start.exits = &.{};
        package.rooms = rooms;
        const package_zon = try @import("zon_load").stringifyExactAlloc(allocator, package);
        defer allocator.free(package_zon);
        try temp.dir.writeFile(io, .{ .sub_path = "room.zon", .data = package_zon });
    }
    try writeFieldBattle(io, temp.dir, "", if (compact) .compact_hero_track else .hero_track);
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(allocator, io, temp.dir, &diagnostic);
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
    for (0..state.package.step_ticks) |_| {
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
    }
    const event = state.field_event orelse return error.MissingFieldEvent;
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(event.session.ordinary_actors == null);
    try std.testing.expect(event.session.ordinary_track.?.state.active);
    try std.testing.expectEqual(@as(i32, if (compact) 0 else 64), event.session.movement_camera.?.x);
    try std.testing.expectEqual(@as(i32, if (compact) 0 else 16), event.session.movement_camera.?.y);
    const bytes = try event.session.encodeCheckpoint(allocator);
    defer allocator.free(bytes);
    try std.testing.expectEqual(.zon, try @import("zon_load").wireFormat(bytes));
    const restored = try @TypeOf(event.session.*).decodeCheckpoint(allocator, bytes);
    defer restored.deinit();
    try restored.value.validate(event.binding.*);
    var invalid = restored.value;
    invalid.ordinary_track.?.track = 255;
    try std.testing.expectError(error.InvalidFieldActorState, invalid.validate(event.binding.*));
    invalid = restored.value;
    invalid.movement_camera.?.x += 16;
    try std.testing.expectError(error.InvalidFieldActorState, invalid.validate(event.binding.*));
    event.session.* = restored.value;

    for (0..24) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event == null) break;
    } else return error.FieldTrackDidNotFinish;
    try std.testing.expectEqual(@as(i32, 272), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 216), state.field_state.y);
    try std.testing.expectEqual(@as(u8, 6), state.field_state.progress.story.scenario.?.scenario[1]);
}

test "package hero tracks advance and restore without room NPCs" {
    try expectHeroTrackResume(false);
}

test "package hero tracks advance and restore in rooms smaller than the viewport" {
    try expectHeroTrackResume(true);
}

test "room scenery interaction and constructor guards share room entry state" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try fixtures(io, temp.dir);
    const parsed = try field.load(allocator, @embedFile("fixtures/journey_room.zon"));
    defer parsed.deinit();
    var package = parsed.value;
    package.schema = field.Package.scenery_draw_schema;
    const rooms = try allocator.dupe(field.Room, package.rooms);
    defer allocator.free(rooms);
    package.rooms = rooms;
    const room = &rooms[package.roomIndex(package.start_room).?];
    room.scenery_model = .{
        .schema = "suikoden-field-scenery/1",
        .columns = 48,
        .rows = 32,
        .initial_count = 1,
        .terrain = &(@as([48 * 32]u8, @splat('0'))),
        .objects = &.{
            .{ .x = 304, .y = 208, .width_cells = 1, .height_cells = 1, .layer = 0, .collides = true, .mask = "1" },
            .{ .x = 320, .y = 208, .width_cells = 1, .height_cells = 1, .layer = 0, .collides = true, .mask = "1" },
        },
    };
    const base_draw = room.draws[0];
    var draws = [_]field.Draw{ base_draw, base_draw };
    draws[0].scenery_object = 0;
    draws[1].scenery_object = 1;
    room.draws = &draws;
    const encoded = try @import("zon_load").stringifyExactAlloc(allocator, package);
    defer allocator.free(encoded);
    try temp.dir.writeFile(io, .{ .sub_path = "room.zon", .data = encoded });
    try writeFieldBattle(io, temp.dir, "", .scenery);

    var diagnostics: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(allocator, io, temp.dir, &diagnostics);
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
    try state.initializeRoomVisit();
    const world = &state.field_state;
    const battle_rooms = state.room_battles.?;
    const binding = battle_rooms.bindingFor(room.id).?;
    const first = battle_rooms.settledForVisit(binding, world.room_entries).?;
    try std.testing.expectEqual(.absent, first.state.slots[0].?.phase);
    try std.testing.expectEqual(@as(u8, 12), world.progress.story.scenario.?.scenario[1]);
    try std.testing.expectEqual(@as(u16, 2), world.room_scenery.?.count);
    try std.testing.expect(!room.canStandWithScenery(&world.room_scenery.?, 304, 208));
    try std.testing.expect(!room.canStandWithScenery(&world.room_scenery.?, 320, 208));

    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right, .action = true } }, .{});
    for (0..4) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event == null);
    try std.testing.expectEqual(@as(u16, 3), world.room_scenery.?.count);
    try std.testing.expectEqual(@as(usize, 0), room.sceneryCopies(draws[0], &world.room_scenery.?));
    try std.testing.expectEqual(@as(usize, 1), room.sceneryCopies(draws[1], &world.room_scenery.?));
    try std.testing.expect(room.canStandWithScenery(&world.room_scenery.?, 304, 208));
    try std.testing.expect(!room.canStandWithScenery(&world.room_scenery.?, 320, 208));
    for (0..8 * @as(usize, package.step_ticks)) |_| {
        _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right } }, .{});
    }
    try std.testing.expectEqual(@as(i32, 304), world.x);
    try std.testing.expectEqual(@as(u16, 0), world.remaining);

    const edited = world.room_scenery.?;
    try journey.save(io, allocator, temp.dir, state);
    world.enterRoom(world.room, .{ .x = package.start_x, .y = package.start_y });
    try std.testing.expect(world.room_scenery == null);
    try journey.restore(io, allocator, temp.dir, &state);
    try std.testing.expectEqual(@as(i32, 304), world.x);
    try std.testing.expectEqualDeep(edited, world.room_scenery.?);
    var old = try journey.Snapshot.capture(state);
    old.room_scenery.?.model_sha256[0] ^= 1;
    try std.testing.expectError(error.FieldSceneryContentMismatch, old.validate(state));
    const current_schema = old.schema;
    old.schema = "suikoden-journey-save/41";
    try std.testing.expectError(error.UnsupportedSaveVersion, old.validate(state));
    old.schema = current_schema;
    old.room_scenery = null;
    old.x = package.start_x;
    try old.validate(state);

    world.enterRoom(world.room, .{ .x = package.start_x, .y = package.start_y });
    try state.initializeRoomVisit();
    const next = battle_rooms.settledForVisit(binding, world.room_entries).?;
    const visitor = next.state.slots[0].?.avatar.?;
    try std.testing.expectEqual(@as(i32, 288), visitor.motion.x);
    try std.testing.expectEqual(@as(i32, 184), visitor.motion.y);
    try std.testing.expectEqual(@as(u2, 3), visitor.variant);
}

test "field facilities open a save point and storage from interaction" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try fixtures(io, temp.dir);
    try writeFieldBattle(io, temp.dir, "", .facilities);
    var diagnostic: content.Diagnostic = .{};
    var loaded = try content.Bundle.load(allocator, io, temp.dir, &diagnostic);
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
    const action: pause.Input = .{ .field = .{ .action = true } };
    const cancel: pause.Input = .{ .field = .{ .cancel = true } };
    for (0..2) |attempt| {
        var effect = try state.tickWithFieldEvents(.{ .field = .{ .direction = .right, .action = true } }, .{});
        for (0..8) |_| {
            if (state.menu.phase != .closed) break;
            effect = try state.tickWithFieldEvents(.{}, .{});
        }
        try std.testing.expectEqual(.inspect_saves, effect);
        try std.testing.expectEqual(.save_slots, state.menu.phase);
        try std.testing.expectEqual(.none, try state.tickWithFieldEvents(action, .{}));
        try std.testing.expectEqual(.name_save, state.menu.phase);
        _ = try state.tickWithFieldEvents(action, .{});
        try std.testing.expectEqual(.confirm_save, state.menu.phase);
        try std.testing.expect(!state.menu.yes);
        if (attempt == 0) {
            try std.testing.expectEqual(.none, try state.tickWithFieldEvents(action, .{}));
            try std.testing.expectEqual(.closed, state.menu.phase);
            try std.testing.expectEqual(.empty, journey.summaries(io, allocator, temp.dir, state)[0].status);
        } else {
            _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
            try std.testing.expectEqual(.save, try state.tickWithFieldEvents(action, .{}));
        }
    }
    const checkpoint = try journey.Snapshot.capture(state);
    try journey.saveSlot(io, allocator, temp.dir, state, state.menu.save_slot, state.menu.save_label);
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);
    state.combat.progress.money = 0;
    state.field_state.progress.story.scenario.?.scenario[1] = 0;
    _ = try journey.restoreSlotWithSource(io, allocator, temp.dir, &state, 0);
    try std.testing.expectEqual(checkpoint.money, state.combat.progress.money);
    try std.testing.expectEqualDeep(checkpoint.story, state.field_state.progress.story);
    try std.testing.expectEqualDeep(checkpoint.party[0..checkpoint.party_count], state.combat.progress.party.values()[0..checkpoint.party_count]);
    try std.testing.expectEqualStrings(checkpoint.room, state.package.rooms[state.field_state.room].id);

    const inventory = &state.field_state.progress.party.at(0).inventory;
    const item_slot = inventory.count();
    try std.testing.expect(try inventory.receive(.medicine));
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .left, .action = true } }, .{});
    for (0..8) |_| {
        if (state.menu.phase != .closed) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(.storage, state.menu.phase);
    _ = try state.tickWithFieldEvents(action, .{});
    for (0..item_slot) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.storage_notice, state.menu.phase);
    try std.testing.expectEqual(item_slot, inventory.count());
    try std.testing.expectEqual(@as(usize, 1), state.field_state.progress.storage.count());
    for (0..2) |_| _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expectEqual(.storage, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.storage_notice, state.menu.phase);
    try std.testing.expectEqual(item_slot + 1, inventory.count());
    try std.testing.expectEqual(@as(usize, 0), state.field_state.progress.storage.count());
    for (0..3) |_| _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);
}

test "native field event packet uses the shared party queue unless a room overrides it" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.createDir(io, "battle", .default_dir);
    try writeFieldBattle(io, temp.dir, "area_a_1", .silent);
    const bytes = try temp.dir.readFileAlloc(io, field_events_path, a, .limited(65536));
    defer a.free(bytes);
    const fixture = try @import("zon_load").parseFromSlice(content.BattleRooms.Packet, a, bytes, .{});
    defer fixture.deinit();
    const package = try field.load(a, @embedFile("fixtures/journey_room.zon"));
    defer package.deinit();
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var encoded: std.Io.Writer.Allocating = .init(a);
    defer encoded.deinit();
    @setEvalBranchQuota(1_000_000);
    try std.zon.stringify.serializeArbitraryDepth(fixture.value, .{}, &encoded.writer);
    const fallback = try content.BattleRooms.open(arena.allocator(), encoded.written(), package.value);
    const default = fallback.bindings[0];
    try std.testing.expect(!default.context.party_queue and !default.queues.isRoom());
    try std.testing.expectEqual(field.Point{ .x = 216, .y = 200 }, default.queues.anchor);

    const Queue = @TypeOf(default.queues);
    const Track = @TypeOf(default.queues.tracks[0]);
    const tracks: [40]Track = @splat(.{ .id = "test_room_track", .actor = "party_follower", .commands = &.{.{ .kind = .finish }} });
    const override: Queue = .{
        .schema = Queue.room_schema,
        .anchor = .{ .x = 264, .y = 200 },
        .content_sha256 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        .tracks = &tracks,
    };
    var rooms = [1]content.BattleRooms.Room{fixture.value.rooms[0]};
    rooms[0].queues = override;
    var doc = fixture.value;
    doc.rooms = &rooms;
    encoded.clearRetainingCapacity();
    try std.zon.stringify.serializeArbitraryDepth(doc, .{}, &encoded.writer);
    const replaced = try content.BattleRooms.open(arena.allocator(), encoded.written(), package.value);
    const binding = replaced.bindings[0];
    try std.testing.expect(binding.context.party_queue and binding.queues.isRoom());
    try std.testing.expectEqualDeep(override, binding.queues);
}
