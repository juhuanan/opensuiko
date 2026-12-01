const std = @import("std");
const battle = @import("battle");
const allocator = std.testing.allocator;
const fixtures = @import("battle_fixtures.zig");

test "rising spell sprites reuse scaled spawn positions and keep their final life-zero frame" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    const packet = &parsed.value;
    const index = packet.indexOf("spell_21").?;
    var values: [60]u15 = undefined;
    for (&values, 0..) |*value, i| value.* = if (i % 3 == 2) 59 else 0;
    var draws = battle.systems.Draws{ .values = &values };
    var instance = try battle.spell_scene.Instance.begin(packet, index, .{ 120, 50, 0 }, .{ 128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(packet, 176, &draws);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    try instance.advance(packet, 177, &draws);
    try std.testing.expectEqual(@as(usize, 30), draws.cursor);
    for (instance.particles[0..10]) |particle| {
        try std.testing.expect(particle.active);
        try std.testing.expectEqual(@as(u16, 58), particle.life);
        try std.testing.expectEqualDeep([3]i32{ -29 * 4096, -7 * 4096, -13653 }, particle.head);
    }
    try instance.advance(packet, 235, &draws);
    try std.testing.expect(instance.particles[0].active);
    try std.testing.expectEqual(@as(u16, 0), instance.particles[0].life);
    const fraction = instance.particles[0].head[2] & 4095;
    try instance.advance(packet, 236, &draws);
    try std.testing.expect(!instance.particles[0].active);
    try instance.advance(packet, 237, &draws);
    try std.testing.expectEqual(@as(usize, 60), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ -28 * 4096, -6 * 4096, fraction - 13653 }, instance.particles[0].head);
    var invalid = packet.*;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    const objects = try allocator.dupe(battle.spell_scene.Object, spells[index].program.?.objects);
    defer allocator.free(objects);
    invalid.spells = spells;
    spells[index].program.?.objects = objects;
    objects[2].particle_index = 10;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
    objects[2] = packet.spells[index].program.?.objects[2];
    spells[index].program.?.emitter.?.life_max = 0;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
}

test "scheduled sprites delay zero until clock reset and stop respawning at the fade boundary" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    const packet = &parsed.value;
    const index = packet.indexOf("spell_33").?;
    const values: [120]u15 = @splat(0);
    var draws = battle.systems.Draws{ .values = &values };
    var instance = try battle.spell_scene.Instance.begin(packet, index, .{ 120, 50, 0 }, .{ 128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(packet, 287, &draws);
    try std.testing.expectEqual(@as(usize, 40), draws.cursor);
    for (instance.particles[0..packet.spells[index].program.?.emitter.?.count]) |particle| try std.testing.expect(particle.pending and !particle.active);
    try instance.advance(packet, 288, &draws);
    try std.testing.expectEqual(@as(usize, 120), draws.cursor);
    for (instance.particles[0..packet.spells[index].program.?.emitter.?.count]) |particle| {
        try std.testing.expect(!particle.pending and particle.active);
        try std.testing.expectEqualDeep([3]i32{ -119 * 4096, -15 * 4096, -38400 }, particle.head);
    }
    try instance.advance(packet, 321, &draws);
    for (instance.particles[0..packet.spells[index].program.?.emitter.?.count]) |particle| {
        try std.testing.expect(!particle.active);
        try std.testing.expectEqual(@as(i32, -34 * 38400), particle.head[2]);
    }
    try instance.advance(packet, 353, &draws);
    try std.testing.expectEqual(@as(usize, 120), draws.cursor);
    var invalid = packet.*;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    invalid.spells = spells;
    spells[index].program.?.emitter.?.spawn_clock = &.{};
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
    spells[index] = packet.spells[index];
    spells[index].program.?.emitter.?.delay_modulus = 0;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
}

test "sphere scene keeps initializer RNG separate from spawn draws and colours each wave row" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    const packet = &parsed.value;
    const id = packet.indexOf("spell_13").?;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try std.testing.expectEqual(@as(usize, 100), draws.cursor);
    try instance.advance(packet, 129, &draws);
    try std.testing.expectEqual(@as(usize, 300), draws.cursor);
    const program = packet.spells[id].program.?;
    const first = battle.spell_scene.frameAt(packet, &instance, 129);
    var rows: usize = 0;
    for (first.commands[0..first.count]) |command| if (command.depth == 0) {
        try std.testing.expectEqualDeep([3]u8{ 1, 1, 1 }, command.tint);
        rows += 1;
    };
    try std.testing.expectEqual(@as(usize, 128), rows);
    try instance.advance(packet, 192, &draws);
    const peak = battle.spell_scene.frameAt(packet, &instance, 192);
    for (peak.commands[0..peak.count]) |command| if (command.depth == 0) try std.testing.expectEqualDeep([3]u8{ 96, 64, 64 }, command.tint);
    try instance.advance(packet, program.emitter.?.stop, &draws);
    const stopped = battle.spell_scene.frameAt(packet, &instance, 352);
    for (stopped.commands[0..stopped.count]) |command| try std.testing.expect(command.texture == null);
}

test "multiple emitter groups keep independent pools and preserve source array draw order" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/19";
    const id = packet.indexOf("spell_3").?;
    const spells = try fixtures.isolateSpell(&packet, id);
    defer allocator.free(spells);
    const original = spells[id].program.?;
    var groups = [_]battle.spell_scene.Emitter{ original.emitter.?, original.emitter.? };
    groups[1].particle_start = 15;
    const objects = try allocator.alloc(battle.spell_scene.Object, original.objects.len + 15);
    defer allocator.free(objects);
    @memcpy(objects[0..original.objects.len], original.objects);
    @memcpy(objects[original.objects.len..], original.objects[original.objects.len - 15 ..]);
    for (objects[original.objects.len..]) |*object| object.particle_index.? += 15;
    spells[id].program.?.objects = objects;
    spells[id].program.?.emitter = null;
    spells[id].program.?.emitters = &groups;
    try packet.validate(4096, 4096);
    const values: [400]u15 = @splat(0);
    var draws = battle.systems.Draws{ .values = &values };
    var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 238, &draws);
    try std.testing.expectEqual(@as(usize, 90), draws.cursor);
    for (instance.particles[0..15], instance.particles[15..30]) |first, second| {
        try std.testing.expectEqualDeep(first, second);
        try std.testing.expect(first.active and !first.pending);
        try std.testing.expectEqual(@as(i32, -149 * 4096), first.head[0]);
    }
    try instance.advance(&packet, 293, &draws);
    try std.testing.expectEqual(@as(usize, 150), draws.cursor);
    for (instance.particles[0..15], instance.particles[15..30]) |first, second| {
        try std.testing.expectEqualDeep(first, second);
        try std.testing.expectEqual(@as(u16, 1), first.age);
    }
    var seeded_draws = battle.systems.Draws{ .bios_state = 17 };
    var seeded = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &seeded_draws);
    try seeded.advance(&packet, 238, &seeded_draws);
    try std.testing.expectEqual(@as(usize, 38), seeded_draws.cursor);
    for ([_]usize{ 2, 14, 17, 29 }, [_][2]i32{ .{ -65, 52 }, .{ 111, 50 }, .{ 71, 44 }, .{ -122, -36 } }) |particle, position| {
        try std.testing.expectEqualDeep([3]i32{ position[0] * 4096, position[1] * 4096, 0 }, seeded.particles[particle].head);
    }
    // The groups may consume different initializer fields without sharing a pool.
    groups[1].initial_delay_draw = 1;
    try packet.validate(4096, 4096);
    groups[1].initial_delay_draw = 2;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[1].initial_delay_draw = 0;
    groups[1].particle_start = 14;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[1].particle_start = 40;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[1].particle_start = 15;
    spells[id].program.?.emitter = original.emitter;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program.?.emitter = null;
    packet.schema = "suikoden-spell-scenes/18";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Shining Wind shared circle pools preserve RNG and reject invalid motion bounds" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const id = packet.indexOf("spell_31").?;
    var draws = battle.systems.Draws{ .bios_state = 17 };
    var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 97, &draws);
    try std.testing.expectEqual(@as(usize, 420), draws.cursor);
    for ([_]usize{ 40, 69, 70, 89 }, [_][3]i32{ .{ -642811, 315392, -740910 }, .{ -688244, 720896, -762362 }, .{ 1179755, -172032, -885153 }, .{ -839769, 700416, -651219 } }) |index, head| {
        try std.testing.expectEqualDeep(head, instance.particles[index].head);
        try std.testing.expectEqual(@as(u16, 1), instance.particles[index].age);
    }
    try instance.advance(&packet, 161, &draws);
    try std.testing.expectEqual(@as(usize, 426), draws.cursor);
    try std.testing.expectEqualDeep([3]i32{ 86016, -65536, -81920 }, instance.particles[0].head);
    try std.testing.expectEqual(@as(i32, 513), instance.particles[20].pulse_size);
    const ally = battle.spell_scene.partyReactionAt(&packet, &instance, 162, "gremio").?;
    try std.testing.expectEqualDeep([3]u8{ 255, 255, 64 }, ally.color);
    try std.testing.expect(battle.spell_scene.partyReactionAt(&packet, &instance, 354, "gremio") == null);
    try std.testing.expect(battle.spell_scene.reactionAt(&packet, &instance, 337, "bonbon") == null);
    try instance.advance(&packet, 385, &draws);
    try std.testing.expectEqual(@as(usize, 1308), draws.cursor);
    const original = spells[id].program.?;
    var groups = [_]battle.spell_scene.Emitter{ original.emitters[0], original.emitters[1], original.emitters[2] };
    spells[id].program.?.emitters = &groups;
    groups[2].particle_start = 41;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[2] = original.emitters[2];
    groups[2].velocity_range = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[2] = original.emitters[2];
    groups[2].radius = 301;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[2] = original.emitters[2];
    groups[2].spawn_at = &.{100};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[2] = original.emitters[2];
    groups[0].height_range = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[0] = original.emitters[0];
    groups[0].spawn_at = &.{161};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    groups[0] = original.emitters[0];
    var party_reaction = original.party_reaction.?;
    party_reaction.flash_frames = &.{null};
    spells[id].program.?.party_reaction = party_reaction;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program = original;
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/19";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "source point particles preserve explicit slot scales RNG births movement and pixel geometry" {
    const Particle = struct { active: bool, life: u16, head: [3]i32, velocity: [3]i32, scale: i32 };
    const Case = struct { update: u16, draw_count: usize, particles: []const Particle, commands: []const struct { vertices: [4][2]f32, colors: [4][3]u8, depth: i32 } };
    const Fixture = struct { packet: battle.spell_scene.Packet, runs: []const struct { seed: u32, cases: []const Case } };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/soul_point_geometry.json"), .{});
    defer fixture.deinit();
    var packet = fixture.value.packet;
    try packet.validate(4096, 4096);
    for (fixture.value.runs) |run| {
        var draws = battle.systems.Draws{ .bios_state = run.seed };
        var instance = try battle.spell_scene.Instance.begin(&packet, 0, @splat(0), @splat(0), battle.drops.initial_camera, &draws);
        for (run.cases) |case| {
            try instance.advance(&packet, case.update, &draws);
            try std.testing.expectEqual(case.draw_count, draws.cursor);
            for (case.particles, instance.particles[0..case.particles.len]) |expected, actual| {
                try std.testing.expectEqual(expected.active, actual.active);
                try std.testing.expectEqual(expected.life, actual.life);
                try std.testing.expectEqualDeep(expected.head, actual.head);
                try std.testing.expectEqualDeep(expected.velocity, actual.velocity);
                try std.testing.expectEqual(expected.scale, actual.spawn_scale[0]);
            }
            const frame = battle.spell_scene.frameAt(&packet, &instance, case.update);
            try std.testing.expectEqual(case.commands.len, frame.count);
            for (case.commands, frame.commands[0..frame.count]) |expected, actual| {
                try std.testing.expectEqual(@as(u8, 4), actual.count);
                try std.testing.expectEqual(expected.depth, actual.depth);
                try std.testing.expectEqual(battle.spell_scene.Blend.@"opaque", actual.blend);
                try std.testing.expectEqualDeep(expected.colors, actual.colors);
                for (expected.vertices, actual.vertices) |xy, point| {
                    try std.testing.expectEqual(xy[0], point.x);
                    try std.testing.expectEqual(xy[1], point.y);
                }
            }
        }
    }
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/28";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = fixture.value.packet.schema;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const original = spells[0].program.?.emitter.?;
    spells[0].program.?.emitter.?.point_initial_scales = &.{};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[0].program.?.emitter = original;
    spells[0].program.?.emitter.?.point_initial_scales = &(@as([40]i32, @splat(65537)));
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[0].program.?.emitter = original;
    spells[0].program.?.emitter.?.origin[1] = 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}
