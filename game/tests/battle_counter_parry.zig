const std = @import("std");
const battle = @import("battle");
const counter = battle.counter;
const host = battle.actor_host;
const allocator = std.testing.allocator;
const field = @import("field");
const Sounds = @import("battle_counter_fixtures.zig").Sounds;

test "Parry bundles preserve legacy counter identities and require the new role bindings" {
    const old = try host.loadBundle(allocator, @embedFile("fixtures/battle_counter_library.json"));
    defer old.deinit();
    const serialized = try std.json.Stringify.valueAlloc(allocator, old.value, .{});
    defer allocator.free(serialized);
    try std.testing.expect(std.mem.indexOf(u8, serialized, "\"parries\"") == null);
    try std.testing.expect(std.mem.indexOf(u8, serialized, "\"melee\"") == null);
    try std.testing.expectEqualStrings("suikoden-counter-actors/1", old.value.counterPacket().?.schema);
    const current = try host.loadBundle(allocator, @embedFile("fixtures/battle_parry_library.json"));
    defer current.deinit();
    try std.testing.expectEqualStrings("suikoden-counter-actors/3", current.value.counterPacket().?.schema);
    var invalid = current.value;
    invalid.counter.?.parries = null;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    invalid = current.value;
    invalid.schema = "suikoden-unite-actors/12";
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    invalid = current.value;
    invalid.counter.?.melee = null;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
}

test "Parry completes a queued party turn and Kobold counters through its own selected enemy policy" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/parry_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = try host.loadBundle(allocator, @embedFile("fixtures/battle_parry_library.json"));
    defer bundle.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/parry_spell_scene_library.json"));
    defer scenes.deinit();
    for (0..2) |scenario| {
        var content = parsed.value;
        var encounter = content.encounters[0];
        if (scenario == 1) {
            encounter.enemies = &.{ "bonbon", "kobold_type_1" };
            encounter.positions = &.{ .{ .x = -100, .y = 20, .z = 0 }, .{ .x = -140, .y = -20, .z = 0 } };
            encounter.enemy_rows = &.{ .front, .front };
            content.encounters = @as(*const [1]battle.Encounter, &encounter);
        }
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content, items.value, &members, 17);
        try combat.attachUniteActors(&bundle.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.progress.party.at(0).max_hp = 5000;
        combat.progress.party.at(0).hp = 5000;
        combat.enemy_hp = @splat(5000);
        for (combat.actions[0..combat.partyCount()]) |*action| action.* = .defend;
        combat.acted[if (scenario == 0) 0 else combat.partyCount() + 1] = false;
        if (scenario == 0) combat.actions[0] = .{ .attack = 0 };
        var values: [128]u15 = @splat(12345);
        values[0] = 0; // Priority.
        values[1] = 99; // Party accuracy, or enemy target scan.
        values[2] = if (scenario == 0) 24 else 99; // Parry contact, or enemy accuracy.
        values[3] = 24; // Counter contact; Defend needs no availability draw.
        var draws = battle.systems.Draws{ .values = &values };
        var saw_reaction = false;
        for (0..700) |_| {
            combat.tickReplay(.{}, &draws) catch |err| {
                std.debug.print("queued reaction scenario={d} tick={d} draws={d} active={any}\n", .{ scenario, combat.camera_ticks, draws.cursor, combat.active });
                return err;
            };
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                try std.testing.expectEqual(if (scenario == 0) counter.Kind.parry else counter.Kind.counter, playback.kind);
                saw_reaction = true;
            };
            if (combat.phase != .resolving) break;
        }
        try std.testing.expect(saw_reaction and combat.phase == .battle_menu and combat.round == 2);
        try std.testing.expect(!combat.unite_vm.hasActors());
        try std.testing.expectEqual(@as(usize, if (scenario == 0) 3 else 4), draws.cursor);
        if (scenario == 0) try std.testing.expect(combat.hp(0) < 5000) else {
            try std.testing.expectEqual(@as(u16, 5000), combat.hp(0));
            try std.testing.expect(combat.enemy_hp[1] < 5000);
        }
    }
}

test "Parry source programs complete for all 58 melee attackers through the shared callback chain" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    const parries = packet.parries.?;
    var cases: usize = 0;
    for (parries.attackers) |attacker| for (parries.defenders) |defender| {
        var actors = [_]host.Actor{
            try host.Actor.init(packet.animations.find(attacker.id).?, .{ 120 * 4096, 40 * 4096, 0 }),
            try host.Actor.init(packet.animations.find(defender.id).?, .{ -160 * 4096, -20 * 4096, 0 }),
        };
        var children: [4]?host.Actor = @splat(null);
        var sounds = Sounds{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command } };
        var action = try counter.Action.beginFor(packet, &runtime, 0, 1, .parry);
        var contact: ?usize = null;
        var returning: ?usize = null;
        for (0..1000) |tick| {
            for (0..2) |actor| {
                const owner = action.callbackActor() orelse continue;
                if (owner != actor) continue;
                try action.advance(packet, &runtime);
                if (action.stage == .contact) {
                    try std.testing.expect(contact == null);
                    contact = tick;
                    try action.acknowledgeContact(packet, &runtime);
                    try std.testing.expectEqual(@as(u16, 1), actors[0].animation);
                    try std.testing.expectEqual(@as(u16, 0), actors[0].signals & 4);
                    try std.testing.expectEqual(@as(?u16, 1), actors[0].owner);
                }
                if (action.returnReady(runtime)) {
                    try std.testing.expect(contact != null and returning == null);
                    returning = tick;
                    try action.beginReturn(packet, &runtime);
                }
            }
            if (action.stage == .returning) try action.advance(packet, &runtime);
            for (0..2) |actor| try runtime.stepActor(@intCast(actor));
            for (0..children.len) |child| if (children[child] != null) try runtime.stepActor(@intCast(actors.len + child));
            if (action.stage == .released) break;
        }
        if (action.stage != .released) std.debug.print("parry did not finish: {s}, stage={s}\n", .{ attacker.id, @tagName(action.stage) });
        try std.testing.expect(contact != null and returning.? > contact.?);
        try std.testing.expect(action.stage == .released);
        for (actors) |actor| {
            try std.testing.expect(actor.machine.?.halted and actor.highlights == 0);
            try std.testing.expectEqualDeep(actor.home_q12, actor.position_q12);
        }
        cases += 1;
    };
    try std.testing.expectEqual(@as(usize, 58), cases);
}

test "Parry live party hurt protection KO Buddha and Double-Beat preserve source ownership and rollback" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/parry_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const actors = try host.loadBundle(allocator, @embedFile("fixtures/battle_parry_library.json"));
    defer actors.deinit();
    const rebound = try host.loadBundle(allocator, @embedFile("fixtures/battle_parry_library.json"));
    defer rebound.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/parry_spell_scene_library.json"));
    defer scenes.deinit();
    for (0..6) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(parsed.value, items.value, &members, 17);
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.actions[0] = .{ .attack = 0 };
        const target = combat.partyCount();
        const initial_enemy_hp = combat.hp(target);
        // Diagnostic HP lets the same source actors cover surviving and lethal counter strikes.
        if (scenario == 0 or scenario >= 4) {
            combat.progress.party.at(0).max_hp = 5000;
            combat.progress.party.at(0).hp = 5000;
        }
        if (scenario == 1) combat.protection[0] = 2;
        combat.progress.party.at(0).inventory.slots = @splat(null);
        if (scenario == 2 or scenario == 3) {
            combat.progress.party.at(0).hp = 1;
            for (combat.progress.party.items()[1..]) |member| {
                member.hp = 0;
                member.status = .unconscious;
            }
        }
        if (scenario == 3) combat.progress.party.at(0).inventory.slots[0] = .{ .id = combat.rules.automatic_revival.?.id, .uses = 0 };
        if (scenario >= 4) combat.characterMut(0).rune = for (combat.content.systems.?.runes, 0..) |rune, index| {
            if (std.mem.eql(u8, rune.id, "double-beat")) break index;
        } else return error.MissingRune;
        const hp = combat.hp(0);
        const charges = combat.progress.party.at(0).rune_charges;
        var values: [128]u15 = @splat(12345);
        values[0] = 99;
        values[1] = 24;
        values[2] = if (scenario == 4) 99 else 0;
        values[3] = if (scenario == 4) 0 else 99;
        values[4] = 0;
        var draws = battle.systems.Draws{ .values = &values };
        combat.replay_draws = &draws;
        combat.beginAttack(0, 0, false, null);
        combat.replay_draws = null;
        try std.testing.expect(combat.active != null and combat.active.?.counter_attack);
        try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        var contact_rollback = false;
        var repeat_rollback = false;
        var rebound_done = false;
        var saw_white = false;
        var saw_pending_ko = false;
        var saw_revival = false;
        var saw_followup_origin = false;
        var expected_followup_origin: ?battle.Position = null;
        var contacts: usize = 0;
        var last_contact: ?u32 = null;
        for (0..1100) |_| {
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.kind != .parry or playback.action == null) continue;
                if (!rebound_done and playback.action.?.stage == .response) {
                    try combat.unite_vm.rebind(&rebound.value);
                    combat.unite_actors = &rebound.value;
                    rebound_done = true;
                }
                const contact_pending = !contact_rollback and playback.action.?.stage == .strike and combat.unite_vm.actors[target].signals & 2 != 0;
                const repeat_pending = scenario >= 4 and !repeat_rollback and combat.double_beat_pending[0] and playback.action.?.stage == .hurt and combat.unite_vm.actors[0].signals & 4 != 0 and !combat.coordinatorLocked(target);
                if (contact_pending or repeat_pending) {
                    if (repeat_pending) {
                        const position = combat.unite_vm.actors[0].position_q12;
                        expected_followup_origin = .{ .x = @as(f32, @floatFromInt(position[0])) / 4096, .y = @as(f32, @floatFromInt(position[1])) / 4096, .z = @as(f32, @floatFromInt(position[2])) / 4096 };
                    }
                    const before = combat;
                    const before_member = combat.progress.party.at(0).*;
                    const cursor = draws.cursor;
                    draws.values = values[0..cursor];
                    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                    try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
                    try std.testing.expectEqualDeep(before.active, combat.active);
                    try std.testing.expectEqualDeep(before.actor_camera, combat.actor_camera);
                    try std.testing.expectEqualDeep(before.double_beat_pending, combat.double_beat_pending);
                    try std.testing.expectEqualDeep(before_member, combat.progress.party.at(0).*);
                    try std.testing.expectEqual(before.camera_ticks, combat.camera_ticks);
                    try std.testing.expectEqual(cursor, draws.cursor);
                    draws.values = &values;
                    if (contact_pending) contact_rollback = true else repeat_rollback = true;
                }
            };
            combat.tickReplay(.{}, &draws) catch |err| {
                std.debug.print("Parry scenario={d} tick={d} phase={s} active={any} counter={any}\n", .{ scenario, combat.camera_ticks, @tagName(combat.phase), combat.active, combat.unite_vm.counter_actions });
                return err;
            };
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |playback| {
                if (playback.kind != .parry) continue;
                if (playback.contact_at) |at| if (last_contact == null or last_contact.? != at) {
                    last_contact = at;
                    contacts += 1;
                };
            };
            if (combat.unite_vm.scripted_actors[0] != null) {
                const actor = combat.unite_vm.actors[0];
                if (actor.palette == .shared and actor.palette.shared == 0) {
                    try std.testing.expectEqualDeep(combat.content.uniteWhiteGraphic("hero", actor.currentFrame().pose).?, combat.uniteVmPose(0).?);
                    saw_white = true;
                }
            }
            if (combat.hp(0) == 0 and combat.knockout_pending[0]) {
                saw_pending_ko = true;
                try std.testing.expect(combat.progress.party.at(0).status == .unconscious);
            }
            if (combat.revivalAge(0) != null) saw_revival = true;
            if (scenario == 3) try std.testing.expect(combat.phase != .defeat);
            if (combat.active) |effect| if (effect.motion_origin) |origin| {
                try std.testing.expectEqualDeep(expected_followup_origin.?, origin);
                saw_followup_origin = true;
            };
            if (combat.active == null and !combat.unite_vm.hasActors() and !combat.hasPendingRevival()) break;
        }
        try std.testing.expect(contact_rollback and rebound_done and saw_white);
        if (contacts != @as(usize, if (scenario == 4) 2 else 1)) std.debug.print("Parry terminal scenario={d} contacts={d} draws={d} phase={s} active={any} actors={any}\n", .{ scenario, contacts, draws.cursor, @tagName(combat.phase), combat.active, combat.unite_vm.counter_actions });
        try std.testing.expectEqual(@as(usize, if (scenario == 4) 2 else 1), contacts);
        try std.testing.expectEqual(scenario >= 4, repeat_rollback);
        try std.testing.expectEqual(scenario == 5, saw_followup_origin);
        try std.testing.expectEqual(scenario == 2 or scenario == 3, saw_pending_ko);
        try std.testing.expectEqual(scenario == 3, saw_revival);
        try std.testing.expect(!combat.unite_vm.hasActors() and combat.active == null and !combat.hasPendingRevival());
        try std.testing.expectEqualDeep(charges, combat.progress.party.at(0).rune_charges);
        try std.testing.expectEqual(@as(usize, if (scenario == 4) 4 else if (scenario == 5) 5 else 2), draws.cursor);
        if (scenario == 1) try std.testing.expectEqual(hp, combat.hp(0));
        if (scenario == 2) {
            try std.testing.expectEqual(@as(u16, 0), combat.hp(0));
            try combat.tickReplay(.{}, &draws);
            try std.testing.expect(combat.phase == .defeat);
        }
        if (scenario == 3) {
            try std.testing.expectEqual(@as(u16, 50), combat.hp(0));
            try std.testing.expectEqual(@as(usize, 0), combat.progress.party.at(0).inventory.count());
        }
        if (scenario < 4) try std.testing.expectEqual(initial_enemy_hp, combat.hp(target));
        if (scenario >= 4) try std.testing.expect(!combat.double_beat_pending[0]);
    }
}

test "Parry and physical rune simultaneous contacts restore party HP after a later exhausted draw" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/parry_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const actors = try host.loadBundle(allocator, @embedFile("fixtures/battle_parry_library.json"));
    defer actors.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/parry_spell_scene_library.json"));
    defer scenes.deinit();
    var content = parsed.value;
    var encounter = content.encounters[0];
    encounter.enemies = &.{ "kobold_type_1", "bonbon" };
    encounter.enemy_rows = &.{ .front, .front };
    encounter.source_slots = null;
    encounter.positions = &.{ .{ .x = -100, .y = 20, .z = 0 }, .{ .x = -140, .y = -20, .z = 0 } };
    content.encounters = @as(*const [1]battle.Encounter, &encounter);
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    try combat.attachUniteActors(&actors.value);
    try combat.attachSpellScenes(&scenes.value);
    combat.enemy_hp = @splat(5000);
    combat.progress.party.at(0).max_hp = 5000;
    combat.progress.party.at(0).hp = 5000;
    const attacker = combat.partyCount();
    const recipient = attacker + 1;
    combat.characterMut(2).rune = for (content.systems.?.runes, 0..) |rune, index| {
        if (std.mem.eql(u8, rune.id, "boar")) break index;
    } else return error.MissingRune;
    try combat.beginSourcePhysicalRune(2, recipient);
    combat.camera_ticks = 1;
    combat.advancePhysicalRunes();
    try combat.beginParry(0, attacker);
    combat.camera_ticks = 2;
    combat.advancePhysicalRunes();
    // A retained frame with both callbacks ready: Parry striker6 precedes physical recipient7.
    combat.unite_vm.physical_actions[2].?.action.?.stage = .returning;
    combat.unite_vm.physical_actions[2].?.action.?.damage_pending = true;
    combat.unite_vm.physical_actions[2].?.action.?.recipient_started = true;
    combat.unite_vm.actors[recipient].signals |= 2;
    combat.unite_vm.counter_actions[0].?.action.?.stage = .strike;
    combat.unite_vm.actors[attacker].signals |= 2;
    const values = [_]u15{ 0, 24 };
    var draws = battle.systems.Draws{ .values = &values };
    combat.phase = .resolving;
    const before = combat;
    const before_member = combat.progress.party.at(0).*;
    draws.values = values[0..1];
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
    try std.testing.expectEqualDeep(before.enemy_hp, combat.enemy_hp);
    try std.testing.expectEqualDeep(before_member, combat.progress.party.at(0).*);
    try std.testing.expectEqualDeep(before.knockout_pending, combat.knockout_pending);
    try std.testing.expectEqualDeep(before.actor_camera, combat.actor_camera);
    try std.testing.expectEqual(before.camera_ticks, combat.camera_ticks);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    draws.values = &values;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(!combat.replay_exhausted and combat.replay_unsupported == null);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    const counter_amount = battle.physicalDamage(combat.stats(attacker).attack, combat.stats(0).defense, values[0], false);
    const rune_amount = battle.physicalDamage(combat.stats(2).attack, combat.stats(recipient).defense, values[1], false) * 2;
    try std.testing.expectEqual(counter_amount, combat.unite_vm.counter_actions[0].?.amount);
    try std.testing.expectEqual(rune_amount, combat.unite_vm.physical_actions[2].?.amount);
    try std.testing.expectEqual(@as(u16, @intCast(5000 - counter_amount)), combat.hp(0));
    try std.testing.expectEqual(@as(u16, @intCast(5000 - rune_amount)), combat.enemy_hp[1]);
}
