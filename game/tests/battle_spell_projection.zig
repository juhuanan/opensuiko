const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;
const fixtures = @import("battle_fixtures.zig");
const drops_art_fixture = battle.drops.Art{ .schema = "suikoden-drops-art/1", .entries = .{ .{ .x = 0, .y = 0, .w = 64, .h = 64, .dx = -32, .dy = -32 }, .{ .x = 64, .y = 0, .w = 16, .h = 32, .dx = -8, .dy = -16 }, .{ .x = 80, .y = 0, .w = 16, .h = 32, .dx = -8, .dy = -16 }, .{ .x = 96, .y = 0, .w = 16, .h = 32, .dx = -8, .dy = -16 } } };

test "Flash source columns and screen wash render on their source clocks" {
    const library = try fixtures.loadSpellScenes();
    defer library.deinit();
    const source = try std.json.parseFromSlice(battle.spell_scene.Program, allocator, @embedFile("fixtures/flash_scene_program.json"), .{});
    defer source.deinit();
    var packet = fixtures.spellOnlyFixture(library.value);
    packet.schema = "suikoden-spell-scenes/47";
    const meshes = try allocator.dupe(battle.spell_scene.Mesh, source.value.meshes);
    defer allocator.free(meshes);
    var program = source.value;
    program.meshes = meshes;
    const spells = [_]battle.spell_scene.Spell{.{ .id = "flash", .name = "Flash", .program = program }};
    packet.spells = &spells;
    try packet.validate(4096, 4096);
    const instance = battle.spell_scene.Instance{ .spell = 0, .caster = .{ 0, 0, 0 }, .target = .{ 0, 0, 0 }, .initial_camera = battle.drops.initial_camera };
    for (1..64) |age| {
        const update: u16 = @intCast(age);
        const animated = battle.spell_scene.frameAt(&packet, &instance, update);
        try std.testing.expectEqual(@as(usize, 30), animated.count);
        for (meshes) |*mesh| {
            mesh.segment_gap = mesh.segment_gaps[update];
            mesh.segment_gaps = &.{};
        }
        const fixed = battle.spell_scene.frameAt(&packet, &instance, update);
        try std.testing.expectEqualDeep(fixed.commands[0..fixed.count], animated.commands[0..animated.count]);
        for (meshes, source.value.meshes) |*mesh, original| {
            mesh.segment_gap = 0;
            mesh.segment_gaps = original.segment_gaps;
        }
    }
    for ([_]struct { update: u16, color: u8 }{ .{ .update = 64, .color = 255 }, .{ .update = 128, .color = 255 }, .{ .update = 129, .color = 251 }, .{ .update = 191, .color = 3 } }) |row| {
        const frame = battle.spell_scene.frameAt(&packet, &instance, row.update);
        try std.testing.expectEqual(@as(usize, 1), frame.count);
        try std.testing.expectEqual([3]u8{ row.color, row.color, row.color }, frame.commands[0].colors[0]);
    }
    try std.testing.expectEqual(@as(usize, 0), battle.spell_scene.frameAt(&packet, &instance, 192).count);
}

test "shared scene offsets match source Scolding quad projection vectors" {
    const Case = struct { camera: @TypeOf(battle.drops.initial_camera), world: [3]i32, offsets: [4][3]i16, vertices: [4][2]f32, depth: i32 };
    const Fixture = struct { schema: []const u8, cases: []const Case };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/scolding_projection.json"), .{});
    defer fixture.deinit();
    try std.testing.expectEqualStrings("suikoden-scolding-projection-vectors/1", fixture.value.schema);
    try std.testing.expect(fixture.value.cases.len > 1000);
    for (fixture.value.cases) |case| {
        const center = battle.drops.project(case.camera, case.world);
        const quad = battle.spell_scene.sceneOffsetQuad(case.camera, center, case.offsets);
        try std.testing.expectEqual(case.depth, @divTrunc(std.math.clamp(quad.depth, 0, 65535), 4));
        for (case.vertices, quad.vertices) |xy, vertex| {
            try std.testing.expectEqual(xy[0], vertex.x);
            try std.testing.expectEqual(xy[1], vertex.y);
        }
    }
}

test "target flights and projected texture corners reject invalid contracts" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    var objects = [_]battle.spell_scene.Object{packet.spells[4].program.?.objects[1]};
    var spells = [_]battle.spell_scene.Spell{packet.spells[4]};
    spells[0].program.?.objects = &objects;
    packet.spells = &spells;
    try packet.validate(4096, 4096);
    const valid = objects[0];
    objects[0].flight.?.updates = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[0] = valid;
    objects[0].flight.?.start = 258;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[0] = valid;
    objects[0].flight.?.target_height_q12 = 4097;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[0] = valid;
    objects[0].anchor = .world;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    objects[0] = valid;
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/30";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Hell pulse geometry preserves the source scale handoff across its complete lifetime" {
    const Fixture = struct {
        packet: battle.spell_scene.Packet,
        scale_inputs: []const i32,
        cases: []const struct { update: u16, commands: []const struct { vertices: [4][2]f32, colors: [4][3]u8, depth: i32 } },
    };
    const parsed = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/hell_pulse_geometry.json"), .{});
    defer parsed.deinit();
    const fixture = parsed.value;
    try fixture.packet.validate(4096, 4096);
    try std.testing.expectEqual(@as(usize, 91), fixture.scale_inputs.len);
    var draws = battle.systems.Draws{ .values = &.{} };
    const instance = try battle.spell_scene.Instance.begin(&fixture.packet, 0, @splat(0), @splat(0), battle.drops.initial_camera, &draws);
    for (fixture.cases) |case| {
        const frame = battle.spell_scene.frameAt(&fixture.packet, &instance, case.update);
        try std.testing.expectEqual(case.commands.len, frame.count);
        for (case.commands, frame.commands[0..frame.count]) |expected, actual| {
            try std.testing.expectEqual(@as(u8, 4), actual.count);
            try std.testing.expectEqual(expected.depth, actual.depth);
            try std.testing.expectEqualDeep(expected.colors, actual.colors);
            for (expected.vertices, actual.vertices) |xy, point| {
                try std.testing.expectEqual(xy[0], point.x);
                try std.testing.expectEqual(xy[1], point.y);
            }
        }
    }
}

test "native Drops geometry agrees with independently exported source vectors" {
    const Command = struct { index: usize, texture: ?u8, vertices: []const battle.drops.Point, depth: i32, intensity: u8 };
    const Case = struct { update: u16, camera: [12]i32, command_count: usize, commands: []const Command, wash: [3]u8 };
    const Vectors = struct { draws: [18]u15, caster: [3]i32, target: [3]i32, cases: []const Case };
    const vectors = try std.json.parseFromSlice(Vectors, allocator, @embedFile("fixtures/drops_geometry.json"), .{});
    defer vectors.deinit();
    const art = drops_art_fixture;
    try art.validate(128, 64);
    var invalid = art;
    invalid.schema = "unknown";
    try std.testing.expectError(error.InvalidDropsArt, invalid.validate(128, 64));
    invalid = art;
    invalid.entries[0].y = 1;
    try std.testing.expectError(error.InvalidDropsArt, invalid.validate(128, 64));
    invalid = art;
    invalid.entries[1].w = 64;
    try std.testing.expectError(error.InvalidDropsArt, invalid.validate(128, 64));
    for (vectors.value.cases) |case| {
        const block = battle.drops.cameraAt(case.update);
        const flat = block.focus ++ block.angles ++ block.translation ++ block.scale;
        try std.testing.expectEqualDeep(case.camera, flat);
        const frame = battle.drops.frameAt(art, case.update, vectors.value.draws, vectors.value.caster, vectors.value.target);
        try std.testing.expectEqual(case.command_count, frame.count);
        try std.testing.expectEqualDeep(case.wash, frame.wash);
        for (case.commands) |command| {
            const actual = frame.commands[command.index];
            try std.testing.expectEqual(command.texture, actual.texture);
            try std.testing.expectEqual(command.depth, actual.depth);
            try std.testing.expectEqual(command.intensity, actual.intensity);
            for (command.vertices, 0..) |vertex, i| {
                try std.testing.expectApproxEqAbs(vertex.x, actual.vertices[i].x, 0.01);
                try std.testing.expectApproxEqAbs(vertex.y, actual.vertices[i].y, 0.01);
            }
        }
    }
}

test "shared world compositor emits the decoded four eight and one item clone sets" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const art = try std.json.parseFromSlice(battle.world_art.Data, allocator, @embedFile("fixtures/world_roc_art.json"), .{});
    defer art.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    for ([_]field.items.Id{ .medicine, .mega_medicine, .antitoxin, .needle }, [_]usize{ 4, 8, 1, 0 }) |id, expected| {
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(parsed.value, rules.value, &members, 17);
        state.content.world_art = art.value;
        state.medicine_action = .{ .id = id, .actor = 0, .target = 1, .ticks = 21, .started_at = 0, .timing = .{ .id = "hero", .target_start = 20, .pending_tick = 51, .impact_tick = 52, .target_release = 84, .owner_release = 89 } };
        state.presentation_tick = 21;
        const target = battle.world_art.actorSample(art.value, &state, 1).sample.position;
        const effect = rules.value.consumable(id).?.battle.?;
        const frame = battle.world_art.compose(art.value, state);
        var count: usize = 0;
        for (frame.quads[0..frame.length]) |quad| if (quad.medicine_particle) {
            var found = false;
            for (effect.particles[0]) |position| if (@abs(quad.position.x - target.x - position[0]) < 0.001 and @abs(quad.position.y - target.y - position[1]) < 0.001 and @abs(quad.position.z - target.z - position[2]) < 0.001) {
                found = true;
            };
            try std.testing.expect(found);
            try std.testing.expectEqualDeep(effect.particle_tint, quad.light);
            count += 1;
        };
        try std.testing.expectEqual(expected, count);
    }
}

test "scene projection keeps exact rational boundaries and floors negative coordinates" {
    const camera = @import("battle_camera");
    const block = camera.Block{ .focus = .{ 0, 0, 0 }, .angles = .{ 0, 0, 0 }, .translation = .{ 0, 0, 0 }, .scale = @splat(4096) };
    try std.testing.expectEqualDeep([3]i32{ 128, -128, 1040 }, camera.rawProject(block, .{ 130, -130, 1040 }));
    try std.testing.expectEqualDeep([3]i32{ 127, -128, 1041 }, camera.rawProject(block, .{ 130, -130, 1041 }));
    try std.testing.expectEqualDeep([3]i32{ 1023, -1024, 0 }, camera.rawProject(block, .{ 1000, -1000, 0 }));
}

test "imported Voice actor transforms retain fractional jump inputs, home and size residue" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    const program = parsed.value.spells[21].program.?;
    var target = battle.spell_scene.Target{ .position = .{ -152, -28, 45 }, .home = .{ -152, -28, 45 }, .motion_origin = .{ -152 * 4096 - 17, -28 * 4096 + 11, 45 * 4096 + 3 }, .size_base = 4096 };
    try std.testing.expect(try battle.spell_scene.actorTransform(program, target, 144) == null);
    const first = (try battle.spell_scene.actorTransform(program, target, 145)).?;
    try std.testing.expectEqualDeep([3]i32{ -152 * 4096 - 17, -28 * 4096 + 11, 45 * 4096 + 3 - 16384 }, first.position);
    const arrived = (try battle.spell_scene.actorTransform(program, target, 176)).?;
    try std.testing.expectEqualDeep([3]i32{ -120 * 4096, 0, 0 }, arrived.position);
    try std.testing.expectEqual(@as(i32, 16), (try battle.spell_scene.actorTransform(program, target, 192)).?.size);
    target.return_origin = .{ -120 * 4096 + 7, 0, -65536 };
    const returned = (try battle.spell_scene.actorTransform(program, target, 304)).?;
    try std.testing.expectEqualDeep([3]i32{ -152 * 4096, -28 * 4096, 45 * 4096 }, returned.position);
    try std.testing.expectEqual(@as(i32, 4181), (try battle.spell_scene.actorTransform(program, target, 305)).?.size);
    target.size_base = 4181;
    try std.testing.expectEqual(@as(i32, 101), (try battle.spell_scene.actorTransform(program, target, 192)).?.size);
    try std.testing.expectEqual(@as(i32, 4266), (try battle.spell_scene.actorTransform(program, target, 322)).?.size);
    target.movable = false;
    try std.testing.expect(try battle.spell_scene.actorTransform(program, target, 200) == null);
}

test "sampled source columns match every Hell collapse boundary and reject invalid shapes" {
    const Case = struct { update: u16, commands: []const struct { vertices: [4][2]f32, colors: [4][3]u8, depth: i32 } };
    const Fixture = struct { packet: battle.spell_scene.Packet, cases: []const Case };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/soul_column_geometry.json"), .{});
    defer fixture.deinit();
    var packet = fixture.value.packet;
    try packet.validate(4096, 4096);
    var draws = battle.systems.Draws{ .values = &.{} };
    const instance = try battle.spell_scene.Instance.begin(&packet, 0, @splat(0), @splat(0), battle.drops.initial_camera, &draws);
    for (fixture.value.cases) |case| {
        const frame = battle.spell_scene.frameAt(&packet, &instance, case.update);
        try std.testing.expectEqual(case.commands.len, frame.count);
        for (case.commands, frame.commands[0..frame.count]) |expected, actual| {
            try std.testing.expectEqual(@as(u8, 4), actual.count);
            try std.testing.expectEqual(expected.depth, actual.depth);
            try std.testing.expectEqualDeep(expected.colors, actual.colors);
            for (expected.vertices, actual.vertices) |xy, point| {
                try std.testing.expectEqual(xy[0], point.x);
                try std.testing.expectEqual(xy[1], point.y);
            }
        }
    }
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/27";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = fixture.value.packet.schema;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const meshes = try allocator.dupe(battle.spell_scene.Mesh, spells[0].program.?.meshes);
    defer allocator.free(meshes);
    spells[0].program.?.meshes = meshes;
    const original = meshes[0];
    meshes[0].shape_samples = original.shape_samples[0..315];
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[0] = original;
    meshes[0].kind = .fan;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[0] = original;
    const shapes = try allocator.dupe(battle.spell_scene.ColumnShape, original.shape_samples);
    defer allocator.free(shapes);
    meshes[0].shape_samples = shapes;
    shapes[225].radius = -1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    shapes[225] = original.shape_samples[225];
    shapes[225].top_radius = 1025;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    shapes[225] = original.shape_samples[225];
    shapes[225].height = 32768;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}
