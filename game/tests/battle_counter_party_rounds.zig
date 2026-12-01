const std = @import("std");
const battle = @import("battle");
const counter = battle.counter;
const host = battle.actor_host;
const allocator = std.testing.allocator;
const field = @import("field");
const scenesWithOrdinaryDust = @import("battle_counter_fixtures.zig").scenesWithOrdinaryDust;

test "opening journey source encounters complete mixed rounds with queued healing and statuses" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try scenesWithOrdinaryDust(arena.allocator(), scenes.value);
    var cases: usize = 0;
    for ([_][]const u8{ "area_a_1", "area_a_2", "area_a_4", "area_a_5", "area_a_6", "area_a_9" }) |encounter| for ([_]u15{ 51, 99 }) |roll| for (0..4) |condition| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        combat.encounter = for (combat.content.encounters, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.id, encounter)) break index;
        } else return error.MissingSourceEncounter;
        combat.startEncounter();
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&packet);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        for (combat.progress.party.items(), 0..) |member, actor| {
            member.inventory.slots = @splat(null);
            member.max_hp = 5000;
            member.hp = if (actor == 0) 3000 else 5000;
            if (condition == 1) combat.protection[actor] = 2;
        }
        if (condition == 2) {
            combat.progress.party.at(0).status = .poisoned;
            combat.progress.party.at(0).balloons = 2;
            combat.asleep[0] = 1;
            combat.actions[0] = null;
        }
        if (condition == 3) {
            combat.progress.party.at(0).hp = 1;
            combat.progress.party.at(0).max_hp = 1;
        }
        const initial = members;
        combat.progress.party.at(5).inventory.slots[0] = .{ .id = .medicine, .uses = 6 };
        combat.actions[5] = .{ .item = .{ .id = .medicine, .slot = 0, .target = 0 } };
        combat.acted[5] = false;
        for (combat.partyCount()..combat.partyCount() + combat.enemyCount()) |enemy| combat.acted[enemy] = false;
        var values: [2048]u15 = @splat(roll);
        var draws = battle.systems.Draws{ .values = &values };
        var started: [6]bool = @splat(false);
        var contacted: [6]bool = @splat(false);
        var damage: [6]u16 = @splat(0);
        var overlap = false;
        var saw_item = false;
        var rollback = false;
        for (0..2500) |_| {
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (roll == 99 or rollback or playback.action == null or playback.action.?.stage != .approach or combat.unite_vm.actors[playback.attacker].signals & 2 == 0) continue;
                const before = combat;
                const before_members = members;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                try std.testing.expectEqualDeep(before_members, members);
                try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
                try std.testing.expectEqualDeep(before.active, combat.active);
                try std.testing.expectEqualDeep(before.medicine_action, combat.medicine_action);
                try std.testing.expectEqualDeep(before.coordinator, combat.coordinator);
                try std.testing.expectEqualDeep(before.actor_camera, combat.actor_camera);
                try std.testing.expectEqual(cursor, draws.cursor);
                draws.values = &values;
                rollback = true;
            };
            try combat.tickReplay(.{}, &draws);
            var actors: usize = 0;
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                actors += 1;
                const enemy = playback.attacker - combat.partyCount();
                started[enemy] = true;
                const expected_kind: counter.Kind = if (roll == 51) .ordinary_hit else .ordinary_miss;
                try std.testing.expectEqual(expected_kind, playback.kind);
                if (playback.contact_at != null and !contacted[enemy]) {
                    contacted[enemy] = true;
                    const victim = playback.victim();
                    const expected = if (condition == 1) 0 else battle.physicalDamage(combat.stats(playback.attacker).attack, combat.stats(victim).defense, roll, victim != 5 and !(condition == 2 and victim == 0));
                    try std.testing.expectEqual(expected, playback.amount);
                    damage[victim] += @intCast(expected);
                }
            };
            overlap = overlap or actors > 1;
            if (combat.medicine_action) |item| {
                saw_item = true;
                if (item.ticks >= item.timing.pending_tick) try std.testing.expectEqual(@as(u16, if (condition == 1 or condition == 3) 0 else 100), item.amount);
            }
            if (combat.phase != .resolving) break;
        }
        if (combat.phase != .battle_menu) std.debug.print("mixed round failed {s} roll={d} condition={d} phase={s}\n", .{ encounter, roll, condition, @tagName(combat.phase) });
        try std.testing.expect(combat.phase == .battle_menu and combat.round == 2 and !combat.unite_vm.hasActors());
        try std.testing.expect(saw_item);
        try std.testing.expectEqual(roll == 51, rollback);
        try std.testing.expectEqual(combat.enemyCount() > 1, overlap);
        try std.testing.expectEqual(@as(u16, 5), combat.progress.party.at(5).inventory.slots[0].?.uses);
        for (0..combat.enemyCount()) |enemy| {
            try std.testing.expect(started[enemy]);
            try std.testing.expectEqual(roll == 51, contacted[enemy]);
        }
        for (0..combat.partyCount()) |actor| {
            const healing: u16 = if (actor == 0 and condition != 1 and condition != 3) 100 else 0;
            const poison: u16 = if (actor == 0 and condition == 2) 250 else 0;
            const expected = (initial[actor].hp -| damage[actor]) + healing - poison;
            try std.testing.expectEqual(expected, combat.hp(actor));
        }
        if (condition == 2) {
            try std.testing.expectEqual(field.game_state.Status.poisoned, combat.progress.party.at(0).status);
            try std.testing.expectEqual(@as(u8, 2), combat.progress.party.at(0).balloons);
            try std.testing.expectEqual(@as(u8, 1), combat.asleep[0]);
        }
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 48), cases);
}

test "opening journey source rounds mix spells healing items and enemy returns" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    const integration = try battle.IntegrationHost.init(allocator);
    defer integration.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try scenesWithOrdinaryDust(arena.allocator(), scenes.value);
    const enemies = try arena.allocator().dupe(battle.Profile, parsed.value.enemies);
    for (enemies) |*enemy| enemy.max_hp = 5000;
    var content = parsed.value;
    content.enemies = enemies;
    var cases: usize = 0;
    for ([_][]const u8{ "area_a_1", "area_a_2", "area_a_4", "area_a_5", "area_a_6", "area_a_9" }) |encounter| for ([_]usize{ 0, 5 }) |caster| for ([_]bool{ false, true }) |healing| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content, items.value, &members, 17);
        combat.encounter = for (content.encounters, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.id, encounter)) break index;
        } else return error.MissingSourceEncounter;
        combat.startEncounter();
        combat.integration = .{ .host = integration };
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&packet);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        for (combat.progress.party.items()) |member| {
            member.inventory.slots = @splat(null);
            member.max_hp = 5000;
            member.hp = 3000;
            member.rune_charges = .{ 9, 9, 9, 9 };
            member.max_rune_charges = .{ 9, 9, 9, 9 };
        }
        const item_owner = 5 - caster;
        combat.progress.party.at(item_owner).inventory.slots[0] = .{ .id = .medicine, .uses = 6 };
        combat.actions[item_owner] = .{ .item = .{ .id = .medicine, .slot = 0, .target = 1 } };
        const spell = for (content.systems.?.spells, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.id, if (healing) "spell_9" else "spell_1")) break index;
        } else return error.MissingSpell;
        combat.characterMut(caster).rune = content.systems.?.runeIndex(if (healing) "water" else "fire");
        try std.testing.expect(combat.canCast(caster, spell));
        combat.actions[caster] = .{ .spell = .{ .index = spell, .target = if (healing) 1 else 0 } };
        combat.acted[caster] = false;
        combat.acted[item_owner] = false;
        for (combat.partyCount()..combat.partyCount() + combat.enemyCount()) |enemy| combat.acted[enemy] = false;
        var item_completed = false;
        var values: [8192]u15 = @splat(51);
        var draws = battle.systems.Draws{ .values = &values };
        var saw_spell = false;
        var saw_item = false;
        var contacts: [6]bool = @splat(false);
        var recipient_damage: u16 = 0;
        var healed = false;
        for (0..3500) |_| {
            try combat.tickReplay(.{}, &draws);
            if (combat.active) |effect| if (effect.kind == .cast) {
                saw_spell = true;
                try std.testing.expect(effect.scene != null);
                try std.testing.expectEqual(caster, effect.actor);
            };
            if (combat.medicine_action != null) saw_item = true;
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                const enemy = playback.attacker - combat.partyCount();
                if (playback.contact_at != null and !contacts[enemy]) {
                    contacts[enemy] = true;
                    if (playback.victim() == 1) recipient_damage += @intCast(playback.amount);
                }
            };
            if (healing and !healed and combat.progress.party.at(caster).rune_charges[0] == 8) {
                healed = true;
                try std.testing.expectEqual(@as(u16, 5000), combat.hp(1));
            }
            if (combat.medicine_action) |item_state| item_completed = item_completed or (item_state.owner_released and item_state.target_released);
            if (combat.phase != .resolving) break;
        }
        if (combat.phase != .battle_menu) std.debug.print("mixed spell round failed {s} caster={d} healing={} phase={s}\n", .{ encounter, caster, healing, @tagName(combat.phase) });
        try std.testing.expect(combat.phase == .battle_menu and combat.round == 2 and !combat.unite_vm.hasActors());
        try std.testing.expect(saw_spell and saw_item);
        try std.testing.expect(item_completed);
        try std.testing.expectEqual(@as(u8, 8), combat.progress.party.at(caster).rune_charges[0]);
        try std.testing.expectEqual(@as(u16, 5), combat.progress.party.at(item_owner).inventory.slots[0].?.uses);
        for (0..combat.enemyCount()) |enemy| {
            try std.testing.expect(contacts[enemy]);
            if (!healing and enemy == 0) try std.testing.expect(combat.enemy_hp[enemy] < 5000) else try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[enemy]);
        }
        if (healing) {
            try std.testing.expect(healed and combat.hp(1) >= 5000 - recipient_damage and combat.hp(1) <= 5000);
        } else try std.testing.expectEqual(@as(u16, 3100) - recipient_damage, combat.hp(1));
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 24), cases);
}

test "opening journey source rounds mix physical runes Fisherman and Medicine" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    const integration = try battle.IntegrationHost.init(allocator);
    defer integration.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const packet = try scenesWithOrdinaryDust(arena.allocator(), scenes.value);
    const enemies = try arena.allocator().dupe(battle.Profile, parsed.value.enemies);
    for (enemies) |*enemy| enemy.max_hp = 5000;
    var cases: usize = 0;
    var interruptions: usize = 0;
    const combat = try arena.allocator().create(battle.State);
    const scratch = try arena.allocator().create(battle.State);
    for ([_][]const u8{ "area_a_1", "area_a_2", "area_a_4", "area_a_5", "area_a_6", "area_a_9" }) |encounter| for ([_]struct { rune: []const u8, id: []const u8, owner: usize, numerator: u16, impact: u16 }{
        .{ .rune = "boar", .id = "pahn", .owner = 2, .numerator = 20, .impact = 323 },
        .{ .rune = "clone", .id = "hero", .owner = 0, .numerator = 20, .impact = 69 },
        .{ .rune = "shrike", .id = "kasumi", .owner = 0, .numerator = 20, .impact = 160 },
        .{ .rune = "falcon", .id = "valeria", .owner = 0, .numerator = 30, .impact = 159 },
        .{ .rune = "hate", .id = "ronnie", .owner = 0, .numerator = 30, .impact = 61 },
        .{ .rune = "trick", .id = "juppo", .owner = 0, .numerator = 15, .impact = 111 },
    }) |technique| for ([_]bool{ false, true }) |physical_first| for ([_]bool{ false, true }) |protected| {
        var ids: [6][]const u8 = undefined;
        for (&ids, parsed.value.initial_party.?) |*id, original| id.* = original;
        ids[technique.owner] = technique.id;
        var content = parsed.value;
        content.initial_party = &ids;
        content.enemies = enemies;
        var members: [6]battle.Member = undefined;
        combat.* = try battle.State.init(content, items.value, &members, 17);
        combat.encounter = for (content.encounters, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.id, encounter)) break index;
        } else return error.MissingSourceEncounter;
        combat.startEncounter();
        combat.integration = .{ .host = integration };
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&packet);
        if (std.mem.eql(u8, technique.id, "kasumi") or std.mem.eql(u8, technique.id, "valeria")) {
            try std.testing.expect(combat.partyProfile(technique.owner).rune_locked);
            try std.testing.expect(combat.hasRune(technique.owner, technique.rune));
        }
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.characterMut(technique.owner).rune = content.systems.?.runeIndex(technique.rune);
        try std.testing.expect(combat.canPhysicalRune(technique.owner));
        combat.actions = @splat(null);
        combat.choose(4);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(4) != null);
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
        combat.actions[technique.owner] = .{ .rune_attack = 0 };
        combat.actions[1] = .{ .item = .{ .id = .medicine, .slot = 0, .target = 3 } };
        for (combat.progress.party.items()) |member| {
            member.inventory.slots = @splat(null);
            member.max_hp = 5000;
            member.hp = 3000;
        }
        combat.progress.party.at(1).inventory.slots[0] = .{ .id = .medicine, .uses = 6 };
        combat.characterMut(if (physical_first) technique.owner else 4).stats.speed = 999;
        if (protected) combat.protection = @splat(2);
        const charges = combat.progress.party.at(technique.owner).rune_charges;
        const defense = combat.stats(combat.partyCount()).defense;
        const physical_damage = battle.physicalDamage(combat.stats(technique.owner).attack, defense, 51, false) * technique.numerator / 10;
        const unite_damage = (battle.physicalDamage(combat.stats(4).attack, defense, 51, false) + battle.physicalDamage(combat.stats(5).attack, defense, 51, false)) * 3;
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.acted[technique.owner] = false;
        combat.acted[4] = false;
        combat.acted[1] = false;
        for (combat.partyCount()..combat.partyCount() + combat.enemyCount()) |enemy| combat.acted[enemy] = false;
        var item_completed = false;
        var values: [8192]u15 = @splat(51);
        var draws = battle.systems.Draws{ .values = &values };
        var saw_physical = false;
        var saw_unite = false;
        var saw_item = false;
        var contacts: [6]bool = @splat(false);
        var retried = false;
        var first_physical: ?bool = null;
        var checked_lock = false;
        var interrupted = false;
        for (0..3500) |_| {
            if (physical_first and combat.enemyCount() > 1 and !checked_lock) if (combat.unite_vm.physical_actions[technique.owner]) |playback| if (playback.action != null and playback.action.?.stage != .released) {
                scratch.* = combat.*;
                const refused = scratch;
                try std.testing.expect(!refused.unite_vm.ownsActor(combat.partyCount() + 1));
                try std.testing.expectError(error.ActorAlreadyOwned, refused.beginMelee(combat.partyCount() + 1, technique.owner, true));
                try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
                checked_lock = true;
            };
            const prior_binding = combat.unite_vm.scripted_actors[technique.owner];
            const prior_position = combat.unite_vm.actors[technique.owner].position_q12;
            if (combat.unite_vm.physical_actions[technique.owner]) |playback| if (!retried and combat.camera_ticks + 1 == playback.start_at + technique.impact - 1) {
                scratch.* = combat.*;
                const before = scratch;
                const before_members = members;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                try std.testing.expectEqualDeep(before_members, members);
                try std.testing.expectEqualDeep(before.enemy_hp, combat.enemy_hp);
                try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
                try std.testing.expectEqualDeep(before.active, combat.active);
                try std.testing.expectEqualDeep(before.coordinator, combat.coordinator);
                try std.testing.expectEqualDeep(before.actor_camera, combat.actor_camera);
                try std.testing.expectEqualDeep(before.medicine_action, combat.medicine_action);
                try std.testing.expectEqualDeep(before.unite_boundaries, combat.unite_boundaries);
                try std.testing.expectEqualDeep(before.unite_returns, combat.unite_returns);
                try std.testing.expectEqual(before.camera_ticks, combat.camera_ticks);
                try std.testing.expectEqual(cursor, draws.cursor);
                draws.values = &values;
                retried = true;
            };
            combat.tickReplay(.{}, &draws) catch |err| {
                std.debug.print("mixed dispatch error {s} rune={s} first={} protected={} tick={d}: {s}\n", .{ encounter, technique.rune, physical_first, protected, combat.camera_ticks, @errorName(err) });
                return err;
            };
            if (prior_binding) |prior| if (prior.family == .physical) if (combat.unite_vm.scripted_actors[technique.owner]) |current| if (current.family == .counter) {
                interrupted = true;
                try std.testing.expectEqualDeep(prior_position, combat.unite_vm.actors[technique.owner].position_q12);
                if (combat.unite_vm.physical_actions[technique.owner]) |playback| try std.testing.expect(playback.owner_done);
            };
            if (first_physical == null and (combat.sourcePhysicalRuneOwner(technique.owner) or combat.hasLiveUniteActors())) first_physical = combat.sourcePhysicalRuneOwner(technique.owner);
            saw_physical = saw_physical or combat.sourcePhysicalRuneOwner(technique.owner);
            saw_unite = saw_unite or combat.hasLiveUniteActors();
            saw_item = saw_item or combat.medicine_action != null;
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.contact_at != null) contacts[playback.attacker - combat.partyCount()] = true;
            };
            if (combat.medicine_action) |item_state| item_completed = item_completed or (item_state.owner_released and item_state.target_released);
            if (combat.phase != .resolving) break;
        }
        if (combat.phase != .battle_menu or combat.round != 2) std.debug.print("mixed physical round failed {s} rune={s} first={} protected={} phase={s} round={d}\n", .{ encounter, technique.rune, physical_first, protected, @tagName(combat.phase), combat.round });
        try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
        try std.testing.expect(!combat.hasLiveUniteActors());
        for (0..combat.partyCount() + combat.enemyCount()) |actor| {
            if (combat.coordinatorLocked(actor)) std.debug.print("held menu lock {s} rune={s} actor={d} first={} protected={}\n", .{ encounter, technique.rune, actor, physical_first, protected });
            try std.testing.expect(!combat.coordinatorLocked(actor));
        }
        const settled_members = members;
        const settled_enemies = combat.enemy_hp;
        // Released actor/auxiliary tails keep updating in the command menu.
        for (0..300) |_| {
            if (!combat.unite_vm.hasActors()) break;
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
            try std.testing.expectEqualDeep(settled_members, members);
            try std.testing.expectEqualDeep(settled_enemies, combat.enemy_hp);
        }
        try std.testing.expect(!combat.unite_vm.hasActors() and !combat.hasUniteReturns());
        try std.testing.expect(saw_physical and saw_unite and saw_item and retried);
        try std.testing.expectEqual(@as(?bool, physical_first), first_physical);
        if (physical_first and combat.enemyCount() > 1) try std.testing.expect(checked_lock);
        if (interrupted) interruptions += 1;
        try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[4]);
        try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[5]);
        try std.testing.expectEqual(@as(u8, if (std.mem.eql(u8, technique.rune, "boar") or std.mem.eql(u8, technique.rune, "clone")) 1 else 0), combat.unbalanced[technique.owner]);
        try std.testing.expectEqual(@as(u16, @intCast(5000 - if (protected) 0 else physical_damage + unite_damage)), combat.enemy_hp[0]);
        for (1..combat.enemyCount()) |enemy| try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[enemy]);
        for (0..combat.enemyCount()) |enemy| try std.testing.expect(contacts[enemy]);
        try std.testing.expectEqualDeep(charges, combat.progress.party.at(technique.owner).rune_charges);
        try std.testing.expectEqual(@as(u16, 5), combat.progress.party.at(1).inventory.slots[0].?.uses);
        try std.testing.expect(item_completed);
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 144), cases);
    try std.testing.expect(interruptions > 0);
}
