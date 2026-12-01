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

test "Warriors owners play the orbit reaction and source damage clock" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/warriors_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/warriors_actor_library.json"));
    defer library.deinit();
    const journey_content = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer journey_content.deinit();
    const journey_library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer journey_library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const SceneFixture = struct { scene: battle.spell_scene.Spell, reaction: battle.spell_scene.UniteReaction };
    const fixture = try std.json.parseFromSlice(SceneFixture, allocator, @embedFile("fixtures/unite_warriors_scene.json"), .{});
    defer fixture.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const packet = try scene_fixtures.withArt(effects, .{ .spell = fixture.value.scene, .reaction = fixture.value.reaction });
    try library.value.validate();
    try packet.validate(4096, 4096);
    const bindings = try allocator.dupe(battle.actor_host.UniteBinding, library.value.unites);
    defer allocator.free(bindings);
    var invalid = library.value;
    invalid.unites = bindings;
    invalid.schema = "suikoden-unite-actors/25";
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    invalid.schema = library.value.schema;
    const original = bindings[15];
    bindings[15].controller.?.orbit.?.divisor = 0;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[15] = original;
    bindings[15].controller.?.orbit.?.anchor_member = 2;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[15] = original;
    bindings[15].controller.?.recipient_at = 0;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[15] = original;
    for (0..8) |case| {
        const owner = case % 2;
        const protected = case % 4 >= 2;
        var view = if (case < 4) content.value else journey_content.value;
        view.initial_party = content.value.initial_party;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(if (case < 4) &library.value else &journey_library.value);
        try combat.attachSpellScenes(&packet);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 15;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        combat.action_ticks = 100;
        const target = combat.partyCount();
        if (protected) combat.protection[target] = 1;
        const hp = combat.enemy_hp[0];
        var tape = Tape{};
        var draws = tape.init();
        if (case == 0) {
            var refused = combat;
            var missing = packet;
            missing.unite_reactions = effects.value.unite_reactions;
            refused.spell_scenes = &missing;
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        }
        var saw: u8 = 0;
        var previous_x: ?i32 = null;
        var velocity: ?i32 = null;
        for (0..600) |_| {
            const previous_hix = combat.unite_vm.actors[1].position_q12;
            const previous_target = combat.uniteReactionOriginQ12(target);
            const previous_elapsed = if (combat.active) |effect| if (effect.scene) |scene| scene.elapsed else 0 else 0;
            if (case == 0 and previous_elapsed == 64) {
                // A scene can advance independently once its actors return.
                var tail = combat;
                tail.unite_vm.members = @splat(null);
                tail.unite_vm.auxiliary = @splat(null);
                try std.testing.expect(!tail.unite_vm.hasActors());
                tail.camera_ticks +%= 1;
                tail.advanceUniteActors();
                try std.testing.expectEqual(@as(u16, 65), tail.active.?.scene.?.elapsed);
                try std.testing.expectEqualSlices(battle.unite_playback.Sound, &.{.{ .actor = @intCast(owner), .id = 0x524 }}, tail.unite_vm.takeSounds());
                tail.advanceUniteActors();
                try std.testing.expectEqual(@as(usize, 0), tail.unite_vm.takeSounds().len);
            }
            try combat.tickReplay(.{}, &draws);
            if (previous_elapsed == 127 and combat.active == null) {
                if (protected) try std.testing.expectEqual(hp, combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < hp);
                saw |= 8;
            }
            if (combat.unite_scene) |scene| if (scene.started_at != null and combat.active != null) {
                const elapsed = combat.active.?.scene.?.elapsed;
                if (elapsed == 1) {
                    try std.testing.expectEqualDeep([3]i32{ previous_hix[0], previous_hix[1], previous_hix[2] - 60 * 4096 }, scene.orbit_origin_q12);
                    saw |= 1;
                }
                if (elapsed == 64) previous_x = scene.orbit_origin_q12[0];
                if (elapsed == 65) {
                    velocity = @divTrunc(previous_target[0] - previous_x.?, 16);
                    try std.testing.expectEqual(previous_x.? + velocity.?, scene.orbit_origin_q12[0]);
                    try std.testing.expectEqual(@as(i32, -60 * 4096), scene.orbit_origin_q12[2]);
                    saw |= 2;
                }
                if (elapsed >= 65 and elapsed <= 96) {
                    const orbit = library.value.find(15).?.controller.?.orbit.?;
                    const age = elapsed - 65;
                    try std.testing.expectEqual(previous_x.? + velocity.? * (@as(i32, age) + 1), scene.orbit_origin_q12[0]);
                    try std.testing.expectEqual(orbit.base_z_q12 + orbit.heights_q12[age], scene.orbit_origin_q12[2]);
                }
                if (elapsed == 81) {
                    try std.testing.expectEqual(@as(i32, 40 * 4096 - 60 * 4096), scene.orbit_origin_q12[2]);
                    try std.testing.expect(combat.unite_reactions[target] != null);
                    try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[target].?.variant);
                    saw |= 4;
                }
                if (elapsed < 128) try std.testing.expectEqual(hp, combat.enemy_hp[0]);
                if (elapsed == 128) {
                    if (protected) try std.testing.expectEqual(hp, combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < hp);
                    saw |= 8;
                }
                for ([_]struct { elapsed: u16, sound: u16, bit: u8 }{
                    .{ .elapsed = 1, .sound = 0x81f, .bit = 16 },
                    .{ .elapsed = 65, .sound = 0x524, .bit = 32 },
                    .{ .elapsed = 81, .sound = 0x521, .bit = 64 },
                }) |event| if (elapsed == event.elapsed) {
                    const found = for (combat.unite_vm.sounds[0..combat.unite_vm.sound_count]) |sound| {
                        if (sound.id == event.sound) break true;
                    } else false;
                    try std.testing.expect(found);
                    try std.testing.expectEqual(event.sound, combat.unite_vm.sounds[0].id);
                    saw |= event.bit;
                };
            };
            if (combat.uniteBoundaryFor(owner) == null) break;
        }
        try std.testing.expectEqual(@as(u8, 127), saw);
        try std.testing.expect(combat.uniteBoundaryFor(owner) == null);
    }
}

test "Couple owners play the source handoff palette cycle and target impact" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/couple_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/couple_actor_library.json"));
    defer library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const packet = try scene_fixtures.withArt(effects, .{ .schema = "suikoden-spell-scenes/48", .impact = scene_fixtures.couple_impact });
    for (0..2) |owner| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content.value, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&packet);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 16;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        combat.action_ticks = 100;
        var tape = Tape{};
        var draws = tape.init();
        const hp = combat.enemy_hp[0];
        if (owner == 0) {
            var refused = combat;
            var graphics: [64]battle.UniteGraphic = undefined;
            @memcpy(graphics[0..content.value.unite_graphics.len], content.value.unite_graphics);
            var poses: [256]battle.UniteGraphicPose = undefined;
            for (graphics[0..content.value.unite_graphics.len]) |*graphic| if (std.mem.eql(u8, graphic.id, "lepant")) {
                @memcpy(poses[0..graphic.poses.len], graphic.poses);
                for (poses[0..graphic.poses.len]) |*pose| pose.flash = null;
                graphic.poses = poses[0..graphic.poses.len];
            };
            refused.content.unite_graphics = graphics[0..content.value.unite_graphics.len];
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
            var missing_packet = packet;
            missing_packet.unite_impacts = effects.value.unite_impacts;
            refused = combat;
            refused.spell_scenes = &missing_packet;
            refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        }
        var saw_transition = false;
        var saw_flash = false;
        var saw_impact = false;
        var frames_seen: u8 = 0;
        var origin: ?[3]i32 = null;
        for (0..400) |_| {
            try combat.tickReplay(.{}, &draws);
            if (combat.unite_vm.members[1]) |member| {
                if (std.mem.eql(u8, library.value.programs.programs[member.program].id, "lepant/unite_10")) saw_transition = true;
                const palette = combat.unite_vm.actors[1].palette;
                if (palette == .shared and palette.shared >= 1 and palette.shared <= 3) {
                    const pose = combat.unite_vm.pose(1).?;
                    try std.testing.expectEqualDeep(content.value.uniteFlashGraphic("lepant", pose, palette.shared).?, combat.uniteVmPose(1).?);
                    saw_flash = true;
                }
            }
            if (combat.active) |effect| if (effect.unite_impact_effect) |impact| {
                if (origin) |expected| try std.testing.expectEqualDeep(expected, impact.origin_q12) else origin = impact.origin_q12;
                if (impact.started_at != null) {
                    try std.testing.expect(combat.enemy_hp[0] < hp);
                    const age = combat.camera_ticks - impact.started_at.?;
                    const expected: u16 = if (age < 5) 15 else if (age < 11) 16 else if (age < 19) 17 else 18;
                    const frame = combat.spellSceneFrame();
                    if (age < 29) {
                        const found = for (frame.commands[0..frame.count]) |command| {
                            if (command.texture == expected) break true;
                        } else false;
                        try std.testing.expect(found);
                        frames_seen |= @as(u8, 1) << @intCast(expected - 15);
                    }
                    saw_impact = true;
                }
            };
            if (combat.uniteBoundaryFor(owner) == null) break;
        }
        try std.testing.expect(saw_transition and saw_flash and saw_impact);
        try std.testing.expectEqual(@as(u8, 15), frames_seen);
        try std.testing.expect(combat.uniteBoundaryFor(owner) == null);
    }
}

test "Lepant Family normal owners run three recipient reactions before signalled damage" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("fixtures/lepant_family_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/battle_actor_library.json"));
    defer library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    for (0..6) |case| {
        const owner = case % 3;
        const protected = case >= 3;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content.value, items.value, &members, 17);
        combat.integration = .{ .host = host };
        if (protected) combat.protection[6] = 3;
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        combat.selected_unites[owner] = 30;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.acted[owner] = false;
        const values: [128]u15 = @splat(12345);
        var draws = rules.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.hasLiveUniteActors());
        try std.testing.expect(combat.hasSourceEffect());
        var started: [3]?u16 = @splat(null);
        var impact: ?u16 = null;
        const hp = combat.enemy_hp[0];
        errdefer std.debug.print("Family owner={d} protected={} starts={any} impact={any} phase={s}\n", .{ owner, protected, started, impact, @tagName(combat.phase) });
        for (1..701) |age| {
            if (case == 0 and age == 260) {
                var failed = combat;
                var short = draws;
                short.values = short.values[0 .. short.cursor + 1];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
                try std.testing.expectEqualDeep(combat.unite_reactions, failed.unite_reactions);
                try std.testing.expectEqualDeep(combat.unite_boundaries, failed.unite_boundaries);
                try std.testing.expectEqualDeep(combat.unite_flags, failed.unite_flags);
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqual(draws.cursor, short.cursor);
            }
            try combat.tickReplay(.{}, &draws);
            if (combat.unite_reactions[6]) |reaction| if (reaction.record == 30 and reaction.variant >= 1 and reaction.variant <= 3) {
                const index = reaction.variant - 1;
                if (started[index] == null) started[index] = @intCast(age);
            };
            if (combat.unite_vm.impact_at[owner] != null and impact == null) {
                impact = @intCast(age);
                try std.testing.expect(started[1] != null);
                try std.testing.expectEqual(started[1].? + 40, impact.?);
                if (protected) try std.testing.expectEqual(@as(u32, 0), combat.active.?.amounts[6]);
            }
            if (impact == null) try std.testing.expectEqual(hp, combat.enemy_hp[0]);
            if (combat.phase == .battle_menu) break;
        }
        try std.testing.expect(started[0] != null and started[1] != null and started[2] != null and impact != null);
        try std.testing.expectEqualDeep([3]?u16{ 143, 220, 110 }, started);
        try std.testing.expect(started[2].? < started[0].? and started[0].? < started[1].?);
        if (protected) try std.testing.expectEqual(hp, combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < hp);
        try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
    }
}

test "Bandit normal owners retain the first recipient lock through Sydonia and commit one target-signalled hit" {
    const host = try hostFixture();
    defer host.deinit();
    const content_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(content_bytes);
    const content = try battle.load(allocator, content_bytes);
    defer content.deinit();
    const library_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/battle_actor_library.json", allocator, .limited(1024 * 1024));
    defer allocator.free(library_bytes);
    const library = try battle.actor_host.loadBundle(allocator, library_bytes);
    defer library.deinit();
    const effect_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(effect_bytes);
    const effects = try battle.spell_scene.load(allocator, effect_bytes);
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    for (0..4) |case| {
        const owner = case % 2;
        const protected = case >= 2;
        var view = content.value;
        const enemies = try allocator.dupe(battle.Profile, content.value.enemies);
        defer allocator.free(enemies);
        for (enemies) |*enemy| enemy.affinities = .{ .fire = .weak };
        view.enemies = enemies;
        view.initial_party = &.{ "varkas", "sydonia", "hero", "pahn", "gremio", "camille" };
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.characterMut(0).extra = .{ .member_id = combat.progress.party.at(0).id, .weapon_element = .fire, .weapon_fragments = .{ 3, 0, 0, 0, 0 } };
        combat.integration = .{ .host = host };
        if (protected) combat.protection[6] = 3;
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        combat.selected_unites[owner] = 17;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.acted[owner] = false;
        const values: [128]u15 = @splat(12345);
        var draws = rules.Draws{ .values = &values };
        try combat.tickReplay(.{}, &draws);
        const selected_at = combat.camera_ticks;
        try std.testing.expect(combat.hasLiveUniteActors());
        var first: ?u32 = null;
        var second: ?u32 = null;
        var impact: ?u32 = null;
        var held = false;
        var settled: ?battle.Position = null;
        errdefer std.debug.print("Bandit owner={d} first={any} second={any} impact={any} held={} phase={s}\n", .{ owner, first, second, impact, held, @tagName(combat.phase) });
        const hp = combat.enemy_hp[0];
        for (1..501) |age| {
            if (case == 0 and age == 97) {
                var failed = combat;
                var short = draws;
                short.values = short.values[0 .. short.cursor + 1];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
                try std.testing.expectEqualDeep(combat.unite_reactions, failed.unite_reactions);
                try std.testing.expectEqualDeep(combat.unite_boundaries, failed.unite_boundaries);
                try std.testing.expectEqualDeep(combat.actor_camera, failed.actor_camera);
                try std.testing.expectEqualDeep(combat.unite_flags, failed.unite_flags);
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqual(draws.cursor, short.cursor);
            }
            try combat.tickReplay(.{}, &draws);
            errdefer std.debug.print("Bandit owner={d} age={d}\n", .{ owner, age });
            if (age < 38) try std.testing.expect(!combat.unite_vm.members[1].?.initialized);
            if (age == 38) try std.testing.expect(combat.unite_vm.members[1].?.initialized);
            if (combat.unite_reactions[6]) |instance| {
                const reaction = combat.uniteReactionProgram(6).?;
                if (instance.variant == 1) {
                    if (first == null) {
                        first = @intCast(age);
                        try std.testing.expectEqual([3]i32{ -768 * 4096, 0, 448 * 4096 }, combat.actor_camera.?.target[1]);
                        try std.testing.expectEqual([3]i32{ 0, 0, 1024 * 4096 }, combat.actor_camera.?.target[2]);
                        try std.testing.expectEqual(@as([3]i32, @splat(3840 * 4096)), combat.actor_camera.?.target[3]);
                        try std.testing.expectEqual(@as([4]u16, @splat(30)), combat.actor_camera.?.remaining);
                    }
                    if (combat.camera_ticks - instance.started_at >= reaction.duration - 1) {
                        const position = battle.layout.worldPosition(&combat, 6);
                        if (settled) |old| try std.testing.expectEqualDeep(old, position) else settled = position;
                        const current = combat.camera_ticks;
                        combat.camera_ticks += 1;
                        try std.testing.expect(combat.uniteRecipientLocked(6));
                        try std.testing.expectEqualDeep(position, battle.layout.worldPosition(&combat, 6));
                        try std.testing.expect(combat.spellReaction(6) != null);
                        combat.camera_ticks = current;
                        held = true;
                    }
                    if (combat.camera_ticks - instance.started_at >= reaction.duration) {
                        held = true;
                        try std.testing.expect(combat.coordinatorLocked(6));
                        try std.testing.expect(combat.spellReaction(6) != null);
                    }
                } else if (instance.variant == 2 and second == null) second = @intCast(age);
            }
            if (combat.unite_vm.impact_at[owner] != null and impact == null) {
                impact = @intCast(age);
                try std.testing.expect(second != null);
                try std.testing.expectEqual(second.? + 15, impact.?);
                if (protected) try std.testing.expectEqual(@as(u32, 0), combat.active.?.amounts[6]);
            }
            if (impact == null) try std.testing.expectEqual(hp, combat.enemy_hp[0]);
            if (combat.phase == .battle_menu) break;
            try std.testing.expectEqual(selected_at + age, combat.camera_ticks);
        }
        try std.testing.expectEqual(@as(?u32, 50), first);
        try std.testing.expectEqual(@as(?u32, 82), second);
        try std.testing.expectEqual(@as(?u32, 97), impact);
        try std.testing.expect(second != null and impact != null and held);
        const raw = battle.physicalDamage(combat.stats(0).attack, combat.stats(6).defense, 12345, false);
        const weakness = raw + raw / 2;
        const expected = (weakness + (weakness / 20) * 3 + battle.physicalDamage(combat.stats(1).attack, combat.stats(6).defense, 12345, false)) * 25 / 10;
        try std.testing.expectEqual(@as(u16, @intCast(hp - if (protected) 0 else expected)), combat.enemy_hp[0]);
        try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
        try std.testing.expect(!combat.unite_vm.hasActors() and !combat.coordinatorLocked(6));
        try std.testing.expectEqual(@as(usize, 3), draws.cursor);
    }
}
