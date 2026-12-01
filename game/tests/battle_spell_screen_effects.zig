const std = @import("std");
const battle = @import("battle");
const allocator = std.testing.allocator;
const fixtures = @import("battle_fixtures.zig");

test "Soul Eater initialized-state diagnostics compose through the shared player" {
    const Command = struct { kind: []const u8, vertices: []const [2]f32, colors: []const [3]u8 = &.{}, texture: ?u16 = null, intensity: [3]u8 = @splat(128), blend: []const u8, depth: i32, background_uv: ?[]const [2]f32 = null };
    const Fixture = struct {
        status: []const u8,
        startup: struct { root_fraction: u16, velocity_fraction: u16 = 0, point_scales: []const i32, particle_lifetimes: u16, particle_positions: [3]i32 },
        packet: battle.spell_scene.Packet,
        cases: []const struct { update: u16, draw_count: usize, commands: []const Command },
    };
    for ([_][]const u8{ @embedFile("fixtures/shadow_scene_diagnostic.json"), @embedFile("fixtures/hell_scene_diagnostic.json") }) |bytes| {
        const parsed = try std.json.parseFromSlice(Fixture, allocator, bytes, .{});
        defer parsed.deinit();
        const fixture = parsed.value;
        try std.testing.expectEqualStrings("diagnostic_not_qualified", fixture.status);
        try fixture.packet.validate(4096, 4096);
        var draws = battle.systems.Draws{ .bios_state = 17 };
        var instance = try battle.spell_scene.Instance.begin(&fixture.packet, 0, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
        for (fixture.cases) |case| {
            const hell = std.mem.eql(u8, fixture.packet.spells[0].id, "spell_27");
            const minimum: ?u16 = if (hell) (if (case.update >= 97 and case.update < 317) 381 else if (case.update >= 317 and case.update < 436) 8 else null) else (if (case.update >= 97 and case.update < 250) 382 else null);
            try std.testing.expectEqual(minimum, battle.spell_scene.backgroundCaptureMinimum(fixture.packet.spells[0].program.?, case.update));
            try instance.advance(&fixture.packet, case.update, &draws);
            try std.testing.expectEqual(case.draw_count, draws.cursor);
            const frame = battle.spell_scene.frameAt(&fixture.packet, &instance, case.update);
            try std.testing.expectEqual(case.commands.len, frame.count);
            for (case.commands, frame.commands[0..frame.count]) |expected, actual| {
                try std.testing.expectEqual(expected.vertices.len, actual.count);
                try std.testing.expectEqual(expected.depth, actual.depth);
                try std.testing.expectEqual(expected.texture, actual.texture);
                try std.testing.expectEqualStrings(expected.blend, @tagName(actual.blend));
                for (expected.vertices, 0..) |xy, i| {
                    try std.testing.expectEqual(xy[0], actual.vertices[i].x);
                    try std.testing.expectEqual(xy[1], actual.vertices[i].y);
                }
                for (expected.colors, 0..) |color, i| try std.testing.expectEqualDeep(color, actual.colors[i]);
                if (expected.texture != null or expected.background_uv != null) try std.testing.expectEqualDeep(expected.intensity, actual.tint);
                if (expected.background_uv) |uvs| for (uvs, 0..) |uv, i| {
                    try std.testing.expectEqual(uv[0], actual.background_uv.?[i].x);
                    try std.testing.expectEqual(uv[1], actual.background_uv.?[i].y);
                };
            }
        }
        if (fixture.packet.spells[0].program.?.background_warps.len == 2) {
            var packet = fixture.packet;
            const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
            defer allocator.free(spells);
            packet.spells = spells;
            const warps = try allocator.dupe(battle.spell_scene.BackgroundWarp, spells[0].program.?.background_warps);
            defer allocator.free(warps);
            spells[0].program.?.background_warps = warps;
            warps[1].samples = warps[0].samples;
            try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
            warps[1].depth = warps[0].depth;
            const meshes = spells[0].program.?.meshes;
            spells[0].program.?.meshes = &.{};
            try packet.validate(4096, 4096);
            spells[0].program.?.meshes = meshes;
            try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
        }
    }
}

test "Charm Arrow coverage and pixels agree with independent native-byte erasure vectors" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    const packet = parsed.value;
    const id = packet.indexOf("spell_8").?;
    const erode = packet.spells[id].program.?.erosion.?;
    const Row = struct { seed: u32, draws: usize, coverage: []const u8, pixels: []const u8 };
    for ([_]Row{
        .{ .seed = 0, .draws = 24715, .coverage = "5b0786e5b68f07353f74c7979c72c5567165ca7ba0939e450d0fefd99c1b6f38", .pixels = "4ee8faa18c385004f5c199576f241b97ea11e9f5eff15d3431b51cfbb455859d" },
        .{ .seed = 17, .draws = 24515, .coverage = "e96567306036d9db063359128af249884311386a94bb226ceaeeca6cfcfe82d6", .pixels = "4c649bffd08d83e2170f46ac17384d1f5d3cbf452a1e8083a66c609ab1b775c5" },
    }) |row| {
        var draws = battle.systems.Draws{ .bios_state = row.seed };
        var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
        try instance.advance(&packet, 160, &draws);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
        try std.testing.expectEqualSlices(u2, erode.levels, instance.coverage[0..erode.levels.len]);
        const frame = battle.spell_scene.frameAt(&packet, &instance, 160);
        var glyph = false;
        for (frame.commands[0..frame.count]) |command| if (command.texture == erode.entry) {
            glyph = true;
            try std.testing.expectEqual(@as(i32, 6), command.depth);
            try std.testing.expectEqual(battle.spell_scene.Blend.@"opaque", command.blend);
        };
        try std.testing.expect(glyph);
        try instance.advance(&packet, 224, &draws);
        try std.testing.expectEqual(row.draws, draws.cursor);
        var expanded: [16384]u8 = undefined;
        for (instance.coverage, 0..) |level, i| expanded[i] = level;
        var hash: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(&expanded, &hash, .{});
        var expected: [32]u8 = undefined;
        _ = try std.fmt.hexToBytes(&expected, row.coverage);
        try std.testing.expectEqualSlices(u8, &expected, &hash);
        var pixels: [4096][4]u8 = undefined;
        try std.testing.expect(battle.spell_scene.erosionPixels(&packet, &instance, erode.entry, &pixels));
        std.crypto.hash.sha2.Sha256.hash(std.mem.asBytes(&pixels), &hash, .{});
        _ = try std.fmt.hexToBytes(&expected, row.pixels);
        try std.testing.expectEqualSlices(u8, &expected, &hash);
        try std.testing.expect(!battle.spell_scene.erosionPixels(&packet, &instance, erode.entry + 1, &pixels));
        try instance.advance(&packet, 225, &draws);
        try std.testing.expectEqual(row.draws, draws.cursor);
    }
}

test "Charm Arrow validates coverage references and clears low-weight textures without RNG" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const id = packet.indexOf("spell_8").?;
    const spells = try fixtures.isolateSpell(&packet, id);
    defer allocator.free(spells);
    const original = spells[id].program.?.erosion.?;
    spells[id].program.?.erosion.?.view_cells = &.{0};
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program.?.erosion = original;
    spells[id].program.?.erosion.?.budget = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program.?.erosion = original;
    spells[id].program.?.erosion.?.stop = 226;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    spells[id].program.?.erosion = original;
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/24";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/25";
    var levels: [16384]u2 = @splat(0);
    var lower: [16384]bool = @splat(false);
    levels[0] = 1;
    lower[0] = true;
    spells[id].program.?.erosion.?.levels = &levels;
    spells[id].program.?.erosion.?.lower_present = &lower;
    try packet.validate(4096, 4096);
    var draws = battle.systems.Draws{ .values = &.{} };
    var instance = try battle.spell_scene.Instance.begin(&packet, id, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    try instance.advance(&packet, 161, &draws);
    try std.testing.expectEqual(@as(u2, 0), instance.coverage[0]);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    levels[0] = 2;
    lower[0] = false;
    spells[id].program.?.erosion.?.minimum_weight = 160;
    spells[id].program.?.erosion.?.budget = 160;
    try packet.validate(4096, 4096);
    // Phantom high-only weight can otherwise request more successful removals than exist.
    @memset(&levels, 2);
    try packet.validate(4096, 4096);
    spells[id].program.?.erosion.?.stop = 300;
    spells[id].program.?.duration = 300;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "warp capture accepts scene commands at its depth and excludes background samplers" {
    const vertices: [4]battle.spell_scene.Point = @splat(.{ .x = 0, .y = 0 });
    var command = battle.spell_scene.Command{ .vertices = vertices, .depth = 382 };
    try std.testing.expect(command.drawsInPass(382));
    try std.testing.expect(!command.drawsInPass(383));
    command.background_uv = vertices;
    try std.testing.expect(!command.drawsInPass(380));
    try std.testing.expect(command.drawsInPass(null));
}

test "shared background warp matches independent screen sampling and bounds imported geometry" {
    const Case = struct { update: u16, block: @import("battle_camera").Block, commands: []const struct { kind: []const u8, vertices: []const [2]f32, background_uv: []const [2]f32, blend: []const u8, intensity: [3]u8, depth: i32 } };
    const Fixture = struct { warp: battle.spell_scene.BackgroundWarp, cases: []const Case };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/spell_warp_geometry.json"), .{});
    defer fixture.deinit();
    for (fixture.value.cases) |case| {
        var frame = battle.spell_scene.Frame{ .wash = @splat(0), .wash_blend = .additive };
        battle.spell_scene.appendBackgroundWarp(&frame, fixture.value.warp, case.block, case.update);
        try std.testing.expectEqual(case.commands.len, frame.count);
        for (case.commands, frame.commands[0..frame.count]) |expected, actual| {
            try std.testing.expectEqual(@as(u8, @intCast(expected.vertices.len)), actual.count);
            try std.testing.expect(actual.texture == null and actual.background_uv != null);
            try std.testing.expectEqual(expected.depth, actual.depth);
            try std.testing.expectEqual(battle.spell_scene.Blend.@"opaque", actual.blend);
            for (expected.vertices, expected.background_uv, 0..) |point, uv, i| {
                try std.testing.expectEqual(point[0], actual.vertices[i].x);
                try std.testing.expectEqual(point[1], actual.vertices[i].y);
                try std.testing.expectEqual(uv[0], actual.background_uv.?[i].x);
                try std.testing.expectEqual(uv[1], actual.background_uv.?[i].y);
            }
        }
    }
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    for (spells) |*spell| {
        spell.program = null;
        spell.blocker = "not under test";
    }
    const warps = try allocator.dupe(battle.spell_scene.BackgroundWarp, &.{fixture.value.warp});
    defer allocator.free(warps);
    const wash: [323][3]u8 = @splat(@splat(0));
    spells[21].blocker = null;
    spells[21].program = .{ .group = true, .impact = 320, .duration = 322, .initial_draws = 0, .tracks = &.{&.{.{}}}, .objects = &.{}, .cameras = &.{}, .meshes = &.{}, .wash = &wash, .wash_blend = .subtractive, .background_warps = warps };
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/26";
    try packet.validate(4096, 4096);
    var draws = battle.systems.Draws{ .values = &.{} };
    const instance = try battle.spell_scene.Instance.begin(&packet, 21, .{ 120, 50, 0 }, .{ -128, 0, 0 }, battle.drops.initial_camera, &draws);
    const frame = battle.spell_scene.frameAt(&packet, &instance, 129);
    try std.testing.expectEqual(@as(usize, 72), frame.count);
    warps[0].depth = 510;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    warps[0] = fixture.value.warp;
    const faces = try allocator.dupe(battle.spell_scene.WarpFace, warps[0].faces);
    defer allocator.free(faces);
    warps[0].faces = faces;
    faces[0].indices[0] = 193;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    faces[0] = fixture.value.warp.faces[0];
    faces[0].count = 2;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    faces[0] = fixture.value.warp.faces[0];
    packet.schema = "suikoden-spell-scenes/25";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    try std.testing.expectEqual(@as(u16, 380), battle.spell_scene.groundDepth(-400));
    try std.testing.expectEqual(@as(u16, 381), battle.spell_scene.groundDepth(7));
    try std.testing.expectEqual(@as(u16, 382), battle.spell_scene.groundDepth(8));
    try std.testing.expectEqual(@as(u16, 509), battle.spell_scene.groundDepth(100000));
}

test "Deadly shared line gap and target-warp data reject unsupported inputs" {
    const parsed = try fixtures.loadSpellScenes();
    defer parsed.deinit();
    var packet = parsed.value;
    const spells = try allocator.dupe(battle.spell_scene.Spell, packet.spells);
    defer allocator.free(spells);
    packet.spells = spells;
    const program = &spells[24].program.?;
    const original = program.emitter.?;
    packet = fixtures.spellOnlyFixture(packet);
    packet.schema = "suikoden-spell-scenes/29";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    program.emitter.?.life_max = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    program.emitter = original;
    program.emitter.?.trail_range = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    program.emitter = original;
    program.emitter.?.scale_track = 999;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    program.emitter = original;
    const meshes = try allocator.dupe(battle.spell_scene.Mesh, program.meshes);
    defer allocator.free(meshes);
    program.meshes = meshes;
    const mesh = meshes[0];
    meshes[0].segment_gap = 409;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[0] = mesh;
    meshes[0].kind = .fan;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    meshes[0] = mesh;
    const warps = try allocator.dupe(battle.spell_scene.BackgroundWarp, program.background_warps);
    defer allocator.free(warps);
    program.background_warps = warps;
    warps[0].anchor = .caster;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}
