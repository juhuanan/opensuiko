const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const support = @import("battle_actor_fixtures.zig");
const frames = support.frames;
const resource = support.resource;

test "Ivy geometry agrees with independent root calibration and packet vertices" {
    const Witness = struct {
        roots: []const struct { input: u31, expected: u32 },
        bases: []const struct { delta: [2]i32, expected: ?[4]i32 },
        quads: []const struct {
            block: @import("battle_camera").Block,
            points: [13][3]i32,
            parts: []const struct { index: usize, anchor: [2]i16, extent: [2]u16, expected: ?host.ivy.Quad },
        },
    };
    const parsed = try @import("zon_load").parseFromSlice(Witness, a, @embedFile("fixtures/synthetic/ivy_geometry.zon"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    for (parsed.value.roots) |case| try std.testing.expectEqual(case.expected, host.ivy.rootQ12(case.input));
    for (parsed.value.bases) |case| try std.testing.expectEqualDeep(case.expected, host.ivy.segmentBasis(case.delta));
    for (parsed.value.quads) |case| for (case.parts) |part| try std.testing.expectEqualDeep(part.expected, host.ivy.quad(case.points, case.block, part.index, part.anchor, part.extent));
}

test "Ivy vine matches independent world curve and clock witnesses without moving its owner" {
    const Witness = struct { cases: []const struct {
        start: [3]i32,
        home: [3]i32,
        frames: []const struct { stage: i16, visible: bool, remaining: u8, end: [3]i32, points: [13][3]i32 },
    } };
    const fixture = try @import("zon_load").parseFromSlice(Witness, a, @embedFile("fixtures/synthetic/ivy_vine.zon"), .{ .ignore_unknown_fields = true });
    defer fixture.deinit();
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .self, .id = "ivy_vine" } } }, .{ .halt = {} } };
    for (fixture.value.cases) |case| {
        var actors = [_]host.Actor{ try host.Actor.init(resource, case.start), try host.Actor.init(resource, case.home) };
        actors[1].position_q12 = .{ 1, 2, 3 };
        actors[0].draw_angles = .{ 11, -12, 13 };
        actors[0].screen_offset = .{ -7, 9 };
        var runtime = host.Runtime{ .actors = &actors };
        try runtime.dispatch(0, 1, .{ .id = "vine", .instructions = &code });
        for (case.frames, 0..) |frame, index| {
            try runtime.stepActor(0);
            const vine = actors[0].ivy_vine.?;
            try std.testing.expectEqual(frame.stage, actors[0].shared_value);
            try std.testing.expectEqual(frame.visible, vine.visible);
            try std.testing.expectEqual(frame.remaining, vine.remaining);
            try std.testing.expectEqualDeep(frame.end, vine.points[2]);
            try std.testing.expectEqualDeep(frame.points, vine.samples());
            try std.testing.expectEqualDeep(case.start, actors[0].position_q12);
            if (index == 0) actors[1].home_q12 = .{ 101, 202, 303 };
        }
        const held = actors[0].ivy_vine.?.points;
        for ([_]i16{ 0, 3, 98 }) |stage| {
            actors[0].shared_value = stage;
            try runtime.stepActor(0);
            try std.testing.expectEqual(stage, actors[0].shared_value);
            try std.testing.expect(actors[0].ivy_vine.?.visible);
            try std.testing.expectEqualDeep(held, actors[0].ivy_vine.?.points);
        }
        actors[0].shared_value = 99;
        try runtime.stepActor(0);
        try std.testing.expectEqual(@as(i16, 100), actors[0].shared_value);
        try std.testing.expect(!actors[0].ivy_vine.?.visible);
        try runtime.stepActor(0);
        try std.testing.expect(actors[0].ivy_vine == null);
        try std.testing.expectEqualDeep([3]i16{ 11, -12, 13 }, actors[0].draw_angles);
        try std.testing.expectEqualDeep([2]i8{ -7, 9 }, actors[0].screen_offset);
    }
}

test "Ivy vine rejects missing targets and occupied effect channels" {
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .self, .id = "ivy_vine" } } }, .{ .halt = {} } };
    for (0..7) |case| {
        var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
        var runtime = host.Runtime{ .actors = &actors };
        switch (case) {
            1 => actors[0].projectile = .fixed,
            2 => actors[0].blue_trail_active = true,
            3 => actors[0].palette_cycle_active = true,
            4 => actors[0].reaction_callback = .spin,
            5 => actors[0].crow_dive = .{},
            6 => actors[0].ivy_vine = .{},
            else => {},
        }
        try std.testing.expectError(if (case == 0) error.MissingActorOwner else error.ActorEffectAlreadyActive, runtime.dispatch(0, if (case == 0) null else 1, .{ .id = "vine", .instructions = &code }));
        if (case != 6) try std.testing.expect(actors[0].ivy_vine == null);
    }
}

test "Ivy vine refuses an uninitialized phase and keeps the hide then free boundary" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
    var runtime = host.Runtime{ .actors = &actors };
    actors[0].owner = 1;
    actors[0].ivy_vine = .{};
    actors[0].shared_value = 1;
    try std.testing.expectError(error.MissingActorMotion, runtime.stepActor(0));
    actors[0].shared_value = 99;
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].ivy_vine != null);
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].ivy_vine == null);
}

test "Ivy clock support cannot admit an uncomposed live packet" {
    const packet = try battle_fixtures.loadUnitesActorsAlloc(a);
    defer packet.deinit();
    var bundle = packet.value;
    const programs = try a.alloc(vm.Program, bundle.programs.programs.len + 1);
    defer a.free(programs);
    @memcpy(programs[0..bundle.programs.programs.len], bundle.programs.programs);
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .self, .id = "ivy_vine" } } }, .{ .halt = {} } };
    programs[programs.len - 1] = .{ .id = "ivy/unqualified", .instructions = &code };
    bundle.programs.programs = programs;
    try std.testing.expectError(error.UnsupportedIvyComposition, bundle.validate());
}

test "Crow dive agrees with independent signed word source vectors and keeps its sampled target" {
    const Fixture = struct { cases: []const struct { start: [3]i32, target: [3]i32, positions: []const [3]i32 } };
    const fixture = try @import("zon_load").parseFromSlice(Fixture, a, @embedFile("fixtures/synthetic/crow_dive.zon"), .{ .ignore_unknown_fields = true });
    defer fixture.deinit();
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .self, .id = "crow_dive" } } }, .{ .halt = {} } };
    for (fixture.value.cases) |case| {
        var actors = [_]host.Actor{ try host.Actor.init(resource, case.start), try host.Actor.init(resource, case.target) };
        var runtime = host.Runtime{ .actors = &actors };
        actors[0].draw_angles = .{ 11, -12, 13 };
        actors[0].screen_offset = .{ -7, 9 };
        actors[0].velocity_q12 = .{ 17, -19, 23 };
        try runtime.dispatch(0, 1, .{ .id = "dive", .instructions = &code });
        try runtime.stepActor(0);
        try std.testing.expectEqualDeep(case.start, actors[0].position_q12);
        try std.testing.expectEqual(@as(i16, 1), actors[0].shared_value);
        actors[1].position_q12 = .{ 1, 2, 3 };
        for (case.positions, 0..) |point, age| {
            try runtime.stepActor(0);
            try std.testing.expectEqualDeep(point, actors[0].position_q12);
            try std.testing.expectEqual(@as(i16, if (age == 29) 99 else if (age >= 16) 2 else 1), actors[0].shared_value);
        }
        try std.testing.expect(actors[0].crow_dive != null);
        const last = actors[0].position_q12;
        try runtime.stepActor(0);
        try std.testing.expect(actors[0].crow_dive == null);
        try std.testing.expectEqualDeep(last, actors[0].position_q12);
        try std.testing.expectEqualDeep([3]i16{ 11, -12, 13 }, actors[0].draw_angles);
        try std.testing.expectEqualDeep([2]i8{ -7, 9 }, actors[0].screen_offset);
        try std.testing.expectEqualDeep([3]i32{ 17, -19, 23 }, actors[0].velocity_q12);
    }
}

test "Crow dive rejects missing targets and occupied callback channels" {
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .self, .id = "crow_dive" } } }, .{ .halt = {} } };
    for (0..6) |case| {
        var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
        var runtime = host.Runtime{ .actors = &actors };
        switch (case) {
            1 => actors[0].projectile = .fixed,
            2 => actors[0].blue_trail_active = true,
            3 => actors[0].palette_cycle_active = true,
            4 => actors[0].reaction_callback = .spin,
            5 => actors[0].crow_dive = .{},
            else => {},
        }
        try std.testing.expectError(if (case == 0) error.MissingActorOwner else error.ActorEffectAlreadyActive, runtime.dispatch(0, if (case == 0) null else 1, .{ .id = "dive", .instructions = &code }));
        if (case != 5) try std.testing.expect(actors[0].crow_dive == null);
    }
}

test "Crow dive releases early at shared99 and refuses a missing initialized curve" {
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .self, .id = "crow_dive" } } }, .{ .halt = {} } };
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 1, 2, 3 }), try host.Actor.init(resource, .{ 4, 5, 6 }) };
    var runtime = host.Runtime{ .actors = &actors };
    try runtime.dispatch(0, 1, .{ .id = "dive", .instructions = &code });
    actors[0].shared_value = 1;
    try std.testing.expectError(error.MissingActorMotion, runtime.stepActor(0));
    actors[0].shared_value = 99;
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].crow_dive == null);
    try std.testing.expectEqualDeep([3]i32{ 1, 2, 3 }, actors[0].position_q12);
}

test "resumed motion preserves post-jump derivatives and the original destination" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 101, -202, 303 })};
    var runtime = host.Runtime{ .actors = &actors };
    const jump = [_]vm.Instruction{ .{ .command = .{ .motion = .{ .anchor = .self, .updates = 2, .offset = .{ 2, -1, 1 }, .velocity_q12 = .{ 4, -6, 8 } } } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "jump", .instructions = &jump });
    try runtime.stepActor(0);
    try runtime.stepActor(0);
    const destination = [3]i32{ 8293, -4298, 4096 };
    const velocity = [3]i32{ 16372, -8174, 7562 };
    const acceleration = [3]i32{ 8184, -4084, 3777 };
    try std.testing.expectEqualDeep(destination, actors[0].position_q12);
    try std.testing.expect(actors[0].movement == null);
    const restart = [_]vm.Instruction{ .{ .command = .{ .resume_motion = 10 } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "restart", .instructions = &restart });
    try std.testing.expectEqualDeep(velocity, actors[0].velocity_q12);
    try std.testing.expectEqualDeep(acceleration, actors[0].acceleration_q12);
    for (1..11) |update| {
        try runtime.stepActor(0);
        const k: i32 = @intCast(update);
        for (0..3) |axis| {
            const position = if (update == 10) destination[axis] else destination[axis] + k * velocity[axis] + @divTrunc(k * (k - 1), 2) * acceleration[axis];
            try std.testing.expectEqual(position, actors[0].position_q12[axis]);
            try std.testing.expectEqual(velocity[axis] + k * acceleration[axis], actors[0].velocity_q12[axis]);
        }
    }
    try std.testing.expect(actors[0].movement == null);
}

test "resumed motion stops without snapping and retains an active destination for later restarts" {
    for ([_]i16{ 0, -1, -32768 }) |stop| {
        var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
        var runtime = host.Runtime{ .actors = &actors };
        const move = [_]vm.Instruction{ .{ .command = .{ .motion = .{ .anchor = .self, .updates = 4, .offset = .{ 4, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .linear } } }, .{ .halt = {} } };
        try runtime.dispatch(0, null, .{ .id = "move", .instructions = &move });
        try runtime.stepActor(0);
        const pause = [_]vm.Instruction{ .{ .command = .{ .resume_motion = stop } }, .{ .halt = {} } };
        try runtime.dispatch(0, null, .{ .id = "pause", .instructions = &pause });
        try runtime.stepActor(0);
        try std.testing.expect(actors[0].movement == null);
        try std.testing.expectEqualDeep([3]i32{ 4096, 0, 0 }, actors[0].position_q12);
        try std.testing.expectEqualDeep([3]i32{ 4096, 0, 0 }, actors[0].velocity_q12);
        const restart = [_]vm.Instruction{ .{ .command = .{ .resume_motion = 1 } }, .{ .halt = {} } };
        try runtime.dispatch(0, null, .{ .id = "restart", .instructions = &restart });
        try runtime.stepActor(0);
        try std.testing.expectEqualDeep([3]i32{ 16384, 0, 0 }, actors[0].position_q12);
    }
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    const restart = [_]vm.Instruction{ .{ .command = .{ .resume_motion = 1 } }, .{ .halt = {} } };
    try std.testing.expectError(error.MissingActorMotion, runtime.dispatch(0, null, .{ .id = "missing", .instructions = &restart }));
    try std.testing.expect(actors[0].movement == null);
    try std.testing.expect(actors[0].retained_destination_q12 == null);
    const move = [_]vm.Instruction{ .{ .command = .{ .motion = .{ .anchor = .self, .updates = 4, .offset = .{ 4, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .linear } } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "move", .instructions = &move });
    try runtime.stepActor(0);
    const shorten = [_]vm.Instruction{ .{ .command = .{ .resume_motion = 2 } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "shorten", .instructions = &shorten });
    try runtime.stepActor(0);
    try std.testing.expectEqualDeep([3]i32{ 8192, 0, 0 }, actors[0].position_q12);
    try runtime.stepActor(0);
    try std.testing.expectEqualDeep([3]i32{ 16384, 0, 0 }, actors[0].position_q12);
    try std.testing.expectEqualDeep([3]i32{ 4096, 0, 0 }, actors[0].velocity_q12);
}

test "owner recipient spin wraps its draw angle and resets only at shared value two" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 17, -29, 41 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .owner, .id = "recipient_spin" } } }, .{ .halt = {} } };
    actors[0].draw_angles = .{ 123, -456, 32760 };
    actors[0].screen_offset = .{ -4, 7 };
    actors[1].draw_angles = .{ -1, 2, -3 };
    try runtime.dispatch(0, 1, .{ .id = "spin", .instructions = &code });
    for ([_]i16{ 0, -32768, -1, 3, 32767 }) |value| {
        actors[0].shared_value = value;
        try runtime.stepActor(0);
        try std.testing.expectEqualDeep([3]i16{ 123, -456, 32760 }, actors[0].draw_angles);
        try std.testing.expect(actors[0].reaction_callback == .spin);
    }
    actors[0].shared_value = 1;
    for (1..131) |update| {
        try runtime.stepActor(0);
        const expected: i16 = @bitCast(@as(u16, @truncate(32760 + @as(u32, @intCast(update)) * 256)));
        try std.testing.expectEqualDeep([3]i16{ 123, -456, expected }, actors[0].draw_angles);
        try std.testing.expectEqual(@as(i16, 1), actors[0].shared_value);
    }
    actors[0].shared_value = 2;
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].reaction_callback == null);
    try std.testing.expectEqualDeep([3]i16{ 123, -456, 0 }, actors[0].draw_angles);
    try std.testing.expectEqualDeep([3]i16{ -1, 2, -3 }, actors[1].draw_angles);
    try std.testing.expectEqualDeep([3]i32{ 17, -29, 41 }, actors[0].position_q12);
    try std.testing.expectEqualDeep([2]i8{ -4, 7 }, actors[0].screen_offset);
    actors[0].shared_value = 1;
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(i16, 0), actors[0].draw_angles[2]);
}

test "owner recipient spin rejects missing owner and occupied callback channels before activation" {
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .owner, .id = "recipient_spin" } } }, .{ .halt = {} } };
    for (0..7) |case| {
        var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
        var runtime = host.Runtime{ .actors = &actors };
        switch (case) {
            1 => actors[0].projectile = .aimed,
            2 => actors[0].blue_trail_active = true,
            3 => actors[0].palette_cycle_active = true,
            4 => actors[0].reaction_callback = .airborne,
            5 => actors[0].reaction_callback = .spin,
            6 => actors[0].crow_dive = .{},
            else => {},
        }
        const previous = actors[0].reaction_callback;
        try std.testing.expectError(if (case == 0) error.MissingActorOwner else error.ActorEffectAlreadyActive, runtime.dispatch(0, if (case == 0) null else 1, .{ .id = "spin", .instructions = &code }));
        try std.testing.expectEqual(previous, actors[0].reaction_callback);
    }
}
