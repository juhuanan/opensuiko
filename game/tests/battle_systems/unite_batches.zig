const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const field = h.field;
const Tape = h.Tape;

test "live Unite auxiliary sweep retains actual Elf child lifetimes and checkpoint bindings" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/battle_actor_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try battle.actor_host.loadBundle(allocator, bytes);
    defer parsed.deinit();
    const rebound = try battle.actor_host.loadBundle(allocator, bytes);
    defer rebound.deinit();
    var bundle = parsed.value;
    var bindings: [32]battle.actor_host.UniteBinding = undefined;
    @memcpy(&bindings, bundle.unites);
    bundle.unites = &bindings;
    // Exercise the actor phase alone; Elf scene admission still requires child art.
    bindings[3].dispatch_after = 1;
    combat.unite_actors = &bundle;
    const graphic_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(graphic_bytes);
    const graphic_content = try battle.load(allocator, graphic_bytes);
    defer graphic_content.deinit();
    combat.content.unite_graphics = graphic_content.value.unite_graphics;
    combat.content.schema = graphic_content.value.schema;
    const party = [_][]const u8{ "kirkis", "stallion", "sylvina", "hero", "pahn", "gremio" };
    var homes: [12][3]i32 = @splat(.{ 0, 0, 0 });
    const count = combat.partyCount() + combat.enemyCount();
    homes[6] = .{ 100 * 4096, 200 * 4096, 0 };
    var playback = battle.unite_playback.State{};
    try playback.begin(&bundle, 3, 0, 6, &party, homes[0..count], 0);
    playback.actors[6] = battle.actor_host.Actor.anchor(homes[6], homes[6], .{ -4, 3 });
    try std.testing.expectEqual(19 - count, playback.auxiliary_capacity);
    var born: ?u32 = null;
    var ended: ?u32 = null;
    var checkpoint_checked = false;
    for (1..200) |update| {
        combat.camera_ticks = @intCast(update);
        try playback.update(&combat, battle.layout.currentCamera(combat));
        combat.unite_vm = playback;
        var live: usize = 0;
        for (playback.auxiliary, 0..) |child, index| if (child) |actor| {
            live += 1;
            try std.testing.expect(index >= playback.auxiliary_capacity - 3 and index < playback.auxiliary_capacity);
            try std.testing.expectEqual(@as(?u16, @intCast(playback.auxiliary_capacity - 1 - index)), actor.owner);
            try std.testing.expectEqual([2]i32{ -4, 3 }, actor.offset_destination);
            try std.testing.expect(actor.has_draw_record);
            const quad = battle.layout.uniteAuxiliary(combat, index);
            try std.testing.expectEqual(actor.visible, quad != null);
            if (quad) |draw| for (draw.vertices) |point| {
                try std.testing.expect(std.math.isFinite(point.x) and std.math.isFinite(point.y));
                try std.testing.expectEqual(draw.depth, point.depth);
            };
        };
        if (live > 0 and born == null) {
            born = @intCast(update);
            try std.testing.expectEqual(@as(usize, 3), live);
            const current_camera = battle.layout.currentCamera(combat);
            for (playback.auxiliary) |maybe| if (maybe) |actor| {
                try std.testing.expectEqual([3]i16{ @truncate(current_camera.angles[0]), @truncate(current_camera.angles[1]), @truncate(current_camera.angles[2]) }, actor.draw_angles);
            };
            var aligned = combat;
            const Controller = @TypeOf(combat.actor_camera.?);
            aligned.actor_camera = try Controller.init(.{ .focus = .{ 0, 0, 0 }, .angles = .{ 0, 0, 0 }, .translation = .{ 0, 0, 1024 }, .scale = .{ 4096, 4096, 4096 } });
            const slot = playback.auxiliary_capacity - 1;
            const aligned_child = &aligned.unite_vm.auxiliary[slot].?;
            aligned_child.position_q12 = .{ 0, 0, 0 };
            aligned_child.screen_offset = .{ 0, 0 };
            aligned_child.record_flags = 4;
            aligned_child.draw_angles = .{ 0, 0, 0 };
            const quad = battle.layout.uniteAuxiliary(aligned, slot).?;
            const ax: f32 = @floatFromInt(quad.sprite.anchor_x);
            const ay: f32 = @floatFromInt(quad.sprite.anchor_y);
            try std.testing.expectEqual(320 - 2 * ax, quad.vertices[0].x);
            try std.testing.expectEqual(240 - 2 * ay, quad.vertices[0].y);
            try std.testing.expectEqual(@as(f32, @floatFromInt(quad.sprite.rect.w - 1)) * 2, quad.vertices[1].x - quad.vertices[0].x);
            try std.testing.expectEqual(@as(f32, @floatFromInt(quad.sprite.rect.h - 1)) * 2, quad.vertices[2].y - quad.vertices[0].y);
            aligned_child.draw_angles[2] = 1024;
            const rotated = battle.layout.uniteAuxiliary(aligned, slot).?;
            try std.testing.expectEqual(320 + 2 * ay, rotated.vertices[0].x);
            try std.testing.expectEqual(240 - 2 * ax, rotated.vertices[0].y);
            aligned_child.translucent = true;
            try std.testing.expect(battle.layout.uniteAuxiliary(aligned, slot).?.translucent);
            aligned_child.record_flags = 2;
            try std.testing.expect(battle.layout.uniteAuxiliary(aligned, slot) == null);
            aligned_child.record_flags = 0;
            try std.testing.expect(battle.layout.uniteAuxiliary(aligned, slot).?.vertices[0].x != quad.vertices[0].x);
            aligned_child.visible = false;
            try std.testing.expect(battle.layout.uniteAuxiliary(aligned, slot) == null);
            // Spawn enters the callback immediately; the same outer sweep polls it once.
            for (playback.auxiliary) |child| if (child) |actor| try std.testing.expectEqual(@as(i16, 1), actor.shared_value);
        }
        if (live > 0 and !checkpoint_checked) {
            var restored = playback;
            try restored.rebind(&rebound.value);
            for (restored.auxiliary, restored.auxiliary_bindings) |child, binding| if (child) |actor| {
                const ids = binding.?;
                try std.testing.expect(actor.resource.?.id.ptr == rebound.value.animations.resources[ids.resource].id.ptr);
                try std.testing.expect(actor.machine.?.instructions.ptr == rebound.value.programs.programs[ids.program].instructions.ptr);
            };
            const index = restored.auxiliary_capacity - 1;
            restored.auxiliary_bindings[index].?.resource = 255;
            try std.testing.expectError(error.InvalidActorPlayback, restored.rebind(&bundle));
            try std.testing.expect(restored.actors[0].resource.?.id.ptr == rebound.value.animations.resources[restored.members[0].?.resource].id.ptr);
            restored = playback;
            restored.auxiliary[index].?.owner = 65535;
            try std.testing.expectError(error.InvalidActorPlayback, restored.rebind(&bundle));
            restored = playback;
            restored.auxiliary_capacity -= 1;
            try std.testing.expectError(error.InvalidActorPlayback, restored.rebind(&bundle));
            checkpoint_checked = true;
        }
        if (born != null and live == 0) {
            ended = @intCast(update);
            break;
        }
    }
    try std.testing.expect(checkpoint_checked);
    try std.testing.expectEqual(@as(?u32, 66), born);
    try std.testing.expectEqual(@as(?u32, 113), ended);
    try std.testing.expect(!playback.hasAuxiliary());
    for (playback.auxiliary_bindings) |binding| try std.testing.expect(binding == null);
}

test "Elf Unite runs member and arrow programs without flattened tracks for every owner" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try battle.load(allocator, bytes);
    defer parsed.deinit();
    const library_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/battle_actor_library.json", allocator, .limited(1024 * 1024));
    defer allocator.free(library_bytes);
    const library = try battle.actor_host.loadBundle(allocator, library_bytes);
    defer library.deinit();
    const effects_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(effects_bytes);
    const effects = try battle.spell_scene.load(allocator, effects_bytes);
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var content = parsed.value;
    content.initial_party = &.{ "kirkis", "stallion", "sylvina", "hero", "gremio", "pahn" };
    for (0..3) |owner| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&library.value);
        try combat.attachSpellScenes(&effects.value);
        for (0..3) |member| {
            try std.testing.expect(combat.partyProfile(member).uniteTrack(3) == null);
            try std.testing.expect(!combat.canAttackTarget(member, 0));
        }
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 3;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.action_ticks = 100;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        var tape = Tape{};
        var draws = tape.init();
        if (owner == 0) {
            var refused = combat;
            var graphics: [64]battle.UniteGraphic = undefined;
            @memcpy(graphics[0..content.unite_graphics.len], content.unite_graphics);
            var poses: [256]battle.UniteGraphicPose = undefined;
            for (graphics[0..content.unite_graphics.len]) |*graphic| if (std.mem.eql(u8, graphic.id, "kirkis")) {
                var count: usize = 0;
                for (graphic.poses) |pose| if (pose.id != 10) {
                    poses[count] = pose;
                    count += 1;
                };
                graphic.poses = poses[0..count];
            };
            refused.content.unite_graphics = graphics[0..content.unite_graphics.len];
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqual(combat.camera_ticks, refused.camera_ticks);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        }
        try combat.tickReplay(.{}, &draws);
        const selected_at = combat.camera_ticks;
        var changes: usize = 0;
        var previous: u16 = 5000;
        var birth: ?u32 = null;
        var hit: ?u32 = null;
        var child_end: ?u32 = null;
        var handoff: ?u32 = null;
        while (combat.camera_ticks - selected_at < 200) {
            if (owner == 0 and combat.camera_ticks - selected_at == 80) {
                var exhausted = combat;
                var saved_members: [6]battle.Member = undefined;
                combat.progress.party.copyTo(&saved_members);
                exhausted.progress.party = .init(&saved_members);
                var exhausted_draws = draws;
                exhausted_draws.values = draws.values[0 .. draws.cursor + 2];
                try std.testing.expectError(error.RandomInputExhausted, exhausted.tickReplay(.{}, &exhausted_draws));
                try std.testing.expectEqual(combat.camera_ticks, exhausted.camera_ticks);
                try std.testing.expectEqual(draws.cursor, exhausted_draws.cursor);
                try std.testing.expectEqualDeep(combat.unite_vm, exhausted.unite_vm);
                try std.testing.expectEqual(combat.enemy_hp[0], exhausted.enemy_hp[0]);
            }
            try combat.tickReplay(.{}, &draws);
            const age = combat.camera_ticks - selected_at;
            if (combat.enemy_hp[0] != previous) {
                changes += 1;
                hit = age;
                try std.testing.expect(combat.unite_reactions[6] != null);
                try std.testing.expectEqual(@as(u8, 3), combat.unite_reactions[6].?.record);
            }
            previous = combat.enemy_hp[0];
            var children: usize = 0;
            for (combat.unite_vm.auxiliary, 0..) |child, index| if (child) |actor| {
                children += 1;
                try std.testing.expectEqual(actor.visible, battle.layout.uniteAuxiliary(combat, index) != null);
            };
            if (children > 0 and birth == null) birth = age;
            if (birth != null and children == 0 and child_end == null) child_end = age;
            for (0..3) |member| if (combat.unite_vm.owns(member)) {
                try std.testing.expect(combat.uniteVmPose(member) != null);
                if (combat.unite_vm.actors[member].blue_trail) |trail| if (trail.visible) {
                    try std.testing.expect(battle.layout.uniteTrail(combat, member) != null);
                };
            };
            if (combat.active == null and handoff == null) handoff = age;
            if (age == 173) {
                for (0..3) |member| try std.testing.expect(!combat.unite_vm.owns(member));
                break;
            }
        }
        try std.testing.expectEqual(@as(usize, 1), changes);
        try std.testing.expectEqual(@as(?u32, 66), birth);
        try std.testing.expectEqual(@as(?u32, 81), hit);
        try std.testing.expectEqual(@as(?u32, 113), child_end);
        try std.testing.expectEqual(@as(?u32, 152), handoff);
    }
}

test "Wild Arrow scenes bind source profiles group damage fans and returns for every owner" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try battle.load(allocator, bytes);
    defer parsed.deinit();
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
    const bundle = library.value;
    for ([_]u8{ 2, 19, 20 }) |record| for (0..2) |owner| {
        var content = parsed.value;
        const hit: usize = if (record == 19) 102 else 107;
        content.initial_party = if (record == 2) &.{ "kirkis", "sylvina", "hero", "pahn", "gremio", "stallion" } else if (record == 19) &.{ "kirkis", "rubi", "hero", "pahn", "gremio", "sylvina" } else &.{ "kirkis", "stallion", "hero", "pahn", "gremio", "sylvina" };
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(content, items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (combat.content.encounters, 0..) |encounter, index| if (encounter.enemies.len == 3) {
            combat.encounter = index;
            combat.startEncounter();
            break;
        };
        try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
        combat.enemy_hp[0] = 2000;
        combat.enemy_hp[1] = 0;
        combat.enemy_hp[2] = 2000;
        try combat.attachUniteActors(&bundle);
        try combat.attachSpellScenes(&effects.value);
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
        if (record == 2 and owner == 0) for ([_]u16{ 4, 10 }) |missing_pose| {
            var refused = combat;
            var graphics: [64]battle.UniteGraphic = undefined;
            @memcpy(graphics[0..content.unite_graphics.len], content.unite_graphics);
            var poses: [256]battle.UniteGraphicPose = undefined;
            for (graphics[0..content.unite_graphics.len]) |*graphic| if (std.mem.eql(u8, graphic.id, "sylvina")) {
                var count: usize = 0;
                for (graphic.poses) |pose| if (pose.id != missing_pose) {
                    poses[count] = pose;
                    count += 1;
                };
                graphic.poses = poses[0..count];
            };
            refused.content.unite_graphics = graphics[0..content.unite_graphics.len];
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqualDeep(combat.unite_vm, refused.unite_vm);
            try std.testing.expectEqual(combat.camera_ticks, refused.camera_ticks);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active.?.kind == .unite);
        const selected_at = combat.camera_ticks;
        for (1..201) |age| {
            const previous_actors = combat.unite_vm.actors;
            if (age == hit and record == 2 and owner == 0) {
                var failed = combat;
                var failed_members: [6]battle.Member = undefined;
                combat.progress.party.copyTo(&failed_members);
                failed.progress.party = .init(&failed_members);
                var short = draws;
                short.values = short.values[0 .. short.cursor + 3];
                try std.testing.expectError(error.RandomInputExhausted, failed.tickReplay(.{}, &short));
                try std.testing.expectEqualDeep(combat.enemy_hp, failed.enemy_hp);
                try std.testing.expectEqualDeep(combat.unite_reactions, failed.unite_reactions);
                try std.testing.expectEqualDeep(combat.unite_vm.members, failed.unite_vm.members);
                try std.testing.expectEqual(combat.camera_ticks, failed.camera_ticks);
                try std.testing.expectEqual(draws.cursor, short.cursor);
            }
            var prior: [2][3]i32 = undefined;
            if (age == hit and record == 19) for ([_]usize{ 6, 8 }, 0..) |target, index| {
                const old = combat.unite_reactions[target].?;
                const reaction = for (effects.value.unite_reactions) |r| {
                    if (r.record == 19 and r.variant == 0) break r;
                } else unreachable;
                prior[index] = battle.spell_scene.unitePosition(reaction, old.origin_q12, old.home_q12, combat.camera_ticks - old.started_at);
            };
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(u32, @intCast(age)), combat.camera_ticks - selected_at);
            for (0..2) |member| {
                if (age >= (if (record == 19 and member == 1) @as(usize, 186) else 198)) {
                    try std.testing.expect(combat.unite_vm.members[member] == null);
                    continue;
                }
                const fan = combat.unite_vm.members[member].?.fan.?;
                const activated: usize = if (member == 0) 67 else if (record == 19) 82 else 87;
                try std.testing.expectEqual(age >= activated and age <= 177, fan.visible);
                try std.testing.expectEqual(age >= 177, fan.finished);
                const steps = if (age >= activated) @min(age, 177) - activated + 1 else 0;
                try std.testing.expectEqual(-@as(i32, @intCast(steps)) * 49152, fan.local_x_q12);
                if (fan.visible) try std.testing.expectEqualDeep([3]i32{ previous_actors[member].position_q12[0] >> 12, previous_actors[member].position_q12[1] >> 12, -40 }, fan.anchor);
                for (0..5) |arrow| try std.testing.expectEqual(fan.visible, battle.layout.uniteAuxiliary(combat, 19 + member * 5 + arrow) != null);
            }
            try std.testing.expect(!combat.unite_vm.hasAuxiliary());
            if (age >= 177) try std.testing.expect(combat.active == null);
            if (age == hit and record == 19) for ([_]usize{ 6, 8 }, 0..) |target, index| try std.testing.expectEqualDeep(prior[index], combat.unite_reactions[target].?.origin_q12);
            if (age == 87 and record == 19) for ([_]usize{ 6, 8 }) |target| {
                combat.unite_reactions[target].?.origin_q12[0] += 137;
                combat.unite_reactions[target].?.origin_q12[1] += 197;
                combat.unite_reactions[target].?.origin_q12[2] += 271;
            };
            for ([_]usize{ 6, 8 }) |target| {
                if (age >= hit and age < hit + 30) {
                    try std.testing.expectEqual(@as(?u32, combat.active.?.amounts[target]), combat.uniteDamageAmount(target));
                } else try std.testing.expect(combat.uniteDamageAmount(target) == null);
            }
            try std.testing.expect(combat.uniteDamageAmount(7) == null);
            if (age < hit) {
                try std.testing.expectEqual(@as(u16, 2000), combat.enemy_hp[0]);
                try std.testing.expectEqual(@as(u16, 2000), combat.enemy_hp[2]);
            } else {
                try std.testing.expect(combat.enemy_hp[0] < 2000);
                try std.testing.expect(combat.enemy_hp[2] < 2000);
            }
            try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[1]);
            if (age <= 177) try std.testing.expectEqual(@as(usize, if (age < hit) 0 else 4), draws.cursor);
            if (age == 87 or age == hit) {
                for ([_]usize{ 6, 8 }) |target| try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[target].?.started_at);
                try std.testing.expect(combat.unite_reactions[7] == null);
                try std.testing.expectEqual(@as(u16, if (age == 87) 0 else (1 << 6) | (1 << 8)), combat.active.?.affected);
                if (age == hit) {
                    try std.testing.expectEqual(combat.active.?.amounts[6] + combat.active.?.amounts[8], combat.active.?.amount);
                    try std.testing.expectEqual(@as(u32, 2000) -| combat.active.?.amounts[6], @as(u32, combat.enemy_hp[0]));
                    try std.testing.expectEqual(@as(u32, 2000) -| combat.active.?.amounts[8], @as(u32, combat.enemy_hp[2]));
                }
            }
            if (age == 87) try std.testing.expectEqual(@as(u16, 0), combat.unite_flags[0] & 2);
            if (age == hit) try std.testing.expectEqual(@as(u16, 0), combat.unite_flags[1] & 2);
            if (age == 88) {
                var rebound = combat.unite_vm;
                try rebound.rebind(&bundle);
                rebound.members[0].?.fan = null;
                try std.testing.expectError(error.InvalidActorPlayback, rebound.rebind(&bundle));
                var cancelled = combat;
                var cancelled_members: [6]battle.Member = undefined;
                combat.progress.party.copyTo(&cancelled_members);
                cancelled.progress.party = .init(&cancelled_members);
                cancelled.choose(owner);
                for (0..2) |member| {
                    try std.testing.expect(cancelled.unite_vm.members[member] == null);
                    for (0..5) |arrow| try std.testing.expect(battle.layout.uniteAuxiliary(cancelled, 19 + member * 5 + arrow) == null);
                }
                rebound = combat.unite_vm;
                rebound.members[0].?.reaction_group = false;
                try std.testing.expectError(error.InvalidActorPlayback, rebound.rebind(&bundle));
            }
        }
    };
}

test "Ninja full scene binds recipient assist member phases and independent target release" {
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
    const effects_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(effects_bytes);
    const effects = try battle.spell_scene.load(allocator, effects_bytes);
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const bundle = library.value;
    var view = content.value;
    view.initial_party = &.{ "kasumi", "fuma", "kage", "hero", "pahn", "gremio" };
    for (0..3) |owner| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, items.value, &members, 17);
        combat.integration = .{ .host = host };
        try combat.attachUniteActors(&bundle);
        try combat.attachSpellScenes(&effects.value);
        combat.enterRoundMenu();
        combat.selected_unites[owner] = 28;
        combat.choose(owner);
        combat.queue(.{ .unite = 0 });
        for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
            action.* = .defend;
        };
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
            var phase_poses: [256]battle.UniteGraphicPose = undefined;
            for (graphics[0..view.unite_graphics.len]) |*graphic| if (std.mem.eql(u8, graphic.id, "fuma")) {
                var count: usize = 0;
                for (graphic.poses) |pose| if (pose.id != 4) {
                    phase_poses[count] = pose;
                    count += 1;
                };
                graphic.poses = phase_poses[0..count];
            };
            refused.content.unite_graphics = graphics[0..view.unite_graphics.len];
            var refused_draws = draws;
            try std.testing.expectError(error.UnsupportedCoordinatorAction, refused.tickReplay(.{}, &refused_draws));
            try std.testing.expectEqual(combat.camera_ticks, refused.camera_ticks);
            try std.testing.expectEqual(draws.cursor, refused_draws.cursor);
        }
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.active.?.kind == .unite);
        const selected_at = combat.camera_ticks;
        var previous = combat.enemy_hp[0];
        var changes: usize = 0;
        for (1..273) |age| {
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(u32, @intCast(age)), combat.camera_ticks - selected_at);
            if (combat.enemy_hp[0] != previous) {
                changes += 1;
                try std.testing.expectEqual(@as(usize, 199), age);
                try std.testing.expectEqual(@as(u8, 0), combat.unite_reactions[6].?.variant);
            }
            previous = combat.enemy_hp[0];
            if (age == 58) {
                try std.testing.expectEqual(@as(u8, 1), combat.unite_reactions[6].?.variant);
                try std.testing.expectEqual(combat.camera_ticks, combat.unite_reactions[6].?.started_at);
            }
            if (age >= 118 and age < 174) try std.testing.expect(combat.spellReaction(6).?.flip_y);
            if (age == 191 or age == 198) try std.testing.expectEqualDeep(battle.Position{ .x = 0, .y = 0, .z = 0 }, combat.uniteActorPosition(6).?);
            if (owner == 0 and age == 191) {
                var isolated = combat;
                isolated.active = null;
                isolated.unite_returns = @splat(null);
                try std.testing.expect(!isolated.coordinatorLocked(6));
                isolated.unite_reactions[6].?.record = 7;
                isolated.unite_reactions[6].?.started_at = isolated.camera_ticks;
                try std.testing.expect(isolated.coordinatorLocked(6));
                try std.testing.expect(isolated.hasUniteReturns());
            }
            for (0..3) |member| {
                try std.testing.expectEqual(age < (if (member == 0) @as(usize, 192) else 246), combat.unite_vm.owns(member));
                if (combat.unite_vm.owns(member)) {
                    try std.testing.expect(combat.uniteVmPose(member) != null);
                    if (combat.unite_vm.actors[member].blue_trail) |trail| if (trail.visible) try std.testing.expect(battle.layout.uniteTrail(combat, member) != null);
                }
            }
            if (age >= 184 and age <= 198) {
                var children: usize = 0;
                for (combat.unite_vm.auxiliary, 0..) |child, index| if (child != null) {
                    children += 1;
                    try std.testing.expect(battle.layout.uniteAuxiliary(combat, index) != null);
                };
                try std.testing.expectEqual(@as(usize, 2), children);
            }
            if (age < 225) try std.testing.expect(combat.active != null);
            if (age == 225) try std.testing.expect(combat.active == null);
            if (age >= 246 and age < 271) try std.testing.expect(combat.coordinatorLocked(6));
            if (age >= 246 and age < 271) {
                try std.testing.expect(combat.hasUniteReturns());
                try std.testing.expect(combat.coordinator.?.stage == .round_boundary);
                try std.testing.expectEqual(@as(i32, 0), combat.coordinator.?.remaining);
            }
            if (age == 271) {
                try std.testing.expect(!combat.coordinatorLocked(6));
                try std.testing.expect(combat.coordinator.?.stage != .round_boundary);
            }
        }
        try std.testing.expectEqual(@as(usize, 1), changes);
    }
}

test "Ninja actor phases consume Kasumi signal and preserve embedded returns" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var party_members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &party_members, 17);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/battle_actor_library.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try battle.actor_host.loadBundle(allocator, bytes);
    defer parsed.deinit();
    const rebound = try battle.actor_host.loadBundle(allocator, bytes);
    defer rebound.deinit();
    try std.testing.expectEqual(@as(?u16, 1), parsed.value.find(28).?.dispatch_after);
    var bindings: [32]battle.actor_host.UniteBinding = undefined;
    var bundle = parsed.value;
    @memcpy(&bindings, bundle.unites);
    bundle.unites = &bindings;
    // Isolate actor-phase conformance from the complete recipient/coordinator test above.
    bindings[28].dispatch_after = 1;
    try bundle.validate();
    combat.unite_actors = &bundle;
    const party = [_][]const u8{ "kasumi", "fuma", "kage", "hero", "pahn", "gremio" };
    const count = combat.partyCount() + combat.enemyCount();
    var homes: [12][3]i32 = @splat(.{ 0, 0, 0 });
    homes[6] = .{ 100 * 4096, 200 * 4096, 0 };
    for (0..3) |leader| {
        var playback = battle.unite_playback.State{};
        combat.unite_flags = @splat(0);
        try playback.begin(&bundle, 28, @intCast(leader), 6, &party, homes[0..count], 0);
        playback.actors[6] = battle.actor_host.Actor.anchor(homes[6], homes[6], .{ -4, 3 });
        var transitioned: ?u32 = null;
        var born: ?u32 = null;
        var hit: ?u32 = null;
        var ready: ?u32 = null;
        var finished: ?u32 = null;
        const first_program = playback.members[0].?.program;
        for (1..251) |age| {
            combat.camera_ticks = @intCast(age);
            if (playback.allReady(leader) and ready == null) ready = @intCast(age);
            try playback.advanceTransition(&bundle, @intCast(leader), &combat.unite_flags);
            if (playback.members[1].?.pending_dispatch) {
                transitioned = @intCast(age);
                try std.testing.expectEqual(@as(u16, 0), combat.unite_flags[0] & 16);
                try std.testing.expect(playback.actors[1].machine == null);
                var checkpoint = playback;
                try checkpoint.rebind(&rebound.value);
                try std.testing.expect(checkpoint.members[1].?.pending_dispatch);
            }
            try playback.update(&combat, battle.layout.currentCamera(combat));
            if (age == 24) try std.testing.expect(playback.actors[1].machine.?.halted);
            if (age == 159) try std.testing.expect(combat.unite_flags[0] & 16 != 0);
            if (age == 160) {
                try std.testing.expect(playback.members[0].?.returning);
                try std.testing.expectEqual(first_program, playback.members[0].?.program);
                try std.testing.expect(!playback.actors[0].machine.?.halted);
            }
            if (age == 161) {
                var invalid = playback;
                invalid.actors[1].machine.?.actor = 65535;
                try std.testing.expectError(error.InvalidActorPlayback, invalid.rebind(&bundle));
            }
            if (age == 192) {
                try std.testing.expect(playback.actors[0].machine.?.halted);
                try std.testing.expect(playback.actors[0].released);
            }
            if (playback.hasAuxiliary() and born == null) {
                born = @intCast(age);
                const current_camera = battle.layout.currentCamera(combat);
                var checked: usize = 0;
                for (playback.auxiliary) |maybe| if (maybe) |actor| {
                    try std.testing.expectEqual(@as(i16, @truncate(current_camera.angles[0])), actor.draw_angles[0]);
                    try std.testing.expectEqual(@as(i16, @truncate(current_camera.angles[1])), actor.draw_angles[1]);
                    if (actor.projectile.? == .aimed) {
                        try std.testing.expectEqual(@as(i16, @truncate(current_camera.angles[2])), actor.draw_angles[2]);
                    } else try std.testing.expectEqual(@as(i16, 512), actor.draw_angles[2]);
                    checked += 1;
                };
                try std.testing.expectEqual(@as(usize, 2), checked);
            }
            if (playback.hitReady(1) and hit == null) hit = @intCast(age);
            if (playback.actors[1].released and playback.actors[2].released) {
                finished = @intCast(age);
                break;
            }
        }
        try std.testing.expectEqual(@as(?u32, 160), transitioned);
        try std.testing.expectEqual(@as(?u32, 184), born);
        try std.testing.expectEqual(@as(?u32, 198), hit);
        try std.testing.expectEqual(@as(?u32, 225), ready);
        try std.testing.expectEqual(@as(?u32, 246), finished);
    }
}

test "early Unite completion request retains its VM drawing tail until halt" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/battle_actor_library.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try battle.actor_host.loadBundle(allocator, bytes);
    defer parsed.deinit();
    const effect_bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(16 * 1024 * 1024));
    defer allocator.free(effect_bytes);
    const effects = try battle.spell_scene.load(allocator, effect_bytes);
    defer effects.deinit();
    var bundle = parsed.value;
    const programs = try allocator.dupe(battle.actor_program.Program, bundle.programs.programs);
    defer allocator.free(programs);
    bundle.programs.programs = programs;
    const index = for (programs, 0..) |program, i| {
        if (std.mem.eql(u8, program.id, "pahn/unite_9")) break i;
    } else return error.MissingUniteProgram;
    const code = try allocator.alloc(battle.actor_program.Instruction, programs[index].instructions.len + 1);
    defer allocator.free(code);
    @memcpy(code[1..], programs[index].instructions);
    // Kasumi proves release-before-halt exists; inject that lifetime pattern in a qualified art fixture.
    code[0] = .{ .command = .{ .release_actor = true } };
    programs[index].instructions = code;
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try combat.attachUniteActors(&bundle);
    try combat.attachSpellScenes(&effects.value);
    combat.enterRoundMenu();
    combat.choose(2);
    combat.queue(.{ .unite = 0 });
    for (combat.actions[0..combat.partyCount()]) |*action| if (action.* == null) {
        action.* = .defend;
    };
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.action_ticks = 100;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 2, .elapsed = 100 };
    var tape = Tape{};
    var draws = tape.init();
    try combat.tickReplay(.{}, &draws);
    for (0..3) |_| try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.unite_vm.actors[2].released);
    try std.testing.expectEqual(@as(u8, 0), combat.uniteBoundaryFor(2).?.finished_members & 1);
    try std.testing.expect(!combat.unite_vm.actors[2].machine.?.halted);
    try std.testing.expect(combat.uniteVmPose(2) != null);
    const age = combat.unite_vm.members[2].?.age;
    combat.phase = .battle_menu;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(age + 1, combat.unite_vm.members[2].?.age);
    try std.testing.expect(combat.unite_vm.actors[2].released);
    try std.testing.expectEqual(@as(u8, 0), combat.uniteBoundaryFor(2).?.finished_members & 1);
    var invalid = combat.unite_vm;
    invalid.members[2].?.pending_dispatch = true;
    try std.testing.expectError(error.InvalidActorPlayback, invalid.rebind(&bundle));
    combat.choose(2);
    try std.testing.expect(!combat.unite_vm.hasActors());
}
