const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const support = @import("battle_actor_fixtures.zig");
const resource = support.resource;
const Observer = support.Observer;

test "actor host advances real animation before VM and movement after VM in the same update" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 10 * 4096, 20 * 4096, -30 * 4096 }) };
    const code = [_]vm.Instruction{
        .{ .command = .{ .animation = 1 } },                                                                                         .{ .wait = .{ .animation_done = {} } },
        .{ .command = .{ .motion = .{ .anchor = .owner, .updates = 3, .offset = .{ 2, 0, 0 }, .velocity_q12 = .{ 4096, 0, 0 } } } }, .{ .wait = .{ .movement_done = {} } },
        .{ .command = .{ .signal_set = .{ .target = .owner, .bits = 2 } } },                                                         .{ .halt = {} },
    };
    var runtime = host.Runtime{ .actors = &actors };
    try runtime.dispatch(0, 1, .{ .id = "dynamic", .instructions = &code });
    try std.testing.expectEqual(@as(u16, 0), actors[0].currentFrame().pose);
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].movement == null);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(u16, 1), actors[0].currentFrame().pose);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(i32, 4096), actors[0].position_q12[0]);
    try std.testing.expectEqual(@as(u16, 2), actors[0].movement.?.remaining);
    try runtime.stepActor(0);
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 12 * 4096, 20 * 4096, 0 }, actors[0].position_q12);
    try std.testing.expectEqual(@as(u16, 0), actors[1].signals);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(u16, 2), actors[1].signals);
    try std.testing.expect(actors[0].machine.?.halted);
}

test "actor host offsets interpolate with movement and immediate attachments use current owner pose" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
    actors[1].baseline_offset = .{ -10, 10 };
    const code = [_]vm.Instruction{
        .{ .command = .{ .motion = .{ .anchor = .home, .updates = 10, .offset = .{ 0, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 } } } },
        .{ .command = .{ .offsets = .{ .anchor = .owner, .value = .{ 0, 0 } } } },
        .{ .halt = {} },
    };
    var runtime = host.Runtime{ .actors = &actors };
    try runtime.dispatch(0, 1, .{ .id = "offset", .instructions = &code });
    try runtime.stepActor(0);
    try std.testing.expectEqual([2]i8{ -1, 1 }, actors[0].screen_offset);
    for (0..9) |_| try runtime.stepActor(0);
    try std.testing.expectEqual([2]i8{ -10, 10 }, actors[0].screen_offset);
    const attached = [_]vm.Instruction{ .{ .command = .{ .offsets = .{ .anchor = .owner, .value = .{ 0, 0 }, .from_sprite = true, .immediate = true } } }, .{ .halt = {} } };
    actors[1].animation = 1;
    actors[1].frame = 1;
    try runtime.dispatch(0, 1, .{ .id = "attachment", .instructions = &attached });
    try std.testing.expectEqual([2]i8{ -4, 3 }, actors[0].screen_offset);
    try std.testing.expectEqual([2]i32{ -4, 3 }, actors[0].offset_destination);
    const wrapped = [_]vm.Instruction{ .{ .command = .{ .offsets = .{ .anchor = .absolute, .value = .{ 130, -130 }, .immediate = true } } }, .{ .halt = {} } };
    try runtime.dispatch(0, 1, .{ .id = "wrapped", .instructions = &wrapped });
    try std.testing.expectEqual([2]i8{ -126, 126 }, actors[0].screen_offset);
    try std.testing.expectEqual([2]i32{ -126, 126 }, actors[0].offset_destination);
}

test "actor host refuses missing animations owners and external bindings" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    const animation = [_]vm.Instruction{ .{ .command = .{ .animation = 99 } }, .{ .halt = {} } };
    try std.testing.expectError(error.MissingActorAnimation, runtime.dispatch(0, null, .{ .id = "bad", .instructions = &animation }));
    const sound = [_]vm.Instruction{ .{ .command = .{ .sound = 1 } }, .{ .halt = {} } };
    try std.testing.expectError(error.UnsupportedActorCommand, runtime.dispatch(0, null, .{ .id = "audio", .instructions = &sound }));
    const owner = [_]vm.Instruction{ .{ .wait = .{ .signal_set = .{ .target = .owner, .bits = 2 } } }, .{ .halt = {} } };
    try std.testing.expectError(error.MissingActorOwner, runtime.dispatch(0, null, .{ .id = "owner", .instructions = &owner }));
    var invalid = resource;
    invalid.pose_count = 1;
    try std.testing.expectError(error.InvalidActorAnimations, invalid.validate());
}

test "exported Blacksmith programs execute in shared animation physics and signal host" {
    const parsed = try @import("battle_fixtures.zig").loadBundle("unite_actor_library.zon", a);
    defer parsed.deinit();
    const programs = parsed.value.programs;
    const resources = parsed.value.animations;
    for ([_]struct { id: []const u8, hit: u16, ready: u16, end: u16 }{ .{ .id = "maas", .hit = 73, .ready = 77, .end = 123 }, .{ .id = "moose", .hit = 73, .ready = 77, .end = 123 }, .{ .id = "meese", .hit = 73, .ready = 77, .end = 123 }, .{ .id = "mace", .hit = 74, .ready = 78, .end = 124 }, .{ .id = "mose", .hit = 72, .ready = 77, .end = 126 } }) |case| {
        const actor_resource = resources.find(case.id).?;
        var actors = [_]host.Actor{ try host.Actor.init(actor_resource, .{ 0, 0, 0 }), try host.Actor.init(actor_resource, .{ 200 * 4096, 40 * 4096, -30 * 4096 }) };
        actors[1].baseline_offset = .{ -10, 10 };
        var observer = Observer{};
        var runtime = host.Runtime{ .actors = &actors, .library = parsed.value.library(), .external = .{ .context = &observer, .command = Observer.command, .previous_screen_position = Observer.previousScreen } };
        const id = try std.fmt.allocPrint(a, "{s}/unite_9", .{case.id});
        defer a.free(id);
        try runtime.dispatch(0, 1, programs.find(id).?);
        var first_hit: u16 = 0;
        var first_ready: u16 = 0;
        var ending: u16 = 0;
        var returned = false;
        for (1..301) |step| {
            if (!returned and actors[0].signals & 4 != 0) {
                actors[0].signals &= ~@as(u16, 4);
                try runtime.dispatch(0, 1, programs.find("common/unite_return").?);
                returned = true;
            }
            try runtime.stepActor(0);
            if (step >= 14 and step <= 45) {
                if (step < 45) {
                    const trail = actors[0].blue_trail.?;
                    try std.testing.expectEqual(@as(u16, 4), trail.pose);
                    try std.testing.expectEqual(step >= 15 and step < 44, trail.visible);
                } else try std.testing.expect(actors[0].blue_trail == null and !actors[0].blue_trail_active);
            }
            if (step == 14) try std.testing.expectEqual([3]i32{ -8 * 4096, 0, -8 * 4096 }, actors[0].position_q12);
            if (step == 34) try std.testing.expectEqual([2]i8{ -1, 1 }, actors[0].screen_offset);
            if (first_hit == 0 and actors[0].signals & 2 != 0) first_hit = @intCast(step);
            if (first_ready == 0 and actors[0].signals & 4 != 0) first_ready = @intCast(step);
            if (actors[0].released) {
                ending = @intCast(step);
                break;
            }
        }
        try std.testing.expectEqual(case.hit, first_hit);
        try std.testing.expectEqual(case.ready, first_ready);
        try std.testing.expectEqual(case.end, ending);
        try std.testing.expectEqual(@as(usize, 2), observer.sounds);
        try std.testing.expectEqual(@as(usize, 0), observer.effects);
        try std.testing.expectEqual([3]i32{ 0, 0, 0 }, actors[0].position_q12);
        try std.testing.expectEqual([2]i8{ 0, 0 }, actors[0].screen_offset);
    }
}

test "actor host owner highlights and shared value entry yield preserve source semantics" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{
        .{ .command = .{ .highlight = .{ .target = .self, .bits = 2, .set = true } } },
        .{ .command = .{ .highlight = .{ .target = .owner, .bits = 4, .set = true } } },
        .{ .command = .{ .shared_value = 7 } },
        .{ .command = .{ .highlight = .{ .target = .owner, .bits = 4, .set = false } } },
        .{ .command = .{ .signal_set = .{ .target = .self, .bits = 2 } } },
        .{ .halt = {} },
    };
    try runtime.dispatch(0, 1, .{ .id = "synchronize", .instructions = &code });
    try std.testing.expectEqual(@as(u8, 2), actors[0].highlights);
    try std.testing.expectEqual(@as(u8, 4), actors[1].highlights);
    try std.testing.expectEqual(@as(i16, 7), actors[0].shared_value);
    try std.testing.expectEqual(@as(u16, 0), actors[0].signals);
    // A callback may change the mailbox before polling; resumption must not rewrite it.
    actors[0].shared_value = 9;
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(i16, 9), actors[0].shared_value);
    try std.testing.expectEqual(@as(u8, 2), actors[0].highlights);
    try std.testing.expectEqual(@as(u8, 0), actors[1].highlights);
    try std.testing.expectEqual(@as(u16, 2), actors[0].signals);
    try std.testing.expect(actors[0].machine.?.halted);
}

const Lifetime = struct {
    released: usize = 0,
    fn release(context: *anyopaque, id: u16) !void {
        _ = id;
        const self: *Lifetime = @ptrCast(@alignCast(context));
        self.released += 1;
    }
    fn reject(_: *anyopaque, _: u16, _: vm.Command, _: bool) !bool {
        return error.UnboundCommand;
    }
};

test "actor child slots retry once free dispatch immediately and release after teardown polling" {
    const child_code = [_]vm.Instruction{
        .{ .command = .{ .signal_set = .{ .target = .owner, .bits = 8 } } },
        .{ .command = .{ .motion = .{ .anchor = .home, .updates = 3, .offset = .{ 0, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .linear } } },
        .{ .wait = .{ .movement_done = {} } },
        .{ .command = .{ .teardown = {} } },
        .{ .halt = {} },
    };
    const parent_code = [_]vm.Instruction{
        .{ .command = .{ .child = .{ .program = "child", .resource = "actor", .animation = 1, .owner = .owner, .home = .parent_owner, .draw_record = true, .offset = .{ -2, 3, -4 } } } },
        .{ .halt = {} },
    };
    const library = host.Library{ .programs = .{ .schema = "suikoden-actor-programs/7", .programs = &.{ .{ .id = "parent", .instructions = &parent_code }, .{ .id = "child", .instructions = &child_code } } }, .resources = .{ .schema = "suikoden-actor-animations/1", .resources = &.{resource} } };
    try library.programs.validate();
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 10 * 4096, 20 * 4096, 30 * 4096 }), try host.Actor.init(resource, .{ 100 * 4096, 200 * 4096, 300 * 4096 }) };
    var pool = [_]?host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
    var lifetime = Lifetime{};
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &pool, .library = library, .external = .{ .context = &lifetime, .command = Lifetime.reject, .release_actor = Lifetime.release } };
    try runtime.dispatch(0, 1, library.programs.find("parent").?);
    try std.testing.expect(actors[0].machine.?.resuming_command);
    try std.testing.expectEqual(@as(u16, 0), actors[1].signals);
    pool[1] = null;
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].machine.?.halted);
    try std.testing.expectEqual(@as(u16, 8), actors[1].signals);
    try std.testing.expectEqual(@as(?u16, 1), pool[1].?.owner);
    try std.testing.expectEqual([3]i32{ 8 * 4096, 23 * 4096, 26 * 4096 }, pool[1].?.position_q12);
    try std.testing.expectEqual(actors[1].position_q12, pool[1].?.home_q12);
    try std.testing.expectEqual(@as(u16, 1), pool[1].?.animation);
    try std.testing.expect(pool[1].?.has_draw_record);
    for (0..3) |_| try runtime.stepActor(3);
    try std.testing.expectEqual(actors[1].position_q12, pool[1].?.position_q12);
    try runtime.stepActor(3);
    try std.testing.expect(!pool[1].?.visible);
    try std.testing.expectEqual(@as(usize, 0), lifetime.released);
    try runtime.stepActor(3);
    try std.testing.expect(pool[1] == null and pool[0] != null);
    try std.testing.expectEqual(@as(usize, 1), lifetime.released);
    try std.testing.expectError(error.InvalidActorBinding, runtime.stepActor(3));
    try runtime.dispatch(0, 1, library.programs.find("parent").?);
    try std.testing.expect(pool[1] != null);
}

test "actor linear motion uses XYZ anchors constant velocity and a single-update snap" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 10 * 4096, -20 * 4096, 30 * 4096 }) };
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{ .{ .command = .{ .motion = .{ .anchor = .owner, .updates = 3, .offset = .{ 2, -1, 3 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .linear } } }, .{ .wait = .{ .movement_done = {} } }, .{ .halt = {} } };
    try runtime.dispatch(0, 1, .{ .id = "linear", .instructions = &code });
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 4 * 4096, -7 * 4096, 11 * 4096 }, actors[0].position_q12);
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 8 * 4096, -14 * 4096, 22 * 4096 }, actors[0].position_q12);
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 12 * 4096, -21 * 4096, 33 * 4096 }, actors[0].position_q12);
    const snap = [_]vm.Instruction{ .{ .command = .{ .motion = .{ .anchor = .home, .updates = 1, .offset = .{ 0, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .snap } } }, .{ .halt = {} } };
    try runtime.dispatch(0, 1, .{ .id = "snap", .instructions = &snap });
    try std.testing.expectEqual([3]i32{ 0, 0, 0 }, actors[0].velocity_q12);
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 0, 0, 0 }, actors[0].position_q12);
}

test "actor zero-duration snap waits one movement update before continuing" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 100 * 4096, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{
        .{ .command = .{ .motion = .{ .anchor = .home, .updates = 1, .offset = .{ 0, 0, -400 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .snap } } },
        .{ .wait = .{ .movement_done = {} } },
        .{ .command = .{ .signal_set = .{ .target = .self, .bits = 2 } } },
        .{ .halt = {} },
    };
    try runtime.dispatch(0, null, .{ .id = "snap_wait", .instructions = &code });
    try std.testing.expectEqual(@as(u16, 0), actors[0].signals);
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 100 * 4096, 0, -400 * 4096 }, actors[0].position_q12);
    try std.testing.expectEqual(@as(u16, 0), actors[0].signals);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(u16, 2), actors[0].signals);
}

test "actor hidden and translucent states preserve script animation and movement updates" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{
        .{ .command = .{ .reset_draw = false } },
        .{ .command = .{ .translucent = true } },
        .{ .command = .{ .visible = false } },
        .{ .command = .{ .animation = 1 } },
        .{ .command = .{ .motion = .{ .anchor = .absolute, .updates = 2, .offset = .{ 2, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .linear } } },
        .{ .wait = .{ .animation_done = {} } },
        .{ .command = .{ .visible = true } },
        .{ .command = .{ .translucent = false } },
        .{ .command = .{ .reset_draw = true } },
        .{ .halt = {} },
    };
    try runtime.dispatch(0, null, .{ .id = "hidden", .instructions = &code });
    try std.testing.expect(!actors[0].visible and actors[0].translucent);
    try std.testing.expect(actors[0].palette == .shared and actors[0].palette.shared == 0);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(i32, 4096), actors[0].position_q12[0]);
    try runtime.stepActor(0);
    try std.testing.expectEqual(@as(u16, 1), actors[0].currentFrame().pose);
    try std.testing.expectEqual(@as(i32, 8192), actors[0].position_q12[0]);
    try std.testing.expect(!actors[0].visible);
    try runtime.stepActor(0);
    try std.testing.expect(actors[0].visible and !actors[0].translucent and actors[0].machine.?.halted);
    try std.testing.expect(actors[0].palette == .resource);
}

test "actor anchors provide live target position flags and proven attachment without drawable resources" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), host.Actor.anchor(.{ 10 * 4096 + 1, 20 * 4096 - 1, -30 * 4096 }, .{ 10 * 4096, 20 * 4096, 0 }, .{ -14, -32 }) };
    try std.testing.expect(actors[1].resource == null and !actors[1].visible and !actors[1].has_draw_record);
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{
        .{ .command = .{ .motion = .{ .anchor = .owner, .updates = 2, .offset = .{ 0, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .linear } } },
        .{ .command = .{ .offsets = .{ .anchor = .owner, .value = .{ 0, 0 }, .from_sprite = true, .immediate = true } } },
        .{ .wait = .{ .movement_done = {} } },
        .{ .command = .{ .signal_set = .{ .target = .owner, .bits = 2 } } },
        .{ .halt = {} },
    };
    const program = vm.Program{ .id = "target", .instructions = &code };
    try runtime.dispatch(0, 1, program);
    try std.testing.expectEqual([2]i8{ -14, -32 }, actors[0].screen_offset);
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 5 * 4096, 10 * 4096 - 1, -15 * 4096 }, actors[0].position_q12);
    actors[1].position_q12 = .{ -99, -98, -97 };
    try runtime.stepActor(1);
    try std.testing.expectEqual([3]i32{ -99, -98, -97 }, actors[1].position_q12);
    try runtime.stepActor(0);
    try runtime.stepActor(0);
    try std.testing.expectEqual([3]i32{ 10 * 4096 + 1, 20 * 4096 - 1, -30 * 4096 }, actors[0].position_q12);
    try std.testing.expectEqual(@as(u16, 2), actors[1].signals);
    try std.testing.expectError(error.MissingActorResource, runtime.dispatch(1, null, program));
    try std.testing.expect(actors[1].machine == null);
}

test "actor anchors refuse unknown target attachments instead of fabricating a pose" {
    var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), host.Actor.anchor(.{ 0, 0, 0 }, .{ 0, 0, 0 }, null) };
    var runtime = host.Runtime{ .actors = &actors };
    const code = [_]vm.Instruction{ .{ .command = .{ .offsets = .{ .anchor = .owner, .value = .{ 0, 0 }, .from_sprite = true, .immediate = true } } }, .{ .halt = {} } };
    try std.testing.expectError(error.MissingActorAttachment, runtime.dispatch(0, 1, .{ .id = "target", .instructions = &code }));
    try std.testing.expectEqual([2]i8{ 0, 0 }, actors[0].screen_offset);
    try std.testing.expectEqual(@as(usize, 0), actors[0].machine.?.pc);
    actors[1].external_attachment = .{ -6, -45 };
    try runtime.stepActor(0);
    try std.testing.expectEqual([2]i8{ -6, -45 }, actors[0].screen_offset);
    try std.testing.expect(actors[0].machine.?.halted);
}
