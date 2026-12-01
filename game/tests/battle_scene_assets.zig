const std = @import("std");
const battle = @import("battle");
const allocator = std.testing.allocator;
const spellOnlyFixture = @import("battle_fixtures.zig").spellOnlyFixture;

test "Buddha generic clip flags and schema reject missing or unsafe art" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/blacksmith_battle.json"));
    defer parsed.deinit();
    var content = parsed.value;
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    const art = profiles[0].revival_art.?;
    var frames = [_]battle.Frame{ art.down.frames[0], art.recovery.frames[0] };
    frames[0].ticks = 2;
    frames[1].ticks = 3;
    var clip = art.down;
    clip.frames = &frames;
    clip.advances = true;
    clip.loop = true;
    try std.testing.expectEqualDeep(frames[0].pose, clip.sample(0));
    try std.testing.expectEqualDeep(frames[0].pose, clip.sample(1));
    try std.testing.expectEqualDeep(frames[1].pose, clip.sample(2));
    try std.testing.expectEqualDeep(frames[0].pose, clip.sample(5));
    clip.loop = false;
    try std.testing.expectEqualDeep(frames[1].pose, clip.sample(100));
    clip.advances = false;
    try std.testing.expectEqualDeep(frames[0].pose, clip.sample(100));
    profiles[0].revival_art = null;
    try std.testing.expectError(error.MissingRevivalArt, content.validate());
    profiles[0].revival_art = art;
    profiles[0].revival_art.?.down.frames = &.{};
    try std.testing.expectError(error.InvalidRevivalArt, content.validate());
    profiles[0].revival_art = art;
    profiles[0].revival_art.?.down.frames = &frames;
    frames[0].ticks = 0;
    try std.testing.expectError(error.InvalidBattleAssets, content.validate());
    frames[0].ticks = 2;
    frames[0].pose.rect.x = 2048;
    try std.testing.expectError(error.InvalidBattleAssets, content.validateAtlas(2048, 4096));
}

test "Critical schema39 keeps legacy packets readable and validates physical asset bindings" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    try packet.validate(4096, 4096);
    packet.schema = "suikoden-spell-scenes/38";
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.physical_white_poses = &.{};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.unite_impacts = packet.unite_impacts[0..3];
    const reactions = try allocator.dupe(battle.spell_scene.UniteReaction, packet.unite_reactions);
    defer allocator.free(reactions);
    for (reactions) |*reaction| {
        reaction.retain_lock = false;
        reaction.palette_cycle = null;
        if (reaction.record == 27 or reaction.record == 30) reaction.* = .{ .record = reaction.record, .variant = reaction.variant, .duration = reaction.duration, .blocker = "legacy", .poses = &.{}, .white = &.{}, .offsets = &.{}, .motions = &.{}, .impacts = &.{} };
    }
    packet.unite_reactions = reactions;
    const hurt = try allocator.dupe(battle.spell_scene.HurtPose, packet.hurt_poses);
    defer allocator.free(hurt);
    for (hurt) |*pose| pose.idle_flash = null;
    packet.hurt_poses = hurt;
    try packet.validate(4096, 4096);
    const legacy = try std.json.Stringify.valueAlloc(allocator, packet, .{});
    defer allocator.free(legacy);
    try std.testing.expect(std.mem.indexOf(u8, legacy, "physical_white_poses") == null);
    packet = parsed.value;
    const poses = try allocator.dupe(@TypeOf(packet.physical_white_poses[0]), packet.physical_white_poses);
    defer allocator.free(poses);
    packet.physical_white_poses = poses;
    poses[0].entry = @intCast(packet.entries.len);
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    poses[0] = parsed.value.physical_white_poses[0];
    poses[1].id = poses[0].id;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "spell schema46 admits the source ranged impact without weakening older packets" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const impacts = try allocator.alloc(@TypeOf(packet.unite_impacts[0]), packet.unite_impacts.len + 1);
    defer allocator.free(impacts);
    @memcpy(impacts[0..packet.unite_impacts.len], packet.unite_impacts);
    impacts[impacts.len - 1] = impacts[0];
    impacts[impacts.len - 1].id = 3;
    packet.unite_impacts = impacts;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/46";
    try packet.validate(4096, 4096);
    impacts[impacts.len - 1].id = 4;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "animated column gaps follow source updates and reject unsafe packets" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = spellOnlyFixture(parsed.value);
    var gaps: [64]u16 = undefined;
    const samples: [64]battle.spell_scene.Sample = @splat(.{});
    const shapes: [64]battle.spell_scene.ColumnShape = @splat(.{ .radius = 800, .top_radius = 0, .base_height = -100, .height = 0, .inner = .{ 80, 80, 80 }, .outer = .{ 16, 16, 16 } });
    const wash: [65][3]u8 = @splat(.{ 0, 0, 0 });
    for (&gaps, 0..) |*gap, index| gap.* = @intCast((0x190000 - 0x3200 * (@as(i32, @intCast(index)) + 1)) >> 12);
    gaps[30] = 0;
    var mesh = battle.spell_scene.Mesh{ .kind = .column, .anchor = .world, .track = 0, .start = 0, .stop = 63, .origin = .{ 0, -30, -40 }, .radius = 800, .segments = 10, .inner = .{ 80, 80, 80 }, .outer = .{ 16, 16, 16 }, .shape_samples = &shapes, .segment_gaps = &gaps };
    var spells = [_]battle.spell_scene.Spell{.{ .id = "column", .name = "Column", .program = .{ .impact = 2, .duration = 64, .initial_draws = 0, .tracks = &.{&samples}, .objects = &.{}, .cameras = &.{}, .meshes = (&mesh)[0..1], .wash = &wash, .wash_blend = .additive } }};
    packet.spells = &spells;
    packet.schema = "suikoden-spell-scenes/46";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/47";
    try packet.validate(4096, 4096);
    const animated_json = try std.json.Stringify.valueAlloc(allocator, mesh, .{});
    defer allocator.free(animated_json);
    try std.testing.expect(std.mem.indexOf(u8, animated_json, "segment_gaps") != null);
    mesh.segment_gaps = &.{};
    const legacy_json = try std.json.Stringify.valueAlloc(allocator, mesh, .{});
    defer allocator.free(legacy_json);
    try std.testing.expect(std.mem.indexOf(u8, legacy_json, "segment_gaps") == null);
    mesh.segment_gaps = &gaps;
    const instance = battle.spell_scene.Instance{ .spell = 0, .caster = .{ 0, 0, 0 }, .target = .{ 0, 0, 0 }, .initial_camera = battle.drops.initial_camera };
    for ([_]u16{ 0, 30, 62 }) |update| {
        const animated = battle.spell_scene.frameAt(&packet, &instance, update);
        mesh.segment_gaps = &.{};
        mesh.segment_gap = gaps[update];
        const fixed = battle.spell_scene.frameAt(&packet, &instance, update);
        try std.testing.expectEqual(@as(usize, 10), animated.count);
        try std.testing.expectEqualDeep(fixed.commands[0..fixed.count], animated.commands[0..animated.count]);
        mesh.segment_gap = 0;
        mesh.segment_gaps = &gaps;
    }
    mesh.segment_gaps = gaps[0..62];
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    mesh.segment_gaps = &gaps;
    gaps[10] = 409;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    gaps[10] = 200;
    mesh.segment_gap = 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    mesh.segment_gap = 0;
    mesh.kind = .fan;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "portable scene library imports33 art records and refuses untraced choreography" {
    const packet = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer packet.deinit();
    try std.testing.expectEqual(@as(usize, 33), packet.value.spells.len);
    try std.testing.expect(packet.value.indexOf("spell_1") != null);
    try std.testing.expect(packet.value.indexOf("spell_9") != null);
    try std.testing.expect(packet.value.indexOf("spell_2") != null);
    try std.testing.expect(packet.value.indexOf("spell_10") != null);
    try std.testing.expect(packet.value.indexOf("spell_11") != null);
    try std.testing.expect(packet.value.indexOf("spell_4") != null);
    try std.testing.expect(packet.value.indexOf("spell_26") != null);
    try std.testing.expect(packet.value.indexOf("spell_27") != null);
    try std.testing.expect(packet.value.indexOf("spell_5") != null);
    for (packet.value.spells) |spell| if (spell.program == null) {
        try std.testing.expectEqualStrings("object_choreography_not_exported", spell.blocker.?);
    };
}

test "portable scene programs match independent Python geometry and BIOS draws" {
    const C = struct { index: usize, texture: ?u16, vertices: []const [2]f32, depth: i32 };
    const Case = struct { target_height: u16 = 0, target_center: [2]i32 = .{ 0, 0 }, target_idle_center: [2]i32 = .{ 0, 0 }, party: []const struct { position: [3]i32 } = &.{}, spell: []const u8, update: u16, caster: [3]i32, target: [3]i32, targets: []const struct { formation_slot: ?u8 = null, position: [3]i32, center: [2]i32 }, draw_count: usize, camera: [12]i32, wash: [3]u8, count: usize, commands: []const C };
    const Vectors = struct { seed: u32, cases: []const Case };
    const vectors = try std.json.parseFromSlice(Vectors, allocator, @embedFile("fixtures/spell_scene_geometry.json"), .{});
    defer vectors.deinit();
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = &parsed.value;
    var draws = battle.systems.Draws{ .bios_state = vectors.value.seed };
    var instance: ?battle.spell_scene.Instance = null;
    for (vectors.value.cases) |case| {
        const index = packet.indexOf(case.spell).?;
        if (instance == null or instance.?.spell != index) {
            draws = .{ .bios_state = vectors.value.seed };
            var party: [6]battle.spell_scene.Target = undefined;
            for (case.party, 0..) |member, slot| party[slot] = .{ .position = member.position };
            instance = try battle.spell_scene.Instance.beginForParty(packet, index, case.caster, case.target, battle.drops.initial_camera, &draws, party[0..case.party.len]);
        }
        instance.?.target_height = case.target_height;
        instance.?.target_center = case.target_center;
        instance.?.target_idle_center = case.target_idle_center;
        instance.?.target_count = @intCast(case.targets.len);
        for (case.targets, 0..) |target, i| instance.?.targets[i] = .{ .formation_slot = target.formation_slot, .position = target.position, .center = target.center };
        try instance.?.advance(packet, case.update, &draws);
        try std.testing.expectEqual(case.draw_count, draws.cursor);
        const cam = battle.spell_scene.instanceCameraAt(packet.spells[index].program.?, &instance.?, case.update);
        try std.testing.expectEqualDeep(case.camera, cam.focus ++ cam.angles ++ cam.translation ++ cam.scale);
        const frame = battle.spell_scene.frameAt(packet, &instance.?, case.update);
        try std.testing.expectEqual(case.count, frame.count);
        try std.testing.expectEqualDeep(case.wash, frame.wash);
        for (case.commands) |expected| {
            const actual = frame.commands[expected.index];
            try std.testing.expectEqual(expected.texture, actual.texture);
            try std.testing.expectEqual(expected.depth, actual.depth);
            try std.testing.expectEqual(expected.vertices.len, actual.count);
            for (expected.vertices, 0..) |xy, i| {
                errdefer std.debug.print("spell={s} update={d} command={d} vertex={d}\n", .{ case.spell, case.update, expected.index, i });
                try std.testing.expectApproxEqAbs(xy[0], actual.vertices[i].x, 0.01);
                try std.testing.expectApproxEqAbs(xy[1], actual.vertices[i].y, 0.01);
            }
        }
        const actor = @import("battle_camera").projectScene(cam, case.target, .{}).?;
        const effect = battle.drops.project(cam, case.target);
        try std.testing.expectEqualDeep(actor, effect);
    }
}

test "scene parser rejects bad atlas paths dimensions and unsafe program data" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    packet.atlas = "../actors.png";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet = parsed.value;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(1, 1));
    var hurt = [_]battle.spell_scene.HurtPose{.{ .id = "bad", .entry = 4095 }};
    packet.hurt_poses = &hurt;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    spells[0].program.?.initial_draws = 129;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[0] = parsed.value.spells[0];
    var events = [_]battle.spell_scene.CameraEvent{spells[0].program.?.cameras[0]};
    spells[0].program.?.cameras = &events;
    events[0].target.translation[2] = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    events[0].target.translation[2] = 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "band meshes reject missing angle samples odd segments and older schema versions" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const index = packet.indexOf("spell_23").?;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const meshes = try allocator.dupe(battle.spell_scene.Mesh, spells[index].program.?.meshes);
    defer allocator.free(meshes);
    spells[index].program.?.meshes = meshes;
    meshes[1].opening = &.{};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[1] = parsed.value.spells[index].program.?.meshes[1];
    meshes[1].segments = 31;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[1] = parsed.value.spells[index].program.?.meshes[1];
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/8";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "screen light ramps reject truncated samples depth overflow and older schemas" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    var spell = packet.spells[packet.indexOf("spell_30").?];
    packet.spells = (&spell)[0..1];
    spell.program.?.meshes = &.{};
    var screen = spell.program.?.screen_washes[0];
    spell.program.?.screen_washes = (&screen)[0..1];
    try packet.validate(4096, 4096);
    const colors = screen.colors;
    screen.colors = &.{};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    screen.colors = colors;
    screen.depth = 510;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    screen.depth = 0;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/8";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "falling particle scenes reject invalid random ranges splash bindings and old schema" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    var spell = packet.spells[packet.indexOf("spell_12").?];
    packet.spells = (&spell)[0..1];
    const original = spell.program.?.emitter.?;
    try packet.validate(4096, 4096);
    spell.program.?.emitter.?.speed_range = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.splash_track = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.spawn_stop = original.stop;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/9";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "lightning scenes validate paired children limits and endpoint reaction release" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    var spell = packet.spells[packet.indexOf("spell_17").?];
    packet.spells = (&spell)[0..1];
    const original = spell.program.?.emitter.?;
    try std.testing.expectEqual(spell.program.?.reaction.?.offsets.len, spell.program.?.reaction.?.release.?);
    try packet.validate(4096, 4096);
    spell.program.?.reaction.?.release.? += 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.reaction.?.release.? -= 1;
    spell.program.?.emitter.?.spawn_at = &.{177};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.spark_life_min = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.pulse_life = 255;
    spell.program.?.emitter.?.pulse_grow = 4096;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/10";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "repeating lightning requires bounded unique formation slots and timed origins" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    var spell = packet.spells[packet.indexOf("spell_18").?];
    packet.spells = (&spell)[0..1];
    const original = spell.program.?.emitter.?;
    try packet.validate(4096, 4096);
    spell.program.?.emitter.?.repeat_until = original.strike_at;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.strike_radius = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/11";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    const objects = try allocator.dupe(battle.spell_scene.Object, spell.program.?.objects);
    defer allocator.free(objects);
    spell.program.?.objects = objects;
    const until = objects[6].origin_until;
    objects[6].origin_until = spell.program.?.duration + 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[6].origin_until = until;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, 0, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try std.testing.expectError(error.InvalidSpellTargets, instance.advance(&packet, 1, &draws));
    try std.testing.expectEqual(@as(u16, 0), instance.elapsed);
    instance.target_count = 2;
    instance.targets[0] = .{ .formation_slot = 0 };
    instance.targets[1] = .{ .formation_slot = 2 };
    try instance.advance(&packet, 1, &draws);
    instance.targets[1].formation_slot = 0;
    try std.testing.expectError(error.InvalidSpellTargets, instance.advance(&packet, 2, &draws));
    instance.targets[1].formation_slot = 6;
    try std.testing.expectError(error.InvalidSpellTargets, instance.advance(&packet, 2, &draws));
    instance.targets[1].formation_slot = 2;
    instance.targets[1].position[0] = 32768;
    try std.testing.expectError(error.InvalidSpellTargets, instance.advance(&packet, 2, &draws));
    try std.testing.expectEqual(@as(u16, 1), instance.elapsed);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "arranged bolt payload bounds placements closure and target height before mutation" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    var spell = packet.spells[packet.indexOf("spell_19").?];
    packet.spells = (&spell)[0..1];
    const original = spell.program.?.emitter.?;
    try packet.validate(4096, 4096);
    spell.program.?.emitter.?.fixed_positions = original.fixed_positions[0..15];
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.persistent_from = original.count;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.spark_turn_stop = original.spark_turn_at - 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    spell.program.?.emitter.?.spark_turn_step = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/12";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    try std.testing.expectError(error.InvalidSpellTargets, battle.spell_scene.Instance.begin(&packet, 0, .{ 120, 50, 0 }, .{ -128, 0, 32768 }, battle.drops.initial_camera, &draws));
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    var instance = try battle.spell_scene.Instance.begin(&packet, 0, .{ 120, 50, 0 }, .{ -128, 0, 1675 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 336, &draws);
    // The phase closes an old spark before the same update's primary landing re-enables it.
    try std.testing.expect(instance.particles[12].splash_active);
    try std.testing.expectEqual(@as(i32, 1024), instance.particles[12].spark_angle);
    try std.testing.expectEqual(@as(u16, 1), instance.particles[12].splash_age);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "contracting particles validate split image tracks and reaction gaps" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    var spell = packet.spells[packet.indexOf("spell_20").?];
    packet.spells = (&spell)[0..1];
    const original = spell.program.?.emitter.?;
    try packet.validate(4096, 4096);
    spell.program.?.emitter.?.spark_stop = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.emitter = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/13";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    const meshes = try allocator.dupe(battle.spell_scene.Mesh, spell.program.?.meshes);
    defer allocator.free(meshes);
    spell.program.?.meshes = meshes;
    meshes[1].angles[2] = 1048577;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[1].angles[2] = 2048;
    const reaction = spell.program.?.reaction.?;
    spell.program.?.reaction.?.active_samples = &.{true};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spell.program.?.reaction = reaction;
    const objects = try allocator.dupe(battle.spell_scene.Object, spell.program.?.objects);
    defer allocator.free(objects);
    spell.program.?.objects = objects;
    const piece_track = objects[8].piece_track;
    objects[8].piece_track = @intCast(spell.program.?.tracks.len);
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[8].piece_track = piece_track;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, 0, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 158, &draws);
    try std.testing.expect(instance.particles[0].active and instance.particles[0].landed);
    try std.testing.expectEqual(@as(u16, 14), instance.particles[0].age);
    try std.testing.expectEqual(@as(u16, 46), instance.particles[0].pulse_life);
    try instance.advance(&packet, 208, &draws);
    try std.testing.expectEqual(@as(u16, 64), instance.particles[0].age);
    try instance.advance(&packet, 209, &draws);
    try std.testing.expect(!instance.particles[0].active);
    try std.testing.expect(battle.spell_scene.reactionAt(&packet, &instance, 258, "crow") != null);
    try std.testing.expect(battle.spell_scene.reactionAt(&packet, &instance, 259, "crow") == null);
    try std.testing.expect(battle.spell_scene.reactionAt(&packet, &instance, 260, "crow") == null);
    try std.testing.expect(battle.spell_scene.reactionAt(&packet, &instance, 261, "crow") != null);
    try instance.advance(&packet, 289, &draws);
    try std.testing.expect(!instance.particles[0].splash_active);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "scheduled pulse scenes reject malformed events roles and obsolete schemas" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const id = packet.indexOf("spell_6").?;
    const original = spells[id];
    var events = [_]battle.spell_scene.PulseSpawn{original.program.?.emitter.?.pulse_spawns[0]};
    spells[id].program.?.emitter.?.pulse_spawns = &events;
    try packet.validate(4096, 4096);
    events[0].index = 40;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    spells[id].program.?.emitter.?.height_range = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    const objects = try allocator.dupe(battle.spell_scene.Object, original.program.?.objects);
    defer allocator.free(objects);
    spells[id].program.?.objects = objects;
    objects[1].particle_part = .primary;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/14";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "parabolic strip parser rejects truncated edges and oversized local geometry" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const id = packet.indexOf("spell_16").?;
    const meshes = try allocator.dupe(battle.spell_scene.Mesh, spells[id].program.?.meshes);
    defer allocator.free(meshes);
    spells[id].program.?.meshes = meshes;
    const original = meshes[0];
    meshes[0].strip_edges = original.strip_edges[0..2];
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[0] = original;
    const samples = try allocator.dupe([]const [2][3]i16, original.strip_edges);
    defer allocator.free(samples);
    const vertices = try allocator.dupe([2][3]i16, samples[0]);
    defer allocator.free(vertices);
    samples[0] = vertices;
    meshes[0].strip_edges = samples;
    vertices[0][0][0] = 4097;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[0] = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/15";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    const paired = packet.indexOf("spell_14").?;
    const tracks = try allocator.dupe([]const battle.spell_scene.Sample, spells[paired].program.?.tracks);
    defer allocator.free(tracks);
    const samples2 = try allocator.dupe(battle.spell_scene.Sample, tracks[1]);
    defer allocator.free(samples2);
    tracks[1] = samples2;
    spells[paired].program.?.tracks = tracks;
    samples2[145].target_weight[0] = 32769;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "sphere scene parser bounds pool radius and node variation and gates RGB schema" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const id = packet.indexOf("spell_13").?;
    const original = spells[id];
    try packet.validate(4096, 4096);
    spells[id].program.?.emitter.?.count = 51;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    spells[id].program.?.emitter.?.radius = 201;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    const objects = try allocator.dupe(battle.spell_scene.Object, original.program.?.objects);
    defer allocator.free(objects);
    spells[id].program.?.objects = objects;
    objects[1].random_node_angle.?.draw = 100;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/16";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "cycling sprite parser rejects stale schemas unsafe draw strides and truncated scale tracks" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const id = packet.indexOf("spell_3").?;
    const original = spells[id];
    for ([_]u8{ 0, 9, 255 }) |stride| {
        spells[id] = original;
        spells[id].program.?.emitter.?.delay_stride = stride;
        try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    }
    spells[id] = original;
    spells[id].program.?.initial_draws = 28;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    spells[id].program.?.emitter.?.scale_track = 0;
    const tracks = try allocator.dupe([]const battle.spell_scene.Sample, original.program.?.tracks);
    defer allocator.free(tracks);
    spells[id].program.?.tracks = tracks;
    tracks[0] = tracks[0][0..1];
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id] = original;
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/17";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "falling trail parser rejects out of range history pulse roles and unsafe focus impulses" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const id = packet.indexOf("spell_28").?;
    const original = spells[id].program.?;
    const groups = try allocator.dupe(battle.spell_scene.Emitter, original.emitters);
    defer allocator.free(groups);
    const objects = try allocator.dupe(battle.spell_scene.Object, original.objects);
    defer allocator.free(objects);
    spells[id].program.?.emitters = groups;
    spells[id].program.?.objects = objects;
    groups[0].trail_count = 11;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[0] = original.emitters[0];
    objects[5].trail_index = 10;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[5] = original.objects[5];
    objects[49].particle_part = .pulse;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[49] = original.objects[49];
    groups[1].focus_kick = 129;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[1] = original.emitters[1];
    groups[1].height_range = 0;
    try packet.validate(4096, 4096);
    groups[1] = original.emitters[1];
    packet = spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/18";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "spell schema 53 computes particle extents while older packets replay their tables" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = spellOnlyFixture(parsed.value);
    var spell = packet.spells[packet.indexOf("spell_1").?];
    packet.spells = (&spell)[0..1];
    const emitter = &spell.program.?.emitter.?;
    try std.testing.expectEqual(@as(i32, 16), emitter.particleExtent(289));
    packet.schema = "suikoden-spell-scenes/53";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    emitter.roots = &.{};
    try packet.validate(4096, 4096);
    try std.testing.expectEqual(@as(i32, 0), emitter.particleExtent(0));
    try std.testing.expectEqual(@as(i32, 16), emitter.particleExtent(288));
    try std.testing.expectEqual(@as(i32, 17), emitter.particleExtent(289));
    try std.testing.expectEqual(@as(i32, 300), emitter.particleExtent(90000));
    var particle: battle.spell_scene.Particle = .{};
    var draws = battle.systems.Draws{ .values = &.{ 16, 0 } };
    try particle.circle(17, emitter, &draws);
    try std.testing.expectEqual([3]i32{ 0, -17 * 4096, 0 }, particle.head);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    packet.schema = "suikoden-spell-scenes/52";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "battle.spell_scene.parseSchemaVersion parses v1..v53 and rejects invalid schemas" {
    try std.testing.expectEqual(@as(?u8, 1), battle.spell_scene.parseSchemaVersion("suikoden-spell-scenes/1"));
    try std.testing.expectEqual(@as(?u8, 25), battle.spell_scene.parseSchemaVersion("suikoden-spell-scenes/25"));
    try std.testing.expectEqual(@as(?u8, 52), battle.spell_scene.parseSchemaVersion("suikoden-spell-scenes/52"));
    try std.testing.expectEqual(@as(?u8, 53), battle.spell_scene.parseSchemaVersion("suikoden-spell-scenes/53"));
    try std.testing.expectEqual(@as(?u8, null), battle.spell_scene.parseSchemaVersion("suikoden-spell-scenes/0"));
    try std.testing.expectEqual(@as(?u8, null), battle.spell_scene.parseSchemaVersion("suikoden-spell-scenes/01"));
    try std.testing.expectEqual(@as(?u8, null), battle.spell_scene.parseSchemaVersion("suikoden-spell-scenes/54"));
    try std.testing.expectEqual(@as(?u8, null), battle.spell_scene.parseSchemaVersion("bad"));
}
