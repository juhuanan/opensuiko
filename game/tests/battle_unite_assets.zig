const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;

test "enemy actor admission rejects missing body, trail and projectile art before taking custody" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    const actors = try battle_fixtures.journeyActors(alloc);
    const base = (try battle_fixtures.loadUnitesBattleAlloc(alloc)).value;
    const items = try field.items.load(alloc, field.items.zon);
    const Case = struct { enemy: []const u8, missing: enum { body, trail, pieces }, encounter: ?[]const u8 = null };
    for ([_]Case{
        .{ .enemy = "dagon", .missing = .body },
        .{ .enemy = "holly_fairy", .missing = .body },
        .{ .enemy = "whip_wolf", .missing = .body, .encounter = "area_e_1" },
        .{ .enemy = "ninja_master", .missing = .trail },
        .{ .enemy = "ninja_master", .missing = .pieces },
    }) |case| {
        var content = base;
        if (case.encounter) |id| {
            const index = try battle_fixtures.encounterIndex(base, id);
            content.encounters = base.encounters[index..][0..1];
        }
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(content, items.value, &members, 1234);
        const graphics = try alloc.dupe(battle.UniteGraphic, content.unite_graphics);
        for (graphics) |*graphic| {
            if (!std.mem.eql(u8, graphic.id, case.enemy)) continue;
            if (case.missing == .body) {
                graphic.poses = &.{};
            } else {
                const poses = try alloc.dupe(battle.UniteGraphicPose, graphic.poses);
                for (poses) |*pose| {
                    if (case.missing == .trail) pose.trail = null else pose.pieces = &.{};
                }
                graphic.poses = poses;
            }
            break;
        } else return error.MissingTestGraphic;
        state.content.unite_graphics = graphics;
        try std.testing.expectError(error.MissingPhysicalArt, state.attachUniteActors(&actors));
        try std.testing.expect(state.unite_actors == null and !state.unite_vm.hasActors());
    }
}

test "Unite child art validates source pose keys and preserves legacy serialization" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/blacksmith_battle.json"));
    defer parsed.deinit();
    var content = parsed.value;
    try std.testing.expectEqual(@as(usize, 42), content.unite_graphics.len);
    const programs = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/battle_actor_library.json"));
    defer programs.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(content, items.value, &members, 17);
    try combat.attachUniteActors(&programs.value);
    var bad = [_]battle.UniteGraphic{content.unite_graphics[0]};
    bad[0].id = "missing_resource";
    combat.content.unite_graphics = &bad;
    try std.testing.expectError(error.InvalidUniteGraphics, combat.attachUniteActors(&programs.value));
    bad[0] = content.unite_graphics[0];
    const bad_pose = [_]battle.UniteGraphicPose{.{ .id = 255, .sprite = bad[0].poses[0].sprite }};
    bad[0].poses = &bad_pose;
    try std.testing.expectError(error.InvalidUniteGraphics, combat.attachUniteActors(&programs.value));
    content.schema = "suikoden-battle-trial/23";
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    content.schema = parsed.value.schema;
    const duplicate = [_]battle.UniteGraphic{ content.unite_graphics[0], content.unite_graphics[0] };
    content.unite_graphics = &duplicate;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    var poses = [_]battle.UniteGraphicPose{ duplicate[0].poses[0], duplicate[0].poses[0] };
    var graphics = [_]battle.UniteGraphic{.{ .id = duplicate[0].id, .poses = &poses }};
    content.unite_graphics = &graphics;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    graphics[0].poses = poses[0..1];
    poses[0].id = 256;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    poses[0] = duplicate[0].poses[0];
    poses[0].sprite.rect.w = 0;
    try std.testing.expectError(error.InvalidBattleAssets, content.validate());
    content.unite_graphics = &.{};
    content.schema = "suikoden-battle-trial/23";
    const encoded = try std.json.Stringify.valueAlloc(allocator, content, .{});
    defer allocator.free(encoded);
    try std.testing.expect(std.mem.indexOf(u8, encoded, "unite_graphics") == null);
}

test "VM Unite trail art validates version and actual atlas bounds" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/blacksmith_battle.json"));
    defer parsed.deinit();
    var content = parsed.value;
    content.schema = "suikoden-battle-trial/24";
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    var poses = [_]battle.UniteGraphicPose{content.unite_graphics[0].poses[0]};
    const pose = &poses[0];
    const graphic = [_]battle.UniteGraphic{.{ .id = content.unite_graphics[0].id, .poses = &poses }};
    content.unite_graphics = &graphic;
    pose.sprite.rect.x = 4090;
    try std.testing.expectError(error.InvalidBattleAssets, content.validateAtlas(4096, 4096));
    pose.* = parsed.value.unite_graphics[0].poses[0];
    pose.trail = @splat(pose.sprite);
    pose.trail.?[7].rect.x = 4090;
    try std.testing.expectError(error.InvalidBattleAssets, content.validateAtlas(4096, 4096));
    pose.trail = null;
    const encoded = try std.json.Stringify.valueAlloc(allocator, pose.*, .{});
    defer allocator.free(encoded);
    try std.testing.expect(std.mem.indexOf(u8, encoded, "trail") == null);
}

test "Wild Arrow ordinary rotated nodes match independent raw descriptor projection" {
    const Camera = @TypeOf(battle.drops.initial_camera);
    const Case = struct { camera: Camera, anchor: battle.presentation.ScreenPoint, sprite: battle.Pose, angles: [3]i16, vertices: [4][2]f32, depth: f32 };
    const Position = struct { local_x_q12: i32, anchor: [3]i32, roll: i16, world: [3]i32 };
    const Fixture = struct { schema: []const u8, cases: []const Case, positions: []const Position };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/wild_arrow_projection.json"), .{});
    defer fixture.deinit();
    try std.testing.expectEqualStrings("suikoden-wild-arrow-projection/1", fixture.value.schema);
    for (fixture.value.positions) |case| try std.testing.expectEqualDeep(case.world, battle.layout.uniteFanPosition(case.local_x_q12, case.anchor, case.roll));
    for (fixture.value.cases) |case| {
        const quad = battle.layout.ordinaryRotatedNodeQuad(case.camera, case.anchor, case.sprite, case.angles);
        try std.testing.expectEqual(case.depth, quad.depth);
        for (quad.vertices, case.vertices) |actual, expected| {
            try std.testing.expectEqual(expected[0], actual.x);
            try std.testing.expectEqual(expected[1], actual.y);
        }
    }
}

test "primary Unite white art requires schema and matching geometry and atlas bounds" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/blacksmith_battle.json"));
    defer parsed.deinit();
    var content = parsed.value;
    const graphics = try allocator.dupe(battle.UniteGraphic, content.unite_graphics);
    defer allocator.free(graphics);
    content.unite_graphics = graphics;
    const index = for (graphics, 0..) |graphic, i| {
        if (std.mem.eql(u8, graphic.id, "krin")) break i;
    } else unreachable;
    const poses = try allocator.dupe(battle.UniteGraphicPose, graphics[index].poses);
    defer allocator.free(poses);
    graphics[index].poses = poses;
    try content.validate();
    content.schema = "suikoden-battle-trial/25";
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    content.schema = parsed.value.schema;
    const white_index = for (poses, 0..) |pose, i| {
        if (pose.white != null) break i;
    } else unreachable;
    const original = poses[white_index].white.?;
    poses[white_index].white.?.anchor_x += 1;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    poses[white_index].white = original;
    content.schema = "suikoden-battle-trial/34";
    poses[white_index].ordinary = poses[white_index].sprite;
    poses[white_index].ordinary.?.rect.w -= 1;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    poses[white_index].white.?.rect.w -= 1;
    try content.validate();
    poses[white_index].ordinary = null;
    poses[white_index].white = original;
    poses[white_index].white.?.rect.x = 4095;
    try std.testing.expectError(error.InvalidBattleAssets, content.validateAtlas(4096, 4096));
    poses[white_index].white = null;
    const encoded = try std.json.Stringify.valueAlloc(allocator, poses[white_index], .{});
    defer allocator.free(encoded);
    try std.testing.expect(std.mem.indexOf(u8, encoded, "white") == null);
}

test "Beauty recipient colors and terminal sleep require schema36 and preserve omitted defaults" {
    const parsed = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer parsed.deinit();
    var packet = parsed.value;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    packet.physical_white_poses = &.{};
    packet.unite_impacts = packet.unite_impacts[0..3];
    var reaction = for (packet.unite_reactions) |r| {
        if (r.record == 9 and r.variant == 1) break r;
    } else unreachable;
    packet.unite_reactions = (&reaction)[0..1];
    try packet.validate(4096, 4096);
    const pose = for (packet.hurt_poses) |p| {
        if (std.mem.eql(u8, p.id, "bonbon")) break p;
    } else unreachable;
    for (0..133) |age| {
        const sample = battle.spell_scene.uniteReactionAt(reaction, pose, @intCast(age));
        if (age == 132) {
            try std.testing.expect(sample == null);
            continue;
        }
        try std.testing.expectEqualDeep(@as([3]u8, if (age >= 2 and age < 130) .{ 192, 64, 64 } else .{ 128, 128, 128 }), sample.?.color);
        if (age >= 2 and age < 130) try std.testing.expectEqual(pose.unite_white_entry orelse pose.white_entry, sample.?.entry);
    }
    packet.hurt_poses = &.{};
    packet.schema = "suikoden-spell-scenes/35";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    var attempts = [_]battle.spell_scene.UniteStatusAttempt{reaction.status_attempts[0]};
    reaction.status_attempts = &attempts;
    attempts[0].at = 133;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    attempts[0].at = 132;
    attempts[0].failure_percent = 101;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    attempts[0].failure_percent = 30;
    const colors = reaction.colors;
    var invalid_colors = [_]@TypeOf(colors[0]){colors[0]};
    reaction.colors = &invalid_colors;
    invalid_colors[0].at = 132;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reaction.colors = &.{};
    reaction.status_attempts = &.{};
    packet.schema = "suikoden-spell-scenes/35";
    packet.unite_scenes = &.{};
    try packet.validate(4096, 4096);
    const bytes = try std.json.Stringify.valueAlloc(allocator, reaction, .{});
    defer allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "colors") == null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "status_attempts") == null);
}

test "Beauty shared scene rejects incomplete seeds and unsupported packet versions" {
    const parsed = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer parsed.deinit();
    var packet = parsed.value;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    packet.schema = "suikoden-spell-scenes/36";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    var scenes = [_]battle.spell_scene.Spell{packet.unite_scenes[0]};
    packet.unite_scenes = &scenes;
    const original = scenes[0].program.?;
    scenes[0].program.?.initial_draws = 149;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    scenes[0].program = original;
    try battle_fixtures.expectInvalidSpellVariants(&packet, &scenes[0].program.?.emitter.?, .{
        .{ .initial_warmup = 0 },
        .{ .oscillation = &.{} },
    });
    scenes[0].program.?.emitter.?.loop_stop = original.emitter.?.spawn_stop;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Unite recipient signals require schema38 and validate terminal ordered events" {
    const parsed = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer parsed.deinit();
    var packet = parsed.value;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    packet.physical_white_poses = &.{};
    packet.unite_impacts = packet.unite_impacts[0..3];
    var reaction = for (packet.unite_reactions) |r| {
        if (r.record == 10) break r;
    } else unreachable;
    packet.unite_reactions = (&reaction)[0..1];
    try packet.validate(4096, 4096);
    var signals = [_]battle.spell_scene.UniteSignal{
        .{ .at = 0, .bits = 4, .set = false },
        .{ .at = reaction.duration, .bits = 6, .set = true },
    };
    reaction.signals = &signals;
    try packet.validate(4096, 4096);
    packet.hurt_poses = &.{};
    packet.schema = "suikoden-spell-scenes/37";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    signals[1].at += 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    signals[1].at = 2;
    signals[0].at = 3;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    signals[0].at = 0;
    signals[1].bits = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    signals[1].bits = 6;
    reaction.blocker = "pending";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reaction.blocker = null;
    reaction.signals = &.{};
    packet.schema = "suikoden-spell-scenes/37";
    try packet.validate(4096, 4096);
    const bytes = try std.json.Stringify.valueAlloc(allocator, reaction, .{});
    defer allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "signals") == null);
}

test "Unite recipient retained locks require schema40 and preserve the final pose" {
    const parsed = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer parsed.deinit();
    var packet = parsed.value;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    var reaction = for (packet.unite_reactions) |r| {
        if (r.record == 17 and r.variant == 1) break r;
    } else unreachable;
    packet.unite_reactions = (&reaction)[0..1];
    try packet.validate(4096, 4096);
    const pose = packet.hurt_poses[0];
    const final = battle.spell_scene.uniteReactionAt(reaction, pose, reaction.duration + 20).?;
    try std.testing.expectEqual(@as(u8, 1), final.animation);
    packet.schema = "suikoden-spell-scenes/39";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = parsed.value.schema;
    reaction.locks_target = false;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reaction.locks_target = true;
    reaction.retain_lock = false;
    try packet.validate(4096, 4096);
    const bytes = try std.json.Stringify.valueAlloc(allocator, reaction, .{});
    defer allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "retain_lock") == null);
}

test "Unite record graphics preserve ordinary bodies and select scoped sprites and trails" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer parsed.deinit();
    var content = parsed.value;
    const original = for (content.unite_graphics) |graphic| {
        if (std.mem.eql(u8, graphic.id, "pahn")) break graphic;
    } else return error.MissingPahnFixture;
    const pose = original.poses[0];
    const scoped_poses = [_]battle.UniteGraphicPose{.{ .id = pose.id, .sprite = .{ .rect = .{ .x = pose.sprite.rect.x + 1, .y = pose.sprite.rect.y, .w = pose.sprite.rect.w, .h = pose.sprite.rect.h }, .anchor_x = pose.sprite.anchor_x, .anchor_y = pose.sprite.anchor_y }, .trail = @splat(pose.sprite) }};
    const graphics = try allocator.alloc(battle.UniteGraphic, content.unite_graphics.len + 1);
    defer allocator.free(graphics);
    @memcpy(graphics[0..content.unite_graphics.len], content.unite_graphics);
    graphics[graphics.len - 1] = .{ .id = "pahn", .record = 29, .poses = &scoped_poses };
    content.unite_graphics = graphics;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    content.schema = "suikoden-battle-trial/35";
    try content.validate();
    try std.testing.expectEqualDeep(pose.sprite, content.uniteGraphic("pahn", pose.id).?);
    try std.testing.expectEqualDeep(pose, content.uniteGraphicPose("pahn", pose.id, null).?.*);
    try std.testing.expectEqualDeep(pose, content.uniteGraphicPose("pahn", pose.id, 0).?.*);
    try std.testing.expectEqualDeep(scoped_poses[0], content.uniteGraphicPose("pahn", pose.id, 29).?.*);
    try std.testing.expectEqualDeep(pose.ordinary, content.ordinaryActorGraphic("pahn", pose.id));
    graphics[graphics.len - 1].record = 32;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    graphics[graphics.len - 1].record = null;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    const encoded = try std.json.Stringify.valueAlloc(allocator, original, .{});
    defer allocator.free(encoded);
    try std.testing.expect(std.mem.indexOf(u8, encoded, "record") == null);
}

test "Unite scoped graphic capacity retains schema bounds and pose validation" {
    const parsed = try battle_fixtures.loadUnitesBattleAlloc(allocator);
    defer parsed.deinit();
    var content = parsed.value;
    var labels: [303][16]u8 = undefined;
    var graphics: [303]battle.UniteGraphic = undefined;
    const poses = [_]battle.UniteGraphicPose{.{ .id = 0, .sprite = content.party[0].sprite }};
    for (&graphics, 0..) |*graphic, index| graphic.* = .{ .id = try std.fmt.bufPrint(&labels[index], "graphic_{d}", .{index}), .poses = &poses };
    for (content.party, 0..) |profile, index| graphics[index].id = profile.id;
    for (content.enemies, 0..) |profile, index| graphics[content.party.len + index].id = profile.id;
    content.unite_graphics = graphics[0..302];
    try content.validate();
    content.unite_graphics = &graphics;
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
    content.schema = "suikoden-battle-trial/34";
    // The current full catalogue exceeds the legacy graphic cap; keep that boundary fixture scoped to Area A1.
    content.enemies = content.enemies[0..1];
    content.encounters = content.encounters[0..1];
    content.unite_graphics = graphics[0..64];
    try content.validate();
    content.unite_graphics = graphics[0..65];
    try std.testing.expectError(error.InvalidUniteGraphics, content.validate());
}
