const std = @import("std");
const battle = @import("battle");
const counter = battle.counter;
const host = battle.actor_host;
const allocator = std.testing.allocator;
const field = @import("field");
const support = @import("battle_counter_fixtures.zig");
const scenesWithOrdinaryDust = support.scenesWithOrdinaryDust;
const Sounds = support.Sounds;

test "BonBon source actor keeps the attack and return clocks" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    const binding = packet.meleeEnemy("bonbon").?;
    var actors = [_]host.Actor{
        try host.Actor.init(packet.animations.find("bonbon").?, .{ -128 * 4096, 0, 0 }),
        try host.Actor.init(packet.animations.find("hero").?, .{ 120 * 4096, 0, 0 }),
    };
    var sounds = Sounds{};
    var runtime = host.Runtime{ .actors = &actors, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command, .previous_screen_position = Sounds.previous } };
    try runtime.dispatch(0, 1, packet.programs.find(binding.attack_program).?);
    var first: [3]?usize = @splat(null);
    for (1..15) |age| {
        try runtime.stepActor(0);
        for ([_]u16{ 1, 2, 4 }, 0..) |mask, i| if (first[i] == null and actors[0].signals & mask != 0) {
            first[i] = age;
        };
    }
    try std.testing.expectEqualDeep([3]?usize{ 2, 13, 14 }, first);
    try runtime.dispatch(0, 1, packet.programs.find(binding.return_program).?);
    for (0..30) |_| try runtime.stepActor(0);
    try std.testing.expectEqualDeep(actors[0].home_q12, actors[0].position_q12);
}

test "Melee source hit and miss callbacks complete against all 78 party resources" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    var cases: usize = 0;
    for (packet.melee.?.enemies) |enemy| for (packet.melee.?.party_reactions) |party| for ([_]counter.Kind{ .ordinary_hit, .ordinary_miss }) |kind| {
        if (std.mem.eql(u8, enemy.id, "strong_arm") or std.mem.eql(u8, enemy.id, "wild_boar")) continue; // Cooperation and camera/spin paths have separate checks.
        var actors = [_]host.Actor{
            try host.Actor.init(packet.animations.find(party.id).?, .{ 120 * 4096, 40 * 4096, 0 }),
            try host.Actor.init(packet.animations.find(enemy.id).?, .{ -160 * 4096, -20 * 4096, 0 }),
        };
        var children: [4]?host.Actor = @splat(null);
        var sounds = Sounds{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command, .previous_screen_position = Sounds.previous } };
        var action = try counter.Action.beginFor(packet, &runtime, 1, 0, kind);
        var contacts: usize = 0;
        var returning = false;
        for (0..1000) |_| {
            try action.advance(packet, &runtime);
            if (action.stage == .contact) {
                try std.testing.expectEqual(counter.Kind.ordinary_hit, kind);
                contacts += 1;
                try action.acknowledgeContact(packet, &runtime);
                try std.testing.expectEqual(@as(u16, 1), actors[0].animation);
                try std.testing.expect(actors[1].signals & 16 != 0);
            }
            if (action.returnReady(runtime)) {
                try action.beginReturn(packet, &runtime);
                returning = true;
            }
            for (0..2) |actor| try runtime.stepActor(@intCast(actor));
            for (0..children.len) |child| if (children[child] != null) try runtime.stepActor(@intCast(actors.len + child));
            if (action.stage == .released) break;
        }
        if (action.stage != .released) std.debug.print("melee did not finish: {s} {s}, stage={s}\n", .{ party.id, @tagName(kind), @tagName(action.stage) });
        try std.testing.expect(returning and action.stage == .released);
        try std.testing.expectEqual(@as(usize, @intFromBool(kind == .ordinary_hit)), contacts);
        const poison = std.mem.eql(u8, enemy.id, "mosquito") and kind == .ordinary_hit;
        try std.testing.expectEqual(@as(usize, @intFromBool(poison)), sounds.status_count);
        if (poison) try std.testing.expectEqual(@as(?u16, 0), sounds.status_actor);
        for (actors) |actor| {
            try std.testing.expect(actor.machine.?.halted and actor.highlights == 0 and !actor.blue_trail_active);
            try std.testing.expectEqualDeep(actor.home_q12, actor.position_q12);
        }
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 1092), cases);
}

test "Wild boar source attack dust spin camera and return complete for all party resources" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    var cases: usize = 0;
    for (packet.melee.?.party_reactions) |party| for ([_]counter.Kind{ .ordinary_hit, .ordinary_miss }) |kind| {
        var actors = [_]host.Actor{
            try host.Actor.init(packet.animations.find(party.id).?, .{ 120 * 4096, 40 * 4096, 0 }),
            try host.Actor.init(packet.animations.find("wild_boar").?, .{ -160 * 4096, -20 * 4096, 0 }),
        };
        var children: [17]?host.Actor = @splat(null);
        var sounds = Sounds{};
        var camera = try @import("battle_camera").ActorController.init(@import("battle_camera").standard_battle);
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .camera_controller = &camera, .external = .{ .context = &sounds, .command = Sounds.command, .previous_screen_position = Sounds.previous } };
        var action = try counter.Action.beginFor(packet, &runtime, 1, 0, kind);
        var contacts: usize = 0;
        var spinning = false;
        var dust = false;
        var returning = false;
        for (0..1000) |_| {
            runtime.beginUpdate();
            try action.advance(packet, &runtime);
            if (action.stage == .contact) {
                contacts += 1;
                try action.acknowledgeContact(packet, &runtime);
            }
            if (action.returnReady(runtime)) {
                try action.beginReturn(packet, &runtime);
                returning = true;
            }
            for (0..2) |actor| try runtime.stepActor(@intCast(actor));
            var active_children = false;
            for (0..children.len) |child| if (children[child] != null) {
                dust = true;
                try runtime.stepActor(@intCast(actors.len + child));
                active_children = active_children or children[child] != null;
            };
            spinning = spinning or actors[0].reaction_callback == .spin;
            if (action.stage == .released and !active_children) break;
        }
        try std.testing.expect(returning and action.stage == .released and dust);
        try std.testing.expectEqual(@as(usize, @intFromBool(kind == .ordinary_hit)), contacts);
        try std.testing.expectEqual(kind == .ordinary_hit, spinning);
        try std.testing.expect(sounds.count > 0);
        for (actors) |actor| {
            try std.testing.expect(actor.machine.?.halted and actor.highlights == 0 and actor.reaction_callback == null);
            try std.testing.expectEqualDeep(actor.home_q12, actor.position_q12);
            try std.testing.expectEqual(@as(i16, 0), actor.draw_angles[2]);
        }
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 156), cases);
}

test "Ant special source attack and recipient complete for all party resources" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    for (packet.melee.?.party_reactions) |party| {
        var actors = [_]host.Actor{
            try host.Actor.init(packet.animations.find(party.id).?, .{ 120 * 4096, 40 * 4096, 0 }),
            try host.Actor.init(packet.animations.find("red_soldier_ant").?, .{ -160 * 4096, -20 * 4096, 0 }),
        };
        var children: [4]?host.Actor = @splat(null);
        var sounds = Sounds{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command, .previous_screen_position = Sounds.previous } };
        var action = try counter.Action.beginFor(packet, &runtime, 1, 0, .special);
        var contacts: usize = 0;
        var released = false;
        for (0..1000) |_| {
            try action.advance(packet, &runtime);
            if (action.stage == .contact) {
                contacts += 1;
                try action.acknowledgeContact(packet, &runtime);
                try std.testing.expectEqual(@as(u16, 0), actors[1].signals & 16);
            }
            if (action.returnReady(runtime)) {
                try std.testing.expect(actors[1].released);
                try action.beginReturn(packet, &runtime);
                released = true;
            }
            for (0..2) |actor| try runtime.stepActor(@intCast(actor));
            for (0..children.len) |child| if (children[child] != null) try runtime.stepActor(@intCast(actors.len + child));
            if (action.stage == .released) break;
        }
        if (action.stage != .released) std.debug.print("Ant special did not finish against {s}, stage={s}\n", .{ party.id, @tagName(action.stage) });
        try std.testing.expect(released and action.stage == .released);
        try std.testing.expectEqual(@as(usize, 1), contacts);
        for (actors) |actor| {
            try std.testing.expect(actor.machine.?.halted and actor.highlights == 0);
            try std.testing.expectEqualDeep(actor.home_q12, actor.position_q12);
        }
    }
}

test "BonBon journey source attack handles hit miss and protection" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    for (0..3) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.progress.party.at(0).inventory.slots = @splat(null);
        combat.progress.party.at(0).max_hp = 5000;
        combat.progress.party.at(0).hp = 5000;
        if (scenario == 1) combat.protection[0] = 2;
        const enemy = combat.partyCount();
        combat.acted[enemy] = false;
        var values: [128]u15 = @splat(12345);
        values[0] = 0;
        values[1] = 99;
        values[2] = if (scenario == 2) 99 else 0;
        values[3] = 24;
        var draws = battle.systems.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active != null and combat.active.?.counter_attack);
        try std.testing.expectEqual(@as(u16, 5000), combat.hp(0));
        var rollback = false;
        var saw_miss_feedback = false;
        var saw_white = false;
        var moved = false;
        for (0..700) |_| {
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.action == null or rollback or playback.action.?.stage != .approach or combat.unite_vm.actors[enemy].signals & 2 == 0 or scenario == 2) continue;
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
                rollback = true;
            };
            try combat.tickReplay(.{}, &draws);
            for (combat.unite_vm.counter_actions) |maybe| {
                const playback = maybe orelse continue;
                if (playback.showsMiss(0, combat.camera_ticks) and !saw_miss_feedback) {
                    try std.testing.expectEqual(.ordinary_miss, playback.kind);
                    try std.testing.expectEqual(@as(?u32, combat.camera_ticks), playback.miss_at);
                    try std.testing.expectEqual(@as(?u32, null), playback.contact_at);
                    try std.testing.expect(!playback.showsMiss(enemy, combat.camera_ticks));
                    try std.testing.expect(playback.showsMiss(0, combat.camera_ticks + 29));
                    try std.testing.expect(!playback.showsMiss(0, combat.camera_ticks + 30));
                    saw_miss_feedback = true;
                }
            }
            if (combat.unite_vm.scripted_actors[enemy] != null) moved = moved or combat.unite_vm.actors[enemy].position_q12[0] != combat.unite_vm.actors[enemy].home_q12[0];
            if (combat.unite_vm.scripted_actors[0] != null) {
                const actor = combat.unite_vm.actors[0];
                saw_white = saw_white or (actor.palette == .shared and actor.palette.shared == 0);
            }
            if (combat.phase != .resolving) break;
        }
        try std.testing.expect(moved and combat.phase == .battle_menu and !combat.unite_vm.hasActors());
        try std.testing.expectEqual(scenario == 2, saw_miss_feedback);
        try std.testing.expectEqual(scenario != 2, rollback);
        try std.testing.expectEqual(scenario != 2, saw_white);
        const amount: u16 = @intCast(battle.physicalDamage(combat.stats(enemy).attack, combat.stats(0).defense, 24, true));
        try std.testing.expectEqual(@as(u16, if (scenario == 0) 5000 - amount else 5000), combat.hp(0));
        try std.testing.expectEqual(@as(usize, if (scenario == 2) 3 else 4), draws.cursor);
    }
}

test "Wild boar journey source attack retains queued items damage protection misses knockout and rollback" {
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
    const scene_packet = try scenesWithOrdinaryDust(arena.allocator(), scenes.value);
    var legacy = scene_packet;
    legacy.schema = "suikoden-spell-scenes/50";
    try std.testing.expectError(error.InvalidSpellScenes, legacy.validate(4096, 4096));
    var cases: usize = 0;
    for ([_]?field.items.Id{ null, .medicine, .mega_medicine, .antitoxin, .needle }) |queued_item| for ([_]bool{ false, true }) |low_hp| for ([_]bool{ false, true }) |party_first| for (0..4) |scenario| {
        if (queued_item == null and (low_hp or party_first)) continue;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        combat.encounter = for (combat.content.encounters, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, "area_a_5")) break i;
        } else return error.MissingBoarEncounter;
        combat.startEncounter();
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scene_packet);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.progress.party.at(0).inventory.slots = @splat(null);
        const initial_hp: u16 = if (scenario == 3) 1 else if (queued_item != null) (if (low_hp) @as(u16, 1000) else 2500) else 5000;
        combat.progress.party.at(0).max_hp = if (scenario == 3) 1 else 5000;
        combat.progress.party.at(0).hp = initial_hp;
        if (queued_item) |id| {
            combat.actions[1] = .{ .item = .{ .slot = 0, .target = 0, .id = id } };
            combat.acted[1] = false;
            combat.progress.party.at(1).inventory.slots = @splat(null);
            combat.progress.party.at(1).inventory.slots[0] = .{ .id = id, .uses = items.value.consumable(id).?.uses };
            if (id == .antitoxin) combat.progress.party.at(0).status = .poisoned;
            if (id == .needle) combat.progress.party.at(0).balloons = 2;
        }
        if (party_first) {
            // Keep one living front target so the enemy must wait for the item lock.
            for (combat.progress.party.items()[2..]) |member| {
                member.hp = 0;
                member.status = .unconscious;
            }
            try combat.swapFormation(1, 3);
        }
        if (scenario == 1) {
            combat.protection[0] = 2;
            combat.protection[1] = 2;
        }
        const enemy = combat.partyCount();
        combat.acted[enemy] = false;
        var item_completed = false;
        var values: [128]u15 = @splat(24);
        values[0] = 0;
        values[1] = 99;
        values[2] = if (scenario == 2) 99 else 0;
        values[3] = 24;
        if (queued_item != null) {
            values[1] = 9; // The equal-speed boar wins priority over Gremio.
            values[2] = 99;
            values[3] = if (scenario == 2) 99 else 0;
        }
        if (party_first) {
            values[0] = 9;
            values[1] = 0;
            values[2] = 0; // Next enemy priority, before its locked-target wait.
            values[3] = 99;
            values[4] = if (scenario == 2) 99 else 0;
        }
        const healing: u16 = if (queued_item != null and scenario != 1 and scenario != 3) items.value.consumable(queued_item.?).?.heal_hp else 0;
        const hp_at_attack = initial_hp + @as(u16, if (party_first) healing else 0);
        const guard: ?u8 = if (queued_item != null and scenario < 2 and hp_at_attack < combat.progress.party.at(0).max_hp / 4) 1 else null;
        const victim = guard orelse 0;
        var draws = battle.systems.Draws{ .values = &values };
        const initial_guard_hp = combat.hp(1);
        try combat.tickReplay(.{}, &draws);
        if (party_first) try std.testing.expect(combat.medicine_action != null and combat.coordinator != null) else try std.testing.expect(combat.active != null and combat.active.?.counter_attack);
        try std.testing.expectEqual(initial_hp, combat.hp(0));
        var rollback = false;
        var saw_spin = false;
        var moved = false;
        var item_waited = false;
        var item_started = false;
        var attack_started = false;
        for (0..700) |_| {
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                attack_started = true;
                try std.testing.expectEqual(guard, playback.guard);
                if (playback.action == null or rollback or playback.action.?.stage != .approach or combat.unite_vm.actors[enemy].signals & 2 == 0 or scenario == 2) continue;
                const before = combat;
                const before_members = members;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                try std.testing.expectEqualDeep(before_members, members);
                try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
                try std.testing.expectEqualDeep(before.active, combat.active);
                try std.testing.expectEqual(cursor, draws.cursor);
                draws.values = &values;
                rollback = true;
            };
            try combat.tickReplay(.{}, &draws);
            if (queued_item != null) {
                if (party_first and combat.pending_enemy_actor == enemy and combat.medicine_action != null and !combat.medicine_action.?.target_released) item_waited = true;
                if (combat.coordinator) |clock| if (clock.stage == .dispatch and clock.current_actor == 1 and combat.coordinatorLocked(enemy)) {
                    item_waited = true;
                };
                if (combat.medicine_action != null and !item_started) {
                    item_started = true;
                    try std.testing.expect(!combat.coordinatorLocked(enemy));
                    try std.testing.expectEqual(@as(i16, 0), combat.unite_vm.actors[victim].draw_angles[2]);
                }
            }
            if (combat.unite_vm.scripted_actors[enemy] != null) moved = moved or combat.unite_vm.actors[enemy].position_q12[0] != combat.unite_vm.actors[enemy].home_q12[0];
            if (combat.unite_vm.scripted_actors[victim] != null) {
                const actor = combat.unite_vm.actors[victim];
                saw_spin = saw_spin or actor.reaction_callback == .spin;
            }
            if (combat.medicine_action) |item_state| item_completed = item_completed or (item_state.owner_released and item_state.target_released);
            if (combat.phase != .resolving) break;
        }
        try std.testing.expect(attack_started and moved and combat.phase == .battle_menu and !combat.unite_vm.hasActors());
        try std.testing.expectEqual(scenario != 2, rollback);
        try std.testing.expectEqual(scenario != 2, saw_spin);
        const amount: u16 = @intCast(battle.physicalDamage(combat.stats(enemy).attack, combat.stats(0).defense, 24, true));
        const damage: u16 = if (scenario == 0 and guard == null) amount else 0;
        try std.testing.expectEqual(@as(u16, if (scenario == 3) 0 else initial_hp - damage + healing), combat.hp(0));
        try std.testing.expectEqual(@as(usize, if (scenario == 2) 3 else 4) + @as(usize, if (queued_item != null) 2 else 0), draws.cursor);
        if (queued_item) |id| {
            const guard_damage: u16 = if (guard != null and scenario == 0) @intCast(battle.physicalDamage(combat.stats(enemy).attack, combat.stats(1).defense, 24, false)) else 0;
            try std.testing.expectEqual(initial_guard_hp - guard_damage, combat.hp(1));
            try std.testing.expect(combat.acted[1]);
            if (item_started != (party_first or scenario != 3)) std.debug.print("Wild boar item={s} low_hp={any} party_first={any} scenario={d} owner_hp={d} target_hp={d} status={s}\n", .{ @tagName(id), low_hp, party_first, scenario, combat.hp(1), combat.hp(0), @tagName(combat.progress.party.at(0).status) });
            try std.testing.expectEqual(party_first or scenario != 3, item_started);
            if (party_first or scenario != 3) {
                try std.testing.expect(item_waited);
                try std.testing.expect(item_completed);
            }
            if (scenario != 3) {
                try std.testing.expectEqual(field.game_state.Status.healthy, combat.progress.party.at(0).status);
                if (id == .needle) try std.testing.expectEqual(@as(u8, 1), combat.progress.party.at(0).balloons);
            }
            const uses = items.value.consumable(id).?.uses - @as(u16, if (scenario == 3 and !party_first) 0 else 1);
            if (uses == 0) try std.testing.expect(combat.progress.party.at(1).inventory.slots[0] == null) else {
                try std.testing.expectEqual(id, combat.progress.party.at(1).inventory.slots[0].?.id);
                try std.testing.expectEqual(uses, combat.progress.party.at(1).inventory.slots[0].?.uses);
            }
        }
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 68), cases);
}

test "Crow journey source dive reaches every party row and retains contact rollback" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    for (0..6) |target| for (0..4) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        combat.encounter = for (combat.content.encounters, 0..) |entry, index| {
            if (std.mem.eql(u8, entry.id, "area_a_4")) break index;
        } else return error.MissingCrowEncounter;
        combat.startEncounter();
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions = @splat(.defend);
        for (0..combat.partyCount()) |member| combat.characterMut(member).rune = null;
        combat.progress.party.at(target).inventory.slots = @splat(null);
        const hp: u16 = if (scenario == 3) 1 else 5000;
        combat.progress.party.at(target).hp = hp;
        combat.progress.party.at(target).max_hp = hp;
        if (scenario == 1) combat.protection[target] = 2;
        const enemy = combat.partyCount();
        combat.acted[enemy] = false;
        var values: [128]u15 = @splat(24);
        @memset(values[0 .. target + 1], 0);
        values[target + 1] = 99;
        values[target + 2] = if (scenario == 2) 99 else 0;
        var draws = battle.systems.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active != null and combat.active.?.counter_attack);
        try std.testing.expectEqual(target, combat.active.?.target);
        var saw_dive = false;
        var rollback = false;
        for (0..700) |_| {
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (scenario == 2 or rollback or playback.action == null or playback.action.?.stage != .approach or combat.unite_vm.actors[enemy].signals & 2 == 0) continue;
                const before = combat;
                const before_members = members;
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                try std.testing.expectEqualDeep(before_members, members);
                try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
                try std.testing.expectEqualDeep(before.active, combat.active);
                try std.testing.expectEqual(cursor, draws.cursor);
                draws.values = &values;
                rollback = true;
            };
            try combat.tickReplay(.{}, &draws);
            saw_dive = saw_dive or combat.unite_vm.actors[enemy].crow_dive != null;
            if (combat.phase != .resolving) break;
        }
        try std.testing.expect(saw_dive and combat.phase == .battle_menu and !combat.unite_vm.hasActors());
        try std.testing.expectEqual(scenario != 2, rollback);
        const damage: u16 = @intCast(battle.physicalDamage(combat.stats(enemy).attack, combat.stats(target).defense, 24, true));
        try std.testing.expectEqual(@as(u16, if (scenario == 0) hp - damage else if (scenario == 3) 0 else hp), combat.hp(target));
        try std.testing.expectEqual(target + @as(usize, if (scenario == 2) 3 else 4), draws.cursor);
    };
}

test "Melee live source selection hit miss protected KO and Buddha preserve contact rollback" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/parry_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/battle_parry_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/parry_spell_scene_library.json"));
    defer scenes.deinit();
    for (0..5) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        for (combat.actions[0..combat.partyCount()]) |*action| action.* = .defend;
        combat.progress.party.at(0).inventory.slots = @splat(null);
        combat.progress.party.at(0).max_hp = 5000;
        combat.progress.party.at(0).hp = 5000;
        if (scenario == 1) combat.protection[0] = 2;
        if (scenario == 2 or scenario == 3) {
            combat.progress.party.at(0).hp = 1;
            for (combat.progress.party.items()[1..]) |member| {
                member.hp = 0;
                member.status = .unconscious;
            }
        }
        if (scenario == 3) combat.progress.party.at(0).inventory.slots[0] = .{ .id = combat.rules.automatic_revival.?.id, .uses = 0 };
        const hp = combat.hp(0);
        const enemy = combat.partyCount();
        combat.acted[enemy] = false;
        var values: [128]u15 = @splat(12345);
        // Queued actor priority, source target scan, accuracy, contact variance.
        values[0] = 0;
        values[1] = 99;
        values[2] = if (scenario == 4) 99 else 0;
        values[3] = 24;
        var draws = battle.systems.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active != null and combat.active.?.counter_attack);
        try std.testing.expectEqual(@as(usize, 3), draws.cursor);
        try std.testing.expectEqual(hp, combat.hp(0));
        var rollback = false;
        var saw_white = false;
        var saw_revival = false;
        for (0..700) |_| {
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.action == null or rollback or playback.action.?.stage != .approach or combat.unite_vm.actors[enemy].signals & 2 == 0 or scenario == 4) continue;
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
                rollback = true;
            };
            try combat.tickReplay(.{}, &draws);
            if (combat.unite_vm.scripted_actors[0] != null) {
                const actor = combat.unite_vm.actors[0];
                if (actor.palette == .shared and actor.palette.shared == 0) saw_white = true;
            }
            if (combat.revivalAge(0) != null) saw_revival = true;
            if (scenario == 3) try std.testing.expect(combat.phase != .defeat);
            if (combat.phase != .resolving) break;
        }
        try std.testing.expectEqual(scenario != 4, rollback);
        try std.testing.expectEqual(scenario != 4, saw_white);
        try std.testing.expectEqual(scenario == 3, saw_revival);
        try std.testing.expect(!combat.unite_vm.hasActors() and !combat.hasPendingRevival());
        try std.testing.expectEqual(@as(usize, if (scenario == 4) 3 else 4), draws.cursor);
        if (scenario == 2) {
            try std.testing.expect(combat.phase == .defeat and combat.hp(0) == 0);
        } else {
            try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
            if (scenario == 1 or scenario == 4) try std.testing.expectEqual(hp, combat.hp(0));
            if (scenario == 0) try std.testing.expectEqual(@as(u16, @intCast(hp - battle.physicalDamage(combat.stats(enemy).attack, combat.stats(0).defense, 24, true))), combat.hp(0));
            if (scenario == 3) try std.testing.expectEqual(@as(u16, 2500), combat.hp(0));
        }
    }
}
