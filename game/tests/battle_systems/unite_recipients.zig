const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const Tape = h.Tape;

test "Couple recipient palette refuses an enemy without the source palette images" {
    const world = try h.world_battle.load(allocator, @embedFile("../fixtures/world_c_actor_library.json"));
    defer world.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(world.value.actor_content.?, items.value, &members, 17);
    try combat.attachSpellScenes(&effects.value);
    const target = combat.partyCount();
    try std.testing.expect(combat.hasUniteReactionBinding(16, 0, target));
    const source_pose = combat.uniteReactionPose(target).?;
    combat.unite_reactions[target] = .{ .record = 16, .variant = 0, .started_at = 0, .origin_q12 = .{ 0, 0, 0 }, .home_q12 = .{ 0, 0, 0 } };
    for (0..34) |age| {
        combat.camera_ticks = @intCast(age);
        const sample = combat.spellReaction(target).?;
        const expected = if (age == 0 or age >= 32) source_pose.entry else source_pose.flash_entries.?[(age / 4) % 3];
        try std.testing.expectEqual(expected, sample.entry.?);
    }
    var modified = effects.value;
    const poses = try allocator.dupe(battle.spell_scene.HurtPose, modified.hurt_poses);
    defer allocator.free(poses);
    const target_id = combat.enemy(0).id;
    for (poses) |*pose| if (std.mem.eql(u8, pose.id, target_id)) {
        pose.flash_entries = null;
        break;
    };
    modified.hurt_poses = poses;
    combat.spell_scenes = &modified;
    try std.testing.expect(!combat.hasUniteReactionBinding(16, 0, target));
}

test "Beat recipient uses the source idle colors and refuses missing idle art" {
    const world = try h.world_battle.load(allocator, @embedFile("../fixtures/world_c_actor_library.json"));
    defer world.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const effects = try battle.spell_scene.load(allocator, @embedFile("../fixtures/spell_scene_library.json"));
    defer effects.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(world.value.actor_content.?, items.value, &members, 17);
    try combat.attachSpellScenes(&effects.value);
    const target = combat.partyCount();
    try std.testing.expect(combat.hasUniteReactionBinding(27, 0, target));
    const source_pose = combat.uniteReactionPose(target).?;
    const home = [3]i32{ 200 * 4096, 40 * 4096, -30 * 4096 };
    combat.unite_reactions[target] = .{ .record = 27, .variant = 0, .started_at = 0, .origin_q12 = home, .home_q12 = home };
    combat.camera_ticks = 60;
    const sample = combat.spellReaction(target).?;
    try std.testing.expectEqual(@as(u8, 0), sample.animation);
    try std.testing.expectEqual(source_pose.idle_flash.?.frames[0].entries[(60 / 4) % 3], sample.entry.?);
    const position = combat.uniteActorPosition(target).?;
    try std.testing.expectEqual(@as(f32, -430), position.z);
    combat.camera_ticks = 107;
    try std.testing.expectEqual(source_pose.idle_flash.?.frames[source_pose.idle_flash.?.frames.len - 1].normal, combat.spellReaction(target).?.entry.?);
    combat.camera_ticks = 109;
    try std.testing.expect(combat.spellReaction(target) == null and combat.uniteActorPosition(target) == null);
    var modified = effects.value;
    const poses = try allocator.dupe(battle.spell_scene.HurtPose, modified.hurt_poses);
    defer allocator.free(poses);
    const target_id = combat.enemy(0).id;
    for (poses) |*pose| if (std.mem.eql(u8, pose.id, target_id)) {
        pose.idle_flash = null;
        break;
    };
    modified.hurt_poses = poses;
    combat.spell_scenes = &modified;
    try std.testing.expect(!combat.hasUniteReactionBinding(27, 0, target));
}

test "Bumpy normal owners bind packet body footprint white palette phases and damage" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const content = try battle.load(allocator, bytes);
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
    var view = content.value;
    view.initial_party = &.{ "krin", "humphrey", "hero", "pahn", "gremio", "rubi" };
    for (0..2) |owner| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 6;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.unite_boundaries[owner] != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.action_ticks = 100;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        var tape = Tape{};
        var draws = tape.init();
        if (owner == 0) {
            var refused = combat;
            var graphics: [64]battle.UniteGraphic = undefined;
            @memcpy(graphics[0..view.unite_graphics.len], view.unite_graphics);
            var poses: [256]battle.UniteGraphicPose = undefined;
            for (graphics[0..view.unite_graphics.len]) |*graphic| if (std.mem.eql(u8, graphic.id, "krin")) {
                @memcpy(poses[0..graphic.poses.len], graphic.poses);
                for (poses[0..graphic.poses.len]) |*pose| pose.white = null;
                graphic.poses = poses[0..graphic.poses.len];
            };
            refused.content.unite_graphics = graphics[0..view.unite_graphics.len];
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(combat.camera_ticks, refused.camera_ticks);
        }
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active.?.kind == .unite);
        const selected_at = combat.camera_ticks;
        const hp = combat.enemy_hp[0];
        var children: ?usize = null;
        for (1..248) |age| {
            if (age == 165) {
                var failed = combat;
                var short = draws;
                short.values = short.values[0 .. short.cursor + 1];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqual(draws.cursor, short.cursor);
            }
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(u32, @intCast(age)), combat.camera_ticks - selected_at);
            if (combat.unite_vm.hasAuxiliary() and children == null) children = age;
            if (age < 165) try std.testing.expectEqual(hp, combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < hp);
            if (age <= 213) try std.testing.expectEqual(@as(usize, if (age < 165) 0 else 2), draws.cursor);
            if (age == 81) try std.testing.expect(combat.unite_vm.members[1].?.initialized);
            if (age >= 144 and age < 164) {
                const pose = combat.unite_vm.pose(0).?;
                try std.testing.expectEqualDeep(view.uniteWhiteGraphic("krin", pose).?, combat.uniteVmPose(0).?);
                try std.testing.expectEqualDeep(combat.uniteVmPose(0).?, battle.layout.actorLayout(combat, 0).sprite);
            }
            if (age == 164) try std.testing.expectEqual(battle.actor_host.Palette{ .resource = {} }, combat.unite_vm.actors[0].palette);
            if (age == 165) {
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[6].?.started_at);
                try std.testing.expectEqual(@as(u16, 0), combat.unite_flags[0] & 16);
                try std.testing.expectEqual(@as(?u32, hp - combat.enemy_hp[0]), combat.uniteDamageAmount(6));
            }
            if (age >= 213) try std.testing.expect(combat.active == null);
            if (age == 234) try std.testing.expect(combat.unite_vm.members[0] == null);
            if (age == 246) try std.testing.expect(combat.unite_vm.members[1] == null);
        }
        try std.testing.expectEqual(@as(?usize, 55), children);
    }
}

test "Fatal normal owners retain deferred Gen entry separate reactions damage and returns" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const content = try battle.load(allocator, bytes);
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
    var view = content.value;
    view.initial_party = &.{ "gen", "kamandol", "hero", "pahn", "gremio", "rubi" };
    for (0..2) |owner| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 13;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.unite_boundaries[owner] != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.action_ticks = 100;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        var tape = Tape{};
        var draws = tape.init();
        if (owner == 0) {
            var refused = combat;
            var graphics: [64]battle.UniteGraphic = undefined;
            @memcpy(graphics[0..view.unite_graphics.len], view.unite_graphics);
            for (graphics[0..view.unite_graphics.len]) |*graphic| if (std.mem.eql(u8, graphic.id, "gen")) {
                graphic.id = "missing_gen";
            };
            refused.content.unite_graphics = graphics[0..view.unite_graphics.len];
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(combat.camera_ticks, refused.camera_ticks);
        }
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active.?.kind == .unite);
        const selected_at = combat.camera_ticks;
        const hp = combat.enemy_hp[0];
        var assist_births: usize = 0;
        for (1..319) |age| {
            if (age == 252) {
                var failed = combat;
                var short = draws;
                short.values = short.values[0 .. short.cursor + 1];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqualDeep(combat.unite_reactions, failed.unite_reactions);
                try std.testing.expectEqual(draws.cursor, short.cursor);
            }
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(u32, @intCast(age)), combat.camera_ticks - selected_at);
            if (age < 252) try std.testing.expectEqual(hp, combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < hp);
            if (age <= 272) try std.testing.expectEqual(@as(usize, if (age < 252) 0 else 2), draws.cursor);
            if (age < 61) {
                try std.testing.expect(combat.unite_vm.members[0].?.deferred_entry);
                try std.testing.expect(!combat.unite_vm.members[0].?.initialized);
                try std.testing.expectEqual(@as(u16, 0), combat.unite_vm.members[0].?.age);
            }
            if (age == 61) {
                try std.testing.expect(combat.unite_vm.members[0].?.initialized);
                try std.testing.expectEqual(@as(u16, 1), combat.unite_vm.members[0].?.age);
                try std.testing.expectEqual(@as(u16, 0), combat.unite_flags[1] & 16);
            }
            if (age == 125) {
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[6].?.started_at);
                try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[6].?.variant);
                assist_births += 1;
            }
            if (age == 252) {
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[6].?.started_at);
                try std.testing.expectEqual(@as(u8, 0), combat.unite_reactions[6].?.variant);
                try std.testing.expectEqual(@as(?u32, hp - combat.enemy_hp[0]), combat.uniteDamageAmount(6));
            }
            if (age >= 272) try std.testing.expect(combat.active == null);
            if (age == 240) try std.testing.expect(combat.unite_vm.members[0] == null);
            if (age == 317) try std.testing.expect(combat.unite_vm.members[1] == null);
        }
        try std.testing.expectEqual(@as(usize, 1), assist_births);
    }
}

test "Beauty recipient sleep commits once after tint restoration and rolls back a late missing draw" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const effect_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(effect_bytes);
    const effects = try battle.spell_scene.load(allocator, effect_bytes);
    defer effects.deinit();
    for ([_]u8{ 9, 25 }) |record| {
        var members: [6]battle.Member = undefined;
        var content = fixture.view;
        const profiles = try allocator.dupe(battle.Profile, content.enemies);
        defer allocator.free(profiles);
        for (profiles) |*profile| profile.death_immune = true;
        content.enemies = profiles;
        var combat = try battle.State.init(content, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (combat.content.encounters, 0..) |encounter, index| if (encounter.enemies.len == 3) {
            combat.encounter = index;
            combat.startEncounter();
            break;
        };
        try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
        try combat.attachSpellScenes(&effects.value);
        combat.phase = .resolving;
        combat.round_start_pending = false;
        combat.coordinator = .{ .stage = .await_order, .current_actor = 0 };
        for (combat.partyCount()..combat.partyCount() + 2) |target| {
            combat.unite_reactions[target] = .{ .record = record, .variant = 1, .started_at = 0, .origin_q12 = .{ 0, 0, 0 }, .home_q12 = .{ 0, 0, 0 } };
        }
        const first = combat.partyCount();
        const second = first + 1;
        const values = [_]u15{ 9830, 9831 };
        var draws = rules.Draws{ .values = &values };
        for (1..132) |age| {
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(usize, 0), draws.cursor);
            const sample = combat.spellReaction(first).?;
            try std.testing.expectEqualDeep(@as([3]u8, if (age >= 2 and age < 130) .{ 192, 64, 64 } else .{ 128, 128, 128 }), sample.color);
            try std.testing.expectEqual(@as(u8, 0), combat.asleep[first]);
        }
        var failed = combat;
        var short = rules.Draws{ .values = &.{9831} };
        try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
        try std.testing.expectEqualDeep(combat.asleep, failed.asleep);
        try std.testing.expectEqualDeep(combat.unite_reactions, failed.unite_reactions);
        try std.testing.expectEqual(combat.camera_ticks, failed.camera_ticks);
        try std.testing.expectEqual(@as(usize, 0), short.cursor);
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(usize, 2), draws.cursor);
        try std.testing.expectEqual(@as(u8, 0), combat.asleep[first]);
        try std.testing.expectEqual(@as(u8, 1), combat.asleep[second]);
        for ([_]usize{ first, second }) |target| try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[target].?.status_applied);
        // A repeated actor pass or checkpoint copy cannot repeat a terminal attempt.
        combat.replay_draws = &draws;
        combat.advanceUniteActors();
        combat.replay_draws = null;
        try std.testing.expectEqual(@as(usize, 2), draws.cursor);
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(@as(usize, 2), draws.cursor);
        try std.testing.expectEqual(@as(u8, 1), combat.asleep[second]);
        var duplicate = combat;
        duplicate.unite_reactions[first] = null;
        duplicate.unite_reactions[second].?.started_at = duplicate.camera_ticks - 132;
        duplicate.unite_reactions[second].?.status_applied = 0;
        var duplicate_draws = rules.Draws{ .values = &.{9831} };
        duplicate.replay_draws = &duplicate_draws;
        duplicate.advanceUniteActors();
        duplicate.replay_draws = null;
        try std.testing.expectEqual(@as(usize, 1), duplicate_draws.cursor);
        try std.testing.expectEqual(@as(u8, 1), duplicate.asleep[second]);
        duplicate.replay_draws = &duplicate_draws;
        duplicate.advanceUniteActors();
        duplicate.replay_draws = null;
        try std.testing.expectEqual(@as(usize, 1), duplicate_draws.cursor);
        var tail = combat;
        tail.phase = .target;
        tail.unite_reactions[first] = null;
        tail.camera_ticks = 131;
        tail.unite_reactions[second].?.started_at = 0;
        tail.unite_reactions[second].?.status_applied = 0;
        var tail_draws = rules.Draws{ .values = &.{9831} };
        try tail.tickReplay(.{}, &tail_draws);
        try std.testing.expectEqual(@as(usize, 1), tail_draws.cursor);
        try std.testing.expectEqual(@as(u8, 1), tail.unite_reactions[second].?.status_applied);
    }
}

test "Beauty normal owners run shared controller particles group sleep damage and forced returns" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const content = try battle.load(allocator, bytes);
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
    for ([_]u8{ 9, 25 }) |record| for (0..3) |owner| {
        var view = content.value;
        view.initial_party = if (record == 9) &.{ "cleo", "eileen", "valeria", "hero", "pahn", "gremio" } else &.{ "cleo", "eileen", "sonya", "hero", "pahn", "gremio" };
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (view.encounters, 0..) |encounter, index| if (encounter.enemies.len == 3) {
            combat.encounter = index;
            combat.startEncounter();
            break;
        };
        try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = record;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.unite_boundaries[owner] != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.action_ticks = 100;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        var tape = Tape{};
        var draws = tape.init();
        if (owner == 0) {
            var refused = combat;
            refused.spell_scenes = null;
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        }
        combat.actor_node_angles[6][1] = 23;
        try combat.tickReplay(.{}, &draws);
        const selected_at = combat.camera_ticks;
        const hp = combat.enemy_hp;
        var respawn_failure_checked = false;
        for (1..521) |age| {
            const late_event = age == 1 or age == 292 or age == 319;
            var respawn = false;
            if (combat.unite_scene) |scene| if (scene.started_at != null and combat.active != null and combat.active.?.scene != null and combat.active.?.scene.?.elapsed < 192 and !respawn_failure_checked) {
                for (combat.active.?.scene.?.particles[0..30]) |particle| respawn = respawn or !particle.active;
            };
            if (owner == 0 and (late_event or respawn)) {
                var failed = combat;
                var short = draws;
                const remaining: usize = if (age == 1) 149 else if (age == 319) 8 else 2;
                short.values = short.values[0 .. short.cursor + remaining];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(combat.unite_scene, failed.unite_scene);
                try std.testing.expectEqualDeep(combat.active, failed.active);
                try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
                try std.testing.expectEqualDeep(combat.unite_reactions, failed.unite_reactions);
                try std.testing.expectEqualDeep(combat.actor_node_angles, failed.actor_node_angles);
                try std.testing.expectEqualDeep(combat.actor_camera, failed.actor_camera);
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqualDeep(combat.asleep, failed.asleep);
                try std.testing.expectEqual(combat.camera_ticks, failed.camera_ticks);
                try std.testing.expectEqual(draws.cursor, short.cursor);
                if (respawn) respawn_failure_checked = true;
            }
            try combat.tickReplay(.{}, &draws);
            errdefer std.debug.print("Beauty record={d} owner={d} age={d}\n", .{ record, owner, age });
            try std.testing.expectEqual(@as(u32, @intCast(age)), combat.camera_ticks - selected_at);
            if (age < 319) try std.testing.expectEqualDeep(hp, combat.enemy_hp);
            if (age <= 96) try std.testing.expectEqual(@as(usize, 150), draws.cursor);
            if (age < 96) {
                try std.testing.expect(combat.unite_scene.?.started_at == null);
                try std.testing.expectEqual(@as(usize, 0), combat.spellSceneFrame().count);
            }
            if (age == 96) {
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_scene.?.started_at.?);
                try std.testing.expectEqual(@as(u16, 1), combat.active.?.scene.?.elapsed);
                try std.testing.expectEqual(@as(u16, 60), combat.actor_camera.?.remaining[0]);
                try std.testing.expect(combat.spellSceneFrame().count >= 128);
            }
            if (age == 160) for (6..9) |target| {
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[target].?.started_at);
                try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[target].?.variant);
            };
            if (age >= 160 and age < 287) for (6..9) |target| try std.testing.expectEqual(@as(i16, 1), combat.actor_node_angles[target][0]);
            if (age >= 287) for (6..9) |target| try std.testing.expectEqualDeep([3]i16{ 0, if (target == 6) 23 else 0, 0 }, combat.actor_node_angles[target]);
            try std.testing.expectEqual(@as(i16, 23), combat.actor_node_angles[6][1]);
            if (age == 176) {
                const visual = battle.layout.actorLayout(combat, 6);
                const quad = battle.layout.rotatedActorQuad(combat, 6, visual.sprite, visual.point).?;
                try std.testing.expect(quad.vertices[0].y != quad.vertices[1].y);
                try std.testing.expect(quad.vertices[0].x != quad.vertices[2].x);
            }
            if (age == 292) for (6..9) |target| try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[target].?.status_applied);
            if (age == 319) {
                for (0..3) |enemy| try std.testing.expect(combat.enemy_hp[enemy] < hp[enemy]);
                for (0..3) |member| try std.testing.expect(combat.unite_vm.members[member].?.returning);
                try std.testing.expect(combat.active == null);
                try std.testing.expectEqual(@as(usize, 0), combat.spellSceneFrame().count);
            }
            if (age >= 320) try std.testing.expect(combat.unite_scene == null);
        }
        if (owner == 0) try std.testing.expect(respawn_failure_checked);
        for (0..3) |member| try std.testing.expect(combat.unite_vm.members[member] == null);
    };
}

test "Pretty Girl normal owners retain Tengaar redispatch airborne recipient and child-owned damage" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const content = try battle.load(allocator, bytes);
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
    var view = content.value;
    view.initial_party = &.{ "camille", "tengaar", "kasumi", "hero", "pahn", "gremio" };
    for (0..3) |owner| for (0..3) |loss| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 8;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        try std.testing.expect(combat.unite_boundaries[owner] != null);
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.action_ticks = 100;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        var tape = Tape{};
        var draws = tape.init();
        try combat.tickReplay(.{}, &draws);
        const selected_at = combat.camera_ticks;
        const hp = combat.enemy_hp[0];
        var contribution: u32 = 0;
        for (0..3) |slot| contribution += combat.resolvePhysicalDamage(slot, combat.partyCount(), tape.values[slot + 1], false);
        const expected_damage = contribution * 25 / 10;
        var hit_at: ?usize = null;
        var child_at: ?usize = null;
        for (1..281) |age| {
            errdefer std.debug.print("Pretty Girl owner={d} loss={d} age={d}\n", .{ owner, loss, age });
            if (age == 193 and loss != 0) {
                const victim: usize = if (loss == 1) 0 else 2;
                try std.testing.expect(combat.unite_vm.members[victim] == null and !combat.coordinatorLocked(victim));
                combat.progress.party.at(victim).hp = 0;
                combat.progress.party.at(victim).inventory.slots = @splat(null);
                combat.markPartyKnockout(victim);
                try std.testing.expect(combat.commitPartyKnockout(victim));
            }
            if (owner == 0 and (age == 192 or age == 205)) {
                const before_members = members;
                var failed = combat;
                var short = draws;
                short.values = short.values[0 .. short.cursor + @as(usize, if (age == 192) 0 else 2)];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(before_members, members);
                try std.testing.expectEqualDeep(combat.unite_vm, failed.unite_vm);
                try std.testing.expectEqualDeep(combat.unite_boundaries, failed.unite_boundaries);
                try std.testing.expectEqualDeep(combat.unite_reactions, failed.unite_reactions);
                try std.testing.expectEqualDeep(combat.unbalanced, failed.unbalanced);
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqual(draws.cursor, short.cursor);
            }
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(u32, @intCast(age)), combat.camera_ticks - selected_at);
            if (combat.unite_vm.impact_at[owner] != null and hit_at == null) hit_at = age;
            if (hit_at == null) try std.testing.expectEqual(hp, combat.enemy_hp[0]);
            if (combat.unite_vm.hasAuxiliary() and child_at == null) child_at = age;
            if (age == 59) {
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[6].?.started_at);
                try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[6].?.variant);
            }
            if (age >= 119 and age < 175) try std.testing.expect(combat.spellReaction(6).?.flip_y);
            if (age >= 160 and age <= 204) {
                try std.testing.expectEqual(@as(u16, 2), combat.unite_flags[6] & 2);
                try std.testing.expectEqual(combat.unite_flags[6], combat.unite_vm.actors[6].signals);
            }
            if (age == 160) {
                try std.testing.expectEqualStrings("tengaar/unite_12", library.value.programs.programs[combat.unite_vm.members[1].?.program].id);
                try std.testing.expectEqual(@as(u16, 0), combat.unite_flags[2] & 16);
            }
            if (age == 181) try std.testing.expect(combat.unite_vm.members[0] == null);
            if (age == 192) {
                try std.testing.expect(combat.unite_vm.members[2] == null);
                try std.testing.expectEqual(@as(u8, 2), combat.unbalanced[2]);
                try std.testing.expectEqual(@as(usize, 1), draws.cursor);
            }
            if (age == 205) {
                try std.testing.expectEqual(@as(u16, @intCast(@as(u32, hp) -| expected_damage)), combat.enemy_hp[0]);
                try std.testing.expectEqual(@as(u8, 0), combat.unite_reactions[6].?.variant);
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[6].?.started_at);
                try std.testing.expectEqual(@as(usize, 4), draws.cursor);
            }
            if (age >= 239) try std.testing.expect(combat.active == null);
            if (age == 260) try std.testing.expect(combat.unite_vm.members[1] == null);
        }
        try std.testing.expectEqual(@as(?usize, 190), child_at);
        try std.testing.expectEqual(@as(?usize, 205), hit_at);
        try std.testing.expectEqual(@as(usize, 4), draws.cursor);
        for (0..3) |member| try std.testing.expect(combat.unite_vm.members[member] == null);
    };
}
