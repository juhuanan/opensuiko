const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;

test "battle schema seventeen requires Unite return clocks and source pose identities" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    try parsed.value.validate();
    var content = parsed.value;
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    const scenes = try allocator.dupe(battle.UniteScene, profiles[1].unite_scenes);
    defer allocator.free(scenes);
    profiles[1].unite_scenes = scenes;
    const ready = scenes[0].track.motion.ready_tick;
    scenes[0].track.motion.ready_tick = null;
    try std.testing.expectError(error.MissingUniteReady, content.validate());
    scenes[0].track.motion.ready_tick = ready;
    const frames = try allocator.dupe(battle.Frame, scenes[0].track.attack);
    defer allocator.free(frames);
    scenes[0].track.attack = frames;
    frames[0].source_pose = null;
    try std.testing.expectError(error.MissingUnitePose, content.validate());
}

test "legacy battle completion waits for playback before dispatch and allows defeat after an action" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, items.value, &members, 17);
    for (state.progress.party.items()) |member| member.hp = 0;
    @memset(state.enemy_hp[0..state.enemyCount()], 0);
    state.phase = .resolving;
    state.active = null;
    state.unite_returns[0] = .{ .owner = 0, .target = state.partyCount(), .ticks = 0, .target_released = false, .handoff_at = state.camera_ticks };
    state.nextAction();
    try std.testing.expectEqual(battle.Phase.resolving, state.phase);

    state.active = .{ .actor = 0, .target = 0, .kind = .defend };
    state.action_ticks = state.actionDuration() - 1;
    state.resolveTick();
    try std.testing.expect(state.active == null and state.hasUniteReturns());
    try std.testing.expectEqual(battle.Phase.defeat, state.phase);
    try std.testing.expect(!state.rewards_committed);

    state.unite_returns[0] = null;
    state.phase = .resolving;
    state.nextAction();
    try std.testing.expectEqual(battle.Phase.defeat, state.phase);
    try std.testing.expect(!state.rewards_committed);
}

test "victory camera recenters during the 31-tick wait after revival and playback" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, items.value, &members, 17);
    for (state.progress.party.items()) |member| member.hp = 0;
    @memset(state.enemy_hp[0..state.enemyCount()], 0);
    state.phase = .resolving;
    const close = @import("battle_camera").round_cameras[2];
    state.actor_camera = try .init(close);
    state.coordinator = .{ .stage = .round_ready, .current_actor = 0, .elapsed = 7 };
    state.action_ticks = 7;
    state.revivals[0] = .{ .started_at = state.camera_ticks, .origin = .{ .x = 0, .y = 0, .z = 0 }, .screen_offset = .{ 0, 0 }, .original_status = .healthy };
    state.unite_returns[0] = .{ .owner = 0, .target = state.partyCount(), .ticks = 0, .target_released = false, .handoff_at = state.camera_ticks };

    state.resolveTick();
    try std.testing.expectEqual(.round_ready, state.coordinator.?.stage);
    try std.testing.expectEqual(@as(u16, 7), state.action_ticks);
    state.revivals[0] = null;
    state.resolveTick();
    try std.testing.expectEqual(.round_ready, state.coordinator.?.stage);
    try std.testing.expectEqual(@as(u16, 7), state.action_ticks);
    try std.testing.expectEqualDeep(close, battle.layout.currentCamera(state));

    state.unite_returns[0] = null;
    state.resolveTick();
    try std.testing.expectEqual(.victory_wait, state.coordinator.?.stage);
    try std.testing.expectEqual(@as(u16, 8), state.action_ticks);
    const first_step = battle.layout.currentCamera(state);
    try std.testing.expect(first_step.scale[0] < close.scale[0] and first_step.scale[0] > 4096);
    const balance = state.progress.money;
    const random = state.random;
    for (0..30) |_| {
        state.resolveTick();
        try std.testing.expectEqual(battle.Phase.resolving, state.phase);
        try std.testing.expect(!state.rewards_committed);
    }
    try std.testing.expectEqual(balance, state.progress.money);
    try std.testing.expectEqualDeep(random, state.random);
    try std.testing.expectEqualDeep(@import("battle_camera").formation_view, battle.layout.currentCamera(state));
    state.resolveTick();
    try std.testing.expectEqual(battle.Phase.victory, state.phase);
    try std.testing.expectEqual(balance + state.enemy(0).money, state.progress.money);
    try std.testing.expect(state.rewards_committed and state.coordinator == null);
}

test "Unite recipient recoil preserves Q12 residue fixed-white poses and home restoration" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    try packet.validate(4096, 4096);
    try std.testing.expectEqual(@as(usize, 38), packet.unite_reactions.len);
    var blocked: usize = 0;
    for (packet.unite_reactions) |reaction| if (reaction.blocker != null) {
        blocked += 1;
    };
    try std.testing.expectEqual(@as(usize, 0), blocked);
    const pose = for (packet.hurt_poses) |p| {
        if (std.mem.eql(u8, p.id, "bonbon")) break p;
    } else unreachable;
    for (packet.unite_reactions) |reaction| {
        if (reaction.record > 1) continue;
        const duration: i32 = if (reaction.record == 0) 32 else 16;
        const origin = [3]i32{ 120 * 4096 + 137, -33 * 4096 + 197, -3 * 4096 + 271 };
        const home = [3]i32{ 128 * 4096, -20 * 4096, 0 };
        var expected = origin;
        var velocity = [3]i32{ -6144, 0, 0 };
        var acceleration: [3]i32 = undefined;
        for (0..3) |axis| {
            const delta = if (axis == 2) -origin[axis] else 0;
            acceleration[axis] = @divTrunc(delta - velocity[axis] * duration, @divTrunc(duration * (duration - 1), 2));
        }
        for (0..reaction.duration + 1) |age| {
            if (age >= 2 and age < 2 + duration) {
                for (0..3) |axis| {
                    expected[axis] += velocity[axis];
                    velocity[axis] += acceleration[axis];
                }
                if (age == 1 + duration) expected = .{ origin[0], origin[1], 0 };
            }
            if (age == reaction.duration - 1) expected = home;
            try std.testing.expectEqualDeep(expected, battle.spell_scene.unitePosition(reaction, origin, home, @intCast(age)));
            const sample = battle.spell_scene.uniteReactionAt(reaction, pose, @intCast(age));
            if (age >= reaction.duration) {
                try std.testing.expect(sample == null);
                continue;
            }
            try std.testing.expectEqual(@as(u8, if (age == reaction.duration - 1) 0 else 1), sample.?.animation);
            const white = age >= 2 and age < reaction.duration - 2;
            try std.testing.expectEqual(if (age == reaction.duration - 1) @as(?u16, null) else if (white) pose.white_entry else pose.entry, sample.?.entry);
        }
    }
    var old = packet;
    old.schema = "suikoden-spell-scenes/31";
    try std.testing.expectError(error.InvalidSpellScenes, old.validate(4096, 4096));
    var future = packet;
    future.schema = "suikoden-spell-scenes/54";
    try std.testing.expectError(error.InvalidSpellScenes, future.validate(4096, 4096));
}

test "Ninja recipient keeps absolute movement flip uncentered impact and focus pulse timing" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const packet = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, items.value, &members, 17);
    try state.attachSpellScenes(&packet.value);
    const target = state.partyCount();
    const origin = [3]i32{ 120 * 4096 + 137, -33 * 4096 + 197, -3 * 4096 + 271 };
    const home = [3]i32{ 128 * 4096, -20 * 4096, 0 };
    state.unite_reactions[target] = .{ .record = 28, .variant = 1, .started_at = 100, .origin_q12 = origin, .home_q12 = home };
    const reaction = for (packet.value.unite_reactions) |r| {
        if (r.record == 28 and r.variant == 1) break r;
    } else unreachable;
    const camera = @import("battle_camera");
    state.actor_camera = try camera.ActorController.init(battle.drops.initial_camera);
    try state.actor_camera.?.request(.{ .at = 1, .updates = 200, .channel = .focus, .binding = .absolute, .target_q12 = .{ 24576, 8192, 4096 } }, .{ 0, 0, 0 });
    var expected = origin;
    var velocity: [3]i32 = undefined;
    var acceleration: [3]i32 = undefined;
    var positive_origin: i32 = 0;
    for (0..141) |age| {
        // Independently integrate the two source jumps one update at a time.
        if (age == 9 or age == 60) {
            const duration: i32 = if (age == 9) 20 else 40;
            velocity = if (age == 9) .{ 0, 0, -16384 } else .{ 0, 0, 0 };
            for (0..3) |axis| {
                const destination: i32 = if (age == 9 and axis == 2) -400 * 4096 else 0;
                acceleration[axis] = @divTrunc(destination - expected[axis] - velocity[axis] * duration, @divTrunc(duration * (duration - 1), 2));
            }
        }
        if ((age >= 9 and age <= 28) or (age >= 60 and age <= 99)) {
            for (0..3) |axis| {
                expected[axis] += velocity[axis];
                velocity[axis] += acceleration[axis];
            }
            if (age == 28) expected = .{ 0, 0, -400 * 4096 };
            if (age == 99) expected = .{ 0, 0, 0 };
        }
        try std.testing.expectEqualDeep(expected, battle.spell_scene.unitePosition(reaction, origin, home, @intCast(age)));
        state.camera_ticks = @intCast(100 + age);
        state.advanceActorCamera();
        const before = state.actor_camera.?;
        state.advanceUniteActors();
        try std.testing.expect(state.replay_unsupported == null);
        const after = state.actor_camera.?;
        try std.testing.expectEqualDeep(before.current, after.current);
        try std.testing.expectEqualDeep(before.target, after.target);
        if (age == 100 or age == 102) {
            if (age == 100) positive_origin = after.current[0][2];
            try std.testing.expectEqual(@as(u16, 1), after.remaining[0]);
            try std.testing.expectEqual(before.velocity[0][0], after.velocity[0][0]);
            try std.testing.expectEqual(before.velocity[0][1], after.velocity[0][1]);
            try std.testing.expectEqual(@as(i32, if (age == 100) 20480 else -20480), after.velocity[0][2]);
        }
        if (age == 101) try std.testing.expectEqual(positive_origin + 20480, after.current[0][2]);
        if (age == 102 or age == 104) try std.testing.expectEqualDeep(after.target[0], after.current[0]);
        if (age == 103) try std.testing.expectEqual(after.target[0][2] - 20480, after.current[0][2]);
        const sample = state.spellReaction(target).?;
        const flipped = age >= 60 and age < 116;
        try std.testing.expectEqual(flipped, sample.flip_y);
        const entry = packet.value.entries[sample.entry.?];
        const layout = battle.layout.actorLayout(state, target);
        try std.testing.expectEqual(@as(i16, @intCast(if (flipped) entry.h + entry.dy else -entry.dy)), layout.sprite.anchor_y);
        const frame = state.spellSceneFrame();
        try std.testing.expectEqual(@as(usize, if (age >= 101 and age < 121) 1 else 0), frame.count);
        if (age == 101) {
            const scale = camera.scaleBlock(battle.layout.currentCamera(state));
            const point = battle.layout.worldPoint(state, .{ .x = 5, .y = 5, .z = 0 });
            const texture = packet.value.entries[frame.commands[0].texture.?];
            try std.testing.expectApproxEqAbs(point.x / 2 + @as(f32, @floatFromInt(texture.dx)) * scale, frame.commands[0].vertices[0].x, 0.001);
            try std.testing.expectApproxEqAbs(point.y / 2 + @as(f32, @floatFromInt(texture.dy)) * scale, frame.commands[0].vertices[0].y, 0.001);
        }
        if (age >= 133) {
            try std.testing.expectEqual(@as(u8, 1), sample.animation);
            try std.testing.expect(!sample.flip_y);
            try std.testing.expectEqualDeep(battle.Position{ .x = 0, .y = 0, .z = 0 }, state.uniteActorPosition(target).?);
        }
    }
    // A dead recipient does not issue the pending camera pulse.
    state.enemy_hp[0] = 0;
    state.camera_ticks = 200;
    state.actor_camera = null;
    state.advanceUniteActors();
    try std.testing.expect(state.actor_camera == null);
    state.startEncounter();
    try std.testing.expect(state.unite_reactions[target] == null);
}

test "Ninja recipient schema validates absolute motion flip pulses and legacy serialization" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    packet.physical_white_poses = &.{};
    packet.unite_impacts = packet.unite_impacts[0..3];
    packet.unite_scenes = &.{};
    const original = for (packet.unite_reactions) |r| {
        if (r.record == 28 and r.variant == 1) break r;
    } else unreachable;
    var reactions = [_]battle.spell_scene.UniteReaction{original};
    packet.unite_reactions = &reactions;
    try packet.validate(4096, 4096);
    packet.hurt_poses = &.{};
    packet.schema = "suikoden-spell-scenes/33";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/34";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0].locks_target = true;
    reactions[0].signals = &.{};
    try packet.validate(4096, 4096);
    reactions[0] = original;
    packet.schema = parsed.value.schema;
    reactions[0].flip.?.stop = reactions[0].flip.?.start;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0] = original;
    reactions[0].flip.?.stop = original.duration + 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0] = original;
    const pulses = try allocator.dupe(@TypeOf(original.focus_z_pulses[0]), original.focus_z_pulses);
    defer allocator.free(pulses);
    reactions[0].focus_z_pulses = pulses;
    pulses[0].delta_q12 = std.math.minInt(i32);
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    pulses[0] = original.focus_z_pulses[0];
    pulses[1].at = pulses[0].at;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    pulses[1] = original.focus_z_pulses[1];
    pulses[1].at = original.duration;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0] = original;
    const motions = try allocator.dupe(battle.spell_scene.UniteMotion, original.motions);
    defer allocator.free(motions);
    reactions[0].motions = motions;
    motions[0].home = true;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    motions[0] = original.motions[0];
    motions[0].offset_q12[2] = std.math.minInt(i32);
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    // Default fields stay absent from previously supported packet identities.
    reactions[0] = parsed.value.unite_reactions[0];
    packet.schema = "suikoden-spell-scenes/33";
    try packet.validate(4096, 4096);
    const legacy = try std.json.Stringify.valueAlloc(allocator, reactions[0], .{});
    defer allocator.free(legacy);
    for ([_][]const u8{ "absolute", "centered", "flip", "focus_z_pulses", "locks_target" }) |field_name| {
        try std.testing.expect(std.mem.indexOf(u8, legacy, field_name) == null);
    }
}

test "Unite scene parser rejects unsafe motion events and missing impact art" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    const reactions = try allocator.dupe(battle.spell_scene.UniteReaction, packet.unite_reactions);
    defer allocator.free(reactions);
    packet.unite_reactions = reactions;
    const original = reactions[0];
    reactions[0].variant = 4;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0] = reactions[1];
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0] = original;
    packet.schema = "suikoden-spell-scenes/32";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    reactions[0].record = 32;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0] = original;
    reactions[0].blocker = "unsupported callback";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[0] = original;
    const motions = try allocator.dupe(@TypeOf(original.motions[0]), original.motions);
    defer allocator.free(motions);
    reactions[0].motions = motions;
    motions[0].updates = 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    motions[0] = original.motions[0];
    motions[1].at = motions[0].at;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    motions[1] = original.motions[1];
    motions[0].velocity_q12[0] = std.math.maxInt(i32);
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    motions[0] = original.motions[0];
    packet.unite_impacts = &.{};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Unite record selection retains its own track after controller handoff" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var content = parsed.value;
    content.unite_graphics = &.{};
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    const original = profiles[2].uniteTrack(0).?;
    var alternate = original;
    // Test-only distinction checks record routing; it is not a second recovered Pahn scene.
    alternate.motion.impact_tick -= 1;
    var scenes = [_]battle.UniteScene{ .{ .record = 0, .track = original }, .{ .record = 27, .track = alternate } };
    profiles[2].unite_scenes = &scenes;
    try content.validate();
    try std.testing.expectEqual(original.motion.impact_tick, profiles[2].uniteTrack(0).?.motion.impact_tick);
    try std.testing.expectEqual(alternate.motion.impact_tick, profiles[2].uniteTrack(27).?.motion.impact_tick);
    try std.testing.expect(profiles[2].uniteTrack(29) == null);
    try std.testing.expect(profiles[2].uniteTrack(null) == null);
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    combat.active = .{ .actor = 4, .partner = 5, .target = 6, .kind = .unite };
    combat.advanceActiveUniteReturns(); // Legacy/manual actions have no integrated boundary.
    combat.unite_returns[2] = .{ .record = 27, .owner = 2, .target = 6, .ticks = 140, .target_released = true, .handoff_at = 0 };
    try std.testing.expectEqual(alternate.motion.impact_tick, combat.actionMotion(2).?.impact_tick);
    try std.testing.expectEqual(original.attack.ptr, combat.attackFrames(2).ptr);
    combat.unite_returns[2].?.record = 0;
    try std.testing.expectEqual(original.motion.impact_tick, combat.actionMotion(2).?.impact_tick);
    content.schema = "suikoden-battle-trial/18";
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    content.schema = parsed.value.schema;
    scenes[1].record = 0;
    try std.testing.expectError(error.InvalidUniteSceneBinding, content.validate());
    scenes[1].record = 32;
    try std.testing.expectError(error.InvalidUniteSceneBinding, content.validate());
    scenes[1].record = 27;
    profiles[2].unite_motion = original.motion;
    try std.testing.expectError(error.InvalidUniteSceneBinding, content.validate());
}

test "Unite delayed starts preserve idle phase locks camera offsets and local return clocks" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var content = parsed.value;
    content.unite_graphics = &.{};
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    for (profiles) |*profile| profile.item_art = null;
    const legacy_scenes = try allocator.alloc(battle.UniteScene, profiles.len);
    defer allocator.free(legacy_scenes);
    for (profiles, 0..) |*profile, index| if (profile.unite_scenes.len > 0) {
        try std.testing.expectEqual(@as(usize, 1), profile.unite_scenes.len);
        legacy_scenes[index] = profile.unite_scenes[0];
        legacy_scenes[index].track.trail = null;
        profile.unite_scenes = legacy_scenes[index .. index + 1];
    };
    content.schema = "suikoden-battle-trial/19";
    var scenes = [_]battle.UniteScene{profiles[5].unite_scenes[0]};
    const original = scenes[0].track;
    const legacy_json = try std.json.Stringify.valueAlloc(allocator, original, .{});
    defer allocator.free(legacy_json);
    try std.testing.expect(std.mem.indexOf(u8, legacy_json, "start_after") == null);
    try std.testing.expect(std.mem.indexOf(u8, legacy_json, "reaction_on_hit") == null);
    try std.testing.expect(std.mem.indexOf(u8, legacy_json, "screen_offsets") == null);
    scenes[0].track.start_after = 45;
    profiles[5].unite_scenes = &scenes;
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    content.schema = "suikoden-battle-trial/20";
    try content.validate();
    scenes[0].track.reaction_on_hit = true;
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    content.schema = "suikoden-battle-trial/21";
    try content.validate();
    const reaction_json = try std.json.Stringify.valueAlloc(allocator, scenes[0].track, .{});
    defer allocator.free(reaction_json);
    const reaction_roundtrip = try std.json.parseFromSlice(battle.UniteTrack, allocator, reaction_json, .{});
    defer reaction_roundtrip.deinit();
    try std.testing.expect(reaction_roundtrip.value.reaction_on_hit);
    scenes[0].track.reaction_on_hit = false;
    scenes[0].track.start_after = 1000;
    try std.testing.expectError(error.InvalidUniteSceneBinding, content.validate());
    scenes[0].track.start_after = 45;
    const json = try std.json.Stringify.valueAlloc(allocator, scenes[0].track, .{});
    defer allocator.free(json);
    const roundtrip = try std.json.parseFromSlice(battle.UniteTrack, allocator, json, .{});
    defer roundtrip.deinit();
    try std.testing.expectEqual(@as(u16, 45), roundtrip.value.start_after);
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    combat.active = .{ .actor = 4, .partner = 5, .target = 6, .kind = .unite };
    combat.action_ticks = 40;
    combat.presentation_tick = 123;
    try std.testing.expect(combat.isActing(5));
    try std.testing.expect(combat.coordinatorLocked(5));
    try std.testing.expect(combat.uniteMemberWaiting(5));
    try std.testing.expectEqual(@as(u16, 0), combat.animationTick(5));
    try std.testing.expectEqualDeep(profiles[5].sprite, battle.layout.actorLayout(combat, 5).sprite);
    const art = try battle.world_art.load(allocator, @embedFile("fixtures/world_b_party_art.json"));
    defer art.deinit();
    combat.content.world_art = art.value;
    var idle = combat;
    idle.active = null;
    try std.testing.expectEqualDeep(battle.world_art.actorSample(art.value, &idle, 5), battle.world_art.actorSample(art.value, &combat, 5));
    combat.action_ticks = 50;
    try std.testing.expect(!combat.uniteMemberWaiting(5));
    try std.testing.expectEqual(@as(u16, 5), combat.animationTick(5));
    var tick: u16 = 5;
    for (original.attack) |frame| {
        if (tick >= frame.ticks) {
            tick -= frame.ticks;
            continue;
        }
        try std.testing.expectEqual(frame.source_pose.?, battle.world_art.actorSample(art.value, &combat, 5).sample.pose);
        break;
    }
    combat.issueUniteCameraRequests(original.camera[0].at);
    try std.testing.expect(combat.actor_camera == null);
    combat.issueUniteCameraRequests(scenes[0].track.start_after + original.camera[0].at);
    try std.testing.expect(combat.actor_camera != null);
    combat.active = null;
    combat.unite_returns[5] = .{ .record = 1, .owner = 4, .target = 6, .ticks = 155, .target_released = true, .handoff_at = 0 };
    try std.testing.expectEqual(@as(u16, 110), combat.animationTick(5));
    combat.content.world_art = null;
    try std.testing.expectEqualDeep(battle.presentation.actorPosition(battle.layout.homePosition(&combat, 5), battle.layout.homePosition(&combat, 6), original.motion, 110), battle.layout.worldPosition(&combat, 5));
    // Older packets must also reject new Unite fields on enemy profiles.
    const enemies = try allocator.dupe(battle.Profile, content.enemies);
    defer allocator.free(enemies);
    content.enemies = enemies;
    for (profiles) |*profile| profile.unite_scenes = &.{};
    enemies[0].unite_scenes = &scenes;
    content.schema = "suikoden-battle-trial/18";
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
}

test "Unite trail schema bounds serialization and retained screen ring" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    var content = parsed.value;
    content.unite_graphics = &.{};
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    for (profiles) |*profile| profile.item_art = null;
    var scene = [_]battle.UniteScene{profiles[2].unite_scenes[0]};
    const sprite = profiles[2].sprite;
    scene[0].track.trail = .{ .start = 13, .stop = 43, .poses = @splat(sprite) };
    profiles[2].unite_scenes = &scene;
    content.schema = "suikoden-battle-trial/21";
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    content.schema = "suikoden-battle-trial/22";
    try content.validate();
    const json = try std.json.Stringify.valueAlloc(allocator, scene[0].track, .{});
    defer allocator.free(json);
    const decoded = try std.json.parseFromSlice(battle.UniteTrack, allocator, json, .{});
    defer decoded.deinit();
    try std.testing.expectEqualDeep(scene[0].track.trail.?, decoded.value.trail.?);
    scene[0].track.trail.?.start = 0;
    try std.testing.expectError(error.InvalidUniteTrail, content.validate());
    scene[0].track.trail.?.start = 13;
    scene[0].track.trail.?.stop = 13;
    try std.testing.expectError(error.InvalidUniteTrail, content.validate());
    scene[0].track.trail.?.stop = scene[0].track.motion.duration;
    try std.testing.expectError(error.InvalidUniteTrail, content.validate());
    scene[0].track.trail.?.stop = 43;
    scene[0].track.trail.?.poses[0].rect.x = 4095;
    try std.testing.expectError(error.InvalidBattleAssets, content.validate());
    scene[0].track.trail.?.poses[0] = sprite;
    try std.testing.expectError(error.InvalidBattleAssets, content.validateAtlas(1, 1));
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    combat.active = .{ .actor = 2, .partner = 3, .target = 6, .kind = .unite };
    for (0..45) |elapsed| {
        combat.action_ticks = @intCast(elapsed);
        const point: battle.presentation.ScreenPoint = .{ .x = @floatFromInt(elapsed * 10), .y = 17, .depth = 20 };
        combat.advanceUniteTrails(@splat(point));
        const visible = elapsed >= 14 and elapsed <= 42;
        const quads = battle.layout.uniteTrail(combat, 2);
        try std.testing.expectEqual(visible, quads != null);
        if (quads) |draws| {
            try std.testing.expectEqualDeep(point, draws[7].point);
            for (draws, 0..) |quad, index| {
                const sampled = @max(@as(usize, 13), elapsed -| (7 - index));
                try std.testing.expectEqual(@as(f32, @floatFromInt(sampled * 10)), quad.point.x);
            }
            combat.camera_ticks += 100;
            try std.testing.expectEqualDeep(draws[0].point, battle.layout.uniteTrail(combat, 2).?[0].point);
        }
        if (elapsed == 43) try std.testing.expect(combat.unite_trails[2].initialized);
        if (elapsed == 44) try std.testing.expect(!combat.unite_trails[2].initialized);
    }
    combat.action_ticks = 13;
    combat.advanceUniteTrails(@splat(.{ .x = 1, .y = 2, .depth = 3 }));
    combat.active = null;
    combat.advanceUniteTrails(@splat(.{ .x = 0, .y = 0, .depth = 1 }));
    try std.testing.expect(!combat.unite_trails[2].initialized);
}

test "Unite screen offsets use signed interpolation target anchors and return restoration" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var content = parsed.value;
    content.unite_graphics = &.{};
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    const enemies = try allocator.dupe(battle.Profile, content.enemies);
    defer allocator.free(enemies);
    content.party = profiles;
    for (profiles) |*profile| profile.item_art = null;
    content.enemies = enemies;
    var scenes = [_]battle.UniteScene{profiles[2].unite_scenes[0]};
    const offsets = [_]battle.ScreenOffset{
        .{ .start = 33, .updates = 10, .target = true, .value = .{ 0, 0 } },
        .{ .start = 88, .updates = 20, .target = false, .value = .{ 0, 0 } },
    };
    scenes[0].track.screen_offsets = &offsets;
    profiles[2].unite_scenes = &scenes;
    enemies[1].effect_offset = .{ -10, 10 }; // Wild Boar source anchor.
    content.schema = "suikoden-battle-trial/22";
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    scenes[0].track.screen_offsets = &.{};
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    enemies[1].effect_offset = null;
    try content.validate();
    scenes[0].track.screen_offsets = &offsets;
    enemies[1].effect_offset = .{ -10, 10 };
    content.schema = "suikoden-battle-trial/23";
    try content.validate();
    const json = try std.json.Stringify.valueAlloc(allocator, scenes[0].track, .{});
    defer allocator.free(json);
    const decoded = try std.json.parseFromSlice(battle.UniteTrack, allocator, json, .{});
    defer decoded.deinit();
    try std.testing.expectEqualDeep(offsets[0], decoded.value.screen_offsets[0]);
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    combat.encounter = 2;
    combat.active = .{ .actor = 2, .partner = 3, .target = 6, .kind = .unite };
    const cases = [_]struct { at: u16, x: i8 }{
        .{ .at = 32, .x = 0 },   .{ .at = 33, .x = -1 },  .{ .at = 34, .x = -2 },
        .{ .at = 41, .x = -9 },  .{ .at = 42, .x = -10 }, .{ .at = 87, .x = -10 },
        .{ .at = 88, .x = -10 }, .{ .at = 97, .x = -10 }, .{ .at = 98, .x = -9 },
        .{ .at = 106, .x = -1 }, .{ .at = 107, .x = 0 },
    };
    for (cases) |case| {
        combat.action_ticks = case.at;
        try std.testing.expectEqual([2]i8{ case.x, -case.x }, combat.uniteScreenOffset(2));
        const shifted = battle.layout.actorLayout(combat, 2);
        scenes[0].track.screen_offsets = &.{};
        const original = battle.layout.actorLayout(combat, 2);
        scenes[0].track.screen_offsets = &offsets;
        try std.testing.expectApproxEqAbs(original.point.x + @as(f32, @floatFromInt(case.x)) * original.scale, shifted.point.x, 0.001);
        try std.testing.expectApproxEqAbs(original.point.y - @as(f32, @floatFromInt(case.x)) * original.scale, shifted.point.y, 0.001);
    }
    const art = try battle.world_art.load(allocator, @embedFile("fixtures/world_b_party_art.json"));
    defer art.deinit();
    combat.content.world_art = art.value;
    combat.action_ticks = 42;
    const shifted_world = battle.layout.actorLayout(combat, 2);
    scenes[0].track.screen_offsets = &.{};
    const original_world = battle.layout.actorLayout(combat, 2);
    scenes[0].track.screen_offsets = &offsets;
    try std.testing.expectApproxEqAbs(original_world.point.x - 10 * original_world.scale, shifted_world.point.x, 0.001);
    try std.testing.expectApproxEqAbs(original_world.point.y + 10 * original_world.scale, shifted_world.point.y, 0.001);
    combat.content.world_art = null;
    combat.unite_returns[2] = .{ .record = 0, .owner = 2, .target = 6, .ticks = 98, .target_released = true, .handoff_at = 0 };
    combat.active = .{ .actor = 0, .target = 1, .kind = .attack };
    try std.testing.expectEqual([2]i8{ -9, 9 }, combat.uniteScreenOffset(2));
    combat.unite_returns[2] = null;
    combat.active = .{ .actor = 2, .partner = 3, .target = 6, .kind = .unite };
    combat.action_ticks = 42;
    enemies[1].effect_offset = .{ 130, -130 };
    try std.testing.expectEqual([2]i8{ -126, 126 }, combat.uniteScreenOffset(2));
    enemies[1].effect_offset = .{ -10, 10 };
    combat.active = null;
    try std.testing.expectEqual([2]i8{ 0, 0 }, combat.uniteScreenOffset(2));
    combat.actor_screen_offsets[2] = .{ 5, -5 };
    combat.content.world_art = art.value;
    try std.testing.expectEqual([2]i8{ 0, 0 }, combat.uniteScreenOffset(2));
    combat.content.world_art = null;
    profiles[2].revival_art = null;
    const revival_origin = battle.layout.homePosition(&combat, 2);
    combat.revivals[2] = .{ .started_at = combat.camera_ticks, .origin = revival_origin, .screen_offset = .{ 5, -5 }, .original_status = .healthy };
    const old_revival = battle.layout.actorLayout(combat, 2);
    const old_origin = battle.layout.worldPoint(combat, revival_origin);
    try std.testing.expectApproxEqAbs(old_origin.y - 5 * old_revival.scale, old_revival.point.y, 0.001);
    combat.revivals[2] = null;
    combat.actor_screen_offsets[2] = .{ 0, 0 };
    var bad = offsets;
    scenes[0].track.screen_offsets = &bad;
    bad[0].updates = 0;
    try std.testing.expectError(error.InvalidUniteScreenOffset, content.validate());
    bad = offsets;
    bad[1].start = 34;
    try std.testing.expectError(error.InvalidUniteScreenOffset, content.validate());
    bad = offsets;
    bad[0].start = 0;
    try std.testing.expectError(error.InvalidUniteScreenOffset, content.validate());
    bad = offsets;
    bad[0].value[0] = 513;
    try std.testing.expectError(error.InvalidUniteScreenOffset, content.validate());
    bad = offsets;
    enemies[1].effect_offset = .{ 513, 0 };
    try std.testing.expectError(error.InvalidUniteScreenOffset, content.validate());
}
