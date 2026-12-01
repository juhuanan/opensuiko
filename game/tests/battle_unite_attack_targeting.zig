const std = @import("std");
const h = @import("battle_systems/helpers.zig");
const scene_fixtures = @import("battle_systems/unite_scene_fixtures.zig");
const loadSpellScenes = @import("battle_fixtures.zig").loadSpellScenes;
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const Tape = h.Tape;

test "Master pupil source programs claim targets and repeat independently" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/master_pupil_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/master_pupil_actor_library.json"));
    defer library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    try library.value.validate();
    const bindings = try allocator.dupe(battle.actor_host.UniteBinding, library.value.unites);
    defer allocator.free(bindings);
    const member_bindings = try allocator.dupe(battle.actor_host.MemberBinding, bindings[31].members);
    defer allocator.free(member_bindings);
    bindings[31].members = member_bindings;
    var invalid = library.value;
    invalid.unites = bindings;
    member_bindings[0].loop_program = null;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    invalid = library.value;
    invalid.schema = "suikoden-unite-actors/22";
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    for (0..4) |scenario_index| {
        const owner = scenario_index % 2;
        const single_target = scenario_index >= 2;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content.value, items.value, &members, 17);
        combat.integration = .{ .host = host };
        combat.encounter = 1;
        combat.startEncounter();
        try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 31;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        if (single_target) {
            combat.enemy_hp[1] = 0;
            combat.enemy_hp[2] = 0;
        }
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.action_ticks = 100;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        var tape = Tape{};
        var draws = tape.init();
        if (scenario_index == 0) {
            var rotated = combat;
            var rotated_members: [6]battle.Member = undefined;
            combat.progress.party.copyTo(&rotated_members);
            rotated.progress.party = .init(&rotated_members);
            rotated.actor_node_angles[0][2] = 1;
            var rotated_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, rotated.tickReplay(.{}, &rotated_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, rotated.unite_vm);
            try std.testing.expectEqual(draws.cursor, rotated_draws.cursor);
        }
        try combat.tickReplay(.{}, &draws);
        const selection_tick = combat.camera_ticks;
        try std.testing.expect(combat.hasLiveUniteActors());
        if (scenario_index == 0) {
            var rotated = combat;
            var rotated_members: [6]battle.Member = undefined;
            combat.progress.party.copyTo(&rotated_members);
            rotated.progress.party = .init(&rotated_members);
            rotated.actor_node_angles[1][0] = 1;
            var rotated_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, rotated.tickReplay(.{}, &rotated_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, rotated.unite_vm);
            try std.testing.expectEqual(draws.cursor, rotated_draws.cursor);
        }
        if (scenario_index == 0) {
            var empty = combat;
            var copied_members: [6]battle.Member = undefined;
            combat.progress.party.copyTo(&copied_members);
            empty.progress.party = .init(&copied_members);
            empty.unite_boundaries[owner].?.sequence.?.pending = @splat(false);
            var empty_draws = draws;
            for (0..250) |_| {
                if (empty.active == null) break;
                try empty.tickReplay(.{}, &empty_draws);
            }
            try std.testing.expect(empty.active == null and empty_draws.cursor == 0);
            try std.testing.expectEqualDeep(combat.enemy_hp, empty.enemy_hp);
        }
        if (scenario_index == 0) for (0..2) |scenario| {
            var simultaneous = combat;
            var copied_members: [6]battle.Member = undefined;
            combat.progress.party.copyTo(&copied_members);
            simultaneous.progress.party = .init(&copied_members);
            var simultaneous_draws = draws;
            for (0..100) |_| {
                const queue = simultaneous.uniteBoundaryFor(owner).?.sequence.?;
                if (queue.targets[0] != null and queue.targets[1] != null) break;
                try simultaneous.tickReplay(.{}, &simultaneous_draws);
            }
            const queue = simultaneous.uniteBoundaryFor(owner).?.sequence.?;
            try std.testing.expect(queue.targets[0] != null and queue.targets[1] != null);
            if (scenario == 1) {
                simultaneous.enemy_hp[1] = 0;
                simultaneous.protection[simultaneous.partyCount()] = 1;
            }
            for (0..2) |member| {
                simultaneous.unite_flags[member] |= 2;
                simultaneous.unite_vm.actors[member].signals |= 2;
            }
            try simultaneous.tickReplay(.{}, &simultaneous_draws);
            try std.testing.expectEqual(@as(usize, if (scenario == 0) 4 else 2), simultaneous_draws.cursor);
            if (scenario == 0) {
                try std.testing.expect(simultaneous.enemy_hp[0] < 5000 and simultaneous.enemy_hp[1] < 5000);
            } else {
                try std.testing.expectEqual(@as(u16, 5000), simultaneous.enemy_hp[0]);
                try std.testing.expectEqual(@as(u16, 0), simultaneous.enemy_hp[1]);
            }
            for (0..2) |member| try std.testing.expect(simultaneous.unite_flags[member] & 2 == 0);
        };
        const initial_hp = combat.enemy_hp;
        var changed: [3]bool = @splat(false);
        var claim_ticks: [3]u32 = @splat(0);
        var hit_ticks: [3]u32 = @splat(0);
        var changes: usize = 0;
        var saw_return = false;
        var handoff_at: ?u32 = null;
        var checked_rollback = false;
        for (0..700) |_| {
            if (combat.active == null) break;
            if (!checked_rollback and (combat.unite_vm.signalReady(0, 2) or combat.unite_vm.signalReady(1, 2))) {
                const before = try h.stateBytes(combat);
                defer allocator.free(before);
                var empty = rules.Draws{};
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &empty));
                const after = try h.stateBytes(combat);
                defer allocator.free(after);
                try std.testing.expectEqualStrings(before, after);
                checked_rollback = true;
            }
            try combat.tickReplay(.{}, &draws);
            for (0..3) |enemy| if (combat.enemy_hp[enemy] != initial_hp[enemy] and !changed[enemy]) {
                changed[enemy] = true;
                changes += 1;
                try std.testing.expectEqual(changes - 1, enemy);
                hit_ticks[enemy] = combat.camera_ticks - selection_tick;
                try std.testing.expectEqual(changes * 2, draws.cursor);
                try std.testing.expect(combat.unite_reactions[combat.partyCount() + enemy] != null);
            };
            if (combat.active != null) if (combat.uniteBoundaryFor(owner)) |boundary| if (boundary.sequence.?.finish_at) |finish| {
                const queue = boundary.sequence.?;
                try std.testing.expectEqual(@max(queue.return_at[0].?, queue.return_at[1].?) + 40, finish);
                handoff_at = combat.camera_ticks + (finish - combat.effectTicks());
                saw_return = true;
            };
            if (combat.uniteBoundaryFor(owner)) |boundary| for (boundary.sequence.?.targets) |maybe| if (maybe) |enemy| {
                if (claim_ticks[enemy] == 0) claim_ticks[enemy] = combat.camera_ticks - selection_tick;
            };
        }
        try std.testing.expectEqual(@as(usize, if (single_target) 1 else 3), changes);
        try std.testing.expect(saw_return and checked_rollback and combat.active == null);
        try std.testing.expectEqual(handoff_at.?, combat.camera_ticks);
        try std.testing.expectEqualSlices(u32, if (single_target) &.{ 49, 0, 0 } else &.{ 49, 55, 168 }, &claim_ticks);
        try std.testing.expectEqualSlices(u32, if (single_target) &.{ 143, 0, 0 } else &.{ 143, 147, 262 }, &hit_ticks);
        try std.testing.expectEqual(@as(usize, if (single_target) 2 else 6), draws.cursor);
        for (0..100) |_| {
            if (combat.uniteBoundaryFor(owner) == null) break;
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expect(combat.uniteBoundaryFor(owner) == null);
    }
}

test "Flash normal owners run single-target damage and delayed source returns" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/flash_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/flash_actor_library.json"));
    defer library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const packet = try scene_fixtures.withArt(effects, .{ .schema = "suikoden-spell-scenes/47", .spell = try scene_fixtures.flashScene(effects) });
    try library.value.validate();
    var invalid = library.value;
    invalid.schema = "suikoden-unite-actors/10";
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    const bindings = try allocator.dupe(battle.actor_host.UniteBinding, library.value.unites);
    defer allocator.free(bindings);
    invalid = library.value;
    invalid.unites = bindings;
    const original = bindings[10];
    bindings[10].controller.?.return_at = 160;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[10] = original;
    bindings[10].controller.?.recipient_at = 1;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[10] = original;
    bindings[10].damage_reaction = false;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    for (0..12) |case| {
        const owner = case % 3;
        const protected = case % 6 >= 3;
        const target_index: usize = if (case >= 6) 2 else 0;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content.value, items.value, &members, 17);
        combat.integration = .{ .host = host };
        combat.encounter = 1;
        combat.startEncounter();
        try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&packet);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 10;
        combat.choose(owner);
        combat.queue(.{ .unite = target_index });
        try std.testing.expect(combat.unite_boundaries[owner] != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.action_ticks = 100;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        const target = combat.partyCount() + target_index;
        if (protected) combat.protection[target] = 1;
        var tape = Tape{};
        var draws = tape.init();
        if (case == 0) {
            var rotated = combat;
            var rotated_members: [6]battle.Member = undefined;
            combat.progress.party.copyTo(&rotated_members);
            rotated.progress.party = .init(&rotated_members);
            rotated.actor_node_angles[2][2] = 1;
            var rotated_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, rotated.tickReplay(.{}, &rotated_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, rotated.unite_vm);
            try std.testing.expectEqual(draws.cursor, rotated_draws.cursor);
        }
        if (owner == 0 and !protected) {
            var refused = combat;
            refused.spell_scenes = null;
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
            const graphics = try allocator.dupe(battle.UniteGraphic, combat.content.unite_graphics);
            defer allocator.free(graphics);
            for (graphics) |*graphic| if (std.mem.eql(u8, graphic.id, "liukan")) {
                graphic.poses = &.{};
                break;
            };
            refused = combat;
            refused.content.unite_graphics = graphics;
            refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        }
        try combat.tickReplay(.{}, &draws);
        if (case == 0) {
            var rotated = combat;
            var rotated_members: [6]battle.Member = undefined;
            combat.progress.party.copyTo(&rotated_members);
            rotated.progress.party = .init(&rotated_members);
            rotated.actor_node_angles[2][0] = 1;
            var rotated_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, rotated.tickReplay(.{}, &rotated_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, rotated.unite_vm);
            try std.testing.expectEqual(draws.cursor, rotated_draws.cursor);
        }
        const selection_tick = combat.camera_ticks;
        const hp = combat.enemy_hp;
        var saw_start = false;
        var saw_damage = false;
        var saw_return = false;
        var saw_rollback = false;
        for (0..500) |_| {
            if (owner == 0 and !saw_rollback) if (combat.unite_scene) |_| if (combat.active.?.scene.?.elapsed == 160) {
                var failed = combat;
                var short = draws;
                short.values = short.values[0 .. short.cursor + 2];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(combat.unite_scene, failed.unite_scene);
                try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqual(draws.cursor, short.cursor);
                saw_rollback = true;
            };
            try combat.tickReplay(.{}, &draws);
            if (combat.unite_scene) |scene| if (scene.started_at != null) {
                const age = combat.active.?.scene.?.elapsed;
                if (age == 1) {
                    try std.testing.expectEqual(@as(u32, if (owner == 0) 49 else 50), combat.camera_ticks - selection_tick);
                    saw_start = true;
                    try std.testing.expectEqual(@as(u8, @intCast(owner)), scene.trigger);
                    var paused = combat;
                    paused.unite_flags[owner] &= ~@as(u16, 16);
                    paused.unite_vm.actors[owner].signals &= ~@as(u16, 16);
                    paused.camera_ticks += 1;
                    paused.advanceUniteScene();
                    try std.testing.expectEqual(age, paused.active.?.scene.?.elapsed);
                    paused.unite_flags[owner] |= 16;
                    paused.camera_ticks += 1;
                    paused.advanceUniteScene();
                    try std.testing.expectEqual(age + 1, paused.active.?.scene.?.elapsed);
                    if (owner == 0 and !protected and target_index == 0) {
                        paused.unite_flags[owner] &= ~@as(u16, 16);
                        paused.unite_vm.actors[owner].signals &= ~@as(u16, 16);
                        var paused_draws = draws;
                        for (0..210) |_| try paused.tickReplay(.{}, &paused_draws);
                        try std.testing.expectEqual(age + 1, paused.active.?.scene.?.elapsed);
                        try std.testing.expectEqualDeep(hp, paused.enemy_hp);
                        for (0..3) |member| {
                            try std.testing.expect(paused.unite_vm.signalReady(member, 4));
                            try std.testing.expect(!paused.unite_vm.members[member].?.returning);
                        }
                    }
                }
                if (age < 161) try std.testing.expectEqualDeep(hp, combat.enemy_hp);
                if (age < 192) for (0..3) |member| try std.testing.expect(!combat.unite_vm.members[member].?.returning);
                if (age == 161) {
                    saw_damage = true;
                    try std.testing.expectEqual(@as(u32, if (owner == 0) 209 else 210), combat.camera_ticks - selection_tick);
                    try std.testing.expect(if (protected) combat.enemy_hp[target_index] == hp[target_index] else combat.enemy_hp[target_index] < hp[target_index]);
                    for (0..combat.enemyCount()) |enemy| if (enemy != target_index) try std.testing.expectEqual(hp[enemy], combat.enemy_hp[enemy]);
                    try std.testing.expect(combat.unite_reactions[target] != null);
                }
            };
            if (saw_damage and combat.unite_scene == null) {
                saw_return = true;
                try std.testing.expectEqual(@as(u32, if (owner == 0) 240 else 241), combat.camera_ticks - selection_tick);
                for (0..3) |member| try std.testing.expect(combat.unite_vm.members[member].?.returning);
                try std.testing.expectEqual(@as(u16, 0), combat.unite_flags[owner] & 16);
                break;
            }
        }
        try std.testing.expect(saw_start and saw_damage and saw_return);
        if (owner == 0) try std.testing.expect(saw_rollback);
        for (0..150) |_| {
            if (combat.unite_vm.members[0] == null and combat.unite_vm.members[1] == null and combat.unite_vm.members[2] == null) break;
            try combat.tickReplay(.{}, &draws);
        }
        for (0..3) |member| {
            try std.testing.expect(combat.unite_vm.members[member] == null);
            try std.testing.expect(combat.unbalanced[member] > 0);
        }
    }
}
