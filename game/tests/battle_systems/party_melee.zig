//! Ordinary party attacks over the shared source actor host.
const std = @import("std");
const h = @import("helpers.zig");
const battle = h.battle;
const allocator = h.allocator;

test "first round camera launches from Fight Free Will and a refused Bribe" {
    const content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const items = try h.field.items.load(allocator, h.field.items.zon);
    defer items.deinit();

    for ([_]usize{ 0, 2, 3 }) |selection| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content.value, items.value, &members, 17);
        combat.encounter = try h.encounterIndex(content.value, "area_b_1");
        combat.startEncounter();
        try combat.attachUniteActors(&actors.value);
        combat.progress.money = 0;
        combat.selection = selection;
        var values: [13]u15 = @splat(51);
        values[0] = 5;
        var draws = h.rules.Draws{ .values = values[0..1] };
        try combat.tickReplay(.{ .confirm = true }, &draws);
        if (selection == 0) {
            try std.testing.expectEqual(.command, combat.phase);
            while (combat.phase == .command) combat.queue(.defend);
            try std.testing.expectEqual(.confirm_round, combat.phase);
            try combat.tickReplay(.{ .confirm = true }, &draws);
        } else {
            try std.testing.expectEqual(if (selection == 2) battle.Phase.bribe_refused else .confirm_round, combat.phase);
            try combat.tickReplay(.{ .confirm = true }, &draws);
        }
        try std.testing.expectEqual(.resolving, combat.phase);
        try std.testing.expectEqual(@as(u32, 1), combat.round);
        try std.testing.expect(combat.round_start_pending and combat.coordinator == null);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);

        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        try std.testing.expectEqual(@as(?u8, 2), combat.round_camera_choice);
        try std.testing.expectEqual([4]u16{ 29, 29, 29, 29 }, combat.actor_camera.?.remaining);
        for (1..30) |_| try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        try std.testing.expectEqual(@as(i32, 1), combat.coordinator.?.remaining);
        try std.testing.expectEqual(.select, combat.coordinator.?.stage);

        const before_selection = combat.actor_camera.?;
        try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
        try std.testing.expectEqual(@as(i32, 1), combat.coordinator.?.remaining);
        try std.testing.expectEqualDeep(before_selection, combat.actor_camera.?);
        draws.values = &values;
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(.check, combat.coordinator.?.stage);
        try std.testing.expect(draws.cursor > 1 and combat.active == null);
    }
}

test "actor-program strike keeps another actor's spell through impact and release" {
    const host = try h.hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try h.journeyScenes(arena.allocator(), effects.value);
    const items = try h.field.items.load(allocator, h.field.items.zon);
    defer items.deinit();
    var view = content.value;
    const enemies = try arena.allocator().dupe(@TypeOf(view.enemies[0]), view.enemies);
    enemies[view.enemyIndex("kobold_type_1").?].max_hp = 5000;
    view.enemies = enemies;
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(view, items.value, &members, 17);
    combat.integration = .{ .host = host };
    combat.encounter = try h.encounterIndex(content.value, "world_c_encounter_2");
    combat.startEncounter();
    try combat.attachUniteActors(&actors.value);
    try combat.attachSpellScenes(&packet);
    combat.phase = .resolving;
    combat.round_start_pending = false;
    combat.actions[0] = .{ .spell = .{ .index = 0, .target = 0 } };
    combat.actions[1] = .{ .attack = 1 };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.acted[1] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    const values: [4096]u15 = @splat(51);
    var draws = h.rules.Draws{ .values = &values };
    const charge_before = members[0].rune_charges[0];

    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(.cast, combat.active.?.kind);
    try std.testing.expect(combat.hasSpellScene());
    const release = combat.actionDuration();
    const start = combat.active.?.started_at;
    combat.coordinator.?.current_actor = 1;
    combat.coordinator.?.stage = .dispatch;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.unite_vm.counter_actions[1] != null);
    while (combat.effectTicks() < release - 1) {
        try std.testing.expectEqual(.cast, combat.active.?.kind);
        try std.testing.expectEqual(@as(usize, 0), combat.active.?.actor);
        try std.testing.expectEqual(start, combat.active.?.started_at);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(charge_before - 1, members[0].rune_charges[0]);
    try std.testing.expect(combat.enemy_hp[0] < 5000);
    try std.testing.expect(combat.enemy_hp[1] < 5000);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.active == null);
}

test "shared party melee simultaneous Double Beat owners retain independent followups" {
    const parsed = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try h.journeyScenes(arena.allocator(), effects.value);
    const enemies = try arena.allocator().dupe(battle.Profile, parsed.value.enemies);
    for (enemies) |*enemy| enemy.max_hp = 5000;
    var content = parsed.value;
    content.enemies = enemies;
    const items = try h.field.items.load(allocator, h.field.items.zon);
    defer items.deinit();
    const host = try h.hostFixture();
    defer host.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    combat.encounter = try h.encounterIndex(content, "world_c_encounter_2");
    combat.startEncounter();
    combat.integration = .{ .host = host };
    try combat.attachUniteActors(&actors.value);
    try combat.attachSpellScenes(&packet);
    combat.phase = .resolving;
    combat.round_start_pending = false;
    combat.acted = @splat(true);
    for (combat.partyCount()..combat.partyCount() + combat.enemyCount()) |actor| combat.acted[actor] = false;
    for (combat.progress.party.items()) |member| {
        member.max_hp = 5000;
        member.hp = 5000;
    }
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .attack = 0 };
    combat.actions[2] = .{ .attack = 1 };
    for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
    for ([_]usize{ 0, 2 }) |owner| combat.characterMut(owner).rune = combat.content.systems.?.runeIndex("double-beat").?;
    combat.coordinator = .{ .stage = .select, .current_actor = 2, .completed = false, .remaining = 0 };
    var values: [4096]u15 = @splat(51);
    values[0..4].* = .{ 0, 99, 0, 99 };
    var draws = h.rules.Draws{ .values = &values };
    combat.replay_draws = &draws;
    try std.testing.expect(combat.startMeleeStrike(0, 0));
    try std.testing.expect(combat.startMeleeStrike(2, 1));
    combat.replay_draws = null;
    var launches: [2]usize = @splat(0);
    var starts: [2]u32 = @splat(std.math.maxInt(u32));
    var simultaneous = false;
    for (0..2500) |_| {
        try combat.tickReplay(.{}, &draws);
        var live: usize = 0;
        for (combat.unite_vm.counter_actions) |maybe| if (maybe) |action| {
            if (!action.kind.melee() or action.controller_done) continue;
            live += 1;
            const slot: usize = if (action.attacker == 0) 0 else if (action.attacker == 2) 1 else continue;
            if (action.start_at != starts[slot]) {
                starts[slot] = action.start_at;
                launches[slot] += 1;
            }
        };
        simultaneous = simultaneous or live == 2;
        if (combat.phase != .resolving) break;
    }
    try std.testing.expect(simultaneous);
    try std.testing.expectEqualDeep([2]usize{ 2, 2 }, launches);
    try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
    const settled = combat.enemy_hp;
    const cursor = draws.cursor;
    for (0..512) |_| {
        if (!combat.unite_vm.hasActors()) break;
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqualDeep(settled, combat.enemy_hp);
    try std.testing.expectEqual(cursor, draws.cursor);
    try std.testing.expect(!combat.unite_vm.hasActors() and !combat.hasUniteReturns());
}

test "shared party melee schema and critical art refuse malformed inputs before ownership" {
    const parsed = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    var invalid = actors.value;
    invalid.schema = "suikoden-unite-actors/30";
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    invalid = actors.value;
    invalid.counter.?.party_melee = null;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    invalid = actors.value;
    invalid.counter.?.party_melee.?.critical_camera.?.updates = 0;
    try std.testing.expectError(error.InvalidCounterBindings, invalid.validate());
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try h.journeyScenes(arena.allocator(), effects.value);
    var legacy = packet;
    legacy.schema = "suikoden-spell-scenes/51";
    try std.testing.expectError(error.InvalidSpellScenes, legacy.validate(4096, 4096));
    var trimmed = packet;
    const clips = try arena.allocator().alloc(@TypeOf(packet.unite_impacts[0]), packet.unite_impacts.len - 1);
    var n: usize = 0;
    for (packet.unite_impacts) |clip| if (clip.id != 17) {
        clips[n] = clip;
        n += 1;
    };
    try std.testing.expectEqual(clips.len, n);
    trimmed.unite_impacts = clips;
    const items = try h.field.items.load(allocator, h.field.items.zon);
    defer items.deinit();
    var content = parsed.value;
    content.initial_party = &.{ "maas", "hero", "gremio", "pahn", "viktor", "tai_ho" };
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    combat.encounter = try h.encounterIndex(content, "world_c_encounter_1");
    combat.startEncounter();
    try combat.attachUniteActors(&actors.value);
    try combat.attachSpellScenes(&trimmed);
    const before = combat.unite_vm;
    try std.testing.expectError(error.MissingPhysicalArt, combat.beginPartyMelee(0, combat.partyCount(), true, true));
    try std.testing.expectEqualDeep(before, combat.unite_vm);
}

test "shared party melee round boundary owns native statuses without an optional integration host" {
    const content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const items = try h.field.items.load(allocator, h.field.items.zon);
    defer items.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content.value, items.value, &members, 17);
    combat.startEncounter();
    try combat.attachUniteActors(&actors.value);
    try std.testing.expect(combat.integration == null and combat.sharedPartyMelee());
    for (combat.progress.party.items()) |member| {
        member.max_hp = 200;
        member.hp = 100;
    }
    members[0].status = .poisoned;
    members[1].status = .poisoned;
    combat.protection[0] = 2;
    combat.asleep[2] = 1;
    combat.asleep[combat.partyCount()] = 1;
    combat.unbalanced[3] = 2;
    combat.unbalanced[4] = 1;
    combat.phase = .resolving;
    combat.round_start_pending = false;
    combat.acted = @splat(true);
    for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
    combat.coordinator = .{ .stage = .round_ready, .current_actor = 0, .completed = true, .remaining = 0 };
    var values: [8]u15 = @splat(0);
    var draws = h.rules.Draws{ .values = &values };
    try combat.tickReplay(.{}, &draws);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
    try std.testing.expectEqual(@as(u16, 100), members[0].hp);
    try std.testing.expectEqual(@as(u16, 90), members[1].hp);
    try std.testing.expectEqual(@as(u8, 1), combat.protection[0]);
    try std.testing.expectEqual(@as(u8, 1), combat.asleep[2]);
    try std.testing.expectEqual(@as(u8, 0), combat.asleep[combat.partyCount()]);
    try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[3]);
    try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[4]);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
}
