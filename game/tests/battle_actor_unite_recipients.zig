const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const support = @import("battle_actor_fixtures.zig");
const frames = support.frames;
const resource = support.resource;
const physicalFixture = support.physicalFixture;
const Observer = support.Observer;

test "Couple recipient palette and screen offsets match the shared actor interpreter" {
    const battle = @import("battle");
    const parsed = try vm.load(a, @embedFile("fixtures/couple_recipient_program.json"));
    defer parsed.deinit();
    const effects = try battle.spell_scene.load(a, @embedFile("fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const reaction = for (effects.value.unite_reactions) |value| {
        if (value.record == 16 and value.variant == 0) break value;
    } else return error.MissingCoupleReaction;
    try std.testing.expect(reaction.blocker == null and reaction.palette_cycle != null);
    const pose = battle.spell_scene.HurtPose{ .id = "actor", .entry = 10, .flash_entries = .{ 11, 12, 13 } };
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    try runtime.dispatch(0, null, parsed.value.find("couple/recipient").?);
    for (0..reaction.duration) |age| {
        try runtime.stepActor(0);
        const sample = battle.spell_scene.uniteReactionAt(reaction, pose, @intCast(age)).?;
        const expected: u16 = switch (actors[0].palette) {
            .resource => pose.entry,
            .shared => |row| pose.flash_entries.?[row - 1],
        };
        try std.testing.expectEqual(expected, sample.entry.?);
        try std.testing.expectEqualDeep([2]i16{ actors[0].screen_offset[0], actors[0].screen_offset[1] }, sample.offset);
    }
    var packet = effects.value;
    const reactions = try a.dupe(battle.spell_scene.UniteReaction, packet.unite_reactions);
    defer a.free(reactions);
    const index = for (reactions, 0..) |value, i| {
        if (value.record == 16 and value.variant == 0) break i;
    } else return error.MissingCoupleReaction;
    packet.unite_reactions = reactions;
    packet.schema = "suikoden-spell-scenes/43";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/45";
    try packet.validate(4096, 4096);
    const original = reactions[index].palette_cycle.?;
    reactions[index].palette_cycle.?.period = 0;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[index].palette_cycle = original;
    reactions[index].palette_cycle.?.row = 2;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    reactions[index].palette_cycle = original;
    reactions[index].palette_cycle.?.stop = reaction.duration + 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Beat recipient movement and idle palette match the shared actor interpreter" {
    const battle = @import("battle");
    const source = try vm.load(a, @embedFile("fixtures/beat_em_up_recipient_program.json"));
    defer source.deinit();
    const library = try physicalFixture();
    defer library.deinit();
    const effects = try battle.spell_scene.load(a, @embedFile("fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const reaction = for (effects.value.unite_reactions) |value| {
        if (value.record == 27 and value.variant == 0) break value;
    } else return error.MissingBeatReaction;
    const idle_frames = [_]host.Frame{ .{ .pose = 0, .updates = 3 }, .{ .pose = 1, .updates = 5 } };
    const actor_clips = [_]host.Clip{ .{ .id = 0, .advances = true, .loop = false, .frames = &idle_frames }, .{ .id = 1, .advances = false, .loop = false, .frames = frames[0..1] } };
    const actor_resource = host.Resource{ .id = "target", .pose_count = 2, .clips = &actor_clips };
    const idle_art = [_]battle.spell_scene.IdleFlashFrame{
        .{ .ticks = 3, .entries = .{ 21, 22, 23 }, .normal = 20 }, .{ .ticks = 5, .entries = .{ 31, 32, 33 }, .normal = 30 },
    };
    const pose = battle.spell_scene.HurtPose{ .id = "target", .entry = 10, .flash_entries = .{ 11, 12, 13 }, .idle_flash = .{ .advances = true, .loop = false, .frames = &idle_art } };
    const home = [3]i32{ 200 * 4096 + 137, 40 * 4096 - 19, -30 * 4096 + 73 };
    const origin = [3]i32{ 180 * 4096 + 29, 35 * 4096 + 13, -20 * 4096 - 7 };
    var actors = [_]host.Actor{try host.Actor.init(actor_resource, home)};
    actors[0].position_q12 = origin;
    var children: [19]?host.Actor = @splat(null);
    var observer = Observer{};
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = source.value, .resources = library.value.animations }, .external = .{ .context = &observer, .command = Observer.command } };
    try runtime.dispatch(0, null, source.value.find("beat_recipient").?);
    for (0..reaction.duration) |age| {
        try runtime.stepActor(0);
        for (0..children.len) |i| if (children[i] != null) try runtime.stepActor(@intCast(i + 1));
        try std.testing.expectEqualDeep(actors[0].position_q12, battle.spell_scene.unitePosition(reaction, origin, home, @intCast(age)));
        const sample = battle.spell_scene.uniteReactionAt(reaction, pose, @intCast(age)).?;
        try std.testing.expectEqual(@as(u8, @intCast(actors[0].animation)), sample.animation);
        const expected: ?u16 = switch (actors[0].palette) {
            .resource => if (actors[0].animation == 1) pose.entry else idle_art[actors[0].frame].normal,
            .shared => |row| if (actors[0].animation == 1) pose.flash_entries.?[row - 1] else idle_art[actors[0].frame].entries[row - 1],
        };
        try std.testing.expectEqual(expected, sample.entry);
    }
    try std.testing.expectEqualDeep(home, actors[0].position_q12);
    try std.testing.expectEqual(@as(usize, 1), observer.sounds);
    var packet = effects.value;
    packet.schema = "suikoden-spell-scenes/44";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/45";
    try packet.validate(4096, 4096);
    const hurt = try a.dupe(battle.spell_scene.HurtPose, packet.hurt_poses);
    defer a.free(hurt);
    packet.hurt_poses = hurt;
    const index = for (hurt, 0..) |p, i| {
        if (p.idle_flash != null) break i;
    } else return error.MissingIdleFlash;
    var idle = hurt[index].idle_flash.?;
    idle.frames = &.{};
    hurt[index].idle_flash = idle;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Lepant Family recipient reactions match their shared actor programs" {
    const battle = @import("battle");
    const source = try vm.load(a, @embedFile("fixtures/lepant_family_recipient_programs.json"));
    defer source.deinit();
    const effects = try battle.spell_scene.load(a, @embedFile("fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const impact_clips = [_]host.Clip{
        .{ .id = 0, .advances = true, .loop = false, .frames = frames[0..1] },
        .{ .id = 1, .advances = true, .loop = false, .frames = frames[0..1] },
        .{ .id = 2, .advances = true, .loop = false, .frames = frames[0..1] },
    };
    const resources = [_]host.Resource{.{ .id = "shared_impacts", .pose_count = 2, .clips = &impact_clips }};
    const names = [_][]const u8{ "family/recipient1", "family/recipient2", "family/recipient3" };
    const home = [3]i32{ 200 * 4096 + 137, 40 * 4096 - 19, -30 * 4096 + 73 };
    const origin = [3]i32{ 180 * 4096 + 29, 35 * 4096 + 13, -20 * 4096 - 7 };
    const pose = battle.spell_scene.HurtPose{ .id = "target", .entry = 10, .white_entry = 11 };
    for (names, 1..) |name, variant| {
        const reaction = for (effects.value.unite_reactions) |value| {
            if (value.record == 30 and value.variant == variant) break value;
        } else return error.MissingFamilyReaction;
        var actors = [_]host.Actor{try host.Actor.init(resource, home)};
        actors[0].position_q12 = origin;
        var children: [19]?host.Actor = @splat(null);
        var observer = Observer{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = source.value, .resources = .{ .schema = "suikoden-actor-animations/1", .resources = &resources } }, .external = .{ .context = &observer, .command = Observer.command } };
        try runtime.dispatch(0, null, source.value.find(name).?);
        for (0..reaction.duration) |age| {
            try runtime.stepActor(0);
            for (0..children.len) |i| if (children[i] != null) try runtime.stepActor(@intCast(i + 1));
            try std.testing.expectEqualDeep(actors[0].position_q12, battle.spell_scene.unitePosition(reaction, origin, home, @intCast(age)));
            const sample = battle.spell_scene.uniteReactionAt(reaction, pose, @intCast(age)).?;
            if (actors[0].animation != sample.animation) std.debug.print("family variant {d} age {d}: actor animation {d}, sample {d}\n", .{ variant, age, actors[0].animation, sample.animation });
            try std.testing.expectEqual(@as(u8, @intCast(actors[0].animation)), sample.animation);
            const expected: ?u16 = if (actors[0].animation == 0) null else switch (actors[0].palette) {
                .resource => pose.entry,
                .shared => |row| if (row == 0) pose.white_entry else return error.UnexpectedPalette,
            };
            try std.testing.expectEqual(expected, sample.entry);
            const signal = for (reaction.signals) |event| {
                if (age >= event.at and event.set) break event.bits;
            } else @as(u16, 0);
            try std.testing.expectEqual(signal, actors[0].signals);
        }
    }
}

test "Pirate recipient initial jump wait matches the actor interpreter" {
    const battle = @import("battle");
    const source = try vm.load(a, @embedFile("fixtures/pirate_recipient_program.json"));
    defer source.deinit();
    const library = try physicalFixture();
    defer library.deinit();
    const effects = try battle.spell_scene.load(a, @embedFile("fixtures/spell_scene_library.json"));
    defer effects.deinit();
    const reaction = for (effects.value.unite_reactions) |value| {
        if (value.record == 4 and value.variant == 0) break value;
    } else return error.MissingPirateReaction;
    const pose = battle.spell_scene.HurtPose{ .id = "target", .entry = 10, .white_entry = 11 };
    const home = [3]i32{ 200 * 4096 + 137, 40 * 4096 - 19, -30 * 4096 + 73 };
    const origin = [3]i32{ 180 * 4096 + 29, 35 * 4096 + 13, -20 * 4096 - 7 };
    var actors = [_]host.Actor{try host.Actor.init(resource, home)};
    actors[0].position_q12 = origin;
    var children: [19]?host.Actor = @splat(null);
    var observer = Observer{};
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = source.value, .resources = library.value.animations }, .external = .{ .context = &observer, .command = Observer.command } };
    try runtime.dispatch(0, null, source.value.find("pirate/recipient").?);
    for (0..reaction.duration) |age| {
        try runtime.stepActor(0);
        for (0..children.len) |i| if (children[i] != null) try runtime.stepActor(@intCast(i + 1));
        try std.testing.expectEqualDeep(actors[0].position_q12, battle.spell_scene.unitePosition(reaction, origin, home, @intCast(age)));
        const sample = battle.spell_scene.uniteReactionAt(reaction, pose, @intCast(age)).?;
        try std.testing.expectEqual(@as(u8, @intCast(actors[0].animation)), sample.animation);
        try std.testing.expectEqualDeep([2]i16{ actors[0].screen_offset[0], actors[0].screen_offset[1] }, sample.offset);
    }
    try std.testing.expectEqualDeep(home, actors[0].position_q12);
}
