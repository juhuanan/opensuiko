const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;

test "battle feedback rows separate overlapping notices within the scissor" {
    var rows: battle.layout.FeedbackRows = .{};
    try std.testing.expectEqual(@as(?i32, 104), rows.place(104, 22));
    try std.testing.expectEqual(@as(?i32, 84), rows.place(104, 18));
    try std.testing.expectEqual(@as(?i32, 170), rows.place(170, 20));

    rows = .{};
    try std.testing.expectEqual(@as(?i32, 38), rows.place(-20, 22));
    try std.testing.expectEqual(@as(?i32, 62), rows.place(38, 18));
    try std.testing.expectEqual(@as(?i32, 316), rows.place(400, 20));

    rows = .{};
    try std.testing.expectEqual(@as(?i32, 38), rows.place(100, 298));
    try std.testing.expectEqual(@as(?i32, null), rows.place(100, 22));
}

test "battle layout uses the source camera framing and finite actor projections" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/demo_batch.json"));
    defer parsed.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, rules.value, &members, 17);
    const formations = [_][6]u8{ .{ 0, 1, 2, 3, 4, 5 }, .{ 3, 4, 5, 0, 1, 2 }, .{ 5, 3, 4, 2, 0, 1 }, .{ 1, 2, 0, 4, 5, 3 } };
    for (formations) |formation| {
        state.setFormation(formation);
        const frame = battle.layout.framing(state);
        try std.testing.expectEqual(battle.layout.Framing{}, frame);
        for (0..state.partyCount() + state.enemyCount()) |index| {
            const point = battle.layout.position(state, index);
            try std.testing.expect(std.math.isFinite(point.x) and std.math.isFinite(point.y));
        }
    }
}

test "ordinary hits and misses keep the round camera while the shadow follows the attacker" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/demo_batch.json"));
    defer parsed.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, rules.value, &members, 17);
    for (@import("battle_camera").round_cameras) |view| {
        state.actor_camera = try .init(view);
        for ([_]battle.Effect{
            .{ .actor = 6, .target = 0, .kind = .miss },
            .{ .actor = 0, .target = 6, .kind = .attack },
        }) |effect| {
            state.active = effect;
            for ([_]u16{ 0, 12, state.impactTick(), state.actionDuration() }) |tick| {
                state.action_ticks = tick;
                try std.testing.expectEqualDeep(view, battle.layout.currentCamera(state));
            }
        }
    }

    // Shadow tracks the acting character on the floor plane instead of staying pinned at home.
    state.action_ticks = 14;
    const ground_pos = battle.Position{
        .x = battle.layout.worldPosition(&state, 0).x,
        .y = battle.layout.worldPosition(&state, 0).y,
        .z = battle.layout.homePosition(&state, 0).z,
    };
    const expected_point = battle.layout.worldPoint(state, ground_pos);
    const shadow = battle.layout.shadowLayout(state, 0);
    try std.testing.expectApproxEqAbs(expected_point.x, shadow.point.x, 0.01);
    try std.testing.expectApproxEqAbs(expected_point.y, shadow.point.y, 0.01);
}

test "battle content rejects unknown enemies, bad rectangles and unsupported level gains" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer parsed.deinit();
    var content = parsed.value;
    try content.validateAtlas(2048, 4096);
    try std.testing.expectError(error.InvalidBattleAssets, content.validateAtlas(1, 1));
    var encounters: [3]battle.Encounter = undefined;
    @memcpy(&encounters, content.encounters);
    content.encounters = &encounters;
    encounters[0].enemies = &.{"missing"};
    try std.testing.expectError(error.UnknownEnemy, content.validate());
    encounters[0] = parsed.value.encounters[0];
    encounters[0].experience_per_member = 1000;
    try std.testing.expectError(error.TrialRequiresLevelUp, content.validate());
    encounters[0] = parsed.value.encounters[0];
    var party: [2]battle.Profile = undefined;
    @memcpy(&party, content.party);
    content.party = &party;
    party[0].foot_offset_y = 513;
    try std.testing.expectError(error.InvalidBattleAssets, content.validate());
}

test "contact shadows stay at the feet and scale with ground depth rather than jump height" {
    const p = battle.presentation;
    const camera: p.Camera = .{ .transform = .{ .{ 1, 0, 0, 0 }, .{ 0, 0.5, 1, 0 }, .{ 0, 1, 0.5, 1000 } }, .focal_length = 1000, .center_x = 320, .center_y = 200 };
    const home: p.Vec3 = .{ .x = 100, .y = 0, .z = 0 };
    const idle = p.contactShadow(camera, home, home, 8, 1.5);
    try std.testing.expectApproxEqAbs(p.project(camera, home).y + 12, idle.point.y, 0.001);
    const ground: p.Vec3 = .{ .x = 20, .y = 500, .z = 0 };
    const landed = p.contactShadow(camera, home, ground, 8, 1.5);
    var airborne = ground;
    airborne.z = -100;
    const jumping = p.contactShadow(camera, home, airborne, 8, 1.5);
    try std.testing.expectEqual(landed, jumping);
    try std.testing.expectApproxEqAbs(idle.radius_x * 2 / 3, landed.radius_x, 0.001);
    try std.testing.expectApproxEqAbs(idle.radius_y * 2 / 3, landed.radius_y, 0.001);
    try std.testing.expect(jumping.point.y > p.project(camera, airborne).y);
}

test "optional enemy attack poses must also fit the actual atlas" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer parsed.deinit();
    var content = parsed.value;
    var enemies: [2]battle.Profile = undefined;
    @memcpy(&enemies, content.enemies);
    content.enemies = &enemies;
    var attack = [_]battle.Frame{.{ .pose = .{ .rect = .{ .x = 2040, .y = 0, .w = 16, .h = 8 }, .anchor_x = 8, .anchor_y = 8 }, .ticks = 1 }};
    enemies[0].attack = &attack;
    try content.validate();
    try std.testing.expectError(error.InvalidBattleAssets, content.validateAtlas(2048, 4096));
}

test "projected leaps follow original party and enemy acceleration and fade cannot overflow" {
    const presentation = battle.presentation;
    const Row = struct { character: []const u8, source_offset: u32, start: presentation.Vec3, destination: presentation.Vec3, motion: presentation.Leap, samples: []const presentation.Vec3 };
    const parsed = try std.json.parseFromSlice([]const Row, allocator, @embedFile("fixtures/battle_motion.json"), .{});
    defer parsed.deinit();
    for (parsed.value) |row| {
        for (row.samples, 0..) |sample, tick| {
            const actual = presentation.leap(row.start, row.destination, row.motion, @intCast(tick));
            try std.testing.expectApproxEqAbs(sample.x, actual.x, 0.001);
            try std.testing.expectApproxEqAbs(sample.y, actual.y, 0.001);
            try std.testing.expectApproxEqAbs(sample.z, actual.z, 0.001);
        }
    }
    var previous: u8 = 255;
    for (0..65536) |tick| {
        const alpha = presentation.fadeAlpha(@intCast(tick));
        try std.testing.expect(alpha <= previous);
        previous = alpha;
    }
    try std.testing.expectEqual(@as(u8, 255), presentation.fadeAlpha(0));
    try std.testing.expectEqual(@as(u8, 0), presentation.fadeAlpha(32));
}

test "battle compatibility keeps explicit accepted versions and rejects schema gaps" {
    const legacy = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer legacy.deinit();
    try legacy.value.validate();
    const modern = try battle.load(allocator, @embedFile("fixtures/demo_batch.json"));
    defer modern.deinit();
    var content = modern.value;
    content.initial_party = &.{ "hero", "gremio", "pahn", "viktor", "camille", "tai_ho" };
    for ([_][]const u8{ "suikoden-battle-trial/5", "suikoden-battle-trial/6", "suikoden-battle-trial/7", "suikoden-battle-trial/8", "suikoden-battle-trial/9", "suikoden-battle-trial/10", "suikoden-battle-trial/11", "suikoden-battle-trial/12", "suikoden-battle-trial/13", "suikoden-battle-trial/14", "suikoden-battle-trial/15", "suikoden-battle-trial/16", "suikoden-battle-trial/17", "suikoden-battle-trial/18", "suikoden-battle-trial/19", "suikoden-battle-trial/20", "suikoden-battle-trial/21", "suikoden-battle-trial/22", "suikoden-battle-trial/23", "suikoden-battle-trial/24", "suikoden-battle-trial/25", "suikoden-battle-trial/26" }) |schema| {
        content.schema = schema;
        try content.validate();
    }
    try std.testing.expectEqual(@as(?u8, 47), battle.battleSchemaVersion("suikoden-battle-trial/47"));
    for ([_][]const u8{ "", "suikoden-battle-trial/0", "suikoden-battle-trial/1", "suikoden-battle-trial/3", "suikoden-battle-trial/4", "suikoden-battle-trial/48", "suikoden-battle-trial/05", "suikoden-battle-trial/5/extra", "suikoden-battle-trial/5\x00" }) |schema| {
        content.schema = schema;
        try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    }
    const bytes = try std.json.Stringify.valueAlloc(allocator, content, .{});
    defer allocator.free(bytes);
    try std.testing.expectError(error.UnsupportedBattleSchema, battle.load(allocator, bytes));
}

test "battle schema compatibility retains legacy systems and initial party requirements" {
    const modern = try battle.load(allocator, @embedFile("fixtures/demo_batch.json"));
    defer modern.deinit();
    var content = modern.value;
    content.schema = "suikoden-battle-trial/2";
    try std.testing.expectError(error.InvalidSystems, content.validate());
    content = modern.value;
    content.systems = null;
    try std.testing.expectError(error.InvalidSystems, content.validate());
    content = modern.value;
    content.schema = "suikoden-battle-trial/15";
    try std.testing.expectError(error.MissingInitialParty, content.validate());
    content.schema = "suikoden-battle-trial/14";
    try content.validate();
}

test "battle schemas retain version thirteen attack ready validation" {
    const modern = try battle.load(allocator, @embedFile("fixtures/demo_batch.json"));
    defer modern.deinit();
    var content = modern.value;
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    profiles[0].motion.?.ready_tick = null;
    content.schema = "suikoden-battle-trial/12";
    try content.validate();
    content.initial_party = &.{ "hero", "gremio", "pahn", "viktor", "camille", "tai_ho" };
    for ([_][]const u8{ "suikoden-battle-trial/13", "suikoden-battle-trial/14", "suikoden-battle-trial/15", "suikoden-battle-trial/16", "suikoden-battle-trial/17", "suikoden-battle-trial/18", "suikoden-battle-trial/19", "suikoden-battle-trial/20", "suikoden-battle-trial/21", "suikoden-battle-trial/22", "suikoden-battle-trial/23", "suikoden-battle-trial/24", "suikoden-battle-trial/25", "suikoden-battle-trial/26" }) |schema| {
        content.schema = schema;
        try std.testing.expectError(error.MissingAttackReady, content.validate());
    }
}

test "ground mesh validates its vertex and tile dimensions" {
    const vertices = [_]battle.Position{
        .{ .x = -64, .y = -64, .z = 0 }, .{ .x = 0, .y = -64, .z = 0 },
        .{ .x = -64, .y = 0, .z = 0 },   .{ .x = 0, .y = 0, .z = 0 },
        .{ .x = -64, .y = 64, .z = 0 },  .{ .x = 0, .y = 64, .z = 0 },
    };
    const tiles = [_]u8{ 0, 1 };
    const ground = battle.Ground{ .across = 1, .down = 2, .vertices = &vertices, .tiles = &tiles };
    try ground.validate();
    try std.testing.expectError(error.InvalidBattleGround, (battle.Ground{ .across = 2, .down = 2, .vertices = &vertices, .tiles = &tiles }).validate());
    try std.testing.expectEqual(@as(?usize, 1), ground.tileColumns(32, 64));
    try std.testing.expectEqual(@as(?usize, 16), ground.tileColumns(512, 512));
    try std.testing.expectEqual(@as(?usize, null), ground.tileColumns(32, 32));
    try std.testing.expectEqual(@as(?usize, null), ground.tileColumns(320, 240));
    try std.testing.expectEqual(@as(?usize, null), ground.tileColumns(0, 32));
    try std.testing.expectEqual(@as(?usize, null), ground.tileColumns(-32, 32));
}

test "battlefields select ground atlas regions and scenery per encounter" {
    const parsed = try battle_fixtures.loadUnitesBattleAlloc(allocator);
    defer parsed.deinit();
    const ground = parsed.value.ground.?;
    var encounters = parsed.value.encounters[0..3].*;
    encounters[0].battlefield = "plain";
    encounters[1].battlefield = "trees";
    var battlefields = [_]battle.Battlefield{
        .{ .id = "plain", .ground = ground, .ground_atlas = .{ .x = 0, .y = 0, .w = 512, .h = 512 } },
        .{ .id = "trees", .ground = ground, .ground_atlas = .{ .x = 512, .y = 0, .w = 512, .h = 512 }, .scenery = parsed.value.scenery[0..1] },
    };
    var content = parsed.value;
    content.encounters = &encounters;
    content.battlefields = &battlefields;
    content.schema = "suikoden-battle-trial/43";
    try std.testing.expectError(error.UnsupportedBattleSchema, content.validate());
    content.schema = "suikoden-battle-trial/44";
    try content.validate();
    try content.validateGroundAtlas(1024, 512);
    try std.testing.expectError(error.InvalidBattleGroundAtlas, content.validateGroundAtlas(512, 512));
    encounters[2].battlefield = "missing";
    try std.testing.expectError(error.UnknownBattlefield, content.validate());
    encounters[2].battlefield = null;
    battlefields[1].ground_atlas.x = 513;
    try std.testing.expectError(error.InvalidBattleGroundAtlas, content.validate());
    battlefields[1].ground_atlas.x = 512;

    const bytes = try std.json.Stringify.valueAlloc(allocator, content, .{});
    defer allocator.free(bytes);
    const imported = try battle.load(allocator, bytes);
    defer imported.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(imported.value, rules.value, &members, 17);
    try std.testing.expectEqual(@as(i32, 0), battle.layout.battlefield(&state).?.ground_atlas.x);
    try std.testing.expectEqual(@as(usize, 0), battle.layout.scenery(&state).len);
    state.encounter = 1;
    state.startEncounter();
    try std.testing.expectEqual(@as(i32, 512), battle.layout.battlefield(&state).?.ground_atlas.x);
    try std.testing.expectEqualDeep(imported.value.scenery[0..1], battle.layout.scenery(&state));
    state.encounter = 2;
    state.startEncounter();
    try std.testing.expect(battle.layout.battlefield(&state) == null);
    try std.testing.expectEqualDeep(imported.value.scenery, battle.layout.scenery(&state));
    state.restart();
    try std.testing.expectEqualStrings("plain", battle.layout.battlefield(&state).?.id);
}

test "battle fixtures carry the source 2x3 party table" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const source = [_][3]f32{
        .{ 120, 50, 0 }, .{ 112, 0, 0 },  .{ 120, -50, 0 },
        .{ 192, 75, 0 }, .{ 178, 25, 0 }, .{ 178, -25, 0 },
    };
    for (content.value.formation_slots, source) |slot, want| {
        try std.testing.expectEqual(want[0], slot.x);
        try std.testing.expectEqual(want[1], slot.y);
        try std.testing.expectEqual(want[2], slot.z);
    }
}

test "battle entrance wipe follows the field perimeter and original sine samples" {
    const entrance = battle.entrance;
    try std.testing.expectEqual(@as(?i32, 0), entrance.wipeRadius(1));
    try std.testing.expectEqual(@as(?i32, 240), entrance.wipeRadius(61));
    try std.testing.expectEqual(@as(?i32, null), entrance.wipeRadius(62));
    const corner = entrance.spoke(5, entrance.wipeRadius(30).?);
    try std.testing.expectEqual(entrance.Point{ .x = 0, .y = 0 }, corner.edge);
    try std.testing.expectEqual(entrance.Point{ .x = 78, .y = 38 }, corner.inner);

    // Reference from the original 32 × 24 perimeter steps and the folded quarter-sine table.
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    for (0..62) |tick| {
        const radius = entrance.wipeRadius(@intCast(tick)).?;
        for (0..41) |i| {
            const spoke = entrance.spoke(i, radius);
            for ([_]i32{ spoke.edge.x, spoke.edge.y, spoke.inner.x, spoke.inner.y }) |coordinate| {
                var bytes: [2]u8 = undefined;
                std.mem.writeInt(i16, &bytes, @intCast(coordinate), .little);
                hash.update(&bytes);
            }
        }
    }
    try std.testing.expectEqualStrings("109f6bba2a779d3136d8ad17ff79581b9cac7dd01ac4be533109a02f64195586", &std.fmt.bytesToHex(hash.finalResult(), .lower));
}

test "first command menu holds the centered formation camera through idle input and retry" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer parsed.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [2]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, rules.value, &members, 17);
    state.actor_camera = try .init(@import("battle_camera").attack_party);
    state.startEncounter();
    for (0..201) |_| {
        const origin = battle.layout.worldPoint(state, .{ .x = 0, .y = 0, .z = 0 });
        try std.testing.expectEqual(@as(f32, 320), origin.x);
        try std.testing.expectEqual(@as(f32, 240), origin.y);
        try std.testing.expectEqual(@as(f32, 2), battle.layout.actorLayout(state, 0).scale);
        state.tick(.{});
    }
}

test "source enemy table occupies the leading roster slots" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const encounter = content.value.encounters[1];
    const expected = [_][3]f32{ .{ -128, 0, 0 }, .{ -128, -50, 0 }, .{ -128, 50, 0 } };
    try std.testing.expectEqual(@as(usize, 3), encounter.positions.len);
    for (encounter.positions, expected) |position, want| {
        try std.testing.expectEqual(want[0], position.x);
        try std.testing.expectEqual(want[1], position.y);
        try std.testing.expectEqual(want[2], position.z);
    }
}

test "cast camera and sprite start at the same local tick late in a round" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var early = try battle.State.init(parsed.value, rules.value, &members, 17);
    early.camera_ticks = 300;
    early.active = .{ .actor = 0, .target = early.partyCount(), .kind = .cast, .spell = 0 };
    var late = early;
    late.active.?.started_at = 400;
    for ([_]u16{ 0, 1, 8, 19, 20, 35 }) |tick| {
        early.action_ticks = tick;
        late.action_ticks = 400 + tick;
        for (0..early.partyCount() + early.enemyCount()) |actor| {
            try std.testing.expectEqualDeep(battle.layout.actorLayout(early, actor), battle.layout.actorLayout(late, actor));
        }
        try std.testing.expectEqualDeep(battle.layout.bounds(early), battle.layout.bounds(late));
    }
}

test "world drawing and overlays share the action camera at early and late dispatch" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const art = try std.json.parseFromSlice(battle.world_art.Data, allocator, @embedFile("fixtures/world_roc_art.json"), .{});
    defer art.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, rules.value, &members, 17);
    // Compose this display fixture with a cast; combat rules remain outside this layout check.
    state.content.world_art = art.value;
    state.camera_ticks = 300;
    state.active = .{ .actor = 0, .target = 6, .kind = .cast, .spell = 0, .started_at = 400 };
    state.action_ticks = 407;
    const scene = battle.layout.sceneArt(state);
    for (0..6) |actor| {
        const drawn = battle.world_art.actorLayout(scene, state, actor);
        const overlay = battle.layout.actorLayout(state, actor);
        try std.testing.expectEqualDeep(drawn.point, overlay.point);
        try std.testing.expectEqualDeep(drawn.sprite, overlay.sprite);
        try std.testing.expectEqual(drawn.scale, overlay.scale);
    }
    state.active.?.started_at = 0;
    state.action_ticks = 7;
    try std.testing.expectEqualDeep(scene.camera, battle.layout.sceneArt(state).camera);
}

test "Roc battle camera keeps Hero's sprite scale during his approach" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const art = try battle.world_art.load(allocator, @embedFile("fixtures/world_roc_art.json"));
    defer art.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, items.value, &members, 17);
    state.content.world_art = art.value;
    const home = battle.layout.actorLayout(state, 0);
    state.party_strikes[0] = .{ .actor = 0, .target = 6, .ticks = 66 };
    const approach = battle.layout.actorLayout(state, 0);
    try std.testing.expect(approach.point.depth != home.point.depth);
    try std.testing.expectEqual(home.scale, approach.scale);
    state.actor_sizes[0] = 2048;
    try std.testing.expectEqual(home.scale / 2, battle.layout.actorLayout(state, 0).scale);
}

test "Kobold accepts seven target-relative hops including its post-hit hop and bounds retreat" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/blacksmith_battle.json"));
    defer parsed.deinit();
    var content = parsed.value;
    const profiles = try allocator.dupe(battle.Profile, content.party);
    defer allocator.free(profiles);
    content.party = profiles;
    const index = for (profiles, 0..) |profile, slot| {
        if (std.mem.eql(u8, profile.id, "kuromimi")) break slot;
    } else return error.MissingUniteParticipant;
    var scenes = [_]battle.UniteScene{profiles[index].unite_scenes[0]};
    profiles[index].unite_scenes = &scenes;
    const motion = scenes[0].track.motion;
    try std.testing.expectEqual(@as(usize, 7), motion.stages.len);
    try std.testing.expectEqual(@as(u16, 99), motion.stages[6].start);
    try std.testing.expectEqual(@as(u16, 98), motion.impact_tick);
    try std.testing.expectEqualDeep(battle.Position{ .x = 170, .y = 60, .z = 0 }, battle.presentation.actorPosition(.{ .x = 10, .y = 20, .z = 0 }, .{ .x = 100, .y = 40, .z = 0 }, motion, 109));
    var stages: [8]battle.presentation.Stage = undefined;
    @memcpy(stages[0..7], motion.stages);
    stages[7] = stages[6];
    stages[7].start += stages[6].leap.ticks;
    scenes[0].track.motion.stages = &stages;
    try std.testing.expectError(error.InvalidBattleAssets, content.validate());
    scenes[0].track.motion.stages = stages[0..7];
    stages[6].start = motion.return_start;
    try std.testing.expectError(error.InvalidBattleAssets, content.validate());
}
