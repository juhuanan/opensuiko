//! Behavior of the historical seven-room opening fixture.
const std = @import("std");
const field = @import("field");
const merge = @import("package.zig");
const battle = @import("battle");
const journey = @import("journey");
const party_session = @import("party_session");
const party_data = @import("party_data");
const FullFixture = struct {
    allocator: std.mem.Allocator,
    package: field.ParsedPackage,
    content: battle.ParsedContent,
    rules: field.items.ParsedRules,
    bound: merge.Merge,
    data: journey.ParsedData,

    fn init(allocator: std.mem.Allocator, io: std.Io) !FullFixture {
        const room_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/fixtures/journey_room.json", allocator, .limited(4 * 1024 * 1024));
        defer allocator.free(room_bytes);
        const scene_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/fixtures/opening_scene.json", allocator, .limited(4 * 1024 * 1024));
        defer allocator.free(scene_bytes);
        const battle_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/fixtures/opening_trial.json", allocator, .limited(4 * 1024 * 1024));
        defer allocator.free(battle_bytes);
        const journey_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/fixtures/journey.json", allocator, .limited(64 * 1024));
        defer allocator.free(journey_bytes);
        var package = try field.load(allocator, room_bytes);
        errdefer package.deinit();
        var content = try battle.load(allocator, battle_bytes);
        errdefer content.deinit();
        var rules = try field.items.load(allocator, field.items.zon);
        errdefer rules.deinit();
        const bound = try merge.bind(allocator, scene_bytes, package.value);
        errdefer {
            var mutable = bound;
            mutable.deinit(allocator);
        }
        const data = try journey.load(allocator, journey_bytes, bound.package, content.value);
        return .{ .allocator = allocator, .package = package, .content = content, .rules = rules, .bound = bound, .data = data };
    }

    fn deinit(self: *FullFixture) void {
        self.data.deinit();
        self.bound.deinit(self.allocator);
        self.rules.deinit();
        self.content.deinit();
        self.package.deinit();
    }

    fn openingState(self: *FullFixture, members: []battle.Member) !journey.State {
        return journey.State.init(self.bound.package, self.data.value, self.content.value, self.rules.value, field.inn.embedded(), members, .{ .opening = .{ .hero = self.bound.loaded.opening.value.hero, .money = self.bound.loaded.opening.value.money } });
    }
};

const BoundFixture = struct {
    allocator: std.mem.Allocator,
    package: field.ParsedPackage,
    bound: merge.Merge,
    base_rooms: usize,

    fn init(allocator: std.mem.Allocator, io: std.Io) !BoundFixture {
        const room_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/fixtures/journey_room.json", allocator, .limited(4 * 1024 * 1024));
        defer allocator.free(room_bytes);
        const scene_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/fixtures/opening_scene.json", allocator, .limited(4 * 1024 * 1024));
        defer allocator.free(scene_bytes);
        var package = try field.load(allocator, room_bytes);
        errdefer package.deinit();
        const bound = try merge.bind(allocator, scene_bytes, package.value);
        return .{ .allocator = allocator, .package = package, .bound = bound, .base_rooms = package.value.rooms.len };
    }

    fn deinit(self: *BoundFixture) void {
        self.bound.deinit(self.allocator);
        self.package.deinit();
    }
};

test "canonical opening rooms become the journey start package" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var fixture = try BoundFixture.init(allocator, io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    try bound.package.validate();
    try std.testing.expectEqualStrings("vaa_room_2", bound.package.start_room);
    try std.testing.expect(bound.package.roomIndex("vaa_room_1") != null);
    try std.testing.expect(bound.package.roomIndex("va1_room_0") != null);
    const start = bound.package.rooms[bound.package.roomIndex("vaa_room_2").?];
    try std.testing.expect(start.draws.len > 0);
    try std.testing.expect(start.exits.len > 0);
    try std.testing.expectEqualStrings("vaa_room_1", start.exits[0].room);
    try std.testing.expectEqual(fixture.base_rooms + 7, bound.package.rooms.len);
    const room0 = bound.package.rooms[bound.package.roomIndex("vaa_room_0").?];
    const room10 = bound.package.rooms[bound.package.roomIndex("vaa_room_10").?];
    const town = bound.package.rooms[bound.package.roomIndex("va1_room_0").?];
    try std.testing.expectEqual(@as(usize, 2), room0.exits.len);
    try std.testing.expectEqual(@as(usize, 2), room10.exits.len);
    try std.testing.expectEqual(@as(usize, 0), town.npcs.len);
    try std.testing.expectEqual(@as(usize, 2), room0.events.len);
    var rumor = field.State.init(bound.package, .{ .money = 0, .party = .init(&.{}) });
    rumor.room = bound.package.roomIndex("vaa_room_0").?;
    rumor.x = 344;
    rumor.y = 392;
    rumor.destination = .{ .x = 344, .y = 392 };
    rumor.tick(bound.package, .{});
    try std.testing.expect(rumor.dialogue != null);
    try std.testing.expect(rumor.progress.story.vaa_dungeon_rumor);
    var greeting = field.State.init(bound.package, .{ .money = 0, .party = .init(&.{}) });
    greeting.room = bound.package.roomIndex("vaa_room_0").?;
    greeting.x = 280;
    greeting.y = 624;
    greeting.destination = .{ .x = 280, .y = 624 };
    greeting.tick(bound.package, .{});
    try std.testing.expect(greeting.dialogue != null);
    try std.testing.expect(greeting.progress.story.vaa_dungeon_greeting);
}

test "ordinary movement crosses the sourced palace exit" {
    var fixture = try BoundFixture.init(std.testing.allocator, std.testing.io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    var state = field.State.init(bound.package, .{ .money = 0, .party = .init(&.{}) });
    try std.testing.expectEqualStrings("vaa_room_2", bound.package.rooms[state.room].id);
    state.x = 472;
    state.y = 208;
    state.destination = .{ .x = 472, .y = 208 };
    for (0..8) |_| state.tick(bound.package, .{ .direction = .right });
    try std.testing.expectEqualStrings("vaa_room_1", bound.package.rooms[state.room].id);
    try std.testing.expectEqual(@as(i32, 40), state.x);
    try std.testing.expectEqual(@as(i32, 128), state.y);
}

test "real initialization opens the canonical palace start" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var fixture = try FullFixture.init(allocator, io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    const data = fixture.data;
    const content = fixture.content;
    const rules = fixture.rules;
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixture.openingState(&members);
    try std.testing.expectEqual(@as(usize, 1), state.combat.progress.party.len);
    try std.testing.expectEqual(@as(u32, 1500), state.combat.progress.money);
    try std.testing.expectEqual(@as(u16, 17), state.combat.progress.party.at(0).max_hp);
    try std.testing.expectEqual(@as(u8, 1), state.combat.characterAt(0).level);
    for (0..4) |slot| try std.testing.expect(state.combat.itemEquipped(0, slot));
    try std.testing.expect(!state.combat.itemEquipped(0, 4));
    try std.testing.expectEqual(@as(u16, 26), state.combat.stats(0).defense);
    try std.testing.expectEqualStrings("vaa_room_2", bound.package.rooms[state.field_state.room].id);
    try std.testing.expect(bound.package.rooms[state.field_state.room].draws.len > 0);
    try std.testing.expect(bound.package.rooms[state.field_state.room].exits.len > 0);
    try std.testing.expect(bound.package.rooms[state.field_state.room].npcs.len > 0);
    state.field_state.x = 400;
    state.field_state.y = 288;
    state.field_state.facing = .up;
    state.field_state.destination = .{ .x = 400, .y = 288 };
    state.field_state.tick(bound.package, .{ .action = true });
    try std.testing.expect(state.field_state.dialogue != null);
    state.field_state.dialogue = null;
    const saved = try journey.Snapshot.capture(state);
    try std.testing.expectEqual(@as(u8, 1), saved.party_count);
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try journey.State.fromSnapshot(bound.package, data.value, content.value, rules.value, field.inn.embedded(), saved, battle.trial_seed, &fresh_members);
    try std.testing.expectEqual(@as(usize, 1), restored.combat.progress.party.len);
    try std.testing.expectEqual(state.combat.characterAt(0).loadout, restored.combat.characterAt(0).loadout);
    restored.field_state.room = bound.package.roomIndex("vaa_room_1").?;
    restored.syncRoute();
    try std.testing.expectEqual(.dungeon, restored.route.stage);
    restored.field_state.room = bound.package.roomIndex("vaa_room_0").?;
    restored.syncRoute();
    try std.testing.expectEqual(.palace, restored.route.stage);
    restored.field_state.room = bound.package.roomIndex("va1_room_0").?;
    restored.syncRoute();
    try std.testing.expectEqual(.first_town, restored.route.stage);
    restored.field_state.room = bound.package.roomIndex("world_a").?;
    restored.syncRoute();
    try std.testing.expectEqual(.world, restored.route.stage);
    const world_journal = restored.route.journal;
    restored.syncRoute();
    try std.testing.expectEqual(world_journal, restored.route.journal);
    state.field_state.x = 472;
    state.field_state.y = 208;
    state.field_state.destination = .{ .x = 472, .y = 208 };
    for (0..8) |_| {
        state.field_state.tick(bound.package, .{ .direction = .right });
        if (std.mem.eql(u8, bound.package.rooms[state.field_state.room].id, "vaa_room_1")) break;
    }
    try std.testing.expectEqualStrings("vaa_room_1", bound.package.rooms[state.field_state.room].id);
    const moved = try journey.Snapshot.capture(state);
    var moved_members: [battle.Party.roster_capacity]battle.Member = undefined;
    const restored_move = try journey.State.fromSnapshot(bound.package, data.value, content.value, rules.value, field.inn.embedded(), moved, battle.trial_seed, &moved_members);
    try std.testing.expectEqualStrings("vaa_room_1", bound.package.rooms[restored_move.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 40), restored_move.field_state.x);
    try std.testing.expectEqual(@as(i32, 128), restored_move.field_state.y);
    const catalog = try party_session.catalogue.decode(allocator, party_data.zon);
    defer catalog.deinit();
    const binding_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/party_session/ownership_bindings.json", allocator, .limited(64 * 1024));
    defer allocator.free(binding_bytes);
    const bindings = try party_session.catalogue.decodeBindings(allocator, binding_bytes, party_data.zon);
    defer bindings.deinit();
    var patrol_data = data.value;
    patrol_data.field_encounters = null;
    var hooked_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var hooked = try journey.State.init(bound.package, patrol_data, content.value, rules.value, field.inn.embedded(), &hooked_members, .{ .opening = .{ .hero = bound.loaded.opening.value.hero, .money = bound.loaded.opening.value.money } });
    hooked.party_catalog = catalog.value;
    hooked.party_bindings = bindings.value;
    hooked.field_state.room = bound.package.roomIndex("va1_room_2").?;
    _ = hooked.tick(.{}, .{});
    try std.testing.expectEqual(@as(usize, 2), hooked.combat.progress.party.len);
    try std.testing.expectEqualStrings("ted", hooked.combat.progress.party.at(1).id);
    hooked.field_state.room = bound.package.roomIndex("va1_room_0").?;
    hooked.field_state.x = 184;
    hooked.field_state.y = 352;
    hooked.field_state.destination = .{ .x = 184, .y = 352 };
    hooked.town_home_ticks = 0;
    hooked.derived_scene_cadence = false;
    for (0..40) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqualStrings("va1_room_0", bound.package.rooms[hooked.field_state.room].id);
    hooked.derived_scene_cadence = true;
    hooked.menu.phase = .root;
    for (0..40) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqualStrings("va1_room_0", bound.package.rooms[hooked.field_state.room].id);
    hooked.menu.phase = .closed;
    for (0..30) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqualStrings("va1_room_1", bound.package.rooms[hooked.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 184), hooked.field_state.x);
    try std.testing.expectEqual(@as(i32, 352), hooked.field_state.y);
    try std.testing.expectEqual(@as(usize, 3), hooked.combat.progress.party.len);
    try std.testing.expectEqualStrings("cleo", hooked.combat.progress.party.at(2).id);
    try std.testing.expect(hooked.route.milestones.initial_party);
    const town_saved = try journey.Snapshot.capture(hooked);
    var town_members: [battle.Party.roster_capacity]battle.Member = undefined;
    const town_restored = try journey.State.fromSnapshot(bound.package, patrol_data, content.value, rules.value, field.inn.embedded(), town_saved, battle.trial_seed, &town_members);
    try std.testing.expectEqualStrings("va1_room_1", bound.package.rooms[town_restored.field_state.room].id);
    try std.testing.expectEqual(@as(u8, 0), town_restored.town_home_ticks);
    try std.testing.expectEqual(@as(u8, 0), town_restored.town_room_ticks);
    for (0..30) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqualStrings("va1_room_2", bound.package.rooms[hooked.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 152), hooked.field_state.x);
    try std.testing.expectEqual(@as(i32, 264), hooked.field_state.y);
    try std.testing.expectEqual(@as(usize, 3), hooked.combat.progress.party.len);
    const route_saved = try journey.Snapshot.capture(hooked);
    var route_members: [battle.Party.roster_capacity]battle.Member = undefined;
    const route_restored = try journey.State.fromSnapshot(bound.package, patrol_data, content.value, rules.value, field.inn.embedded(), route_saved, battle.trial_seed, &route_members);
    try std.testing.expectEqualStrings("va1_room_2", bound.package.rooms[route_restored.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 152), route_restored.field_state.x);
    try std.testing.expectEqual(@as(i32, 264), route_restored.field_state.y);
    try std.testing.expectEqual(@as(usize, 3), route_restored.combat.progress.party.len);
    for (0..30) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqualStrings("world_a", bound.package.rooms[hooked.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 640), hooked.field_state.x);
    try std.testing.expectEqual(@as(i32, 480), hooked.field_state.y);
    const world_room = bound.package.rooms[hooked.field_state.room];
    try std.testing.expect(std.mem.indexOfScalar(u8, world_room.walkable, '0') != null);
    try std.testing.expect(world_room.canStand(640, 480));
    for (0..4) |_| _ = hooked.tick(.{ .field = .{ .direction = .right } }, .{});
    try std.testing.expectEqual(@as(i32, 640), hooked.field_state.x);

    try std.testing.expectEqual(.world, hooked.route.stage);
    try std.testing.expectEqual(@as(u8, 4), hooked.route.completed);
    const world_saved = try journey.Snapshot.capture(hooked);
    var world_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var world_restored = try journey.State.fromSnapshot(bound.package, patrol_data, content.value, rules.value, field.inn.embedded(), world_saved, battle.trial_seed, &world_members);
    try std.testing.expectEqualStrings("world_a", bound.package.rooms[world_restored.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 640), world_restored.field_state.x);
    try std.testing.expectEqual(@as(usize, 3), world_restored.combat.progress.party.len);
    try std.testing.expect(world_restored.route.milestones.initial_party);
    world_restored.menu.phase = .root;
    for (0..30) |_| _ = world_restored.tick(.{}, .{});
    try std.testing.expect(!world_restored.world_battle_started);
    world_restored.menu.phase = .closed;
    _ = world_restored.tick(.{}, .{});
    try std.testing.expect(world_restored.world_battle_started);
    try std.testing.expectEqual(.battle, world_restored.mode);
    hooked.world_battle_enabled = true;
    hooked.world_battle_ticks = 0;
    hooked.world_battle_started = false;
    hooked.field_state.x = 0;
    hooked.field_state.y = 0;
    hooked.field_state.destination = .{ .x = 0, .y = 0 };
    for (0..30) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqual(.field, hooked.mode);
    hooked.field_state.x = 640;
    hooked.field_state.y = 480;
    for (0..20) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqual(.field, hooked.mode);
    hooked.field_state.room = bound.package.roomIndex("vaa_room_2").?;
    for (0..20) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqual(.field, hooked.mode);
    hooked.field_state.room = bound.package.roomIndex("world_a").?;
    hooked.field_state.x = 640;
    hooked.field_state.y = 480;
    for (0..30) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expect(hooked.world_battle_started);
    try std.testing.expectEqual(.battle, hooked.mode);
    const money_before = hooked.combat.progress.money;
    hooked.combat.phase = .victory;
    hooked.combat.dropped_item = null;
    hooked.combat.drop_received = false;
    hooked.combat.loot_declined = false;
    _ = hooked.tick(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.field, hooked.mode);
    try std.testing.expect(hooked.combat.progress.story.world_patrol_won);
    const money_after = hooked.combat.progress.money;
    try std.testing.expect(money_after >= money_before);
    for (0..60) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqual(money_after, hooked.combat.progress.money);
    try std.testing.expectEqual(.field, hooked.mode);
    const patrol_saved = try journey.Snapshot.capture(hooked);
    var patrol_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var patrol_restored = try journey.State.fromSnapshot(bound.package, patrol_data, content.value, rules.value, field.inn.embedded(), patrol_saved, battle.trial_seed, &patrol_members);
    try std.testing.expect(patrol_restored.combat.progress.story.world_patrol_won);
    try std.testing.expectEqual(money_after, patrol_restored.combat.progress.money);
    for (0..60) |_| _ = patrol_restored.tick(.{}, .{});
    try std.testing.expectEqual(.field, patrol_restored.mode);
    try std.testing.expectEqual(money_after, patrol_restored.combat.progress.money);
    hooked.combat.progress.story.world_patrol_won = false;
    hooked.world_battle_started = false;
    hooked.world_battle_ticks = 0;
    for (0..30) |_| _ = hooked.tick(.{}, .{});
    try std.testing.expectEqual(.battle, hooked.mode);
    hooked.combat.phase = .escaped;
    _ = hooked.tick(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.field, hooked.mode);
    try std.testing.expect(!hooked.combat.progress.story.world_patrol_won);
    const escaped_saved = try journey.Snapshot.capture(hooked);
    var escaped_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var escaped_restored = try journey.State.fromSnapshot(bound.package, patrol_data, content.value, rules.value, field.inn.embedded(), escaped_saved, battle.trial_seed, &escaped_members);
    try std.testing.expect(!escaped_restored.combat.progress.story.world_patrol_won);
    for (0..30) |_| _ = escaped_restored.tick(.{}, .{});
    try std.testing.expectEqual(.battle, escaped_restored.mode);
    hooked.world_battle_started = false;
    hooked.world_battle_ticks = 0;
    for (0..29) |_| _ = hooked.tick(.{}, .{});
    const patrol_room = hooked.package.rooms[hooked.field_state.room];
    const heading: field.Direction = if (patrol_room.canStand(hooked.field_state.x - 8, hooked.field_state.y)) .left else .right;
    for (1..hooked.package.step_ticks) |_| _ = hooked.tick(.{ .field = .{ .direction = heading } }, .{});
    try std.testing.expectEqual(@as(u16, @intFromBool(hooked.package.step_ticks > 1)), hooked.field_state.remaining);
    hooked.combat.progress.party.at(0).status = .poisoned;
    hooked.combat.random = std.Random.DefaultPrng.init(17);
    var after_step = hooked.combat.random;
    _ = after_step.random().int(u15);
    _ = hooked.tick(.{ .field = .{ .direction = heading } }, .{});
    try std.testing.expectEqual(.battle, hooked.mode);
    const defeat_checkpoint_money = hooked.combat.progress.money;
    const defeat_checkpoint_random = hooked.combat.random;
    try std.testing.expectEqualDeep(after_step, defeat_checkpoint_random);
    const defeat_checkpoint_member = hooked.combat.progress.party.at(0).*;
    hooked.combat.progress.money = 123456;
    for (hooked.combat.progress.party.items()) |member| {
        member.hp = 0;
        member.status = .unconscious;
    }
    hooked.combat.phase = .resolving;
    hooked.combat.active = .{ .actor = 0, .target = 6, .kind = .defend };
    hooked.combat.action_ticks = hooked.combat.actionDuration() - 1;
    _ = hooked.tick(.{}, .{});
    try std.testing.expectEqual(.defeat, hooked.mode);
    _ = hooked.tick(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.battle, hooked.mode);
    try std.testing.expectEqual(defeat_checkpoint_money, hooked.combat.progress.money);
    try std.testing.expectEqualDeep(defeat_checkpoint_random, hooked.combat.random);
    try std.testing.expectEqualDeep(defeat_checkpoint_member, hooked.combat.progress.party.at(0).*);
    restored.route.stage = .first_town;
    restored.route.completed = 3;
    try restored.joinOnRoomEntry(catalog.value, bindings.value, "va1_room_2");
    try std.testing.expectEqual(@as(usize, 2), restored.combat.progress.party.len);
    try std.testing.expectEqualStrings("ted", restored.combat.progress.party.at(1).id);
    try restored.joinOnRoomEntry(catalog.value, bindings.value, "va1_room_1");
    try std.testing.expectEqual(@as(usize, 3), restored.combat.progress.party.len);
    try std.testing.expectEqualStrings("cleo", restored.combat.progress.party.at(2).id);
    try restored.joinOnRoomEntry(catalog.value, bindings.value, "va1_room_2");
    try std.testing.expectEqual(@as(usize, 3), restored.combat.progress.party.len);
    restored.route.stage = .world;
    restored.route.completed = 4;
    try restored.joinOnRoomEntry(catalog.value, bindings.value, "va1_room_2");
    try std.testing.expectEqual(@as(usize, 3), restored.combat.progress.party.len);
    const reserved = try party_session.catalogue.materializeBound(state.combat.content.characterRules(), catalog.value, "cleo", null);
    state.combat.putRosterMember(@intCast(state.combat.partyCount()), reserved);
    state.roster.reserves[0] = @intCast(state.combat.partyCount());
    try state.joinPartyMember(catalog.value, null, "cleo");
    try std.testing.expect(state.roster.reserves[0] == null);
    try std.testing.expectEqualDeep(reserved.owned, state.combat.ownedMember(1));
    try std.testing.expectEqual(@as(usize, 2), state.combat.progress.party.len);
    try std.testing.expectEqualStrings("cleo", state.combat.progress.party.at(1).id);
    try std.testing.expectError(error.DuplicateMember, state.joinPartyMember(catalog.value, null, "cleo"));
    try std.testing.expectEqual(@as(usize, 2), state.combat.progress.party.len);
    const joined = try journey.Snapshot.capture(state);
    try std.testing.expectEqual(@as(u8, 2), joined.party_count);
    try std.testing.expectEqualStrings("cleo", joined.party[1].id);
    try std.testing.expectError(error.UnknownCharacter, state.joinPartyMember(catalog.value, null, "not_a_member"));
    try std.testing.expectEqual(@as(usize, 2), state.combat.progress.party.len);
    try state.joinPartyMember(catalog.value, bindings.value, "ted");
    try std.testing.expectEqual(@as(usize, 3), state.combat.progress.party.len);
    try std.testing.expect(state.combat.progress.party.at(2).inventory.count() > 0);
    try std.testing.expect(state.combat.characterAt(2).rune != null);
    try std.testing.expectError(error.DuplicateMember, state.joinPartyMember(catalog.value, bindings.value, "ted"));
    try std.testing.expectEqual(@as(usize, 3), state.combat.progress.party.len);
    state.combat.characterMut(1).extra.weapon_element = .fire;
    var bad_extras = try journey.Snapshot.capture(state);
    bad_extras.extras[4].member_id = "ghost";
    try std.testing.expectError(error.InvalidExtras, bad_extras.validate(state));
    var with_joins = try journey.Snapshot.capture(state);
    with_joins.route.?.milestones.initial_party = false;
    var join_members: [battle.Party.roster_capacity]battle.Member = undefined;
    const restored_joins = try journey.State.fromSnapshot(bound.package, data.value, content.value, rules.value, field.inn.embedded(), with_joins, battle.trial_seed, &join_members);
    try std.testing.expectEqual(@as(usize, 3), restored_joins.combat.progress.party.len);
    try std.testing.expectEqual(.fire, restored_joins.combat.characterAt(1).extra.weapon_element);
    try std.testing.expect(restored_joins.route.milestones.initial_party);
    try state.joinPartyMember(catalog.value, null, "pahn");
    try state.joinPartyMember(catalog.value, null, "viktor");
    try state.joinPartyMember(catalog.value, null, "yam_koo");
    try std.testing.expectEqual(@as(usize, 6), state.combat.progress.party.len);
    try std.testing.expectError(error.PartyFull, state.joinPartyMember(catalog.value, null, "maas"));
}

test "ordinary input walks from the opening start to the palace exit" {
    var fixture = try BoundFixture.init(std.testing.allocator, std.testing.io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    var state = field.State.init(bound.package, .{ .money = 0, .party = .init(&.{}) });
    try std.testing.expectEqualStrings("vaa_room_2", bound.package.rooms[state.room].id);
    const path = "DDDLLLLLLLLLLLLUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUURRRRDD";
    for (path) |step| {
        const direction: field.Direction = switch (step) {
            'D' => .down,
            'U' => .up,
            'L' => .left,
            else => .right,
        };
        while (state.remaining > 0) state.tick(bound.package, .{ .direction = direction });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "vaa_room_1")) break;
        state.tick(bound.package, .{ .direction = direction });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "vaa_room_1")) break;
    }
    while (state.remaining > 0) state.tick(bound.package, .{});
    try std.testing.expectEqualStrings("vaa_room_1", bound.package.rooms[state.room].id);
    try std.testing.expectEqual(@as(i32, 40), state.x);
    try std.testing.expectEqual(@as(i32, 128), state.y);
}

test "ordinary input walks from the palace landing to the dungeon" {
    var fixture = try BoundFixture.init(std.testing.allocator, std.testing.io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    var state = field.State.init(bound.package, .{ .money = 0, .party = .init(&.{}) });
    state.room = bound.package.roomIndex("vaa_room_1").?;
    state.x = 40;
    state.y = 128;
    state.destination = .{ .x = 40, .y = 128 };
    const path = "DDDDDDRRRRRRRRRDDRRRRRRRRRRRRRRRRRRDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD";
    for (path) |step| {
        const direction: field.Direction = switch (step) {
            'D' => .down,
            'U' => .up,
            'L' => .left,
            else => .right,
        };
        while (state.remaining > 0) state.tick(bound.package, .{ .direction = direction });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "vaa_room_0")) break;
        state.tick(bound.package, .{ .direction = direction });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "vaa_room_0")) break;
    }
    while (state.remaining > 0) state.tick(bound.package, .{});
    try std.testing.expectEqualStrings("vaa_room_0", bound.package.rooms[state.room].id);
    try std.testing.expectEqual(@as(i32, 312), state.x);
    try std.testing.expectEqual(@as(i32, 104), state.y);
}

test "save and restore after walking to the palace landing" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var fixture = try FullFixture.init(allocator, io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    const data = fixture.data;
    const content = fixture.content;
    const rules = fixture.rules;
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixture.openingState(&members);
    const path = "DDDLLLLLLLLLLLLUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUURRRRDD";
    for (path) |step| {
        const direction: field.Direction = switch (step) {
            'D' => .down,
            'U' => .up,
            'L' => .left,
            else => .right,
        };
        while (state.field_state.remaining > 0) _ = state.tick(.{ .field = .{ .direction = direction } }, .{});
        if (std.mem.eql(u8, bound.package.rooms[state.field_state.room].id, "vaa_room_1")) break;
        _ = state.tick(.{ .field = .{ .direction = direction } }, .{});
        if (std.mem.eql(u8, bound.package.rooms[state.field_state.room].id, "vaa_room_1")) break;
    }
    while (state.field_state.remaining > 0) _ = state.tick(.{}, .{});
    try std.testing.expectEqualStrings("vaa_room_1", bound.package.rooms[state.field_state.room].id);
    const saved = try journey.Snapshot.capture(state);
    var fresh: [battle.Party.roster_capacity]battle.Member = undefined;
    const restored = try journey.State.fromSnapshot(bound.package, data.value, content.value, rules.value, field.inn.embedded(), saved, battle.trial_seed, &fresh);
    try std.testing.expectEqualStrings("vaa_room_1", bound.package.rooms[restored.field_state.room].id);
    try std.testing.expectEqual(@as(i32, 40), restored.field_state.x);
    try std.testing.expectEqual(@as(i32, 128), restored.field_state.y);
}

test "ordinary input walks the dungeon and palace exits into the first town" {
    var fixture = try BoundFixture.init(std.testing.allocator, std.testing.io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    var state = field.State.init(bound.package, .{ .money = 0, .party = .init(&.{}) });
    state.room = bound.package.roomIndex("vaa_room_0").?;
    state.x = 312;
    state.y = 104;
    state.destination = .{ .x = 312, .y = 104 };
    for (0..80) |_| {
        while (state.remaining > 0) state.tick(bound.package, .{ .direction = .down });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "vaa_room_10")) break;
        state.tick(bound.package, .{ .direction = .down });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "vaa_room_10")) break;
    }
    while (state.remaining > 0) state.tick(bound.package, .{});
    try std.testing.expectEqualStrings("vaa_room_10", bound.package.rooms[state.room].id);
    try std.testing.expectEqual(@as(i32, 184), state.x);
    try std.testing.expectEqual(@as(i32, 56), state.y);
    for (0..22) |_| {
        while (state.remaining > 0) state.tick(bound.package, .{ .direction = .down });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "va1_room_0")) break;
        state.tick(bound.package, .{ .direction = .down });
        if (std.mem.eql(u8, bound.package.rooms[state.room].id, "va1_room_0")) break;
    }
    while (state.remaining > 0) state.tick(bound.package, .{});
    try std.testing.expectEqualStrings("va1_room_0", bound.package.rooms[state.room].id);
    try std.testing.expectEqual(@as(i32, 808), state.x);
    try std.testing.expectEqual(@as(i32, 56), state.y);
}

test "world collision blocks right movement and allows left movement" {
    var fixture = try BoundFixture.init(std.testing.allocator, std.testing.io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    var state = field.State.init(bound.package, .{ .money = 0, .party = .init(&.{}) });
    state.room = bound.package.roomIndex("world_a").?;
    state.x = 640;
    state.y = 480;
    state.destination = .{ .x = 640, .y = 480 };
    for (0..4) |_| state.tick(bound.package, .{ .direction = .right });
    try std.testing.expectEqual(@as(i32, 640), state.x);
    for (0..8) |_| state.tick(bound.package, .{ .direction = .left });
    try std.testing.expectEqual(@as(i32, 632), state.x);
}

fn walkJourney(state: *journey.State, path: []const u8, target: []const u8) !void {
    for (path) |step| {
        const direction: field.Direction = switch (step) {
            'D' => .down,
            'U' => .up,
            'L' => .left,
            else => .right,
        };
        while (state.field_state.remaining > 0) _ = state.tick(.{ .field = .{ .direction = direction } }, .{});
        if (std.mem.eql(u8, state.package.rooms[state.field_state.room].id, target)) break;
        _ = state.tick(.{ .field = .{ .direction = direction } }, .{});
        if (std.mem.eql(u8, state.package.rooms[state.field_state.room].id, target)) break;
    }
    while (state.field_state.remaining > 0) _ = state.tick(.{}, .{});
}

test "ordinary input reaches the world through the whole first-town route" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var fixture = try FullFixture.init(allocator, io);
    defer fixture.deinit();
    const bound = &fixture.bound;
    const catalog = try party_session.catalogue.decode(allocator, party_data.zon);
    defer catalog.deinit();
    const binding_bytes = try std.Io.Dir.cwd().readFileAlloc(io, "tests/party_session/ownership_bindings.json", allocator, .limited(64 * 1024));
    defer allocator.free(binding_bytes);
    const bindings = try party_session.catalogue.decodeBindings(allocator, binding_bytes, party_data.zon);
    defer bindings.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixture.openingState(&members);
    state.party_catalog = catalog.value;
    state.party_bindings = bindings.value;
    try walkJourney(&state, "DDDLLLLLLLLLLLLUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUUURRRRDD", "vaa_room_1");
    try std.testing.expectEqualStrings("vaa_room_1", bound.package.rooms[state.field_state.room].id);
    try walkJourney(&state, "DDDDDDRRRRRRRRRDDRRRRRRRRRRRRRRRRRRDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDDD", "vaa_room_0");
    try std.testing.expectEqualStrings("vaa_room_0", bound.package.rooms[state.field_state.room].id);
    for (0..82) |_| {
        while (state.field_state.remaining > 0) _ = state.tick(.{ .field = .{ .direction = .down } }, .{});
        if (std.mem.eql(u8, bound.package.rooms[state.field_state.room].id, "vaa_room_10")) break;
        _ = state.tick(.{ .field = .{ .direction = .down } }, .{});
    }
    try std.testing.expectEqualStrings("vaa_room_10", bound.package.rooms[state.field_state.room].id);
    for (0..24) |_| {
        while (state.field_state.remaining > 0) _ = state.tick(.{ .field = .{ .direction = .down } }, .{});
        if (std.mem.eql(u8, bound.package.rooms[state.field_state.room].id, "va1_room_0")) break;
        _ = state.tick(.{ .field = .{ .direction = .down } }, .{});
    }
    try std.testing.expectEqualStrings("va1_room_0", bound.package.rooms[state.field_state.room].id);
    for (0..30) |_| _ = state.tick(.{}, .{});
    try std.testing.expectEqualStrings("va1_room_1", bound.package.rooms[state.field_state.room].id);
    for (0..30) |_| _ = state.tick(.{}, .{});
    try std.testing.expectEqualStrings("va1_room_2", bound.package.rooms[state.field_state.room].id);
    for (0..30) |_| _ = state.tick(.{}, .{});
    try std.testing.expectEqualStrings("world_a", bound.package.rooms[state.field_state.room].id);
    try std.testing.expectEqual(@as(usize, 3), state.combat.progress.party.len);
    try std.testing.expectEqualStrings("cleo", state.combat.progress.party.at(1).id);
    try std.testing.expectEqualStrings("ted", state.combat.progress.party.at(2).id);
}
