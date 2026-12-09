const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const event_runtime = @import("event_runtime");
const pause_menu = @import("pause_menu");
const zon = @import("zon_load");
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const setScenarioBit = canonical_field_input.setScenarioBit;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkTo = canonical_field_input.walkTo;
const canonical_field_packet = @import("canonical/field_packet.zig");
const FieldRooms = canonical_field_packet.FieldRooms;
const canonicalFieldRoom = canonical_field_packet.canonicalFieldRoom;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;

test "source scenery models and draw bindings require versioned room data" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    const state = try harness.newState(&members);
    var count: usize = 0;
    for (state.package.rooms) |room| if (room.scenery_model) |model| {
        const initial = try field.scenery.State.init(model);
        try initial.validate(model);
        try std.testing.expectEqual(model.initial_count, initial.count);
        count += 1;
    };
    try std.testing.expectEqual(state.room_battles.?.bindings.len, count);
    const model = state.package.rooms[state.package.roomIndex("va1_room_2").?].scenery_model.?;
    const fixture = try @import("zon_load").parseFromSlice(struct { model: field.scenery.Model }, allocator, @embedFile("fixtures/field_scenery.zon"), .{ .ignore_unknown_fields = true });
    defer fixture.deinit();
    try std.testing.expectEqualStrings(fixture.value.model.terrain, model.terrain);
    try std.testing.expectEqualDeep(fixture.value.model.objects[0..model.initial_count], model.objects[0..model.initial_count]);
    try std.testing.expectEqual(@as(usize, 42), model.objects.len);
    var legacy = state.package;
    legacy.schema = field.Package.world_entry_schema;
    try std.testing.expectError(error.InvalidFieldScenery, legacy.validate());
    legacy.schema = field.Package.scenery_model_schema;
    try std.testing.expectError(error.InvalidFieldSceneryDraw, legacy.validate());
    const rooms = try allocator.dupe(field.Room, state.package.rooms);
    defer allocator.free(rooms);
    const room_index = state.package.roomIndex("va1_room_2").?;
    const draws = try allocator.dupe(field.Draw, rooms[room_index].draws);
    defer allocator.free(draws);
    rooms[room_index].draws = draws;
    var malformed = state.package;
    malformed.rooms = rooms;
    const index = for (draws, 0..) |draw, i| {
        if (draw.scenery_object != null) break i;
    } else unreachable;
    draws[index].scenery_object = @intCast(model.objects.len);
    try std.testing.expectError(error.InvalidFieldSceneryDraw, malformed.validate());
    draws[index].scenery_object = 0;
    draws[index].prop = 0;
    try std.testing.expectError(error.InvalidFieldSceneryDraw, malformed.validate());
}

test "canonical scenery insertions settle on room entry" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const Case = struct {
        room: []const u8,
        flag: usize = 0,
        mask: u8 = 0,
        spawn: ?field.Point = null,
        inserted: []const u16,
        staged: []const u16 = &.{},
    };
    const cases = [_]Case{
        .{ .room = "va1_room_2", .flag = 1, .mask = 16, .inserted = &.{ 40, 41 }, .staged = &.{18} },
        .{ .room = "va1_room_2", .spawn = .{ .x = 80, .y = 288 }, .inserted = &.{ 40, 41 }, .staged = &.{18} },
        .{ .room = "va2_room_0", .flag = 7, .mask = 1, .inserted = &.{ 41, 42, 43, 44 }, .staged = &.{ 39, 40 } },
        .{ .room = "va2_room_0", .flag = 7, .mask = 4, .inserted = &.{ 45, 46, 47, 48 } },
        .{ .room = "vb3_room_14", .inserted = &.{3} },
        .{ .room = "vc1_room_5", .flag = 16, .mask = 64, .inserted = &.{ 2, 3, 4, 5, 6, 7 } },
        .{ .room = "vc3_room_5", .inserted = &.{ 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24 } },
        .{ .room = "vc3_room_5", .flag = 16, .mask = 32, .inserted = &.{ 22, 23, 24 } },
        .{ .room = "vc3_room_21", .inserted = &.{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 } },
        .{ .room = "vc3_room_21", .flag = 22, .mask = 4, .inserted = &.{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10 } },
        .{ .room = "vc6_room_14", .flag = 18, .mask = 32, .inserted = &.{1}, .staged = &.{0} },
    };
    for (cases) |fixture| {
        errdefer std.debug.print("scenery entry in {s} with scenario[{d}] = {d}\n", .{ fixture.room, fixture.flag, fixture.mask });
        const room_index = state.package.roomIndex(fixture.room).?;
        const room = state.package.rooms[room_index];
        const model = room.scenery_model.?;
        const first = std.mem.indexOfScalar(u8, room.walkable, '1').?;
        const spawn: field.Point = fixture.spawn orelse .{
            .x = @intCast((first % model.columns) * 8),
            .y = @intCast((first / model.columns) * 8),
        };
        var story = state.room_battles.?.initial_story;
        story.scenario = @splat(0);
        story.scenario[fixture.flag] = fixture.mask;
        state.field_state.progress.story.scenario = story;
        state.combat.progress.story.scenario = story;
        state.field_state.enterRoom(room_index, spawn);
        try state.initializeRoomVisit();

        const scenery = if (state.field_state.room_scenery) |*value| value else return error.MissingFieldSceneryState;
        try scenery.validate(model);
        const inserted = scenery.instances[model.initial_count..scenery.count];
        try std.testing.expectEqual(fixture.inserted.len, inserted.len);
        for (fixture.inserted, inserted) |object, instance| {
            try std.testing.expectEqualDeep(model.initial(object), instance);
        }
        for (scenery.instances[0..model.initial_count], 0..) |instance, index| {
            const staged = std.mem.indexOfScalar(u16, fixture.staged, @intCast(index)) != null;
            if (staged) {
                try std.testing.expect(!instance.active());
            } else {
                try std.testing.expectEqualDeep(model.initial(index), instance);
            }
        }
        if (std.mem.eql(u8, room.id, "vc1_room_5")) {
            for (scenery.instances[2..6], 2..) |instance, object_id| {
                try std.testing.expectEqual(object_id, instance.object);
                try std.testing.expect(!model.objects[instance.object].collides);
                try std.testing.expect(std.mem.allEqual(u8, model.objects[instance.object].mask, '0'));
            }
        }
    }
}

test "camera push packet admission requires its version and shared motion host" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    const state = try harness.newState(&members);
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const stairs = try canonicalFieldRoom(a, "va4_room_6");
    var found = false;
    for (stairs.content.programs) |program| for (program.commands) |command| {
        if (command.kind == .camera_push) found = true;
    };
    try std.testing.expect(found);
    var packet: FieldRooms.Packet = .{ .schema = FieldRooms.current_schema, .rooms = &.{stairs} };
    _ = try FieldRooms.open(a, try zon.stringifyAlloc(a, packet), state.package);
    packet.schema = "suikoden-battle-field-events/50";
    try std.testing.expectError(error.InvalidBattleFieldEvents, FieldRooms.open(a, try zon.stringifyAlloc(a, packet), state.package));
}

test "source camera pushes intercept held input and retain the decoded endpoint" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var binding = state.room_battles.?.bindingFor("va4_room_6").?;
    var party_ids: [6]u8 = undefined;
    for (state.field_state.progress.party.items(), 0..) |member, i| party_ids[i] = state.combat.integration.?.host.characterId(member.id).?;
    binding.party = party_ids[0..state.field_state.progress.party.len];
    for ([_]field.Direction{ .left, .right }) |direction| {
        state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 248, .y = 64 });
        try std.testing.expect(state.package.rooms[state.field_state.room].canStand(248, 64));
        var session: @import("field_events").Session = undefined;
        try std.testing.expect(!try session.beginRoomEvent(binding, state.field_state, 1, null, .ordinary, null));
        try std.testing.expect(try session.beginRoomEvent(binding, state.field_state, 1, null, .ordinary, direction));
        const program = binding.content.program(session.instance.?.program_id).?;
        try std.testing.expectEqual(@as(u8, if (direction == .left) 2 else 3), program.entity);
        const push = program.commands[1].push.?;
        // The source stream has no reloop: facing owns the first update.
        _ = try session.tick(binding, &state.field_state, false);
        try std.testing.expect(session.camera_push == null);
        try std.testing.expectEqual(@as(i32, 248), state.field_state.x);
        for (0..8) |_| {
            _ = try session.tick(binding, &state.field_state, false);
            try session.validate(binding);
        }
        _ = try session.tick(binding, &state.field_state, false);
        try std.testing.expect(!session.busy());
        try std.testing.expectEqual(@as(i32, 248) + push.dx, state.field_state.x);
        try std.testing.expectEqual(@as(i32, 64) + push.dy, state.field_state.y);
    }
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 248, .y = 64 });
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .left } }, .{});
    try std.testing.expect(state.field_event != null);
    try std.testing.expectEqual(@as(i32, 248), state.field_state.x);
    for (0..9) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event == null);
    try std.testing.expectEqual(@as(i32, 232), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 56), state.field_state.y);
    const snapshot = try journey.Snapshot.capture(state);
    try snapshot.validate(state);
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 232, .y = 56 });
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .left } }, .{});
    for (0..9) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expect(state.field_event == null);
    try std.testing.expectEqualDeep(field.Point{ .x = 216, .y = 48 }, field.Point{ .x = state.field_state.x, .y = state.field_state.y });
    try std.testing.expect(!state.package.rooms[state.field_state.room].canStand(216, 48));
    const pushed_save = try journey.Snapshot.capture(state);
    try pushed_save.validate(state);
    var invalid = pushed_save;
    invalid.x = 216;
    invalid.y = 40;
    try std.testing.expectError(error.InvalidSave, invalid.validate(state));
    var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&restored_members);
    const saved_bytes = try journey.encodeSnapshot(allocator, &pushed_save);
    defer allocator.free(saved_bytes);
    const decoded_save = try journey.decodeSnapshot(allocator, saved_bytes, restored);
    defer decoded_save.deinit();
    try decoded_save.value.apply(&restored);
    try std.testing.expectEqual(@as(i32, 216), restored.field_state.x);
    try std.testing.expectEqual(@as(i32, 48), restored.field_state.y);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .left } }, .{});
    for (0..9) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(field.Point{ .x = 200, .y = 40 }, field.Point{ .x = state.field_state.x, .y = state.field_state.y });
    const chained_save = try journey.Snapshot.capture(state);
    try chained_save.validate(state);
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 184, .y = 344 });
    try walkTo(allocator, &state, "va4_room_7", 216, 40, &.{});
    try std.testing.expectEqualStrings("va4_room_7", currentRoomName(&state));
    try walkTo(allocator, &state, "va4_room_8", 128, 0, &.{});
    try std.testing.expectEqualStrings("va4_room_8", currentRoomName(&state));
    try walkTo(allocator, &state, "va4_room_9", 128, 0, &.{});
    try std.testing.expectEqualStrings("va4_room_9", currentRoomName(&state));
    try walkTo(allocator, &state, "va4_room_10", 128, 0, &.{});
    try std.testing.expectEqualStrings("va4_room_10", currentRoomName(&state));
}

test "camera push playback preserves its eight update wait and serialized owner" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var binding = state.room_battles.?.bindingFor("va4_room_6").?;
    var party_ids: [6]u8 = undefined;
    for (state.field_state.progress.party.items(), 0..) |member, i| party_ids[i] = state.combat.integration.?.host.characterId(member.id).?;
    binding.party = party_ids[0..state.field_state.progress.party.len];
    const programs = try allocator.dupe(event_runtime.Program, binding.content.programs);
    defer allocator.free(programs);
    const requests = [_]event_runtime.camera_push.Request{
        .{ .dx = -16, .dy = -8, .updates = 8, .repeats = 2 },
        .{ .dx = 16, .dy = -8, .updates = 8, .repeats = 2 },
        .{ .dx = 16, .dy = 8, .updates = 8, .repeats = 2 },
        .{ .dx = -16, .dy = 8, .updates = 8, .repeats = 2 },
        .{ .dx = -8, .dy = -8, .updates = 8, .repeats = 2 },
        .{ .dx = 8, .dy = -8, .updates = 8, .repeats = 2 },
        .{ .dx = 8, .dy = 8, .updates = 8, .repeats = 2 },
        .{ .dx = -8, .dy = 8, .updates = 8, .repeats = 2 },
    };
    for (requests) |request| {
        const commands = [_]event_runtime.Command{
            .{ .kind = .camera_push, .push = request, .wait = .{ .kind = .camera_push, .id = "camera_push" } },
            .{ .kind = .end_stream },
        };
        for (programs) |*program| if (program.entity == 1) {
            program.commands = &commands;
        };
        binding.content.schema = event_runtime.schema;
        binding.content.programs = programs;
        binding.content.forward_branches = true;
        var event_arena = std.heap.ArenaAllocator.init(allocator);
        defer event_arena.deinit();
        binding.content = try binding.content.prepare(event_arena.allocator());
        state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 192, .y = 40 });
        var session: @import("field_events").Session = undefined;
        try std.testing.expect(try session.beginRoomEvent(binding, state.field_state, 1, null, .ordinary, null));
        for (0..16) |index| {
            _ = try session.tick(binding, &state.field_state, false);
            try session.validate(binding);
            try std.testing.expect(session.instance.?.execution.active and session.instance.?.execution.wait.?.kind == .camera_push);
            try std.testing.expectEqual(@as(u16, @intCast(index + 1)), session.camera_push.?.model.elapsed);
            if (index == 3 or index == 7) {
                const bytes = try session.encodeCheckpoint(allocator);
                defer allocator.free(bytes);
                const restored = try @import("field_events").Session.decodeCheckpoint(allocator, bytes);
                defer restored.deinit();
                try restored.value.validate(binding);
                var missing = restored.value;
                missing.camera_push = null;
                try std.testing.expectError(error.InvalidCameraPushState, missing.validate(binding));
                var forged = restored.value;
                forged.camera_push.?.model.elapsed += 1;
                try std.testing.expectError(error.InvalidCameraPushState, forged.validate(binding));
                // Resume the deserialized owner through the cycle boundary, not just its parser.
                var resumed = restored.value;
                var resumed_state = state.field_state;
                _ = try resumed.tick(binding, &resumed_state, false);
                try resumed.validate(binding);
                var expected = session;
                var expected_state = state.field_state;
                _ = try expected.tick(binding, &expected_state, false);
                try std.testing.expectEqualDeep(expected.camera_push, resumed.camera_push);
                try std.testing.expectEqualDeep(expected.hero, resumed.hero);
            }
        }
        _ = try session.tick(binding, &state.field_state, false);
        try std.testing.expect(!session.instance.?.execution.active and session.camera_push == null);
        try std.testing.expectEqual(@as(i32, 192) + 2 * request.dx, state.field_state.x);
        try std.testing.expectEqual(@as(i32, 40) + 2 * request.dy, state.field_state.y);
    }
}

test "field residents use room collision, constructor facing and idle clocks across the campaign" {
    const ordinary = @import("field_actors");
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const rooms = state.room_battles.?;
    var live_rooms: usize = 0;
    var fixed_positions: usize = 0;
    var animated: usize = 0;
    var collision_fingerprint: [32]u8 = @splat(0);
    const Constructor = struct {
        id: []const u8,
        facing: u8,
        animate_at_rest: bool,

        fn byId(_: void, a: @This(), b: @This()) bool {
            return std.mem.lessThan(u8, a.id, b.id);
        }
    };
    var constructors: std.ArrayList(Constructor) = .empty;
    defer constructors.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 586), rooms.bindings.len);
    for (rooms.bindings) |binding| {
        const rules = binding.resident_collision orelse return error.MissingRoomCollision;
        live_rooms += @intFromBool(rules.live_actors);
        fixed_positions += rules.fixed.len;
        var hash = std.crypto.hash.sha2.Sha256.init(.{});
        hash.update(binding.room);
        hash.update(&.{ @intFromBool(rules.live_actors), @intCast(rules.fixed.len) });
        for (rules.fixed) |tile| {
            hash.update(&.{ @intCast(@divExact(tile.x, 8)), @intCast(@divExact(tile.y, 8)), @intCast(tile.when.len) });
            for (tile.when) |term| {
                hash.update(@tagName(term.kind));
                if (term.flag) |flag| hash.update(&.{ @intCast(flag.scenarioIndex().?), flag.mask });
                if (term.slot) |slot| hash.update(&.{slot});
                if (term.character_id) |id| hash.update(&.{id});
            }
        }
        for (&collision_fingerprint, hash.finalResult()) |*byte, digest_byte| byte.* ^= digest_byte;
        if (binding.ordinary) |packet| for (packet.actors, binding.room_actors) |resident, art| {
            if (art.resident == null) continue;
            try constructors.append(std.testing.allocator, .{ .id = resident.id, .facing = resident.variant, .animate_at_rest = resident.auto_animate });
            animated += @intFromBool(resident.auto_animate);
        };
    }
    // Independent counts from the room records on the US v1.1 disc.
    try std.testing.expectEqual(@as(usize, 296), live_rooms);
    try std.testing.expectEqual(@as(usize, 283), fixed_positions);
    try std.testing.expectEqualStrings("359e46459347c925418edad23f529b20b86bbaff4a95f33566039f0640877773", &std.fmt.bytesToHex(collision_fingerprint, .lower));
    try std.testing.expectEqual(@as(usize, 19), animated);
    std.mem.sort(Constructor, constructors.items, {}, Constructor.byId);
    var fingerprint = std.crypto.hash.sha2.Sha256.init(.{});
    for (constructors.items) |resident| {
        fingerprint.update(resident.id);
        fingerprint.update(&.{ resident.facing, @intFromBool(resident.animate_at_rest) });
    }
    // Includes the five staged constructors in VB5B4 room 0, entities 9 and 11–14.
    try std.testing.expectEqual(@as(usize, 1166), constructors.items.len);
    try std.testing.expectEqualStrings("9805ed4a41e7e195ce6f5cd056b9a583abfe6ddc1cf7bb69c67936c05211a9c4", &std.fmt.bytesToHex(fingerprint.finalResult(), .lower));

    const village = rooms.bindingFor("vc2_room_11").?;
    const room = state.package.roomIndex(village.room).?;
    const villager = village.ordinary.?.actors[0];
    try std.testing.expectEqual(@backingInt(field.Direction.left), villager.variant);
    try std.testing.expect(!villager.auto_animate);
    state.field_state.enterRoom(room, .{ .x = 248, .y = 112 });
    for (0..12) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    try std.testing.expectEqual(@as(i32, 104), state.field_state.y);
    try std.testing.expectEqual(@as(u16, 0), state.field_state.remaining);
    const visit = rooms.settledForVisit(village, state.field_state.room_entries).?;
    var draws: [64]FieldRooms.ActorDraw = undefined;
    try std.testing.expectEqualDeep(village.room_actors[0].poses[2].rect, state.roomActorDraws(.{ .x = 0, .y = 0 }, &draws)[0].rect);
    var absent = visit.state;
    absent.slots[0] = .{ .phase = .absent };
    try std.testing.expect(!FieldRooms.blocksHero(village, &absent, state.package.rooms[room], &state.field_state, 248, 96));
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expect(state.field_event != null);
    state.field_event = null;

    const gate = rooms.bindingFor("ve2_room_0").?.resident_collision.?;
    var story = state.field_state.progress.story.scenario.?;
    story.recruit_flags[90] = 0;
    try std.testing.expect(gate.fixedAt(688, 120, .{ .story = &story, .active_party_count = 1 }));
    story.toggleRecruit(90, false);
    try std.testing.expect(!gate.fixedAt(688, 120, .{ .story = &story, .active_party_count = 1 }));

    const inn = rooms.bindingFor("va1_room_5").?;
    var at_inn = state.field_state;
    at_inn.enterRoom(state.package.roomIndex(inn.room).?, .{ .x = 208, .y = 104 });
    story.scenario[5] |= 64;
    story.scenario[6] &= ~@as(u8, 2);
    for ([_][]const u8{ &.{8}, &.{ 8, 2 } }) |party| {
        const guests = try ordinary.State.constructWithParty(inn.ordinary.?, inn.animations, story, party);
        try std.testing.expectEqual(party.len == 2, FieldRooms.blocksHero(inn, &guests, state.package.rooms[at_inn.room], &at_inn, 208, 96));
        for (inn.ordinary.?.actors) |guest| {
            if (guest.entity != 3) continue;
            const slot = guests.slots[guest.slot].?;
            try std.testing.expect(slot.phase == .active);
            try std.testing.expectEqual(party.len == 2, slot.avatar != null);
            if (slot.avatar) |guest_avatar| try std.testing.expectEqual(@backingInt(field.Direction.left), guest_avatar.variant);
        }
    }

    const courtyard = rooms.bindingFor("vaad_room_0").?;
    for ([_]u8{ 0, 16 }) |story_bit| {
        story.scenario[33] = story_bit;
        const cast = try ordinary.State.constructWithParty(courtyard.ordinary.?, courtyard.animations, story, &.{8});
        var crowd: usize = 0;
        for (courtyard.room_actors, 0..) |actor, slot| {
            if (actor.entity < 6) continue;
            try std.testing.expectEqual(@as(u3, 1), actor.resident.?.direction_count);
            crowd += @intFromBool(cast.slots[slot].?.avatar != null);
        }
        try std.testing.expectEqual(@as(usize, if (story_bit == 0) 32 else 0), crowd);
    }

    const shop = rooms.bindingFor("vd1_room_2").?;
    const staff = shop.ordinary.?.actors;
    try std.testing.expectEqual(@as(usize, 2), staff.len);
    try std.testing.expectEqual(staff[0].x, staff[1].x);
    try std.testing.expectEqual(staff[0].y, staff[1].y);
    story.recruit_flags[104] = 0;
    for ([_]bool{ false, true }) |recruited| {
        if (recruited) story.toggleRecruit(104, false);
        const on_duty = try ordinary.State.constructWithParty(shop.ordinary.?, shop.animations, story, &.{8});
        try std.testing.expectEqual(!recruited, on_duty.slots[0].?.avatar != null);
        try std.testing.expectEqual(recruited, on_duty.slots[1].?.avatar != null);
    }

    // These three independently placed Antei sprites use the same two-frame clip.
    const antei = rooms.bindingFor("vd1_room_6").?;
    state.field_state.enterRoom(state.package.roomIndex(antei.room).?, .{ .x = 336, .y = 136 });
    var slots: [3]u8 = undefined;
    for ([_]u8{ 5, 8, 11 }, &slots) |entity, *slot| {
        for (antei.ordinary.?.actors) |actor| {
            if (actor.entity != entity) continue;
            slot.* = actor.slot;
            try std.testing.expect(actor.auto_animate and actor.wandering == null);
            try std.testing.expectEqualSlices(u16, &.{ 16, 11 }, antei.animations[actor.slot].clips[actor.variant].ticks);
            break;
        } else return error.MissingAnteiResident;
    }
    for (0..28) |tick| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        const cast = &rooms.settledForVisit(antei, state.field_state.room_entries).?.state;
        for (slots) |slot| {
            const actor = cast.slots[slot].?.avatar.?;
            try std.testing.expectEqual(@as(u8, @intFromBool(tick < 11 or tick >= 27)), actor.drawPose().frame);
            try std.testing.expect(!actor.motion.moving());
        }
    }
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    try journey.saveSlot(std.testing.io, std.testing.allocator, directory.dir, state, 0, try pause_menu.save_slots.Label.init("Idle"));
    _ = try state.tickWithFieldEvents(.{}, .{});
    const expected = rooms.settled_actors.?.state.slots[slots[0]].?.avatar.?;
    _ = try journey.restoreSlotWithSource(std.testing.io, std.testing.allocator, directory.dir, &state, 0);
    defer state.releaseRestoredSave();
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(expected, rooms.settled_actors.?.state.slots[slots[0]].?.avatar.?);

    var contextual = antei;
    contextual.party = &.{8};
    const previous = antei.wandering_predecessor.?;
    const prior = try ordinary.State.constructWithParty(previous.packet, previous.animations, story, contextual.party);
    const restored = try contextual.restoreVisitedActors(try prior.settle(previous.packet, previous.animations));
    try std.testing.expect(restored.slots[slots[0]].?.avatar.?.auto_animate);
}

test "wandering residents follow source placement across the campaign and keep their live conversation and save position" {
    const ordinary = @import("field_actors");
    const Placement = struct {
        id: []const u8,
        mode: ordinary.WanderMode,
        facing: field.Direction,

        fn byId(_: void, a: @This(), b: @This()) bool {
            return std.mem.lessThan(u8, a.id, b.id);
        }
    };
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const rooms = state.room_battles.?;
    var placements: std.ArrayList(Placement) = .empty;
    defer placements.deinit(std.testing.allocator);
    var populated_rooms: usize = 0;
    for (rooms.bindings) |binding| {
        if (!binding.hasWanderers()) continue;
        populated_rooms += 1;
        for (binding.ordinary.?.actors, binding.room_actors) |definition, art| {
            const mode = definition.wandering orelse continue;
            try placements.append(std.testing.allocator, .{ .id = definition.id, .mode = mode, .facing = @fromBackingInt(definition.variant) });
            try std.testing.expectEqual(@as(u8, 1), definition.speed);
            for (art.wandering.?.clips, art.poses) |clip, idle| {
                try std.testing.expectEqual(@as(usize, 4), clip.frames.len);
                try std.testing.expectEqualDeep(idle, clip.frames[clip.idle_frame]);
            }
        }
    }
    // From the original area files, independently resolving the room, entity,
    // character bank, constructor direction and short-sprite proximity check.
    try std.testing.expectEqual(@as(usize, 257), placements.items.len);
    try std.testing.expectEqual(@as(usize, 99), populated_rooms);
    std.mem.sort(Placement, placements.items, {}, Placement.byId);
    var census = std.crypto.hash.sha2.Sha256.init(.{});
    for (placements.items) |p| {
        census.update(p.id);
        census.update(" ");
        census.update(@tagName(p.mode));
        census.update(" ");
        census.update(@tagName(p.facing));
        census.update("\n");
    }
    try std.testing.expectEqualStrings("42c13d24e379135bb58bc1030842a1254131d0812cd9ab9c729ae88cd5b6bec6", &std.fmt.bytesToHex(census.finalResult(), .lower));
    try std.testing.expect(!rooms.bindingFor("vaa_room_2").?.hasWanderers());
    const town = rooms.bindingFor("va1_room_0").?;
    const rockland = rooms.bindingFor("va2_room_0").?;
    for ([_]@TypeOf(town){ town, rockland }, [_]usize{ 7, 4 }) |binding, expected| {
        var enabled: usize = 0;
        for (binding.ordinary.?.actors) |resident| enabled += @intFromBool(resident.wandering != null);
        try std.testing.expectEqual(expected, enabled);
    }

    // A single resident makes it possible to observe both movement and talking
    // through normal field input without competing talk targets.
    const binding = rooms.bindingFor("va3_room_3").?;
    const packet = binding.ordinary.?;
    const resident = packet.actors[0];
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = 416, .y = 152 });
    state.combat.random = .init(73);
    const slot = resident.slot;
    for (0..1800) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (rooms.settled_actors.?.state.slots[slot].?.avatar.?.motion.moving()) break;
    } else return error.ResidentNeverMoved;
    const initial = rooms.settled_actors.?.state.slots[slot].?.avatar.?;
    try std.testing.expectEqual(@as(u32, 16), @abs(initial.motion.x - resident.x) + @abs(initial.motion.y - resident.y));
    try std.testing.expectEqual(@as(u16, 15), @abs(initial.motion.offset_x) + @abs(initial.motion.offset_y));
    try std.testing.expectEqual(resident.x, initial.drawPose().x);
    try std.testing.expectEqual(resident.y, initial.drawPose().y);
    const construction_story = state.field_state.progress.story.scenario.?;
    var save_dir = std.testing.tmpDir(.{});
    defer save_dir.cleanup();
    try journey.saveSlot(std.testing.io, std.testing.allocator, save_dir.dir, state, 0, try pause_menu.save_slots.Label.init("Mid-step"));
    _ = try state.tickWithFieldEvents(.{}, .{});
    const next = rooms.settled_actors.?.state.slots[slot].?.avatar.?;
    _ = try journey.restoreSlotWithSource(std.testing.io, std.testing.allocator, save_dir.dir, &state, 0);
    defer state.releaseRestoredSave();
    try std.testing.expectEqualDeep(initial, rooms.settled_actors.?.state.slots[slot].?.avatar.?);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(next, rooms.settled_actors.?.state.slots[slot].?.avatar.?);

    const pose = next.drawPose();
    const frame = binding.room_actors[slot].wandering.?.clips[pose.variant].frames[pose.frame];
    var draw_buffer: [64]FieldRooms.ActorDraw = undefined;
    const draws = state.roomActorDraws(.{ .x = 0, .y = 0 }, &draw_buffer);
    try std.testing.expectEqual(@as(usize, 1), draws.len);
    try std.testing.expectEqualDeep(frame.rect, draws[0].rect);
    try std.testing.expectEqual(@as(f32, @floatFromInt(pose.x - frame.anchor_x)), draws[0].x);
    try std.testing.expectEqual(@as(f32, @floatFromInt(pose.y - frame.anchor_y)), draws[0].y);
    try std.testing.expectEqual(@as(u32, 1), @abs(pose.x - resident.x) + @abs(pose.y - resident.y));

    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(pause_menu.Phase.root, state.menu.phase);
    const held = rooms.settled_actors.?.state;
    const rng = state.combat.random;
    for (0..8) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(held.slots, rooms.settled_actors.?.state.slots);
    try std.testing.expectEqualDeep(rng, state.combat.random);
    _ = try state.tickWithFieldEvents(.{ .menu = true }, .{});
    try std.testing.expectEqual(pause_menu.Phase.closed, state.menu.phase);

    // Start the conversation beside the reserved destination while the sprite
    // is still walking. The original spawn is outside the interaction probe.
    const target = binding.interactionPosition(resident.entity, &rooms.settled_actors.?.state).?;
    state.field_state.x = target.x;
    state.field_state.y = target.y - state.package.interaction_offsets[@backingInt(field.Direction.up)].y;
    state.field_state.destination = .{ .x = target.x, .y = state.field_state.y };
    state.field_state.facing = .up;
    try std.testing.expect(!field.interactionReaches(state.field_state, state.package, resident.x, resident.y));
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    const session = state.field_event.?.session;
    try std.testing.expectEqual(@as(u8, 0), session.ordinary_actors.?.slots[slot].?.avatar.?.variant);
    for (0..64) |_| {
        if (session.boxes[0].anchor != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    } else return error.ResidentBoxNeverOpened;
    const anchor = session.boxes[0].anchor.?;
    try std.testing.expectEqual(target.x + 8, anchor.x);
    try std.testing.expectEqual(target.y - 24, anchor.y);
    try std.testing.expectEqualDeep(rng, state.combat.random);

    const previous = binding.stationary_predecessor.?;
    const old = try ordinary.State.construct(previous.packet, previous.animations, construction_story);
    const migrated = try binding.restoreVisitedActors(try old.settle(previous.packet, previous.animations));
    try std.testing.expectEqualStrings(packet.content_sha256, migrated.content_sha256);
    try std.testing.expectEqual(@as(u8, 1), migrated.slots[slot].?.avatar.?.motion.speed);
    try std.testing.expectEqual(resident.x, migrated.slots[slot].?.avatar.?.motion.x);
}

test "wandering residents respect occupancy and recruitment, and Kaku's cat reacts to the hero" {
    const ordinary = @import("field_actors");
    const Rolls = struct {
        values: []const u15,
        used: usize = 0,

        pub fn int(self: *@This(), comptime T: type) T {
            defer self.used += 1;
            return self.values[self.used];
        }
    };
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const rooms = state.room_battles.?;
    var story = state.field_state.progress.story.scenario.?;
    const castle = rooms.bindingFor("vb5ab_room_1").?;
    const krin = for (castle.ordinary.?.actors) |actor| {
        if (actor.entity == 2) break actor;
    } else return error.MissingResident;
    story.recruit_flags[0] = 0;
    try std.testing.expect(!krin.selected(&story, &.{8}));
    story.toggleRecruit(0, false);
    try std.testing.expect(krin.selected(&story, &.{8}));
    try std.testing.expect(!krin.selected(&story, &.{ 8, 0 }));

    // Older saves omit Krin and number the following residents one slot earlier.
    var visited = castle;
    visited.party = &.{8};
    const previous = visited.stationary_predecessor.?;
    const prior_cast = try ordinary.State.constructWithParty(previous.packet, previous.animations, story, visited.party);
    const saved = try prior_cast.settle(previous.packet, previous.animations);
    const restored = try visited.restoreVisitedActors(saved);
    const current_cast = (try visited.constructRoomActors(story)).?;
    try std.testing.expect(restored.slots[krin.slot].?.phase == .active);
    try std.testing.expectEqual(@as(u8, 1), restored.slots[krin.slot].?.avatar.?.motion.speed);
    for (previous.packet.actors) |before| {
        const avatar = saved.slots[before.slot].?.avatar orelse continue;
        const index = for (visited.ordinary.?.actors) |current| {
            if (std.mem.eql(u8, before.id, current.id)) break current.slot;
        } else return error.MissingResident;
        try std.testing.expectEqual(current_cast.slots[index].?.phase, restored.slots[index].?.phase);
        const after = restored.slots[index].?.avatar orelse continue;
        try std.testing.expectEqualStrings(avatar.id, after.id);
        try std.testing.expectEqual(avatar.motion.x, after.motion.x);
        try std.testing.expectEqual(avatar.motion.y, after.motion.y);
    }

    const binding = rooms.bindingFor("va3_room_3").?;
    const packet = binding.ordinary.?;
    const npc = packet.actors[0];
    const room = state.package.rooms[state.package.roomIndex(binding.room).?];
    const start = try ordinary.State.construct(packet, binding.animations, story);
    var actors = try start.settle(packet, binding.animations);
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = npc.x, .y = npc.y + 16 });
    var rolls: Rolls = .{ .values = &.{ 0, 8191, 0 } };
    FieldRooms.tickWanderers(&actors, binding, room, &state.field_state, .{ .x = 0, .y = 0 }, &rolls);
    try std.testing.expect(!actors.slots[npc.slot].?.avatar.?.motion.moving());
    try std.testing.expect(actors.occupiedByResident(packet, npc.x, npc.y - 8, null, true));
    try std.testing.expect(!actors.occupiedByResident(packet, npc.x, npc.y - 16, null, true));
    var wall = room;
    const blocked = try std.testing.allocator.alloc(u8, room.walkable.len);
    defer std.testing.allocator.free(blocked);
    @memset(blocked, '0');
    wall.walkable = blocked;
    wall.scenery_model = null;
    state.field_state.y += 64;
    rolls.used = 0;
    FieldRooms.tickWanderers(&actors, binding, wall, &state.field_state, .{ .x = 0, .y = 0 }, &rolls);
    try std.testing.expect(!actors.slots[npc.slot].?.avatar.?.motion.moving());

    const kaku = rooms.bindingFor("vb2_room_0").?;
    const cat = for (kaku.ordinary.?.actors) |actor| {
        if (actor.wandering == .proximity) break actor;
    } else return error.MissingProximityResident;
    const map = state.package.rooms[state.package.roomIndex(kaku.room).?];
    const cast = try ordinary.State.constructWithParty(kaku.ordinary.?, kaku.animations, story, &.{8});
    var residents = try cast.settle(kaku.ordinary.?, kaku.animations);
    // Isolate the cat’s random decisions from the other Kaku residents.
    const definitions = try std.testing.allocator.dupe(ordinary.Definition, kaku.ordinary.?.actors);
    defer std.testing.allocator.free(definitions);
    for (definitions) |*other| if (other.slot != cat.slot) {
        other.wandering = null;
    };
    var local = kaku;
    local.ordinary.?.actors = definitions;
    state.field_state.enterRoom(state.package.roomIndex(local.room).?, .{ .x = cat.x + 64, .y = cat.y });
    var rest: Rolls = .{ .values = &.{ 127, 0, 0 } };
    FieldRooms.tickWanderers(&residents, local, map, &state.field_state, .{ .x = 0, .y = 0 }, &rest);
    try std.testing.expect(residents.slots[cat.slot].?.resting);
    const facing = for (0..4) |index| {
        const delta = ordinary.wanderDelta(@intCast(index));
        if (map.canStand(cat.x + delta.x, cat.y + delta.y) and
            !residents.occupiedByResident(local.ordinary.?, cat.x + delta.x, cat.y + delta.y, cat.slot, false)) break index;
    } else return error.NoOpenStep;
    try residents.transition(local.ordinary.?, local.animations, cat.id, @intCast(facing));
    state.field_state.x = cat.x + 24;
    state.field_state.y = cat.y + 24;
    var none: Rolls = .{ .values = &.{} };
    FieldRooms.tickWanderers(&residents, local, map, &state.field_state, .{ .x = 0, .y = 0 }, &none);
    const running = residents.slots[cat.slot].?.avatar.?.motion;
    try std.testing.expect(!residents.slots[cat.slot].?.resting);
    try std.testing.expectEqual(@as(u8, 2), running.speed);
    try std.testing.expectEqual(@as(u16, 14), @abs(running.offset_x) + @abs(running.offset_y));
    try residents.validate(kaku.ordinary.?, kaku.animations);

    var during_event = try cast.settle(kaku.ordinary.?, kaku.animations);
    try during_event.transition(kaku.ordinary.?, kaku.animations, cat.id, @intCast(facing));
    FieldRooms.eventProximityMovement(&during_event, kaku, map, &state.field_state, .{ .x = cat.x + 24, .y = cat.y + 24 }, &none);
    const half_step = during_event.slots[cat.slot].?.avatar.?.motion;
    try std.testing.expectEqual(@as(u32, 8), @abs(half_step.x - cat.x) + @abs(half_step.y - cat.y));

    // This resident starts on raised scenery. Three eastward steps reach a
    // tile blocked at ground level. The original area masks allow it above.
    const upper = rooms.bindingFor("vd3_room_0").?;
    const raised = for (upper.ordinary.?.actors) |actor| {
        if (actor.entity == 12) break actor;
    } else return error.MissingResident;
    const upper_index = state.package.roomIndex(upper.room).?;
    const upper_map = state.package.rooms[upper_index];
    const upper_cast = try ordinary.State.constructWithParty(upper.ordinary.?, upper.animations, story, &.{8});
    var walkers = try upper_cast.settle(upper.ordinary.?, upper.animations);
    state.field_state.enterRoom(upper_index, .{ .x = 0, .y = 0 });
    const East = struct {
        index: usize = 0,
        pub fn int(self: *@This(), comptime T: type) T {
            const value = ([_]u15{ 0, 8191, 19659 })[self.index];
            self.index = (self.index + 1) % 3;
            return value;
        }
    };
    var east: East = .{};
    for (0..48) |_| FieldRooms.tickWanderers(&walkers, upper, upper_map, &state.field_state, .{ .x = 0, .y = 0 }, &east);
    const above = walkers.slots[raised.slot].?;
    try std.testing.expectEqual(@as(?u8, 1), above.ground_layer);
    try std.testing.expectEqual(raised.x + 48, above.avatar.?.motion.x);
    try std.testing.expectEqual(raised.y, above.avatar.?.motion.y);
    try std.testing.expect(!upper_map.canStand(raised.x + 48, raised.y));
    try walkers.validate(upper.ordinary.?, upper.animations);
}

test "placed props start canonical interactions without character actors" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const room_index = state.package.roomIndex("va1_room_3").?;
    try std.testing.expect(state.package.rooms[room_index].canStand(192, 256));
    state.field_state.enterRoom(room_index, .{ .x = 192, .y = 256 });
    state.field_state.facing = .up;
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    const owner = state.field_event orelse return error.MissingPropInteraction;
    try std.testing.expectEqualStrings("va1_room_3_e04_interaction", owner.session.instance.?.program_id);
    try std.testing.expectEqual(.event, owner.binding.population.entities[4].record_role);
    try std.testing.expect(owner.binding.population.entities[4].source_character_id == null);
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(state.field_event == null);
}

test "interaction position follows the live actor for own and inherited records" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const binding = state.room_battles.?.bindingFor("vb1_room_0").?;
    const packet = binding.ordinary.?;
    const index = for (packet.actors, 0..) |actor, i| {
        if (actor.entity == 12) break i;
    } else return error.MissingInteractionActor;
    try binding.validateContext();
    var actors = (try binding.constructRoomActors(state.field_state.progress.story.scenario.?)).?;
    const avatar = &actors.slots[index].?.avatar.?;
    avatar.motion.x += 16;
    const point = binding.interactionPosition(12, &actors).?;
    try std.testing.expectEqual(avatar.motion.x, point.x);
    try std.testing.expectEqual(avatar.motion.y, point.y);
    try std.testing.expectEqual(point, binding.interactionPosition(13, &actors).?);
    try std.testing.expect(binding.interactionPosition(13, null) == null);
    const settled = try actors.settle(packet, binding.animations);
    const room_index = state.package.roomIndex(binding.room).?;
    const room = state.package.rooms[room_index];
    const floor = std.mem.indexOfScalar(u8, room.walkable, '1').?;
    const columns: usize = @intCast(@divExact(room.width, 8));
    state.field_state.enterRoom(room_index, .{ .x = @intCast(floor % columns * 8), .y = @intCast(floor / columns * 8) });
    state.room_battles.?.settled_actors = .{ .room = binding.room, .visit = state.field_state.room_entries, .state = settled };
    const saved = try journey.Snapshot.capture(state);
    try std.testing.expect(saved.room_actors != null);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    {
        const bytes = try journey.encodeSnapshot(allocator, &saved);
        defer allocator.free(bytes);
        const parsed = try journey.decodeSnapshot(allocator, bytes, restored);
        defer parsed.deinit();
        try parsed.value.apply(&restored);
    }
    const retained = (try restored.room_battles.?.constructActorsForVisit(binding, actors.construction_story, restored.field_state.room_entries)).?;
    try std.testing.expectEqual(point, binding.interactionPosition(13, &retained).?);
    try std.testing.expect(retained.slots[index].?.avatar.?.id.ptr == packet.actors[index].id.ptr);
    var released = retained;
    try released.release(packet, packet.actors[index].id);
    var released_save = saved;
    released_save.room_actors = try released.settle(packet, binding.animations);
    try released_save.apply(&restored);
    const released_construction = (try restored.room_battles.?.constructActorsForVisit(binding, actors.construction_story, restored.field_state.room_entries)).?;
    try std.testing.expectEqual(.released, released_construction.slots[index].?.phase);
    try std.testing.expect(binding.interactionPosition(13, &released_construction) == null);
    var invalid = saved;
    invalid.room_actors.?.settled_positions.?[index].?.x += 8;
    try std.testing.expectError(error.InvalidFieldActorState, invalid.validate(restored));
    invalid = saved;
    invalid.schema = "suikoden-journey-save/40";
    try std.testing.expectError(error.UnsupportedSaveVersion, invalid.validate(restored));
    invalid = saved;
    invalid.room_actors = null;
    try invalid.apply(&restored);
    try std.testing.expect(restored.room_battles.?.settled_actors == null);

    actors.slots[index].?.phase = .released;
    try std.testing.expect(binding.interactionPosition(12, &actors) == null);
    try std.testing.expect(binding.interactionPosition(13, &actors) == null);
    var other_story = actors.construction_story;
    other_story.scenario[10] |= 32;
    const fallback = (try binding.constructRoomActors(other_story)).?;
    try std.testing.expect(binding.interactionPosition(13, &fallback) == null);
    state.field_state.enterRoom(state.package.roomIndex("vb1_room_5").?, .{ .x = 192, .y = 72 });
    state.field_state.facing = .up;
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    for (0..8) |_| {
        if (state.field_event != null and state.field_event.?.session.boxes[0].anchor != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    const interaction = state.field_event orelse return error.MissingInheritedInteraction;
    try std.testing.expectEqualStrings("vb1_room_5_e05_interaction", interaction.session.instance.?.program_id);
    try std.testing.expectEqual(.not_applicable, interaction.binding.population.entities[5].position.placement);
    const child = interaction.binding.interactionPosition(5, &interaction.session.ordinary_actors.?).?;
    try std.testing.expectEqual(child.x + 8, interaction.session.boxes[0].anchor.?.x);
    try std.testing.expectEqual(child.y - 24, interaction.session.boxes[0].anchor.?.y);
}

test "source actor initializers place residents on entry and preserve positions through reload" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const binding = state.room_battles.?.bindingFor("va3_room_1").?;
    const packet = binding.ordinary.?;
    const index = for (packet.actors, 0..) |actor, i| {
        if (actor.entity == 4) break i;
    } else return error.MissingInteractionActor;
    try std.testing.expectEqual(@as(i32, 2032), packet.actors[index].x);
    const room_index = state.package.roomIndex(binding.room).?;
    const room = state.package.rooms[room_index];
    const floor = std.mem.indexOfScalar(u8, room.walkable, '1').?;
    const columns: usize = @intCast(@divExact(room.width, 8));
    const spawn: field.Point = .{ .x = @intCast(floor % columns * 8), .y = @intCast(floor / columns * 8) };
    state.field_state.enterRoom(room_index, spawn);
    try state.initializeRoomVisit();
    const inactive = (try state.room_battles.?.constructActorsForVisit(binding, state.field_state.progress.story.scenario.?, state.field_state.room_entries)).?;
    // Initializer22 runs while scenario6 bit128 is clear, before the later setup.
    try std.testing.expectEqual(@as(i32, 296), inactive.slots[index].?.avatar.?.motion.x);
    try std.testing.expectEqual(@as(i32, 112), inactive.slots[index].?.avatar.?.motion.y);
    // A new visit runs the source predicate and one complete placement pump.
    setScenarioBit(&state, 7, 1);
    state.field_state.enterRoom(room_index, spawn);
    try state.initializeRoomVisit();
    const actors = (try state.room_battles.?.constructActorsForVisit(binding, state.field_state.progress.story.scenario.?, state.field_state.room_entries)).?;
    const position = binding.interactionPosition(6, &actors).?;
    try std.testing.expectEqual(field.Point{ .x = 136, .y = 288 }, position);
    try std.testing.expectEqual(@as(u2, 2), actors.slots[index].?.avatar.?.variant);
    const saved = try journey.Snapshot.capture(state);
    try std.testing.expect(saved.room_actors != null);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    {
        const bytes = try journey.encodeSnapshot(allocator, &saved);
        defer allocator.free(bytes);
        const parsed = try journey.decodeSnapshot(allocator, bytes, restored);
        defer parsed.deinit();
        try parsed.value.apply(&restored);
    }
    setScenarioBit(&restored, 8, 1);
    try restored.initializeRoomVisit();
    const retained = (try restored.room_battles.?.constructActorsForVisit(binding, restored.field_state.progress.story.scenario.?, restored.field_state.room_entries)).?;
    try std.testing.expectEqual(position, binding.interactionPosition(6, &retained).?);
    var active_binding = binding;
    const party_ids = [_]u8{restored.combat.integration.?.host.characterId(restored.field_state.progress.party.at(0).id).?};
    active_binding.party = &party_ids;
    var interaction = try @import("field_events").Session.beginInteraction(active_binding, restored.field_state, 1, 14, retained);
    for (0..8) |_| {
        if (interaction.boxes[0].anchor != null) break;
        _ = try interaction.tick(active_binding, &restored.field_state, false);
    }
    try std.testing.expectEqualStrings("va3_room_1_e14_interaction", interaction.instance.?.program_id);
    try std.testing.expectEqual(field.Point{ .x = 96, .y = 288 }, interaction.boxes[0].anchor.?);
    const program = for (binding.content.programs) |program| {
        if (program.entity == 28) break program;
    } else return error.MissingActorInitializer;
    var older = binding.content;
    older.programs = &.{program};
    older.schema = "suikoden-event-ir/26";
    older.forward_branches = null;
    try std.testing.expectError(error.UnsupportedEventSchema, older.validate());
}

test "source actor initializers retain constructor motion without changing animation ownership" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const binding = state.room_battles.?.bindingFor("va1_room_1").?;
    const packet = binding.ordinary.?;
    const room_index = state.package.roomIndex(binding.room).?;
    const room = state.package.rooms[room_index];
    const floor = std.mem.indexOfScalar(u8, room.walkable, '1').?;
    const columns: usize = @intCast(@divExact(room.width, 8));
    state.field_state.enterRoom(room_index, .{ .x = @intCast(floor % columns * 8), .y = @intCast(floor / columns * 8) });
    try state.initializeRoomVisit();
    var actors = (try state.room_battles.?.constructActorsForVisit(binding, state.field_state.progress.story.scenario.?, state.field_state.room_entries)).?;
    for ([_]struct { entity: u8, x: i32, y: i32 }{
        .{ .entity = 5, .x = 312, .y = 88 }, .{ .entity = 9, .x = 96, .y = 64 }, .{ .entity = 6, .x = 216, .y = 88 },
    }) |expected| {
        const definition = for (packet.actors) |actor| {
            if (actor.entity == expected.entity) break actor;
        } else return error.MissingInteractionActor;
        const avatar = try actors.actor(packet, definition.id);
        try std.testing.expectEqual(expected.x, avatar.motion.x);
        try std.testing.expectEqual(expected.y, avatar.motion.y);
        try std.testing.expectEqual(definition.speed, avatar.motion.speed);
        const animated = avatar.auto_animate;
        try actors.restoreMotion(packet, definition.id, definition.speed);
        try std.testing.expectEqual(animated, avatar.auto_animate);
        try std.testing.expectError(error.InvalidFieldActorState, actors.restoreMotion(packet, definition.id, 1));
        avatar.motion.offset_x = 1;
        try std.testing.expectError(error.FieldActorBusy, actors.restoreMotion(packet, definition.id, 0));
        avatar.motion.offset_x = 0;
    }
    _ = try actors.settle(packet, binding.animations);
    const saved = try journey.Snapshot.capture(state);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    try saved.apply(&restored);
    try restored.initializeRoomVisit();
    const retained = (try restored.room_battles.?.constructActorsForVisit(binding, restored.field_state.progress.story.scenario.?, restored.field_state.room_entries)).?;
    try std.testing.expect(std.meta.eql(actors.settled_positions, retained.settled_positions));
}

test "source initializer first pumps keep Hero state and discard unarmed tails" {
    const allocator = std.testing.allocator;
    var harness = try CanonicalHarness.load(allocator, std.testing.io);
    defer harness.deinit();
    for (0..4) |sample| {
        var members: [battle.Party.roster_capacity]battle.Member = undefined;
        var state = try harness.newState(&members);
        const room_id = if (sample == 0) "va3_room_1" else if (sample == 3) "va1_room_1" else "va1_room_2";
        if (sample == 0) setScenarioBit(&state, 9, 32) else if (sample == 1) setScenarioBit(&state, 3, 16) else if (sample == 2) setScenarioBit(&state, 4, 8) else setScenarioBit(&state, 20, 4);
        const room_index = state.package.roomIndex(room_id).?;
        const room = state.package.rooms[room_index];
        const floor = std.mem.indexOfScalar(u8, room.walkable, '1').?;
        const columns: usize = @intCast(@divExact(room.width, 8));
        state.field_state.enterRoom(room_index, .{ .x = @intCast(floor % columns * 8), .y = @intCast(floor / columns * 8) });
        state.field_state.facing = .left;
        try state.initializeRoomVisit();
        const binding = state.room_battles.?.bindingFor(room_id).?;
        var actors = (try state.room_battles.?.constructActorsForVisit(binding, state.field_state.progress.story.scenario.?, state.field_state.room_entries)).?;
        if (sample == 3) {
            const id = for (binding.ordinary.?.actors) |definition| {
                if (definition.entity == 5) break definition.id;
            } else return error.MissingInitializerActor;
            const staged = try actors.actor(binding.ordinary.?, id);
            try std.testing.expectEqual(@as(i32, 2032), staged.motion.x);
            try std.testing.expectEqual(@as(i32, 2032), staged.motion.y);
            try std.testing.expectEqual(@as(u8, 0), staged.motion.speed);
            try actors.place(binding.ordinary.?, id, 312, 88);
            try std.testing.expectEqual(@as(i32, 312), (try actors.actor(binding.ordinary.?, id)).motion.x);
            _ = try actors.settle(binding.ordinary.?, binding.animations);
            continue;
        }
        const id = for (binding.ordinary.?.actors) |definition| {
            if (definition.entity == @as(u8, if (sample == 0) 4 else 10)) break definition.id;
        } else return error.MissingInitializerActor;
        const actor = try actors.actor(binding.ordinary.?, id);
        try std.testing.expectEqual(@as(i32, if (sample == 0) 0 else 120), actor.motion.x);
        try std.testing.expectEqual(@as(i32, if (sample == 0) 560 else 136), actor.motion.y);
        if (sample == 0) {
            try std.testing.expect(!scenarioBitSet(&state, 9, 64));
        } else if (sample == 1) {
            try std.testing.expectEqual(field.Direction.down, state.field_state.facing);
            // Exercise the same host's Hero placement using a controlled valid command.
            var event_arena = std.heap.ArenaAllocator.init(allocator);
            defer event_arena.deinit();
            var changed = binding;
            const programs = try allocator.dupe(event_runtime.Program, binding.content.programs);
            defer allocator.free(programs);
            changed.content.programs = programs;
            const index = for (programs, 0..) |program, i| {
                if (program.entry == .initialization and program.entity == 15) break i;
            } else return error.MissingInitializerFixture;
            const commands = try allocator.dupe(event_runtime.Command, programs[index].commands);
            defer allocator.free(commands);
            programs[index].commands = commands;
            const target = std.mem.indexOfScalarPos(u8, room.walkable, floor + 1, '1').?;
            const x: i32 = @intCast(target % columns * 8);
            const y: i32 = @intCast(target / columns * 8);
            commands[commands.len - 3] = .{ .kind = .place_hero, .x = x, .y = y };
            changed.content = try changed.content.prepare(event_arena.allocator());
            var story = state.field_state.progress.story.scenario.?;
            try std.testing.expect(try state.room_battles.?.initializeStory(changed, &state.field_state, &story));
            try std.testing.expectEqual(x, state.field_state.x);
            try std.testing.expectEqual(y, state.field_state.y);
            try std.testing.expectEqualDeep(field.Point{ .x = x, .y = y }, state.field_state.destination);
            // The constructor may also stage the hero outside the walkable room.
            try std.testing.expect(!room.contains(2040, 2040));
            commands[commands.len - 3] = .{ .kind = .place_hero, .x = 2040, .y = 2040 };
            changed.content = try changed.content.prepare(event_arena.allocator());
            try std.testing.expect(try state.room_battles.?.initializeStory(changed, &state.field_state, &story));
            try std.testing.expectEqualDeep(field.Point{ .x = 2040, .y = 2040 }, state.field_state.destination);
            commands[commands.len - 3].y = 2048;
            changed.content = try changed.content.prepare(event_arena.allocator());
            try std.testing.expectError(error.InvalidFieldEventTransition, state.room_battles.?.initializeStory(changed, &state.field_state, &story));
        } else try std.testing.expect(scenarioBitSet(&state, 4, 128));
    }
}
