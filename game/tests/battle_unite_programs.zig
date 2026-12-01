const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;

test "Martial arts reaction sounds reach battle queue once in source order" {
    const content = try battle.load(allocator, @embedFile("fixtures/journey_battle.json"));
    defer content.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const library = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer library.deinit();
    const Fixture = struct { programs: []const battle.spell_scene.UniteReaction };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/martial_recipients.json"), .{ .ignore_unknown_fields = true });
    defer fixture.deinit();
    var packet = library.value;
    packet.unite_reactions = fixture.value.programs;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/49";
    try packet.validate(4096, 4096);
    var invalid = packet;
    var reactions = [_]battle.spell_scene.UniteReaction{packet.unite_reactions[0]};
    var sounds = [_]@TypeOf(reactions[0].sounds[0]){ reactions[0].sounds[0], reactions[0].sounds[1] };
    reactions[0].sounds = &sounds;
    invalid.unite_reactions = &reactions;
    sounds[0].at = reactions[0].duration;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
    sounds[0].at = 2;
    sounds[1].at = 1;
    try std.testing.expectError(error.InvalidSpellScenes, invalid.validate(4096, 4096));
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, items.value, &members, 17);
    try state.attachSpellScenes(&packet);
    const target = state.partyCount();
    state.unite_reactions[target] = .{ .record = 29, .variant = 1, .started_at = 100, .origin_q12 = @splat(0), .home_q12 = @splat(0) };
    var next: usize = 0;
    for (0..231) |age| {
        state.camera_ticks = @intCast(100 + age);
        state.unite_vm.sound_count = 0;
        state.advanceUniteReactionEvents();
        const count = state.unite_vm.sound_count;
        state.advanceUniteReactionEvents();
        try std.testing.expectEqual(count, state.unite_vm.sound_count);
        for (state.unite_vm.sounds[0..count]) |sound| {
            const expected = packet.unite_reactions[0].sounds[next];
            try std.testing.expectEqual(age, expected.at);
            try std.testing.expectEqual(expected.id, sound.id);
            try std.testing.expectEqual(target, sound.actor);
            next += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 17), next);
    state.unite_reactions[target].?.sound_cursor = 0;
    state.camera_ticks = 100 + packet.unite_reactions[0].sounds[0].at;
    state.enemy_hp[0] = 0;
    state.advanceUniteReactionEvents();
    try std.testing.expect(state.unite_reactions[target] == null);
    try std.testing.expectEqual(@as(usize, 0), state.unite_vm.takeSounds().len);
}

test "Martial arts controller drives source actors through target queue and delayed finish" {
    const controller = battle.unite_martial;
    const Fixture = struct { programs: battle.actor_program.Packet, animations: battle.actor_host.Resources, bindings: [3]controller.Binding };
    const parsed = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/martial_actors.json"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const timing = try std.json.parseFromSlice(battle.unite_queue.Timing, allocator, @embedFile("fixtures/martial_queue_timing.json"), .{});
    defer timing.deinit();
    const Observer = struct {
        fn command(_: *anyopaque, _: u16, request: battle.actor_program.Command, _: bool) !bool {
            return switch (request) {
                .sound, .recovery => true,
                else => error.UnexpectedActorCommand,
            };
        }
        fn previous(_: *anyopaque, _: u16) !battle.presentation.ScreenPoint {
            return .{ .x = 0, .y = 0, .depth = 1024 };
        }
    };
    for ([_][6]bool{ @splat(true), .{ false, true, false, false, true, false }, @splat(false) }) |pending| {
        var actors: [9]battle.actor_host.Actor = undefined;
        for (0..3) |i| actors[i] = try battle.actor_host.Actor.init(parsed.value.animations.find(parsed.value.bindings[i].id).?, .{ 0, @as(i32, @intCast(i)) * 50 * 4096, 0 });
        for (3..9) |i| actors[i] = battle.actor_host.Actor.anchor(.{ 120 * 4096, @as(i32, @intCast(i)) * 20 * 4096, 0 }, .{ 120 * 4096, 0, 0 }, .{ 0, 0 });
        var children: [10]?battle.actor_host.Actor = @splat(null);
        var observer: u8 = 0;
        var camera = try @import("battle_camera").ActorController.init(@import("battle_camera").settled_pan);
        var runtime = battle.actor_host.Runtime{ .actors = &actors, .auxiliary = &children, .camera_controller = &camera, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previous } };
        var playback = try controller.State.init(&runtime, parsed.value.bindings, .{ 0, 1, 2 }, .{ 3, 4, 5, 6, 7, 8 }, pending, timing.value);
        try std.testing.expectError(error.InvalidActorBinding, controller.State.init(&runtime, parsed.value.bindings, .{ 0, 0, 2 }, .{ 3, 4, 5, 6, 7, 8 }, pending, timing.value));
        try std.testing.expectError(error.InvalidActorBinding, controller.State.init(&runtime, parsed.value.bindings, .{ 0, 1, 2 }, .{ 3, 3, 5, 6, 7, 8 }, pending, timing.value));
        try std.testing.expectError(error.InvalidActorBinding, controller.State.init(&runtime, parsed.value.bindings, .{ 0, 1, 2 }, @splat(null), @splat(true), timing.value));
        try std.testing.expectError(error.InvalidActorPlayback, playback.advance(&runtime));
        try playback.start(&runtime);
        try std.testing.expectError(error.ActorAlreadyOwned, playback.start(&runtime));
        var claimed: [6]bool = @splat(false);
        var reacted: [6]bool = @splat(false);
        var next_target: usize = 0;
        var stages: u3 = 0;
        for (0..1500) |_| {
            runtime.beginUpdate();
            const age = playback.queue.finish_age;
            const events = try playback.advance(&runtime);
            for (events.claims) |maybe| if (maybe) |target| {
                while (!pending[next_target]) next_target += 1;
                try std.testing.expectEqual(next_target, target);
                next_target += 1;
                try std.testing.expect(!claimed[target]);
                claimed[target] = true;
            };
            for (events.reactions) |maybe| if (maybe) |target| {
                try std.testing.expect(claimed[target] and !reacted[target]);
                reacted[target] = true;
            };
            if (events.recipient_return) {
                try std.testing.expectEqual(@as(u16, 80), age);
                stages |= 1;
            }
            if (events.damage) {
                try std.testing.expectEqual(@as(u16, 140), age);
                stages |= 2;
            }
            if (events.cleanup) {
                try std.testing.expectEqual(@as(u16, 200), age);
                stages |= 4;
                break;
            }
            for (0..3) |actor| try runtime.stepActor(@intCast(actor));
        }
        try std.testing.expectEqualDeep(pending, claimed);
        try std.testing.expectEqualDeep(pending, reacted);
        try std.testing.expectEqual(@as(u3, 7), stages);
        try std.testing.expect(playback.queue.finished);
    }
}

test "Martial arts shared strike runs against all three member resources" {
    const Binding = struct { id: []const u8, setup: []const u8, strike: []const u8, @"return": []const u8 };
    const Fixture = struct { programs: battle.actor_program.Packet, animations: battle.actor_host.Resources, bindings: []const Binding };
    const parsed = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/martial_actors.json"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try parsed.value.programs.validate();
    try parsed.value.animations.validate();
    const Observer = struct {
        sounds: usize = 0,
        fn command(raw: *anyopaque, _: u16, request: battle.actor_program.Command, _: bool) !bool {
            const self: *@This() = @ptrCast(@alignCast(raw));
            if (request != .sound) return error.UnexpectedActorCommand;
            self.sounds += 1;
            return true;
        }
        fn previous(_: *anyopaque, _: u16) !battle.presentation.ScreenPoint {
            return .{ .x = 0, .y = 0, .depth = 1024 };
        }
    };
    for (parsed.value.bindings) |binding| {
        var actors = [_]battle.actor_host.Actor{
            try battle.actor_host.Actor.init(parsed.value.animations.find(binding.id).?, .{ 0, 0, 0 }),
            battle.actor_host.Actor.anchor(.{ 120 * 4096, 0, 0 }, .{ 120 * 4096, 0, 0 }, .{ 0, 0 }),
        };
        var children: [8]?battle.actor_host.Actor = @splat(null);
        var observer = Observer{};
        var camera = try @import("battle_camera").ActorController.init(@import("battle_camera").settled_pan);
        var runtime = battle.actor_host.Runtime{ .actors = &actors, .auxiliary = &children, .camera_controller = &camera, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previous } };
        try runtime.dispatch(0, 1, parsed.value.programs.find(binding.strike).?);
        var saw_animation = false;
        for (0..500) |_| {
            runtime.beginUpdate();
            try runtime.stepActor(0);
            if (actors[0].animation == 16) saw_animation = true;
            if (actors[0].machine.?.halted) break;
        }
        try std.testing.expect(saw_animation and actors[0].machine.?.halted);
        try std.testing.expectEqual(@as(u16, 18), actors[0].signals & 18);
        try std.testing.expectEqual(@as(usize, 1), observer.sounds);
    }
}

test "Martial arts target claims precede reactions and finish clock follows return dispatch" {
    const queue = battle.unite_queue;
    const parsed = try std.json.parseFromSlice(queue.Timing, allocator, @embedFile("fixtures/martial_queue_timing.json"), .{});
    defer parsed.deinit();
    var state = try queue.State.init(parsed.value, .{ true, false, true, true, false, true });
    var events = state.advance(.{ 16, 16, 16 });
    try std.testing.expectEqualDeep([3]?u8{ 0, 2, 3 }, events.claims);
    try std.testing.expectEqualDeep([3]u16{ 16, 16, 16 }, events.consumed);
    events = state.advance(.{ 2, 2, 2 });
    try std.testing.expectEqualDeep([3]?u8{ 0, 2, 3 }, events.reactions);
    try std.testing.expect(!events.damage and state.finish_age == 0);
    events = state.advance(.{ 0, 18, 0 });
    try std.testing.expectEqual(@as(?u8, 5), events.claims[1]);
    try std.testing.expectEqual(@as(?u8, 5), events.reactions[1]);
    events = state.advance(.{ 16, 0, 16 });
    try std.testing.expectEqual(@as(u3, 5), events.returns);
    for (0..50) |_| _ = state.advance(.{ 0, 0, 0 });
    try std.testing.expectEqual(@as(u16, 0), state.finish_age);
    events = state.advance(.{ 0, 16, 0 });
    try std.testing.expectEqual(@as(u3, 2), events.returns);
    try std.testing.expectEqual(@as(u16, 1), state.finish_age);
    for (1..201) |age| {
        events = state.advance(.{ 0, 0, 0 });
        try std.testing.expectEqual(age == 80, events.recipient_return);
        try std.testing.expectEqual(age == 140, events.damage);
        try std.testing.expectEqual(age == 200, events.cleanup);
    }
    try std.testing.expectEqualDeep(queue.Events{}, state.advance(.{ 18, 18, 18 }));
    try std.testing.expectError(error.InvalidUniteQueueTiming, queue.State.init(.{ .recipient_return = 140, .damage = 80, .cleanup = 200 }, @splat(false)));
    state = try queue.State.init(parsed.value, @splat(false));
    events = state.advance(.{ 16, 16, 16 });
    try std.testing.expectEqual(@as(u3, 7), events.returns);
    try std.testing.expectEqualDeep([3]?u8{ null, null, null }, events.claims);
}

test "Martial arts recipient launch and return retain source fixed point motion" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const Fixture = struct { programs: []const battle.spell_scene.UniteReaction };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/martial_recipients.json"), .{ .ignore_unknown_fields = true });
    defer fixture.deinit();
    var packet = parsed.value;
    packet.unite_reactions = fixture.value.programs;
    packet.schema = "suikoden-spell-scenes/49";
    try packet.validate(4096, 4096);
    const first = packet.unite_reactions[0];
    const second = packet.unite_reactions[1];
    const home = [3]i32{ 120 * 4096 + 137, -20 * 4096 + 197, 0 };
    var expected = home;
    const acceleration = @divTrunc(-400 * 4096 - @as(i64, -32768) * 60, 60 * 59 / 2);
    var velocity: i64 = -32768;
    for (0..261) |age| {
        if (age >= 170 and age < 230) {
            expected[2] += @intCast(velocity);
            velocity += acceleration;
            if (age == 229) expected[2] = -400 * 4096;
        }
        try std.testing.expectEqualDeep(expected, battle.spell_scene.unitePosition(first, home, home, @intCast(age)));
    }
    const origin = expected;
    const starts = [_]u32{ 0, 60, 90 };
    const durations = [_]i64{ 60, 30, 15 };
    const velocities = [_]i64{ 0, -32768, -16384 };
    var stage: usize = 0;
    var acceleration_return: i64 = 0;
    velocity = 0;
    for (0..107) |age| {
        if (stage < 3 and age == starts[stage]) {
            velocity = velocities[stage];
            acceleration_return = @divTrunc(-@as(i64, expected[2]) - velocity * durations[stage], @divTrunc(durations[stage] * (durations[stage] - 1), 2));
        }
        if (stage < 3) {
            expected[2] += @intCast(velocity);
            velocity += acceleration_return;
            if (age + 1 == starts[stage] + @as(u32, @intCast(durations[stage]))) {
                expected = home;
                stage += 1;
            }
        }
        try std.testing.expectEqualDeep(expected, battle.spell_scene.unitePosition(second, origin, home, @intCast(age)));
    }
    const pose = packet.hurt_poses[0];
    try std.testing.expect(first.retain_lock and second.locks_target and !second.retain_lock);
    try std.testing.expect(battle.spell_scene.uniteReactionAt(first, pose, 260) != null);
    try std.testing.expectEqual(@as(u8, 1), battle.spell_scene.uniteReactionAt(second, pose, 0).?.animation);
    try std.testing.expect(battle.spell_scene.uniteReactionAt(second, pose, 106) == null);
    var reactions = [_]battle.spell_scene.UniteReaction{first};
    var motions = [_]battle.spell_scene.UniteMotion{first.motions[0]};
    reactions[0].motions = &motions;
    packet.unite_reactions = &reactions;
    motions[0].offset_q12[2] = -32768 * 4096 - 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
}

test "Warriors source scene and recipient use the shared players" {
    const Fixture = struct { scene: battle.spell_scene.Spell, reaction: battle.spell_scene.UniteReaction };
    const fixture = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/unite_warriors_scene.json"), .{});
    defer fixture.deinit();
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    const scenes = [_]battle.spell_scene.Spell{fixture.value.scene};
    const reactions = [_]battle.spell_scene.UniteReaction{fixture.value.reaction};
    packet.unite_scenes = &scenes;
    packet.unite_reactions = &reactions;
    try packet.validate(4096, 4096);
    var draws = battle.systems.Draws{ .values = &.{} };
    var instance = try battle.spell_scene.Instance.beginUnite(&packet, 0, @import("battle_camera").settled_pan, &draws);
    instance.caster = .{ 40, 20, -60 };
    instance.target = .{ -120, -20, 0 };
    for ([_]struct { update: u16, commands: usize }{
        .{ .update = 0, .commands = 0 },   .{ .update = 1, .commands = 8 },
        .{ .update = 80, .commands = 8 },  .{ .update = 81, .commands = 9 },
        .{ .update = 95, .commands = 9 },  .{ .update = 96, .commands = 1 },
        .{ .update = 109, .commands = 1 }, .{ .update = 110, .commands = 0 },
    }) |boundary| {
        try instance.advance(&packet, boundary.update, &draws);
        try std.testing.expectEqual(boundary.commands, battle.spell_scene.frameAt(&packet, &instance, boundary.update).count);
    }
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    const reaction = fixture.value.reaction;
    const pose = for (packet.hurt_poses) |value| {
        if (std.mem.eql(u8, value.id, "bonbon")) break value;
    } else unreachable;
    try std.testing.expectEqualDeep([3]u8{ 255, 64, 64 }, battle.spell_scene.uniteReactionAt(reaction, pose, 2).?.color);
    try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, battle.spell_scene.uniteReactionAt(reaction, pose, 51).?.color);
    try std.testing.expect(battle.spell_scene.uniteReactionAt(reaction, pose, 53) == null);
    const origin = [3]i32{ 120 * 4096 + 137, -33 * 4096 + 197, 0 };
    const home = [3]i32{ 128 * 4096, -20 * 4096, 0 };
    try std.testing.expectEqualDeep([3]i32{ origin[0] - 6144, origin[1], 0 }, battle.spell_scene.unitePosition(reaction, origin, home, 2));
    try std.testing.expectEqualDeep(home, battle.spell_scene.unitePosition(reaction, origin, home, 52));
}

test "Beauty shared scene seeds thirty hearts with one hundred fifty draws and retires its fade" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = parsed.value;
    const index = packet.uniteIndexOf("beauty").?;
    var values: [4096]u15 = undefined;
    var seed: u32 = 17;
    for (&values) |*value| {
        seed = seed *% 1103515245 +% 12345;
        value.* = @intCast((seed >> 16) & 32767);
    }
    var draws = battle.systems.Draws{ .values = &values };
    var instance = try battle.spell_scene.Instance.beginUnite(&packet, index, @import("battle_camera").settled_pan, &draws);
    try std.testing.expect(instance.unite_scene);
    try std.testing.expectEqual(@as(usize, 150), draws.cursor);
    try std.testing.expectEqual(@as(usize, 0), battle.spell_scene.frameAt(&packet, &instance, 0).count);
    for (instance.particles[0..30], 0..) |particle, i| {
        try std.testing.expect(particle.active);
        try std.testing.expectEqual(@as(u16, values[5 * i] % 32), particle.age);
        try std.testing.expectEqual(@as(u16, values[5 * i + 1] % 64), particle.phase);
        try std.testing.expectEqual(particle.head[2], particle.base_z);
    }
    var prior: usize = 150;
    for (1..226) |update| {
        try instance.advance(&packet, @intCast(update), &draws);
        if (update <= 65) try std.testing.expectEqual(@as(usize, 150), draws.cursor);
        if (update > 192) try std.testing.expectEqual(prior, draws.cursor);
        const frame = battle.spell_scene.frameAt(&packet, &instance, @intCast(update));
        if (update < 224) try std.testing.expect(frame.count >= 128) else try std.testing.expectEqual(@as(usize, 0), frame.count);
        prior = draws.cursor;
    }
    try std.testing.expect(draws.cursor > 150);
    for (instance.particles[0..30]) |particle| try std.testing.expect(!particle.active);
}

test "Beauty shared scene matches independent particle camera and packet witnesses" {
    const Particle = struct { age: u16, phase: u16, base_z: i32, active: bool, head: [3]i32, spawn_scale: [3]i32 };
    const Command = struct { index: usize, texture: ?u16, vertices: [4][2]f32, depth: i32, tint: [3]u8, blend: battle.spell_scene.Blend };
    const Case = struct { seed: u32, update: u16, draw_count: usize, camera: [12]i32, count: usize, particles: []const Particle, commands: []const Command };
    const Fixture = struct { schema: []const u8, scope: []const u8, cases: []const Case };
    const vectors = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/unite_beauty_vfx_vectors.json"), .{});
    defer vectors.deinit();
    try std.testing.expectEqualStrings("suikoden-beauty-vfx-vectors/1", vectors.value.schema);
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    const packet = &parsed.value;
    var instance: ?battle.spell_scene.Instance = null;
    var draws = battle.systems.Draws{};
    for (vectors.value.cases) |case| {
        if (case.update == 0) {
            draws = .{ .bios_state = case.seed };
            instance = try battle.spell_scene.Instance.beginUnite(packet, packet.uniteIndexOf("beauty").?, battle.drops.initial_camera, &draws);
        }
        try instance.?.advance(packet, case.update, &draws);
        try std.testing.expectEqual(case.draw_count, draws.cursor);
        for (case.particles, instance.?.particles[0..30], 0..) |expected, actual, index| {
            errdefer std.debug.print("Beauty seed={d} update={d} particle={d}\n", .{ case.seed, case.update, index });
            inline for (@typeInfo(Particle).@"struct".field_names) |name| try std.testing.expectEqualDeep(@field(expected, name), @field(actual, name));
        }
        const block = battle.spell_scene.instanceCameraAt(instance.?.sceneProgram(packet), &instance.?, case.update);
        try std.testing.expectEqualDeep(case.camera, block.focus ++ block.angles ++ block.translation ++ block.scale);
        const frame = battle.spell_scene.frameAt(packet, &instance.?, case.update);
        try std.testing.expectEqual(case.count, frame.count);
        for (case.commands) |expected| {
            errdefer std.debug.print("Beauty seed={d} update={d} command={d}\n", .{ case.seed, case.update, expected.index });
            const actual = frame.commands[expected.index];
            try std.testing.expectEqual(expected.texture, actual.texture);
            try std.testing.expectEqual(expected.depth, actual.depth);
            try std.testing.expectEqualDeep(expected.tint, actual.tint);
            try std.testing.expectEqual(expected.blend, actual.blend);
            for (expected.vertices, actual.vertices) |xy, vertex| {
                try std.testing.expectApproxEqAbs(xy[0], vertex.x, 0.01);
                try std.testing.expectApproxEqAbs(xy[1], vertex.y, 0.01);
            }
        }
    }
}

test "Beat em up source actors follow callback order and keep the child after controller cleanup" {
    const beat = battle.unite_beat;
    const Expected = struct { first_reaction: u16, transition: u16, child: u16, damage: u16, cleanup: u16, child_hidden: u16, child_retired: u16, pahn_complete: u16 };
    const Fixture = struct { programs: battle.actor_program.Packet, animations: battle.actor_host.Resources, members: [2]beat.Binding, child: battle.actor_program.Child, expected: Expected };
    const parsed = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/beat_actors.json"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    try parsed.value.programs.validate();
    try parsed.value.animations.validate();
    const Observer = struct {
        age: u16 = 0,
        recovery_at: ?u16 = null,
        fn command(raw: *anyopaque, _: u16, command_: battle.actor_program.Command, _: bool) !bool {
            const self: *@This() = @ptrCast(@alignCast(raw));
            switch (command_) {
                .sound => {},
                .recovery => {
                    if (self.recovery_at != null) return error.DuplicateRecovery;
                    self.recovery_at = self.age + 1;
                },
                else => return error.UnexpectedActorCommand,
            }
            return true;
        }
        fn previous(_: *anyopaque, _: u16) !battle.presentation.ScreenPoint {
            return .{ .x = 17, .y = 29, .depth = 1024 };
        }
    };
    for ([_][2]u16{ .{ 0, 1 }, .{ 1, 0 } }) |members| {
        var actors: [3]battle.actor_host.Actor = undefined;
        for (members, parsed.value.members, 0..) |actor, binding, i| actors[actor] = try battle.actor_host.Actor.init(parsed.value.animations.find(binding.id).?, .{ 0, @as(i32, @intCast(i)) * 40 * 4096, 0 });
        actors[2] = battle.actor_host.Actor.anchor(.{ 120 * 4096, 25 * 4096, 0 }, .{ 120 * 4096, 25 * 4096, 0 }, .{ 7, -11 });
        var children: [4]?battle.actor_host.Actor = @splat(null);
        var observer = Observer{};
        var runtime = battle.actor_host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previous } };
        try std.testing.expectError(error.InvalidActorBinding, beat.State.init(&runtime, parsed.value.members, .{ members[0], members[0] }, 2, parsed.value.child));
        try std.testing.expectError(error.InvalidActorBinding, beat.State.init(&runtime, parsed.value.members, members, members[0], parsed.value.child));
        var invalid_child = parsed.value.child;
        invalid_child.resource = parsed.value.members[0].id;
        try std.testing.expectError(error.InvalidActorBinding, beat.State.init(&runtime, parsed.value.members, members, 2, invalid_child));
        var state = try beat.State.init(&runtime, parsed.value.members, members, 2, parsed.value.child);
        try std.testing.expectError(error.InvalidActorPlayback, state.advance(&runtime));
        try state.start(&runtime);
        try std.testing.expectError(error.ActorAlreadyOwned, state.start(&runtime));
        var events_seen: u5 = 0;
        var child_age: ?u16 = null;
        var child_retired: ?u16 = null;
        for (0..450) |age| {
            observer.age = @intCast(age);
            const parent_position = actors[members[1]].position_q12;
            runtime.beginUpdate();
            if (age == parsed.value.expected.child) {
                for (&children) |*slot| slot.* = battle.actor_host.Actor.anchor(.{ 0, 0, 0 }, .{ 0, 0, 0 }, null);
                const before = state;
                const signals = actors[members[0]].signals;
                try std.testing.expectError(error.ActorPoolExhausted, state.advance(&runtime));
                try std.testing.expectEqualDeep(before, state);
                try std.testing.expectEqual(signals, actors[members[0]].signals);
                try std.testing.expectEqual(@as(i16, 1), actors[members[1]].shared_value);
                children = @splat(null);
            }
            const events = try state.advance(&runtime);
            if (events.first_reaction) {
                try std.testing.expectEqual(parsed.value.expected.first_reaction, age);
                events_seen |= 1;
            }
            if (events.transition) {
                try std.testing.expectEqual(parsed.value.expected.transition, age);
                events_seen |= 2;
            }
            if (events.child) {
                try std.testing.expectEqual(parsed.value.expected.child, age);
                try std.testing.expect(children[3] != null);
                const child = children[3].?;
                try std.testing.expectEqualDeep([3]i32{ parent_position[0] - 10 * 4096, parent_position[1], parent_position[2] - 20 * 4096 }, child.position_q12);
                try std.testing.expectEqualDeep(actors[2].position_q12, child.home_q12);
                try std.testing.expectEqualDeep([2]i32{ 7, -11 }, child.offset_destination);
                try std.testing.expectEqual(@as(?u16, members[1]), child.owner);
                try std.testing.expectEqual(@as(u16, 18), child.animation);
                try std.testing.expect(!child.has_draw_record);
                try std.testing.expectEqual(@as(i16, 99), actors[members[1]].shared_value);
                child_age = @intCast(age);
                events_seen |= 4;
            }
            if (events.damage) {
                try std.testing.expectEqual(parsed.value.expected.damage, age);
                events_seen |= 8;
            }
            if (events.cleanup) {
                try std.testing.expectEqual(parsed.value.expected.cleanup, age);
                try std.testing.expect(children[3] != null);
                try std.testing.expect(!actors[members[0]].machine.?.halted);
                events_seen |= 16;
            }
            for (0..3) |actor| try runtime.stepActor(@intCast(actor));
            for (0..children.len) |i| if (children[i] != null) try runtime.stepActor(@intCast(actors.len + i));
            if (age == parsed.value.expected.child_hidden) {
                try std.testing.expect(children[3] != null);
                try std.testing.expect(!children[3].?.visible);
            }
            if (child_age != null and child_retired == null and children[3] == null) child_retired = @intCast(age);
        }
        try std.testing.expectEqual(@as(u5, 31), events_seen);
        try std.testing.expectEqual(parsed.value.expected.child_retired, child_retired.?);
        try std.testing.expectEqual(parsed.value.expected.pahn_complete, observer.recovery_at.?);
        try std.testing.expect(state.finished and actors[members[0]].released and actors[members[1]].released);
        try std.testing.expect(actors[members[0]].machine.?.halted and actors[members[1]].machine.?.halted);
    }
}

test "Beat em up recipient prefix retains the target until the damage stage replaces it" {
    const Fixture = struct { programs: []const battle.spell_scene.UniteReaction };
    const parsed = try std.json.parseFromSlice(Fixture, allocator, @embedFile("fixtures/beat_recipients.json"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const library = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer library.deinit();
    var packet = library.value;
    packet.schema = "suikoden-spell-scenes/49";
    packet.unite_reactions = parsed.value.programs;
    try packet.validate(4096, 4096);
    const prefix = parsed.value.programs[0];
    const final = parsed.value.programs[1];
    const pose = packet.hurt_poses[0];
    try std.testing.expect(prefix.retain_lock and prefix.locks_target);
    try std.testing.expect(final.locks_target and !final.retain_lock);
    try std.testing.expectEqual(@as(u16, 261), prefix.duration);
    try std.testing.expectEqual(@as(usize, 17), prefix.sounds.len);
    for ([_]u32{ 260, 261, 267, 1000 }) |age| try std.testing.expect(battle.spell_scene.uniteReactionAt(prefix, pose, age) != null);
    try std.testing.expect(battle.spell_scene.uniteReactionAt(final, pose, 0) != null);
    try std.testing.expect(battle.spell_scene.uniteReactionAt(final, pose, 108) != null);
    try std.testing.expect(battle.spell_scene.uniteReactionAt(final, pose, 109) == null);
}

test "Beat target attachments preserve unsigned differences separately from byte impact offsets" {
    const parsed = try battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
    defer parsed.deinit();
    var packet = parsed.value;
    var pose = packet.hurt_poses[0];
    packet.hurt_poses = (&pose)[0..1];
    const wrapped = pose.impact_offset.?;
    var full: [2]i16 = undefined;
    for (wrapped, 0..) |value, axis| full[axis] = if (value == 0) 0 else @as(i16, value) + (if (value < 0) @as(i16, 256) else -256);
    pose.source_attachment = full;
    packet.schema = "suikoden-spell-scenes/50";
    try packet.validate(4096, 4096);
    packet.schema = "suikoden-spell-scenes/49";
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    packet.schema = "suikoden-spell-scenes/50";
    pose.source_attachment.?[0] = 256;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    pose.source_attachment = full;
    pose.source_attachment.?[0] += 1;
    try std.testing.expectError(error.InvalidSpellScenes, packet.validate(4096, 4096));
    pose.source_attachment = null;
    const bytes = try std.json.Stringify.valueAlloc(allocator, pose, .{});
    defer allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "source_attachment") == null);
}
