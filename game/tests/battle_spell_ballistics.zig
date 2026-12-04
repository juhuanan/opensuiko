const std = @import("std");
const battle = @import("battle");
const allocator = std.testing.allocator;
const fixtures = @import("battle_fixtures.zig");

test "Explosion scale noise repeated sizes and inward line transforms remain bounded" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const id = packet.indexOf("spell_4").?;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 320, &draws);
    try std.testing.expectEqual(@as(usize, 1275), draws.cursor);
    try std.testing.expectEqual(@as(i32, 243), instance.noise_scale);
    try std.testing.expectEqual(@as(i32, 7286), instance.particles[8].size_override);
    try std.testing.expectEqualDeep([3]i32{ -53248, 286720, 0 }, instance.particles[8].head);
    try std.testing.expectEqualDeep([3]i32{ 4339, 4339, 4339 }, instance.particles[8].spawn_scale);
    try instance.advance(&packet, 449, &draws);
    try std.testing.expectEqual(@as(usize, 1275), draws.cursor);
    const spells = try fixtures.isolateSpell(&packet, id);
    defer allocator.free(spells);
    const original = spells[id].program.?;
    var groups = [_]battle.spell_scene.Emitter{ original.emitters[0], original.emitters[1], original.emitters[2] };
    spells[id].program.?.emitters = &groups;
    try packet.validate(4096, 4096);
    groups[0].repeat_size_min = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[0] = original.emitters[0];
    try fixtures.expectInvalidSpellVariants(&packet, &groups[2], .{
        .{ .model_track = 128 },
        .{ .model_track = null },
        .{ .spawn_stop = 449 },
    });
    spells[id].program.?.scale_noise.?.modulus = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program = original;
    spells[id].program.?.scale_noise.?.bias = 10000;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program = original;
    spells[id].program.?.scale_noise = null;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program = original;
    const tracks = try allocator.dupe([]const battle.spell_scene.Sample, original.tracks);
    defer allocator.free(tracks);
    const model = try allocator.dupe(battle.spell_scene.Sample, tracks[1]);
    defer allocator.free(model);
    tracks[1] = model;
    spells[id].program.?.tracks = tracks;
    model[0].scale = @splat(65536);
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program = original;
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/20";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Earthquake opaque rocks bounce retain active impact positions and bound source motion" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const id = packet.indexOf("spell_24").?;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 129, &draws);
    try std.testing.expectEqual(@as(usize, 103), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ 349526, 126976, -1634304 }, instance.particles[0].head);
    try std.testing.expectEqual(@as(i32, 65314), instance.particles[0].node_rotation);
    const frame = battle.spell_scene.frameAt(&packet, &instance, 129);
    try std.testing.expectEqual(@as(usize, 1), frame.count);
    try std.testing.expectEqual(battle.spell_scene.Blend.@"opaque", frame.commands[0].blend);
    try instance.advance(&packet, 157, &draws);
    try std.testing.expectEqual(@as(usize, 355), draws.cursor);
    try std.testing.expectEqual(@as(u16, 157), instance.last_landing);
    try std.testing.expectEqualDeep([3]i32{ -27306, 0, -57344 }, instance.particles[0].velocity);
    const first_impact = instance.particles[0].splash_position;
    try std.testing.expectEqualDeep([3]i32{ -387736, 126976, 0 }, first_impact);
    const program = packet.spells[id].program.?;
    const base = battle.spell_scene.cameraAt(program, 157, battle.drops.initial_camera);
    try std.testing.expectEqual(base.focus[2] + 5, battle.spell_scene.instanceCameraAt(program, &instance, 157).focus[2]);
    try instance.advance(&packet, 159, &draws);
    try std.testing.expectEqual(@as(u16, 157), instance.last_landing);
    try instance.advance(&packet, 187, &draws);
    try std.testing.expectEqualDeep(first_impact, instance.particles[0].splash_position);
    try instance.advance(&packet, 321, &draws);
    try std.testing.expectEqual(@as(usize, 1625), draws.cursor);
    for (instance.particles[0..20]) |node| try std.testing.expect(!node.active and !node.splash_active);
    const spells = try fixtures.isolateSpell(&packet, id);
    defer allocator.free(spells);
    const original = spells[id].program.?;
    try packet.validate(4096, 4096);
    try fixtures.expectInvalidSpellVariants(&packet, &spells[id].program.?.emitter.?, .{
        .{ .gravity = 0 },
        .{ .bounce_divisor = 1 },
        .{ .spin_modulus = 0 },
        .{ .focus_stride = 0 },
        .{ .spawn_at = &.{129} },
        .{ .min_x = 0 },
    });
    const objects = try allocator.dupe(battle.spell_scene.Object, original.objects);
    defer allocator.free(objects);
    spells[id].program.?.objects = objects;
    objects[1].random_node_angles[0].?.draw = 100;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[1] = original.objects[1];
    objects[1].particle_part = .pulse;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program = original;
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/21";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Thunder God radial births delayed spark rise and ignored initial delays are bounded" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const id = packet.indexOf("spell_32").?;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try std.testing.expectEqual(@as(usize, 96), draws.cursor);
    try instance.advance(&packet, 189, &draws);
    try std.testing.expectEqual(@as(usize, 100), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ 614400, 0, 0 }, instance.particles[0].splash_position);
    try std.testing.expectEqual(@as(u16, 63), instance.particles[0].life);
    try std.testing.expectEqual(@as(i32, 513), instance.particles[0].pulse_size);
    try instance.advance(&packet, 252, &draws);
    try std.testing.expectEqual(@as(i32, -73728), instance.particles[0].spark_height);
    try std.testing.expect(instance.particles[0].splash_active);
    try instance.advance(&packet, 268, &draws);
    try std.testing.expect(instance.particles[0].splash_active);
    try instance.advance(&packet, 269, &draws);
    try std.testing.expect(!instance.particles[0].splash_active);
    try instance.advance(&packet, 357, &draws);
    try std.testing.expectEqual(@as(usize, 184), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ 53248, 204800, -499712 }, instance.particles[8].head);
    for (instance.particles[8..32]) |node| try std.testing.expect(node.active and node.age == 1);
    try instance.advance(&packet, 397, &draws);
    try std.testing.expectEqual(@as(usize, 472), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ -73728, -49152, -589824 }, instance.particles[8].head);
    try instance.advance(&packet, 485, &draws);
    try std.testing.expectEqual(@as(usize, 472), draws.cursor);
    for (instance.particles[0..32]) |node| try std.testing.expect(!node.active and !node.splash_active);
    const spells = try fixtures.isolateSpell(&packet, id);
    defer allocator.free(spells);
    const emitters = try allocator.dupe(battle.spell_scene.Emitter, spells[id].program.?.emitters);
    defer allocator.free(emitters);
    spells[id].program.?.emitters = emitters;
    try packet.validate(4096, 4096);
    try fixtures.expectInvalidSpellVariants(&packet, &emitters[0], .{
        .{ .spark_velocity_z = 1 },
        .{ .spark_min_z = 0 },
        .{ .spawn_override = .{ 134217729, 0, 0 } },
        .{ .initial_delays = false },
    });
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/22";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Final Flame ballistics retain late birth ordering and bound gravity and delay inputs" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const id = packet.indexOf("spell_29").?;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 65, &draws);
    try std.testing.expectEqual(@as(usize, 123), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ -28672, -28672, -94549 }, instance.particles[0].head);
    try instance.advance(&packet, 208, &draws);
    try std.testing.expectEqual(@as(u16, 208), instance.last_landing);
    try std.testing.expect(instance.particles[20].splash_active);
    try instance.advance(&packet, 373, &draws);
    try std.testing.expectEqual(@as(usize, 404), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ -38400, -8192, 76800 }, instance.particles[49].head);
    try instance.advance(&packet, 388, &draws);
    try std.testing.expectEqual(@as(usize, 430), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ -614400, -8192, 1228800 }, instance.particles[49].splash_position);
    try instance.advance(&packet, 586, &draws);
    try std.testing.expectEqual(@as(usize, 532), draws.cursor);
    for (instance.particles[0..80]) |node| try std.testing.expect(!node.active and !node.splash_active);
    const spells = try fixtures.isolateSpell(&packet, id);
    defer allocator.free(spells);
    const emitters = try allocator.dupe(battle.spell_scene.Emitter, spells[id].program.?.emitters);
    defer allocator.free(emitters);
    spells[id].program.?.emitters = emitters;
    const flames = emitters[2];
    try packet.validate(4096, 4096);
    try fixtures.expectInvalidSpellVariants(&packet, &emitters[0], .{
        .{ .gravity = 0 },
        .{ .gravity = -65536 },
    });
    emitters[2].spawn_stop = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    emitters[2] = flames;
    emitters[1].landing_z = -1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}
