const std = @import("std");
const battle = @import("battle");
const counter = battle.counter;
const host = battle.actor_host;
const allocator = std.testing.allocator;
const field = @import("field");
const Sounds = @import("battle_counter_fixtures.zig").Sounds;

test "Counter batch rejects invalid capability pairs and missing cross-resource hurt animations" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const enemies = try allocator.dupe(counter.Enemy, packet.enemies);
    defer allocator.free(enemies);
    packet.enemies = enemies;
    enemies[0].counterable = !enemies[0].counterable;
    try std.testing.expectError(error.InvalidCounterBindings, packet.validate());
    enemies[0] = parsed.value.enemies[0];
    const resources = try allocator.dupe(host.Resource, packet.animations.resources);
    defer allocator.free(resources);
    packet.animations.resources = resources;
    for (resources) |*resource| if (std.mem.eql(u8, resource.id, "red_soldier_ant")) {
        resource.clips = resource.clips[0..1];
    };
    try std.testing.expectError(error.MissingActorAnimation, packet.validate());
}

test "Counter batch runs all 58 eligible defenders against both enemy resources through real signals" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    var cases: usize = 0;
    for (packet.enemies) |enemy| {
        if (!enemy.counterable) continue;
        for (packet.defenders) |defender| {
            var actors = [_]host.Actor{
                try host.Actor.init(packet.animations.find(defender.id).?, .{ 120 * 4096, 40 * 4096, 0 }),
                try host.Actor.init(packet.animations.find(enemy.id).?, .{ -160 * 4096, -20 * 4096, 0 }),
            };
            var children: [4]?host.Actor = @splat(null);
            var sounds = Sounds{};
            var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command } };
            var action = try counter.Action.begin(packet, &runtime, 1, 0);
            var contact: ?u16 = null;
            var returning: ?u16 = null;
            for (0..800) |tick| {
                try action.advance(packet, &runtime);
                if (action.stage == .contact) {
                    try std.testing.expect(contact == null);
                    try std.testing.expect(actors[0].signals & 2 != 0);
                    contact = @intCast(tick);
                    // The counter striker supplies the hurt descriptor, the enemy supplies its poses.
                    try action.acknowledgeContact(packet, &runtime);
                    try std.testing.expectEqual(@as(u16, 0), actors[0].signals);
                    try std.testing.expectEqual(@as(?u16, 0), actors[1].owner);
                    try std.testing.expect(std.mem.eql(u8, enemy.id, actors[1].resource.?.id));
                    try std.testing.expectEqual(@as(u16, 1), actors[1].animation);
                }
                if (action.returnReady(runtime)) {
                    try std.testing.expect(contact != null and returning == null);
                    returning = @intCast(tick);
                    try action.beginReturn(packet, &runtime);
                }
                for (0..actors.len) |actor| try runtime.stepActor(@intCast(actor));
                for (0..children.len) |child| if (children[child] != null) try runtime.stepActor(@intCast(actors.len + child));
                if (action.stage == .released) break;
            }
            if (action.stage != .released) std.debug.print("counter did not finish: {s} / {s}, stage={s}, signals={any}, highlights={any}\n", .{ defender.id, enemy.id, @tagName(action.stage), .{ actors[0].signals, actors[1].signals }, .{ actors[0].highlights, actors[1].highlights } });
            try std.testing.expectEqual(@as(usize, @intFromBool(contact != null)), 1);
            try std.testing.expect(returning.? > contact.?);
            try std.testing.expect(action.stage == .released);
            for (actors) |actor| {
                try std.testing.expect(actor.machine.?.halted and actor.highlights == 0);
                try std.testing.expectEqualDeep(actor.home_q12, actor.position_q12);
            }
            try std.testing.expect(sounds.count > 0);
            cases += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 116), cases);
}

test "Counter contact stays pending until HP commits and refuses early acknowledgement or return" {
    const parsed = try counter.load(allocator, @embedFile("fixtures/counter_actor_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    var actors = [_]host.Actor{ try host.Actor.init(packet.animations.find("hero").?, .{ 0, 0, 0 }), try host.Actor.init(packet.animations.find("red_soldier_ant").?, .{ -400000, 0, 0 }) };
    var children: [4]?host.Actor = @splat(null);
    var sounds = Sounds{};
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &sounds, .command = Sounds.command } };
    var action = try counter.Action.begin(packet, &runtime, 1, 0);
    try std.testing.expectError(error.CounterContactNotReady, action.acknowledgeContact(packet, &runtime));
    try std.testing.expectError(error.CounterReturnNotReady, action.beginReturn(packet, &runtime));
    for (0..400) |_| {
        try action.advance(packet, &runtime);
        if (action.stage == .contact) break;
        for (0..2) |actor| try runtime.stepActor(@intCast(actor));
    }
    try std.testing.expect(action.stage == .contact);
    const signal = actors[0].signals;
    for (0..3) |_| try action.advance(packet, &runtime);
    try std.testing.expectEqual(signal, actors[0].signals);
    try std.testing.expect(action.stage == .contact and actors[1].animation != 1);
    try action.acknowledgeContact(packet, &runtime);
    try std.testing.expect(action.stage == .hurt);
    try std.testing.expectError(error.CounterContactNotReady, action.acknowledgeContact(packet, &runtime));
}

test "Counter live ordinary miss commits one protected or lethal enemy result and preserves the defender queued turn" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const actors = try host.loadBundle(allocator, @embedFile("fixtures/battle_counter_library.json"));
    defer actors.deinit();
    const rebound = try host.loadBundle(allocator, @embedFile("fixtures/battle_counter_library.json"));
    defer rebound.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    var content = parsed.value;
    var encounter = content.encounters[0];
    encounter.enemies = &.{ "bonbon", "red_soldier_ant" };
    encounter.enemy_rows = &.{ .front, .front };
    encounter.source_slots = null;
    encounter.positions = &.{ .{ .x = -100, .y = 20, .z = 0 }, .{ .x = -140, .y = -20, .z = 0 } };
    content.encounters = @as(*const [1]battle.Encounter, &encounter);
    for (0..4) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content, items.value, &members, 17);
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.actions[0] = .defend;
        const attacker = combat.partyCount() + 1;
        combat.enemy_hp[1] = if (scenario >= 2) 1 else 5000;
        if (scenario == 3) combat.enemy_hp[0] = 0;
        combat.protection[attacker] = if (scenario == 1) 1 else 0;
        const enemy_hp = combat.enemy_hp[1];
        const defender_hp = combat.hp(0);
        var values: [512]u15 = @splat(12345);
        values[0] = 99;
        var draws = battle.systems.Draws{ .values = &values };
        combat.replay_draws = &draws;
        combat.beginAttack(attacker, 0, false, null);
        combat.replay_draws = null;
        try std.testing.expect(combat.active != null and combat.active.?.counter_attack);
        try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        var tested_rollback = false;
        var rebound_done = false;
        var observed_contact: ?u32 = null;
        var observed_knockout = false;
        var lethal_return_seen = false;
        var queued_turn_preserved = false;
        for (0..650) |_| {
            if (combat.unite_vm.counter_actions[1]) |playback| {
                if (!rebound_done and playback.action != null and playback.action.?.stage == .response) {
                    try combat.unite_vm.rebind(&rebound.value);
                    combat.unite_actors = &rebound.value;
                    rebound_done = true;
                }
                if (!tested_rollback and playback.action != null and playback.action.?.stage == .strike and combat.unite_vm.actors[0].signals & 2 != 0) {
                    const before = combat;
                    const cursor = draws.cursor;
                    draws.values = values[0..cursor];
                    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
                    try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
                    try std.testing.expectEqualDeep(before.enemy_hp, combat.enemy_hp);
                    try std.testing.expectEqualDeep(before.active, combat.active);
                    try std.testing.expectEqualDeep(before.actor_camera, combat.actor_camera);
                    try std.testing.expectEqual(before.camera_ticks, combat.camera_ticks);
                    try std.testing.expectEqual(cursor, draws.cursor);
                    draws.values = &values;
                    tested_rollback = true;
                }
            }
            try combat.tickReplay(.{}, &draws);
            if (combat.unite_vm.counter_actions[1]) |playback| {
                if (playback.contact_at) |at| {
                    if (observed_contact) |prior| try std.testing.expectEqual(prior, at) else observed_contact = at;
                    const expected = battle.physicalDamage(combat.stats(0).attack, combat.stats(attacker).defense, values[1], false);
                    try std.testing.expectEqual(if (scenario == 1) @as(u32, 0) else expected, playback.amount);
                    try std.testing.expectEqual(@as(u16, @intCast(@as(u32, enemy_hp) -| playback.amount)), combat.enemy_hp[1]);
                    if (!playback.controller_done) {
                        try std.testing.expectEqual(@as(usize, 2), draws.cursor);
                        try std.testing.expect(!combat.acted[0]);
                        try std.testing.expect(combat.actions[0] != null and combat.actions[0].? == .defend);
                        queued_turn_preserved = true;
                    }
                }
                if (playback.knockout_at != null) {
                    observed_knockout = true;
                    const reaction = combat.spellReaction(attacker).?;
                    const age = combat.camera_ticks - playback.knockout_at.?;
                    try std.testing.expectEqual(age < 92, reaction.visible);
                    try std.testing.expect(combat.unite_vm.actors[attacker].machine.?.halted);
                    try std.testing.expectEqual(@as(u8, 0), combat.unite_vm.actors[attacker].highlights);
                    try std.testing.expectEqualDeep(combat.unite_vm.actors[attacker].home_q12, combat.unite_vm.actors[attacker].position_q12);
                    if (scenario == 3) try std.testing.expect(combat.phase == .resolving);
                } else if (scenario >= 2 and playback.controller_done) {
                    try std.testing.expect(playback.action.?.stage == .returning);
                    try std.testing.expect(combat.unite_vm.actors[attacker].highlights != 0);
                    try std.testing.expect(combat.uniteVmPose(attacker) != null);
                    lethal_return_seen = true;
                }
            }
            try std.testing.expectEqual(defender_hp, combat.hp(0));
            if (!combat.unite_vm.hasActors()) break;
        }
        try std.testing.expect(tested_rollback and rebound_done and observed_contact != null and queued_turn_preserved);
        try std.testing.expectEqual(scenario >= 2, observed_knockout);
        try std.testing.expectEqual(scenario >= 2, lethal_return_seen);
        try std.testing.expect(!combat.unite_vm.hasActors());
        // After the counter releases, ordinary scheduling draws priority for the queued Defend.
        try std.testing.expectEqual(@as(usize, if (scenario == 3) 2 else 3), draws.cursor);
        if (scenario == 3) {
            try combat.tickReplay(.{}, &draws);
            try std.testing.expect(combat.phase == .victory);
        }
    }
}

test "Counter live eligibility preserves source slot weapon Defend rune and random draw ordering" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const actors = try host.loadBundle(allocator, @embedFile("fixtures/battle_counter_library.json"));
    defer actors.deinit();
    var content = parsed.value;
    var encounter = content.encounters[0];
    var enemy_ids = [_][]const u8{ "red_soldier_ant", "red_soldier_ant" };
    encounter.enemies = &enemy_ids;
    encounter.enemy_rows = &.{ .front, .front };
    encounter.source_slots = null;
    encounter.positions = &.{ .{ .x = -100, .y = 20, .z = 0 }, .{ .x = -140, .y = -20, .z = 0 } };
    content.encounters = @as(*const [1]battle.Encounter, &encounter);
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    for (0..8) |scenario| {
        profiles[0].weapon_range = .medium;
        enemy_ids[1] = "red_soldier_ant";
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content, items.value, &members, 17);
        try combat.attachUniteActors(&actors.value);
        combat.actions[0] = if (scenario == 0 or scenario == 5 or scenario == 6 or scenario == 7) .defend else .{ .attack = 0 };
        if (scenario == 3 or scenario == 4) combat.characterMut(0).rune = for (content.systems.?.runes, 0..) |rune, index| {
            if (std.mem.eql(u8, rune.id, "counter")) break index;
        } else return error.MissingCounterRune;
        if (scenario == 4) profiles[0].weapon_range = .long;
        if (scenario == 6) enemy_ids[1] = "bonbon";
        if (scenario == 7) profiles[0].weapon_range = null;
        const values = [_]u15{if (scenario == 2) 1 else 0};
        var draws = battle.systems.Draws{ .values = &values };
        combat.replay_draws = &draws;
        const attacker = combat.partyCount() + @as(usize, if (scenario == 5) 0 else 1);
        if (scenario == 7) {
            try std.testing.expectError(error.MissingCounterWeaponRange, combat.counterAvailable(attacker, 0));
        } else {
            try std.testing.expectEqual(scenario == 0 or scenario == 2 or scenario == 3, try combat.counterAvailable(attacker, 0));
        }
        try std.testing.expectEqual(@as(usize, if (scenario == 1 or scenario == 2) 1 else 0), draws.cursor);
    }
}

test "Counter live starts through ordinary journey enemy selection and finishes the queued round" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const actors = try host.loadBundle(allocator, @embedFile("fixtures/battle_counter_library.json"));
    defer actors.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    var content = parsed.value;
    var encounter = content.encounters[0];
    encounter.enemies = &.{ "bonbon", "red_soldier_ant" };
    encounter.enemy_rows = &.{ .front, .front };
    encounter.source_slots = null;
    encounter.positions = &.{ .{ .x = -100, .y = 20, .z = 0 }, .{ .x = -140, .y = -20, .z = 0 } };
    content.encounters = @as(*const [1]battle.Encounter, &encounter);
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    try combat.attachUniteActors(&actors.value);
    try combat.attachSpellScenes(&scenes.value);
    combat.phase = .resolving;
    combat.acted = @splat(true);
    const attacker = combat.partyCount() + 1;
    combat.acted[attacker] = false;
    for (combat.actions[0..combat.partyCount()]) |*action| action.* = .defend;
    combat.actions[0] = .{ .attack = 0 };
    combat.enemy_hp[1] = 5000;
    const hp = combat.hp(0);
    var values: [128]u15 = @splat(12345);
    // Priority, target, ordinary-vs-double attack, accuracy, availability, contact variance.
    values[0] = 0;
    values[1] = 99;
    values[2] = 0;
    values[3] = 99;
    values[4] = 1;
    var draws = battle.systems.Draws{ .values = &values };
    const before = combat;
    draws.values = values[0..4];
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
    try std.testing.expectEqualDeep(before.acted, combat.acted);
    try std.testing.expectEqualDeep(before.active, combat.active);
    try std.testing.expectEqualDeep(before.actions, combat.actions);
    try std.testing.expectEqual(before.camera_ticks, combat.camera_ticks);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    draws.values = &values;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.active != null and combat.active.?.counter_attack);
    try std.testing.expectEqual(@as(usize, 5), draws.cursor);
    var advanced: u16 = 0;
    while (combat.phase == .resolving and advanced < 500) : (advanced += 1) try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
    try std.testing.expect(!combat.unite_vm.hasActors());
    try std.testing.expectEqual(hp, combat.hp(0));
    try std.testing.expect(combat.enemy_hp[1] < 5000);
    try std.testing.expectEqual(@as(usize, 6), draws.cursor);
}

test "Counter and physical rune simultaneous callbacks consume variance in actor order" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const actors = try host.loadBundle(allocator, @embedFile("fixtures/battle_counter_library.json"));
    defer actors.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    var content = parsed.value;
    var encounter = content.encounters[0];
    encounter.enemies = &.{ "bonbon", "red_soldier_ant" };
    encounter.enemy_rows = &.{ .front, .front };
    encounter.source_slots = null;
    encounter.positions = &.{ .{ .x = -100, .y = 20, .z = 0 }, .{ .x = -140, .y = -20, .z = 0 } };
    content.encounters = @as(*const [1]battle.Encounter, &encounter);
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    try combat.attachUniteActors(&actors.value);
    try combat.attachSpellScenes(&scenes.value);
    combat.enemy_hp = @splat(5000);
    const recipient = combat.partyCount();
    const attacker = recipient + 1;
    combat.characterMut(2).rune = for (content.systems.?.runes, 0..) |rune, index| {
        if (std.mem.eql(u8, rune.id, "boar")) break index;
    } else return error.MissingRune;
    try combat.beginSourcePhysicalRune(2, recipient);
    combat.camera_ticks = 1;
    combat.advancePhysicalRunes();
    try combat.beginCounter(attacker, 0);
    combat.camera_ticks = 2;
    combat.advancePhysicalRunes();
    // A retained frame with both source callbacks ready: counter striker0 precedes recipient6.
    combat.unite_vm.physical_actions[2].?.action.?.stage = .returning;
    combat.unite_vm.physical_actions[2].?.action.?.damage_pending = true;
    combat.unite_vm.physical_actions[2].?.action.?.recipient_started = true;
    combat.unite_vm.actors[recipient].signals |= 2;
    combat.unite_vm.counter_actions[1].?.action.?.stage = .strike;
    combat.unite_vm.actors[0].signals |= 2;
    const values = [_]u15{ 0, 24 };
    var draws = battle.systems.Draws{ .values = &values };
    combat.phase = .resolving;
    const before = combat;
    draws.values = values[0..1];
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &draws));
    try std.testing.expectEqualDeep(before.unite_vm, combat.unite_vm);
    try std.testing.expectEqualDeep(before.enemy_hp, combat.enemy_hp);
    try std.testing.expectEqualDeep(before.actor_camera, combat.actor_camera);
    try std.testing.expectEqual(before.camera_ticks, combat.camera_ticks);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    draws.values = &values;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(!combat.replay_exhausted and combat.replay_unsupported == null);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    const counter_amount = battle.physicalDamage(combat.stats(0).attack, combat.stats(attacker).defense, values[0], false);
    const rune_amount = battle.physicalDamage(combat.stats(2).attack, combat.stats(recipient).defense, values[1], false) * 2;
    try std.testing.expectEqual(counter_amount, combat.unite_vm.counter_actions[1].?.amount);
    try std.testing.expectEqual(rune_amount, combat.unite_vm.physical_actions[2].?.amount);
    try std.testing.expectEqual(@as(u16, @intCast(5000 - counter_amount)), combat.enemy_hp[1]);
    try std.testing.expectEqual(@as(u16, @intCast(5000 - rune_amount)), combat.enemy_hp[0]);
}
