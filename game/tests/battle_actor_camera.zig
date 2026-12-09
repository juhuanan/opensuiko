const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const camera = @import("battle_camera");
const support = @import("battle_actor_fixtures.zig");
const resource = support.resource;
const Observer = support.Observer;

test "actor camera commands share the existing Q12 controller and advance before the actor sweep" {
    var initial = camera.intro_wide;
    initial.focus = .{ 80, -3, 7 };
    var controller = try camera.ActorController.init(initial);
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ -128 * 4096 + 13, 40 * 4096 - 5, 12345 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
    actors[1].owner = 2;
    var runtime = host.Runtime{ .actors = &actors, .camera_controller = &controller };
    const code = [_]vm.Instruction{
        .{ .command = .{ .camera = .{ .channel = .focus, .anchor = .owner, .updates = 20, .value_q12 = .{ 1, -3, 0 } } } },
        .{ .command = .{ .camera = .{ .channel = .scale, .updates = 20, .value_q12 = @splat(3328 * 4096) } } },
        .{ .command = .{ .camera = .{ .channel = .angles, .updates = 20, .value_q12 = .{ -768 * 4096, 0, 640 * 4096 } } } },
        .{ .command = .{ .camera = .{ .channel = .translation, .updates = 20, .value_q12 = .{ 0, 0, 900 * 4096 } } } },
        .{ .command = .{ .effect = .{ .id = "aimed_projectile", .binding = .shared } } },
        .{ .halt = {} },
    };
    try runtime.dispatch(0, 1, .{ .id = "camera", .instructions = &code });
    try std.testing.expectEqualDeep(initial, controller.sample());
    try std.testing.expectEqual([3]i32{ -524274, 163832, 0 }, controller.target[0]);
    runtime.beginUpdate();
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 285083, -3482, 27239 }, controller.current[0]);
    for (1..20) |_| {
        runtime.beginUpdate();
        try runtime.stepActor(0);
    }
    try std.testing.expectEqual([3]i32{ -524260, 163832, 12 }, controller.current[0]);
    try std.testing.expectEqual(@as(i16, 639), actors[0].draw_angles[2]);
    runtime.beginUpdate();
    try runtime.stepActor(0);
    try std.testing.expectEqual(controller.target[0], controller.current[0]);
    try std.testing.expectEqual(@as(i16, 640), actors[0].draw_angles[2]);
    try std.testing.expectEqual([3]i32{ 0, 0, 900 }, controller.sample().translation);
    try std.testing.expectEqual([3]i32{ 3328, 3328, 3328 }, controller.sample().scale);
    actors[0].position_q12 = .{ 11 * 4096 + 3, -9 * 4096 - 2, 999 };
    const retarget = [_]vm.Instruction{ .{ .command = .{ .camera = .{ .channel = .focus, .anchor = .self, .updates = 3, .value_q12 = .{ -1, 2, 0 } } } }, .{ .halt = {} } };
    const before = controller.current;
    try runtime.dispatch(0, 1, .{ .id = "retarget", .instructions = &retarget });
    try std.testing.expectEqual(before, controller.current);
    try std.testing.expectEqual([3]i32{ 11 * 4096 + 2, -9 * 4096, 0 }, controller.target[0]);
}

test "overlapping actor camera requests replace only the claimed channel" {
    var initial = camera.intro_wide;
    initial.focus = @splat(0);
    initial.scale = @splat(1000);
    var controller = try camera.ActorController.init(initial);
    var actors = [_]host.Actor{
        try host.Actor.init(resource, @splat(0)),
        try host.Actor.init(resource, @splat(0)),
    };
    var runtime = host.Runtime{ .actors = &actors, .camera_controller = &controller };

    const first = [_]vm.Instruction{
        .{ .command = .{ .camera = .{ .channel = .focus, .updates = 4, .value_q12 = .{ 16000, 0, 0 } } } },
        .{ .command = .{ .camera = .{ .channel = .scale, .updates = 5, .value_q12 = @splat(1500 * 4096) } } },
        .{ .delay = 2 },
        .{ .halt = {} },
    };
    const second = [_]vm.Instruction{
        .{ .delay = 1 },
        .{ .command = .{ .camera = .{ .channel = .focus, .updates = 3, .value_q12 = .{ -8000, 0, 0 } } } },
        .{ .halt = {} },
    };
    try runtime.dispatch(0, null, .{ .id = "first-camera", .instructions = &first });
    try runtime.dispatch(1, null, .{ .id = "second-camera", .instructions = &second });

    const focus_after_update = [_]i32{ 4000, 0, -4000, -8000, -8000 };
    for (focus_after_update, 1..) |focus, update| {
        runtime.beginUpdate();
        try runtime.stepActor(0);
        try runtime.stepActor(1);
        try std.testing.expectEqual(focus, controller.current[0][0]);
        try std.testing.expectEqual([3]i32{ -8000, 0, 0 }, controller.target[0]);
        try std.testing.expectEqual(@as(u16, @intCast(4 -| update)), controller.remaining[0]);
        try std.testing.expectEqual(@as(u16, @intCast(5 - update)), controller.remaining[3]);
        const scale: i32 = @intCast((1000 + 100 * update) * 4096);
        try std.testing.expectEqual(@as([3]i32, @splat(scale)), controller.current[3]);
        if (update >= 2) try std.testing.expect(actors[0].machine.?.halted and actors[1].machine.?.halted);
    }
}

test "actor camera refuses missing controllers and invalid requests before camera mutation" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    var code = [_]vm.Instruction{ .{ .command = .{ .camera = .{ .channel = .focus, .updates = 20, .value_q12 = .{ 0, 0, 0 } } } }, .{ .halt = {} } };
    const program = vm.Program{ .id = "camera", .instructions = &code };
    try std.testing.expectError(error.MissingActorCamera, runtime.dispatch(0, null, program));
    var controller = try camera.ActorController.init(camera.intro_wide);
    runtime.camera_controller = &controller;
    const before = controller;
    for ([_]vm.Camera{
        .{ .channel = .focus, .updates = 0, .value_q12 = .{ 0, 0, 0 } },
        .{ .channel = .focus, .updates = 20, .value_q12 = .{ 32768, 0, 0 } },
        .{ .channel = .angles, .anchor = .self, .updates = 20, .value_q12 = .{ 0, 0, 0 } },
        .{ .channel = .focus, .anchor = .self, .updates = 20, .value_q12 = .{ 0, 0, 1 } },
    }) |request| {
        code[0] = .{ .command = .{ .camera = request } };
        try std.testing.expectError(error.InvalidActorCamera, runtime.dispatch(0, null, program));
        try std.testing.expectEqualDeep(before, controller);
    }
}

test "exported Fisherman and Wild Arrow camera requests retain their dispatch and remainder frames" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources };
    const parsed = try @import("zon_load").document.parse(Fixture, a, @embedFile("fixtures/unite_actor_vm.zon"), .{});
    defer parsed.deinit();
    for ([_]struct { member: []const u8, program: []const u8, at: usize }{ .{ .member = "tai_ho", .program = "tai_ho/unite_9", .at = 62 }, .{ .member = "kirkis", .program = "kirkis/unite_10", .at = 2 } }) |case| {
        var controller = try camera.ActorController.init(camera.intro_wide);
        var actors = [_]host.Actor{ try host.Actor.init(parsed.value.animations.find(case.member).?, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ -128 * 4096 + 13, 40 * 4096 - 5, 12345 }) };
        var observer = Observer{};
        var runtime = host.Runtime{ .actors = &actors, .camera_controller = &controller, .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previousScreen } };
        try runtime.dispatch(0, 1, parsed.value.programs.find(case.program).?);
        const initial = controller.current;
        for (1..case.at + 22) |update| {
            runtime.beginUpdate();
            try runtime.stepActor(0);
            if (update <= case.at) try std.testing.expectEqual(initial, controller.current);
            if (update == case.at) try std.testing.expectEqual(@as(u16, 20), controller.remaining[0]);
            if (update == case.at + 20) {
                try std.testing.expectEqual(@as(u16, 0), controller.remaining[0]);
                if (case.at == 62) {
                    try std.testing.expectEqual([3]i32{ -524260, 163820, 0 }, controller.current[0]);
                } else try std.testing.expectEqual(@as(i32, 639), controller.sample().angles[2]);
            }
            if (update == case.at + 21) try std.testing.expectEqual(controller.target, controller.current);
        }
        if (case.at == 62) {
            try std.testing.expectEqual([3]i32{ -524275, 163835, 0 }, controller.target[0]);
        } else {
            try std.testing.expectEqual([3]i32{ -768, 0, 640 }, controller.sample().angles);
            try std.testing.expectEqual([3]i32{ 3328, 3328, 3328 }, controller.sample().scale);
        }
    }
}
