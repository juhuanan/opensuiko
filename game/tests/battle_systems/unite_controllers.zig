const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const Tape = h.Tape;

test "Unite recipient signals publish once preserve other bits and synchronize VM state" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try battle.spell_scene.load(allocator, bytes);
    defer parsed.deinit();
    var packet = parsed.value;
    var reaction = for (packet.unite_reactions) |r| {
        if (r.record == 10) break r;
    } else unreachable;
    const signals = [_]battle.spell_scene.UniteSignal{
        .{ .at = 0, .bits = 4, .set = false },
        .{ .at = 1, .bits = 2, .set = true },
        .{ .at = reaction.duration, .bits = 4, .set = true },
    };
    reaction.signals = &signals;
    packet.unite_reactions = (&reaction)[0..1];
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    try combat.attachSpellScenes(&packet);
    const target = combat.partyCount();
    combat.unite_flags[target] = 20;
    combat.unite_reactions[target] = .{ .record = 10, .started_at = 0, .origin_q12 = .{ 0, 0, 0 }, .home_q12 = .{ 0, 0, 0 } };
    combat.advanceUniteActors();
    try std.testing.expectEqual(@as(u16, 16), combat.unite_flags[target]);
    try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[target].?.signals_applied);
    combat.unite_flags[target] |= 4;
    combat.advanceUniteActors();
    try std.testing.expectEqual(@as(u16, 20), combat.unite_flags[target]);
    combat.camera_ticks = 1;
    combat.advanceUniteActors();
    try std.testing.expectEqual(@as(u16, 22), combat.unite_flags[target]);
    try std.testing.expectEqual(combat.unite_flags[target], combat.unite_vm.actors[target].signals);
    combat.unite_flags[target] &= ~@as(u16, 2);
    combat.advanceUniteActors();
    try std.testing.expectEqual(@as(u16, 20), combat.unite_flags[target]);
    combat.unite_flags[target] &= ~@as(u16, 4);
    combat.camera_ticks = reaction.duration;
    combat.advanceUniteActors();
    try std.testing.expectEqual(@as(u16, 20), combat.unite_flags[target]);
    try std.testing.expectEqual(@as(u8, 7), combat.unite_reactions[target].?.signals_applied);
}

test "Martial arts battle host retains returned members until delayed group damage and cleanup" {
    const host = try hostFixture();
    defer host.deinit();
    const parsed = try battle.load(allocator, @embedFile("../fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const timing = try std.json.parseFromSlice(battle.unite_queue.Timing, allocator, @embedFile("../fixtures/martial_queue_timing.json"), .{});
    defer timing.deinit();
    // Synthetic stats isolate the real battle HP/lifecycle host from actor-art admission.
    const profiles = try allocator.alloc(battle.Profile, parsed.value.party.len + 2);
    defer allocator.free(profiles);
    @memcpy(profiles[0..parsed.value.party.len], parsed.value.party);
    profiles[profiles.len - 2] = profiles[0];
    profiles[profiles.len - 2].id = "eikei";
    profiles[profiles.len - 1] = profiles[1];
    profiles[profiles.len - 1].id = "morgan";
    const names = [_][]const u8{ "eikei", "pahn", "morgan" };
    var view = parsed.value;
    view.party = profiles;
    const timings = try allocator.alloc(@TypeOf(view.medicine_timings[0]), view.medicine_timings.len + 2);
    defer allocator.free(timings);
    @memcpy(timings[0..view.medicine_timings.len], view.medicine_timings);
    timings[timings.len - 2] = timings[0];
    timings[timings.len - 2].id = "eikei";
    timings[timings.len - 1] = timings[0];
    timings[timings.len - 1].id = "morgan";
    view.medicine_timings = timings;
    view.initial_party = &names;
    view.party_positions = view.party_positions[0..names.len];
    var encounters = [_]battle.Encounter{view.encounters[0]};
    const enemies = [_][]const u8{ "bonbon", "bonbon", "bonbon" };
    const positions = [_]battle.Position{ .{ .x = -128, .y = -80, .z = 0 }, .{ .x = -128, .y = 0, .z = 0 }, .{ .x = -128, .y = 80, .z = 0 } };
    encounters[0].enemies = &enemies;
    encounters[0].positions = &positions;
    encounters[0].enemy_rows = &.{ .front, .front, .front };
    encounters[0].source_slots = &.{ 0, 1, 2 };
    view.encounters = &encounters;
    for (0..3) |owner| {
        var members: [3]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        combat.selected_unites[owner] = 29;
        combat.enterRoundMenu();
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        combat.active = .{ .actor = owner, .target = 3, .kind = .unite, .unite_boundary = true };
        var invalid_timing = timing.value;
        invalid_timing.damage = invalid_timing.recipient_return;
        try std.testing.expectError(error.InvalidUniteQueueTiming, combat.beginMartialQueue(owner, invalid_timing));
        try std.testing.expect(combat.martial_queue == null);
        try combat.beginMartialQueue(owner, timing.value);
        try std.testing.expectError(error.InvalidUniteSceneBinding, combat.beginMartialQueue(owner, timing.value));
        combat.martial_queue.?.queue.returning = 7;
        combat.martial_queue.?.queue.pending = @splat(false);
        combat.unite_flags = @splat(0);
        combat.enemy_hp = .{ 9999, 9999, 9999, 0, 0, 0 };
        combat.protection[4] = 1;
        for (0..3) |member| combat.finishUniteMember(owner, member);
        try std.testing.expectEqual(@as(u8, 0), combat.uniteBoundaryFor(owner).?.finished_members);
        try std.testing.expect(combat.uniteHandoffTick() == null);
        var tape = Tape{};
        var draws = tape.init();
        combat.replay_draws = &draws;
        const original_hp = combat.enemy_hp;
        var expected_draws = draws;
        var contribution: u32 = 0;
        for (0..3) |member| contribution += combat.resolvePhysicalDamage(member, 3, try expected_draws.next(), false);
        const expected_damage = contribution * 5 / 10;
        for (0..201) |age| {
            combat.camera_ticks = @intCast(age);
            // A target lost during the animation is excluded at the damage callback.
            if (age == 100) combat.enemy_hp[2] = 0;
            combat.resolveUniteImpact();
            const clock = combat.martial_queue.?.queue.finish_age;
            combat.resolveUniteImpact();
            try std.testing.expectEqual(clock, combat.martial_queue.?.queue.finish_age);
            try std.testing.expect(combat.replay_unsupported == null and !combat.replay_exhausted);
            if (age < 140) {
                try std.testing.expectEqual(original_hp[0], combat.enemy_hp[0]);
                try std.testing.expectEqual(@as(usize, 0), draws.cursor);
            } else {
                try std.testing.expectEqual(original_hp[0] - expected_damage, combat.enemy_hp[0]);
                try std.testing.expectEqual(expected_damage, combat.active.?.amounts[3]);
                try std.testing.expectEqual(@as(u32, 0), combat.active.?.amounts[4]);
                try std.testing.expectEqual(original_hp[1], combat.enemy_hp[1]);
                try std.testing.expectEqual(@as(usize, 6), draws.cursor);
                try std.testing.expectEqual(@as(u16, 0b11000), combat.active.?.affected);
            }
            if (age < 200) {
                try std.testing.expect(combat.uniteHandoffTick() == null);
                try std.testing.expectEqual(std.math.maxInt(u16), combat.actionDuration());
            }
        }
        try std.testing.expect(combat.uniteHandoffTick() != null);
        combat.handoffUnite();
        try std.testing.expect(combat.uniteBoundaryFor(owner) == null and combat.martial_queue == null);
        try std.testing.expectEqualDeep([6]u8{ 0, 0, 0, 0, 0, 0 }, combat.unbalanced);
        try std.testing.expectError(error.InvalidUniteSceneBinding, combat.beginMartialQueue(owner, timing.value));
    }
}

test "Martial arts source actors recipient handoff and delayed HP run as one battle action" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("../fixtures/martial_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/martial_actor_library.json"));
    defer actors.deinit();
    const journey_content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer journey_content.deinit();
    const journey_actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer journey_actors.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const Recipients = struct { programs: []const battle.spell_scene.UniteReaction };
    const recipients = try std.json.parseFromSlice(Recipients, allocator, @embedFile("../fixtures/martial_recipients.json"), .{ .ignore_unknown_fields = true });
    defer recipients.deinit();
    var packet = effects.value;
    packet.schema = "suikoden-spell-scenes/49";
    const reactions = try allocator.alloc(battle.spell_scene.UniteReaction, packet.unite_reactions.len + 2);
    defer allocator.free(reactions);
    @memcpy(reactions[0..packet.unite_reactions.len], packet.unite_reactions);
    @memcpy(reactions[packet.unite_reactions.len..], recipients.value.programs);
    packet.unite_reactions = reactions;
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var encounters = [_]battle.Encounter{content.value.encounters[0]};
    const enemy_ids = [_][]const u8{ "bonbon", "bonbon", "bonbon", "bonbon", "bonbon", "bonbon" };
    const positions = [_]battle.Position{ .{ .x = -128, .y = -80, .z = 0 }, .{ .x = -128, .y = 0, .z = 0 }, .{ .x = -128, .y = 80, .z = 0 }, .{ .x = -192, .y = -80, .z = 0 }, .{ .x = -192, .y = 0, .z = 0 }, .{ .x = -192, .y = 80, .z = 0 } };
    encounters[0].enemies = &enemy_ids;
    encounters[0].positions = &positions;
    encounters[0].enemy_rows = &.{ .front, .front, .front, .back, .back, .back };
    encounters[0].source_slots = &.{ 0, 1, 2, 3, 4, 5 };
    for (0..14) |case| {
        const scenario = case % 7;
        const journey = case >= 7;
        const owner = scenario % 3;
        const protected = scenario >= 3 and scenario < 6;
        var members: [6]battle.Member = undefined;
        var view = if (journey) journey_content.value else content.value;
        view.initial_party = content.value.initial_party;
        if (scenario == 6) view.encounters = &encounters;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(if (journey) &journey_actors.value else &actors.value);
        try combat.attachSpellScenes(&packet);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 29;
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
        if (scenario == 0) {
            var refused = combat;
            var missing = packet;
            missing.unite_reactions = reactions[0 .. reactions.len - 1];
            refused.spell_scenes = &missing;
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        }
        var saw: u8 = 0;
        var struck: u3 = 0;
        var reacted: u6 = 0;
        var drawn: u3 = 0;
        var damage_tick: ?u32 = null;
        for (0..1000) |_| {
            const age = if (combat.martial_queue) |queue| if (queue.queue.returning == 7) @as(?u16, queue.queue.finish_age) else null else null;
            try combat.tickReplay(.{}, &draws);
            if (combat.martial_queue != null) saw |= 1;
            for (0..3) |member| if (combat.unite_vm.owns(member)) {
                if (combat.unite_vm.pose(member)) |pose| if (combat.unite_vm.actors[member].palette == .resource) {
                    const expected = combat.content.uniteGraphicPose(combat.progress.party.at(member).id, pose, 29).?;
                    try std.testing.expectEqualDeep(expected.sprite, combat.uniteVmPose(member).?);
                };
                if (combat.unite_trails[member].visible) {
                    const trail = combat.unite_vm.actors[member].blue_trail.?;
                    const expected = combat.content.uniteGraphicPose(combat.progress.party.at(member).id, trail.pose, 29).?.trail.?;
                    const quads = battle.layout.uniteTrail(combat, member).?;
                    for (quads, 0..) |quad, index| try std.testing.expectEqualDeep(expected[7 - index], quad.sprite);
                    drawn |= @as(u3, 1) << @as(u2, @intCast(member));
                }
            };
            for (0..3) |member| if (combat.unite_vm.signalReady(member, 2)) {
                struck |= @as(u3, 1) << @as(u2, @intCast(member));
            };
            for (0..combat.enemyCount()) |enemy| if (combat.unite_reactions[target + enemy]) |reaction| {
                if (reaction.record == 29 and reaction.variant == 1) reacted |= @as(u6, 1) << @as(u3, @intCast(enemy));
            };
            if (combat.unite_reactions[target]) |reaction| {
                if (reaction.record == 29 and reaction.variant == 1) saw |= 2;
                if (reaction.record == 29 and reaction.variant == 2) saw |= 4;
            }
            if (age) |counter| {
                if (counter < 140) try std.testing.expectEqual(hp, combat.enemy_hp[0]);
                if (counter == 140) {
                    try std.testing.expect(combat.active != null);
                    damage_tick = combat.camera_ticks;
                    if (protected) try std.testing.expectEqual(hp, combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < hp);
                    const expected_mask = ((@as(u16, 1) << @as(u4, @intCast(combat.enemyCount()))) - 1) << @as(u4, @intCast(target));
                    try std.testing.expectEqual(expected_mask, combat.active.?.affected);
                    for (0..combat.enemyCount()) |enemy| if (!(protected and enemy == 0)) {
                        try std.testing.expect(combat.enemy_hp[enemy] < hp);
                    };
                    saw |= 8;
                }
            }
            if (combat.active == null and !combat.hasUniteReturns() and saw & 1 != 0) {
                try std.testing.expect(damage_tick != null and combat.camera_ticks >= damage_tick.? + 60);
                saw |= 16;
                break;
            }
        }
        try std.testing.expectEqual(@as(u8, 31), saw);
        if (scenario == 6) {
            try std.testing.expectEqual(@as(u3, 7), struck);
            try std.testing.expectEqual(@as(u6, 63), reacted);
        }
        try std.testing.expectEqual(@as(u3, 7), drawn);
        for (0..combat.enemyCount()) |enemy| try std.testing.expect(!combat.uniteRecipientLocked(target + enemy));
        try std.testing.expect(combat.martial_queue == null and combat.uniteBoundaryFor(owner) == null);
        for (0..3) |member| {
            try std.testing.expect(!combat.unite_vm.owns(member));
            try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[member]);
        }
    }
}

test "Added Unite journey members keep ordinary hurt and Clone action graphics" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer actors.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var view = content.value;
    view.initial_party = &.{ "eikei", "pahn", "morgan", "ronnie", "gremio", "viktor" };
    for ([_]usize{ 0, 2, 3 }) |member| for (0..2) |kind| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.enemy_hp[0] = 5000;
        combat.phase = .resolving;
        combat.acted = @splat(true);
        const hp = combat.hp(member);
        const target = combat.partyCount();
        if (kind == 0) {
            try combat.beginMelee(target, member, true);
        } else {
            combat.characterMut(member).rune = for (view.systems.?.runes, 0..) |rune, index| {
                if (std.mem.eql(u8, rune.id, "clone")) break index;
            } else return error.MissingCloneRune;
            try combat.beginSourcePhysicalRune(member, target);
        }
        var tape = Tape{};
        var draws = tape.init();
        var saw_body = false;
        var finished = false;
        for (0..600) |_| {
            try combat.tickReplay(.{}, &draws);
            if (combat.unite_vm.scripted_actors[member] != null) {
                const actor = combat.unite_vm.actors[member];
                const entry = combat.content.uniteGraphicPose(view.initial_party.?[member], actor.currentFrame().pose, null).?;
                const expected = if (actor.palette == .shared and actor.palette.shared == 0) entry.white.? else entry.ordinary orelse entry.sprite;
                try std.testing.expectEqualDeep(expected, combat.physicalRunePose(member).?);
                saw_body = true;
            }
            if (combat.active == null and !combat.unite_vm.hasPhysical() and !combat.unite_vm.hasCounter()) {
                finished = true;
                break;
            }
        }
        try std.testing.expect(saw_body and finished);
        if (kind == 0) try std.testing.expect(combat.hp(member) < hp) else try std.testing.expect(combat.enemy_hp[0] < 5000);
    };
}

test "Beat battle host runs both recipient stages child and source damage through either owner" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("../fixtures/beat_battle.json"));
    defer content.deinit();
    const actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/beat_actor_library.json"));
    defer actors.deinit();
    const journey_content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer journey_content.deinit();
    const journey_actors = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer journey_actors.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const Recipients = struct { programs: []const battle.spell_scene.UniteReaction };
    const recipients = try std.json.parseFromSlice(Recipients, allocator, @embedFile("../fixtures/beat_recipients.json"), .{ .ignore_unknown_fields = true });
    defer recipients.deinit();
    const attachments = try std.json.parseFromSlice([]const struct { id: []const u8, offset: [2]i16 }, allocator, @embedFile("../fixtures/beat_attachments.json"), .{});
    defer attachments.deinit();
    var packet = effects.value;
    packet.schema = "suikoden-spell-scenes/50";
    const poses = try allocator.dupe(battle.spell_scene.HurtPose, packet.hurt_poses);
    defer allocator.free(poses);
    for (poses) |*pose| for (attachments.value) |source| if (std.mem.eql(u8, pose.id, source.id)) {
        pose.source_attachment = source.offset;
    };
    packet.hurt_poses = poses;
    const reactions = try allocator.alloc(battle.spell_scene.UniteReaction, packet.unite_reactions.len + 1);
    defer allocator.free(reactions);
    var count: usize = 0;
    for (packet.unite_reactions) |r| if (r.record != 27) {
        reactions[count] = r;
        count += 1;
    };
    @memcpy(reactions[count..], recipients.value.programs);
    packet.unite_reactions = reactions;
    try packet.validate(4096, 4096);
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    for (0..12) |case| {
        const scenario = case % 6;
        const journey = case >= 6;
        const owner = scenario % 2;
        const protected = scenario >= 2 and scenario < 4;
        var members: [6]battle.Member = undefined;
        var view = if (journey) journey_content.value else content.value;
        view.initial_party = content.value.initial_party;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(if (journey) &journey_actors.value else &actors.value);
        try combat.attachSpellScenes(&packet);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 27;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        combat.action_ticks = 100;
        const target = combat.partyCount();
        if (protected) combat.protection[target] = 1;
        combat.enemy_hp[0] = if (scenario >= 4) 1 else 5000;
        const hp = combat.enemy_hp[0];
        var tape = Tape{};
        var draws = tape.init();
        if (scenario == 0) for (0..2) |missing_field| {
            var refused = combat;
            var missing = packet;
            const absent_poses = try allocator.dupe(battle.spell_scene.HurtPose, poses);
            defer allocator.free(absent_poses);
            if (missing_field == 0) {
                for (absent_poses) |*pose| pose.source_attachment = null;
                missing.hurt_poses = absent_poses;
            } else missing.unite_reactions = reactions[0..count];
            refused.spell_scenes = &missing;
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        };
        var saw: u5 = 0;
        var started: ?u32 = null;
        var damage_at: ?u32 = null;
        for (0..800) |_| {
            try combat.tickReplay(.{}, &draws);
            if (started == null and combat.unite_vm.owns(0) and combat.unite_vm.members[0].?.initialized) started = combat.camera_ticks;
            if (combat.unite_reactions[target]) |reaction| {
                if (reaction.variant == 1) {
                    try std.testing.expectEqual(started.? + 61, reaction.started_at);
                    try std.testing.expect(combat.uniteRecipientLocked(target));
                    saw |= 1;
                }
                if (reaction.variant == 0 and saw & 1 != 0) {
                    try std.testing.expectEqual(started.? + 329, reaction.started_at);
                    damage_at = reaction.started_at;
                    saw |= 2;
                    if (protected) try std.testing.expectEqual(hp, combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < hp);
                }
            }
            if (combat.unite_vm.hasAuxiliary()) {
                saw |= 4;
                const index = combat.unite_vm.auxiliary_capacity - 1;
                const child = combat.unite_vm.auxiliary[index].?;
                try std.testing.expectEqual(@as(?u8, 27), child.graphic_record);
                if (child.visible) {
                    const quad = battle.layout.uniteAuxiliary(combat, index).?;
                    try std.testing.expectEqualDeep(combat.content.uniteGraphicPose("ronnie", child.currentFrame().pose, 27).?.sprite, quad.sprite);
                }
                if (child.blue_trail) |trail| if (trail.visible) {
                    const quads = battle.layout.uniteTrail(combat, combat.unite_vm.actors.len + index).?;
                    const expected = combat.content.uniteGraphicPose("ronnie", trail.pose, 27).?.trail.?;
                    for (quads, 0..) |quad, age| try std.testing.expectEqualDeep(expected[7 - age], quad.sprite);
                    saw |= 8;
                };
            }
            if (started) |start| if (combat.camera_ticks < start + 329) try std.testing.expectEqual(hp, combat.enemy_hp[0]);
            if (scenario >= 4 and combat.enemy_hp[0] == 0 and damage_at == null) {
                try std.testing.expectEqual(started.? + 329, combat.camera_ticks);
                damage_at = combat.camera_ticks;
                saw |= 2;
            }
            if (started != null and combat.active == null and !combat.unite_vm.hasActors() and !combat.hasUniteReturns()) {
                saw |= 16;
                break;
            }
        }
        try std.testing.expectEqual(@as(u5, 31), saw);
        try std.testing.expect(damage_at != null);
        try std.testing.expect(!combat.uniteRecipientLocked(target));
        try std.testing.expect(combat.uniteBoundaryFor(owner) == null);
    }
}

test "Trick battle host crosses each target once then returns both source actors" {
    const host = try hostFixture();
    defer host.deinit();
    const content = try battle.load(allocator, @embedFile("../fixtures/trick_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/trick_actor_library.json"));
    defer library.deinit();
    const journey_content = try battle.load(allocator, @embedFile("../fixtures/journey_unites_battle.json"));
    defer journey_content.deinit();
    const journey_library = try battle.actor_host.loadBundle(allocator, @embedFile("../fixtures/journey_unites_actor_library.json"));
    defer journey_library.deinit();
    const scenes = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer scenes.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var encounters = [_]battle.Encounter{content.value.encounters[0]};
    encounters[0].enemies = &.{ "bonbon", "bonbon", "bonbon" };
    encounters[0].positions = &.{ .{ .x = -128, .y = -80, .z = 0 }, .{ .x = -128, .y = 0, .z = 0 }, .{ .x = -192, .y = 80, .z = 0 } };
    encounters[0].enemy_rows = &.{ .front, .front, .front };
    encounters[0].source_slots = &.{ 0, 1, 2 };
    const bindings = try allocator.dupe(battle.actor_host.UniteBinding, library.value.unites);
    defer allocator.free(bindings);
    var invalid = library.value;
    invalid.unites = bindings;
    const original = bindings[14];
    invalid.schema = "suikoden-unite-actors/28";
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    invalid.schema = library.value.schema;
    bindings[14].wave_heights = null;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[14] = original;
    bindings[14].wave_heights.?[0] = 1;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[14] = original;
    bindings[14].damage_reaction = false;
    try std.testing.expectError(error.InvalidUniteBindings, invalid.validate());
    bindings[14] = original;
    for (0..16) |scenario| {
        const case = scenario % 8;
        const owner = case % 2;
        const protected = case >= 2 and case < 4;
        var view = if (scenario < 8) content.value else journey_content.value;
        view.initial_party = content.value.initial_party;
        view.encounters = &encounters;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(if (scenario < 8) &library.value else &journey_library.value);
        try combat.attachSpellScenes(&scenes.value);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 14;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.uniteBoundaryFor(owner) != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        combat.action_ticks = 100;
        combat.enemy_hp = @splat(if (case >= 4 and case < 6) @as(u16, 1) else 5000);
        if (protected) for (0..3) |enemy| {
            combat.protection[combat.partyCount() + enemy] = 1;
        };
        var tape = Tape{};
        var draws = tape.init();
        var started: ?u32 = null;
        var contacts: u6 = 0;
        var rendered = false;
        var cleanup = false;
        var finished = false;
        var checked_rollback = false;
        var wave_sounds: usize = 0;
        for (0..600) |_| {
            var inactive_contact = false;
            if (combat.trick_wave) |wave| if (wave.wave.phase == .sweep and wave.wave.age == 16) {
                if (case == 0) {
                    var refused = combat;
                    const short_values = [_]u15{ 10, 20, 30 };
                    var short = rules.Draws{ .values = &short_values };
                    try std.testing.expectError(error.RandomInputExhausted, refused.tickReplay(.{}, &short));
                    try std.testing.expectEqualDeep(combat.enemy_hp, refused.enemy_hp);
                    try std.testing.expectEqualDeep(combat.trick_wave, refused.trick_wave);
                    try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
                    try std.testing.expectEqual(@as(usize, 0), short.cursor);
                    checked_rollback = true;
                }
                if (case >= 6) {
                    combat.enemy_hp[1] = 0;
                    inactive_contact = true;
                }
            };
            const before_draws = draws.cursor;
            try combat.tickReplay(.{}, &draws);
            for (combat.unite_vm.takeSounds()) |sound| if (sound.id == 0x513 or sound.id == 0x81B) {
                wave_sounds += 1;
            };
            if (inactive_contact) {
                try std.testing.expectEqual(before_draws + 2, draws.cursor);
                try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[1]);
                combat.enemy_hp[1] = 5000;
            }
            if (started == null and combat.unite_vm.owns(0) and combat.unite_vm.members[0].?.initialized) started = combat.camera_ticks;
            if (combat.trick_wave) |wave| {
                if (wave.wave.animation_updates[0] == 1) try std.testing.expectEqual(started.? + 99, combat.camera_ticks);
                const newly = wave.wave.hit & ~contacts;
                for (0..3) |enemy| if (newly & (@as(u6, 1) << @as(u3, @intCast(enemy))) != 0) {
                    try std.testing.expectEqual(started.? + @as(u32, if (enemy < 2) 179 else 187), combat.camera_ticks);
                    if (protected or (case >= 6 and enemy == 1)) try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[enemy]) else try std.testing.expect(combat.enemy_hp[enemy] < (if (case >= 4 and case < 6) @as(u16, 1) else 5000));
                };
                contacts = wave.wave.hit;
                if (wave.wave.enabled == 255 and wave.wave.phase == .rise and wave.wave.age >= 32) {
                    for (0..8) |index| {
                        const quad = battle.layout.uniteAuxiliary(combat, 19 + 6 * 5 + index).?;
                        const clip = library.value.animations.find("juppo").?.find(19).?;
                        var age = wave.wave.animation_updates[index] % 11;
                        const pose = for (clip.frames) |frame| {
                            if (age < frame.updates) break frame.pose;
                            age -= frame.updates;
                        } else unreachable;
                        try std.testing.expectEqualDeep(combat.content.uniteGraphicPose("juppo", pose, 14).?.sprite, quad.sprite);
                    }
                    rendered = true;
                }
                if (wave.wave.finished) {
                    try std.testing.expectEqual(started.? + 276, combat.camera_ticks);
                    try std.testing.expect(combat.hasUniteReturns());
                    cleanup = true;
                }
            }
            if (started != null and combat.active == null and !combat.unite_vm.hasActors() and !combat.hasUniteReturns()) {
                finished = true;
                break;
            }
        }
        try std.testing.expectEqual(@as(u6, 7), contacts);
        try std.testing.expect(rendered and cleanup and finished);
        try std.testing.expectEqual(@as(usize, 5), wave_sounds);
        if (case == 0) try std.testing.expect(checked_rollback);
        if (case >= 6) try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[1]);
        for (0..2) |member| try std.testing.expectEqual(@as(u8, 0), combat.unbalanced[member]);
        for (0..3) |enemy| try std.testing.expect(!combat.uniteRecipientLocked(combat.partyCount() + enemy));
    }
}
