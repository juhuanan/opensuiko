const std = @import("std");
const battle = @import("battle");
const counter = battle.counter;
const host = battle.actor_host;
const allocator = std.testing.allocator;
const field = @import("field");

test "Ant journey plays source ordinary and special attacks" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    for (0..10) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        combat.encounter = for (combat.content.encounters, 0..) |encounter, index| {
            if (std.mem.eql(u8, encounter.id, "area_a_6")) break index;
        } else return error.MissingAntEncounter;
        combat.startEncounter();
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.progress.party.at(0).inventory.slots = @splat(null);
        const initial_hp: u16 = if (scenario >= 6) 1 else 5000;
        combat.progress.party.at(0).max_hp = if (scenario >= 8) 5000 else initial_hp;
        combat.progress.party.at(0).hp = initial_hp;
        if (scenario >= 8) {
            combat.progress.party.at(1).max_hp = 5000;
            combat.progress.party.at(1).hp = 5000;
        }
        if (scenario == 1 or scenario == 5) combat.protection[0] = 2;
        const enemy = combat.partyCount();
        combat.acted[enemy] = false;
        var values: [128]u15 = @splat(12345);
        values[0] = 0;
        values[1] = 99;
        const special = scenario == 3 or scenario == 5 or scenario == 7 or scenario == 9;
        values[2] = if (special) 30000 else if (scenario == 4) 32767 else 0;
        values[3] = if (special) 24 else if (scenario == 2) 99 else 0;
        values[4] = 24;
        var draws = battle.systems.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active != null);
        try std.testing.expectEqual(special, combat.active.?.enemy_special);
        try std.testing.expect(combat.active.?.counter_attack);
        try std.testing.expectEqual(initial_hp, combat.hp(0));
        var moved = false;
        var rolled_back = false;
        var impact_count: usize = 0;
        var last_hp = combat.hp(0);
        for (0..1000) |_| {
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (!special or rolled_back or playback.action == null or playback.action.?.stage != .approach or combat.unite_vm.actors[enemy].signals & 2 == 0) continue;
                const before = combat;
                const before_member = combat.progress.party.at(0).*;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                try std.testing.expectEqualDeep(before_member, combat.progress.party.at(0).*);
                try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
                try std.testing.expectEqualDeep(before.active, combat.active);
                try std.testing.expectEqual(cursor, draws.cursor);
                draws.values = &values;
                rolled_back = true;
            };
            try combat.tickReplay(.{}, &draws);
            if (combat.unite_vm.scripted_actors[enemy] != null) moved = moved or combat.unite_vm.actors[enemy].position_q12[0] != combat.unite_vm.actors[enemy].home_q12[0];
            if (combat.hp(0) != last_hp) {
                impact_count += 1;
                last_hp = combat.hp(0);
            }
            if (combat.phase != .resolving) break;
        }
        try std.testing.expect(combat.phase == .battle_menu and !combat.unite_vm.hasActors());
        try std.testing.expect(moved);
        try std.testing.expectEqual(special, rolled_back);
        const amount: u16 = @intCast(battle.physicalDamage(combat.stats(enemy).attack, combat.stats(0).defense, 24, true));
        try std.testing.expectEqual(@as(u16, if (scenario == 8) 1 else if (scenario >= 6) 0 else if (scenario == 0 or scenario == 4) 5000 - amount else if (scenario == 3) 5000 - 2 * amount else 5000), combat.hp(0));
        if (scenario == 6 or scenario == 7 or scenario == 9) try std.testing.expectEqual(field.game_state.Status.unconscious, combat.progress.party.at(0).status);
        if (scenario == 8) {
            const guarded_damage: u16 = @intCast(battle.physicalDamage(combat.stats(enemy).attack, combat.stats(1).defense, 24, true));
            try std.testing.expectEqual(@as(u16, 5000 - guarded_damage), combat.hp(1));
        }
        if (scenario == 9) try std.testing.expectEqual(@as(u16, 5000), combat.hp(1));
        try std.testing.expectEqual(@as(usize, if (scenario == 0 or scenario == 3 or scenario >= 4 and scenario != 5 and scenario != 8) 1 else 0), impact_count);
        try std.testing.expectEqual(@as(usize, if (scenario == 0 or scenario == 1 or scenario == 4 or scenario == 6 or scenario == 8) 5 else 4), draws.cursor);
    }
}

test "Ant source coordinator delays selection while its special continues" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    for ([_]bool{ false, true }) |special| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        combat.encounter = for (combat.content.encounters, 0..) |encounter, index| {
            if (std.mem.eql(u8, encounter.id, "area_a_6")) break index;
        } else return error.MissingAntEncounter;
        combat.startEncounter();
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.progress.party.at(0).max_hp = 5000;
        combat.progress.party.at(0).hp = 5000;
        const enemy = combat.partyCount();
        combat.acted[enemy] = false;
        combat.acted[1] = false;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = enemy, .cached = .{ .actor = enemy }, .elapsed = 0 };
        var values: [128]u15 = @splat(24);
        values[0] = 99; // source front-target scan
        values[1] = if (special) 30000 else 0;
        values[2] = 0; // priority for special, accuracy for ordinary
        var draws = battle.systems.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.acted[enemy] and combat.active != null and combat.active.?.counter_attack);
        try std.testing.expectEqual(special, combat.active.?.enemy_special);
        try std.testing.expectEqual(battle.Coordinator.Stage.select, combat.coordinator.?.stage);
        try std.testing.expectEqual(@as(i32, if (special) 20 else 0), combat.coordinator.?.remaining);
        try std.testing.expectEqual(@as(usize, if (special) 2 else 3), draws.cursor);
        if (!special) continue;
        for (1..20) |elapsed| {
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(i32, @intCast(20 - elapsed)), combat.coordinator.?.remaining);
            try std.testing.expectEqual(battle.Coordinator.Stage.select, combat.coordinator.?.stage);
            try std.testing.expectEqual(@as(usize, 2), draws.cursor);
        }
        try std.testing.expect(combat.unite_vm.scripted_actors[enemy] != null);
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(usize, 3), draws.cursor);
        try std.testing.expectEqual(battle.Coordinator.Stage.check, combat.coordinator.?.stage);
        try std.testing.expectEqual(@as(usize, 1), combat.coordinator.?.cached.?.actor);
        try std.testing.expect(combat.coordinator.?.cross_side_pending and !combat.coordinator.?.completed);
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(battle.Coordinator.Stage.check, combat.coordinator.?.stage);
        try std.testing.expect(!combat.acted[1]);
        for (0..500) |_| {
            try combat.tickReplay(.{}, &draws);
            if (combat.acted[1]) break;
        }
        try std.testing.expect(combat.acted[1]);
        try std.testing.expect(combat.unite_vm.scripted_actors[enemy] != null);
        try std.testing.expect(combat.unite_vm.actors[enemy].released);
        try std.testing.expectEqual(@as(usize, 4), draws.cursor); // one contact damage draw
    }
}

test "Ant special starts the coordinator in an ordinary journey round" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    for (0..4) |mode| {
        const attack = mode == 1 or mode == 3;
        const item = mode == 2;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        combat.encounter = for (combat.content.encounters, 0..) |encounter, index| {
            if (std.mem.eql(u8, encounter.id, "area_a_6")) break index;
        } else return error.MissingAntEncounter;
        combat.startEncounter();
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        combat.actions[1] = if (attack) .{ .attack = 0 } else if (item) .{ .item = .{ .slot = 0, .target = 0, .id = .medicine } } else .defend;
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        if (mode == 3) combat.characterMut(1).rune = for (combat.content.systems.?.runes, 0..) |rune, index| {
            if (std.mem.eql(u8, rune.id, "double-beat")) break index;
        } else return error.MissingRune;
        combat.progress.party.at(0).max_hp = 5000;
        combat.progress.party.at(0).hp = if (item) 1000 else 5000;
        if (item) combat.progress.party.at(1).inventory.slots[0] = .{ .id = .medicine, .uses = 6 };
        combat.enemy_hp[0] = 5000;
        const enemy = combat.partyCount();
        combat.acted[enemy] = false;
        combat.acted[1] = false;
        var values: [128]u15 = @splat(24);
        values[0] = 0; // party priority
        values[1] = 0; // Ant priority
        values[2] = 99; // target
        values[3] = 30000; // special
        values[4] = 0; // next party priority
        var draws = battle.systems.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active != null and combat.active.?.enemy_special);
        try std.testing.expectEqual(@as(i32, 20), combat.coordinator.?.remaining);
        try std.testing.expectEqual(@as(usize, 4), draws.cursor);
        for (0..19) |_| try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(usize, 4), draws.cursor);
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(usize, 5), draws.cursor);
        try std.testing.expectEqual(battle.Coordinator.Stage.check, combat.coordinator.?.stage);
        try std.testing.expectEqual(@as(usize, 1), combat.coordinator.?.cached.?.actor);
        var saw_locked_target_wait = false;
        var saw_item_wait = false;
        var before_healing: ?u16 = null;
        var party_started_before_ant_returned = false;
        var enemy_hits: usize = 0;
        var prior_enemy_hp = combat.enemy_hp[0];
        for (0..1000) |_| {
            try combat.tickReplay(.{}, &draws);
            if (combat.coordinator) |clock| {
                if (attack and clock.stage == .dispatch and clock.current_actor == 1 and combat.coordinatorLocked(enemy)) saw_locked_target_wait = true;
                if (item and clock.stage == .dispatch and clock.current_actor == 1 and combat.coordinatorLocked(enemy)) saw_item_wait = true;
            }
            if (item and combat.medicine_action != null and before_healing == null) before_healing = combat.hp(0);
            if (combat.enemy_hp[0] != prior_enemy_hp) {
                enemy_hits += 1;
                prior_enemy_hp = combat.enemy_hp[0];
            }
            if (combat.acted[1]) for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.attacker == enemy and !playback.attacker_done) party_started_before_ant_returned = true;
            };
            if (combat.phase != .resolving) break;
        }
        try std.testing.expect(combat.phase == .battle_menu and combat.acted[1]);
        try std.testing.expectEqual(attack, saw_locked_target_wait);
        try std.testing.expectEqual(item, saw_item_wait);
        try std.testing.expectEqual(mode == 0, party_started_before_ant_returned);
        try std.testing.expectEqual(attack, combat.enemy_hp[0] < 5000);
        try std.testing.expectEqual(@as(usize, if (mode == 3) 2 else if (attack) 1 else 0), enemy_hits);
        if (mode == 3) try std.testing.expect(!combat.double_beat_pending[1]);
        if (item) {
            try std.testing.expect(combat.hp(0) > before_healing.?);
            try std.testing.expectEqual(@as(u16, 5), combat.progress.party.at(1).inventory.slots[0].?.uses);
        }
    }
}

test "Ant coordinator retries rejected targets and rolls back an exhausted choice" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(parsed.value, items.value, &members, 17);
    combat.encounter = for (combat.content.encounters, 0..) |encounter, index| {
        if (std.mem.eql(u8, encounter.id, "area_a_6")) break index;
    } else return error.MissingAntEncounter;
    combat.startEncounter();
    try combat.attachUniteActors(&bundle.value);
    try combat.attachSpellScenes(&scenes.value);
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.actions = @splat(.defend);
    const enemy = combat.partyCount();
    combat.acted[enemy] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = enemy, .cached = .{ .actor = enemy }, .elapsed = 0 };
    var values: [8]u15 = .{ 0, 0, 0, 99, 30000, 24, 24, 24 };
    var draws = battle.systems.Draws{ .values = &values };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    try std.testing.expectEqual(@as(?usize, enemy), combat.pending_enemy_actor);
    try std.testing.expect(!combat.acted[enemy] and combat.active == null);
    const before = combat;
    const before_members = members;
    draws.values = values[0..4];
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    try std.testing.expectEqualDeep(before, combat);
    try std.testing.expectEqualDeep(before_members, members);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    draws.values = &values;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 5), draws.cursor);
    try std.testing.expect(combat.pending_enemy_actor == null and combat.acted[enemy]);
    try std.testing.expect(combat.active != null and combat.active.?.enemy_special);
    try std.testing.expectEqual(@as(i32, 20), combat.coordinator.?.remaining);
}

test "Ant journey target retry keeps its selected actor and priority draw" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(parsed.value, items.value, &members, 17);
    combat.encounter = for (combat.content.encounters, 0..) |encounter, index| {
        if (std.mem.eql(u8, encounter.id, "area_a_6")) break index;
    } else return error.MissingAntEncounter;
    combat.startEncounter();
    try combat.attachUniteActors(&bundle.value);
    try combat.attachSpellScenes(&scenes.value);
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.actions = @splat(.defend);
    const enemy = combat.partyCount();
    combat.acted[enemy] = false;
    var values: [9]u15 = .{ 0, 0, 0, 0, 99, 30000, 24, 24, 24 };
    var draws = battle.systems.Draws{ .values = &values };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 4), draws.cursor);
    try std.testing.expectEqual(@as(?usize, enemy), combat.pending_enemy_actor);
    try std.testing.expect(combat.coordinator != null and !combat.acted[enemy]);
    const before = combat;
    const before_members = members;
    draws.values = values[0..5];
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    try std.testing.expectEqualDeep(before, combat);
    try std.testing.expectEqualDeep(before_members, members);
    try std.testing.expectEqual(@as(usize, 4), draws.cursor);
    draws.values = &values;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(usize, 6), draws.cursor);
    try std.testing.expect(combat.pending_enemy_actor == null and combat.acted[enemy]);
    try std.testing.expect(combat.active != null and combat.active.?.enemy_special);
    try std.testing.expectEqual(@as(i32, 20), combat.coordinator.?.remaining);
}

test "Ant special actor bindings require their version and both programs" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    packet.schema = "suikoden-counter-actors/5";
    try std.testing.expectError(error.InvalidCounterBindings, packet.validate());
    packet = parsed.value;
    var melee = packet.melee.?;
    const enemies = try allocator.dupe(counter.MeleeEnemy, melee.enemies);
    defer allocator.free(enemies);
    melee.enemies = enemies;
    packet.melee = melee;
    for (enemies) |*enemy| if (std.mem.eql(u8, enemy.id, "red_soldier_ant")) {
        enemy.special = null;
    };
    try std.testing.expectError(error.InvalidCounterBindings, packet.validate());
    for (enemies) |*enemy| if (std.mem.eql(u8, enemy.id, "red_soldier_ant")) {
        enemy.special = .{ .attack_program = "missing", .hurt_program = "missing" };
    };
    try std.testing.expectError(error.MissingCounterProgram, packet.validate());
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    var old_schema = bundle.value;
    old_schema.schema = "suikoden-unite-actors/24";
    try std.testing.expectError(error.InvalidUniteBindings, old_schema.validate());
}
