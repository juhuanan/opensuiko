const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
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
    const effects = try battle_fixtures.loadSpellScenesAlloc(a);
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
    try battle_fixtures.expectInvalidSpellVariants(&packet, &reactions[index].palette_cycle.?, .{
        .{ .period = 0 },
        .{ .row = 2 },
    });
    reactions[index].palette_cycle.?.stop = reaction.duration + 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Beat Lepant Family and Pirate recipient tracks match their actor programs on every update" {
    const battle = @import("battle");
    const library = try physicalFixture();
    defer library.deinit();
    const effects = try battle_fixtures.loadSpellScenesAlloc(a);
    defer effects.deinit();
    const idle_frames = [_]host.Frame{ .{ .pose = 0, .updates = 3 }, .{ .pose = 1, .updates = 5 } };
    const actor_clips = [_]host.Clip{ .{ .id = 0, .advances = true, .loop = false, .frames = &idle_frames }, .{ .id = 1, .advances = false, .loop = false, .frames = frames[0..1] } };
    const idle_resource = host.Resource{ .id = "target", .pose_count = 2, .clips = &actor_clips };
    const idle_art = [_]battle.spell_scene.IdleFlashFrame{
        .{ .ticks = 3, .entries = .{ 21, 22, 23 }, .normal = 20 }, .{ .ticks = 5, .entries = .{ 31, 32, 33 }, .normal = 30 },
    };
    const idle_pose = battle.spell_scene.HurtPose{ .id = "target", .entry = 10, .flash_entries = .{ 11, 12, 13 }, .idle_flash = .{ .advances = true, .loop = false, .frames = &idle_art } };
    const impact_clips = [_]host.Clip{
        .{ .id = 0, .advances = true, .loop = false, .frames = frames[0..1] },
        .{ .id = 1, .advances = true, .loop = false, .frames = frames[0..1] },
        .{ .id = 2, .advances = true, .loop = false, .frames = frames[0..1] },
    };
    const resources = [_]host.Resource{.{ .id = "shared_impacts", .pose_count = 2, .clips = &impact_clips }};
    const home = [3]i32{ 200 * 4096 + 137, 40 * 4096 - 19, -30 * 4096 + 73 };
    const origin = [3]i32{ 180 * 4096 + 29, 35 * 4096 + 13, -20 * 4096 - 7 };
    const Recipient = enum(u8) { pirate = 4, beat = 27, family = 30 };
    const Case = struct { record: Recipient, programs: []const u8, names: []const []const u8, first_variant: u8 = 0 };
    const cases = [_]Case{
        .{ .record = .beat, .programs = @embedFile("fixtures/beat_em_up_recipient_program.json"), .names = &.{"beat_recipient"} },
        .{ .record = .family, .programs = @embedFile("fixtures/lepant_family_recipient_programs.json"), .names = &.{ "family/recipient1", "family/recipient2", "family/recipient3" }, .first_variant = 1 },
        .{ .record = .pirate, .programs = @embedFile("fixtures/pirate_recipient_program.json"), .names = &.{"pirate/recipient"} },
    };
    for (cases) |case| {
        const source = try vm.load(a, case.programs);
        defer source.deinit();
        for (case.names, case.first_variant..) |name, variant| {
            errdefer std.debug.print("recipient program {s}, variant {d}\n", .{ name, variant });
            const reaction = for (effects.value.unite_reactions) |value| {
                if (value.record == @backingInt(case.record) and value.variant == variant) break value;
            } else return error.MissingUniteReaction;
            const pose: battle.spell_scene.HurtPose = if (case.record == .beat) idle_pose else .{ .id = "target", .entry = 10, .white_entry = 11 };
            var actors = [_]host.Actor{try host.Actor.init(if (case.record == .beat) idle_resource else resource, home)};
            actors[0].position_q12 = origin;
            var children: [19]?host.Actor = @splat(null);
            var observer = Observer{};
            var runtime = host.Runtime{
                .actors = &actors,
                .auxiliary = &children,
                .library = .{ .programs = source.value, .resources = if (case.record == .family) .{ .schema = "suikoden-actor-animations/1", .resources = &resources } else library.value.animations },
                .external = .{ .context = &observer, .command = Observer.command },
            };
            try runtime.dispatch(0, null, source.value.find(name).?);
            for (0..reaction.duration) |age| {
                errdefer std.debug.print("reaction age {d}\n", .{age});
                try runtime.stepActor(0);
                for (0..children.len) |i| if (children[i] != null) try runtime.stepActor(@intCast(i + 1));
                const actor = &actors[0];
                try std.testing.expectEqualDeep(actor.position_q12, battle.spell_scene.unitePosition(reaction, origin, home, @intCast(age)));
                const sample = battle.spell_scene.uniteReactionAt(reaction, pose, @intCast(age)).?;
                try std.testing.expectEqual(@as(u8, @intCast(actor.animation)), sample.animation);
                if (case.record == .beat) {
                    const expected: ?u16 = switch (actor.palette) {
                        .resource => if (actor.animation == 1) pose.entry else idle_art[actor.frame].normal,
                        .shared => |row| if (actor.animation == 1) pose.flash_entries.?[row - 1] else idle_art[actor.frame].entries[row - 1],
                    };
                    try std.testing.expectEqual(expected, sample.entry);
                } else if (case.record == .family) {
                    const expected: ?u16 = if (actor.animation == 0) null else switch (actor.palette) {
                        .resource => pose.entry,
                        .shared => |row| if (row == 0) pose.white_entry else return error.UnexpectedPalette,
                    };
                    try std.testing.expectEqual(expected, sample.entry);
                    const signal = for (reaction.signals) |event| {
                        if (age >= event.at and event.set) break event.bits;
                    } else @as(u16, 0);
                    try std.testing.expectEqual(signal, actor.signals);
                } else {
                    try std.testing.expectEqualDeep([2]i16{ actor.screen_offset[0], actor.screen_offset[1] }, sample.offset);
                }
            }
            if (case.record != .family) try std.testing.expectEqualDeep(home, actors[0].position_q12);
            if (case.record == .beat) try std.testing.expectEqual(@as(usize, 1), observer.sounds);
        }
    }
}

test "idle flash recipient art requires a supported schema and nonempty frames" {
    const battle = @import("battle");
    const effects = try battle_fixtures.loadSpellScenesAlloc(a);
    defer effects.deinit();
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
