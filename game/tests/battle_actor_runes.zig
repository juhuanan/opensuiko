const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const support = @import("battle_actor_fixtures.zig");
const resource = support.resource;
const physicalFixture = support.physicalFixture;
const Observer = support.Observer;

const PhysicalCallbackReference = struct {
    motions: []const struct {
        kind: []const u8,
        state: i16,
        first: [3]i32,
        home: [3]i32,
        owner: [3]i32,
        attachment_x: i16,
        destination: [3]i32,
        velocity: [3]i32,
        acceleration: [3]i32,
        samples: []const struct { position: [3]i32, velocity: [3]i32 },
    },
    shrike: struct { flip: u16, pulse_positive: u16, pulse_negative: u16, contact: u16, restore: u16, complete: u16, child_retired: u16 },
    trick: struct { animation20: u16, callback: u16, contact: u16, retired: u16, response_complete: u16 },
};

fn physicalCallbackReference() !@import("zon_load").Parsed(PhysicalCallbackReference) {
    return @import("zon_load").parseFromSlice(PhysicalCallbackReference, a, @embedFile("fixtures/physical_callback_vectors.zon"), .{ .ignore_unknown_fields = true });
}

const DecoyObserver = struct {
    contacts: u16 = 0,
    attacker: u16 = 0,
    child: u16 = 0,
    exhausted: bool = false,
    fn command(_: *anyopaque, _: u16, request: vm.Command, _: bool) !bool {
        if (request != .sound) return error.UnboundCommand;
        return true;
    }
    fn contact(context: *anyopaque, attacker: u16, child: u16) !void {
        const self: *DecoyObserver = @ptrCast(@alignCast(context));
        if (self.exhausted) return error.RandomInputExhausted;
        self.contacts += 1;
        self.attacker = attacker;
        self.child = child;
    }
};

test "Physical rune callbacks reject missing dependencies and overlapping effects before activation" {
    const parsed = try physicalFixture();
    defer parsed.deinit();
    for ([_]anyerror{ error.MissingActorCamera, error.ActorEffectAlreadyActive, error.InvalidDecoyActor, error.MissingDecoyContact, error.MissingActorLibrary, error.MissingActorChildProgram, error.MissingActorResource, error.ActorEffectAlreadyActive, error.ActorEffectAlreadyActive }, 0..) |expected, index| {
        var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
        var children = [_]?host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
        var observer = DecoyObserver{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = DecoyObserver.command, .decoy_contact = DecoyObserver.contact } };
        const id: u16 = if (index <= 2) 0 else 2;
        const current = if (id == 0) &actors[0] else &children[0].?;
        switch (index) {
            1 => current.blue_trail_active = true,
            3 => runtime.external = null,
            4 => runtime.library = null,
            5 => runtime.library.?.programs.programs = &.{},
            6 => actors[1] = host.Actor.anchor(.{ 0, 0, 0 }, .{ 0, 0, 0 }, .{ 0, 0 }),
            7 => current.projectile = .aimed,
            8 => current.reaction_callback = .airborne,
            else => {},
        }
        const before = current.reaction_callback;
        const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .shared, .id = if (index < 2) "airborne_recipient" else "decoy_retaliation" } } }, .{ .halt = {} } };
        try std.testing.expectError(expected, runtime.dispatch(id, 1, .{ .id = "invalid_callback", .instructions = &code }));
        try std.testing.expectEqual(before, current.reaction_callback);
        try std.testing.expectEqual(@as(u16, 0), observer.contacts);
    }
}

test "Physical rune Trick contact exhaustion preserves its pending callback for one successful retry" {
    const parsed = try physicalFixture();
    defer parsed.deinit();
    var actors = [_]host.Actor{try host.Actor.init(parsed.value.animations.find("hero").?, .{ 0, 0, 0 })};
    var children = [_]?host.Actor{try host.Actor.init(parsed.value.animations.find("juppo").?, .{ 0, 0, 0 })};
    var observer = DecoyObserver{ .exhausted = true };
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = DecoyObserver.command, .decoy_contact = DecoyObserver.contact } };
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .shared, .id = "decoy_retaliation" } } }, .{ .halt = {} } };
    try runtime.dispatch(1, 0, .{ .id = "decoy_contact", .instructions = &code });
    children[0].?.shared_value = 1;
    children[0].?.signals = 2;
    try std.testing.expectError(error.RandomInputExhausted, runtime.stepActor(1));
    try std.testing.expect(children[0].?.reaction_callback == .decoy);
    try std.testing.expect(actors[0].machine == null);
    try std.testing.expectEqual(@as(u16, 0), observer.contacts);
    observer.exhausted = false;
    try runtime.stepActor(1);
    try runtime.stepActor(1);
    try std.testing.expectEqual(@as(u16, 1), observer.contacts);
    try std.testing.expect(children[0].?.reaction_callback == null);
    try std.testing.expectEqual(@as(u16, 2), children[0].?.signals);
    try std.testing.expectEqual(@as(?u16, 1), actors[0].owner);
    try std.testing.expect(actors[0].machine != null);
}

test "Physical rune airborne callback keeps signed draw offsets and untouched state" {
    const attached_frames = [_]host.Frame{.{ .pose = 0, .updates = 1, .attachment = .{ 4, 130 } }};
    const attached_clips = [_]host.Clip{.{ .id = 0, .advances = true, .loop = true, .frames = &attached_frames }};
    const attached = host.Resource{ .id = "attached", .pose_count = 1, .clips = &attached_clips };
    var actors = [_]host.Actor{try host.Actor.init(attached, .{ 0, 0, 0 })};
    actors[0].screen_offset = .{ 17, 9 };
    actors[0].offset_destination = .{ 45, -67 };
    actors[0].draw_angles[0] = 123;
    var controller = try @import("battle_camera").ActorController.init(@import("battle_camera").standard_battle);
    var runtime = host.Runtime{ .actors = &actors, .camera_controller = &controller };
    const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .shared, .id = "airborne_recipient" } } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "airborne_states", .instructions = &code });
    try runtime.stepActor(0);
    try std.testing.expectEqualDeep([2]i8{ 17, -126 }, actors[0].screen_offset);
    try std.testing.expectEqualDeep([3]i16{ 123, 2048, 2048 }, actors[0].draw_angles);
    for ([_]i16{ -1, 4, 6, 8, 9, 98, 100, 32767 }) |value| {
        actors[0].shared_value = value;
        try runtime.stepActor(0);
        try std.testing.expectEqual(value, actors[0].shared_value);
        try std.testing.expectEqualDeep([3]i16{ 123, 2048, 2048 }, actors[0].draw_angles);
        try std.testing.expect(actors[0].movement == null);
    }
    actors[0].shared_value = 99;
    try runtime.stepActor(0);
    try std.testing.expectEqualDeep([2]i8{ 0, 0 }, actors[0].screen_offset);
    try std.testing.expectEqualDeep([3]i16{ 123, 0, 0 }, actors[0].draw_angles);
    try std.testing.expectEqualDeep([2]i32{ 45, -67 }, actors[0].offset_destination);
    try std.testing.expect(actors[0].reaction_callback == null);
}

test "Physical rune callbacks agree with independent fractional and wrapped Q12 jump vectors" {
    const parsed = try physicalFixture();
    defer parsed.deinit();
    const reference = try physicalCallbackReference();
    defer reference.deinit();
    for (reference.value.motions) |case| {
        const fixed_frames = [_]host.Frame{.{ .pose = 0, .updates = 1, .attachment = .{ case.attachment_x, 130 } }};
        const fixed_clips = [_]host.Clip{ .{ .id = 0, .advances = true, .loop = true, .frames = &fixed_frames }, .{ .id = 1, .advances = true, .loop = false, .frames = &fixed_frames } };
        const fixed = host.Resource{ .id = "motion", .pose_count = 1, .clips = &fixed_clips };
        var actors = [_]host.Actor{ try host.Actor.init(fixed, case.home), try host.Actor.init(fixed, .{ 0, 0, 0 }) };
        var children = [_]?host.Actor{null};
        const decoy = std.mem.eql(u8, case.kind, "decoy");
        const id: u16 = if (decoy) 2 else 0;
        if (decoy) children[0] = try host.Actor.init(fixed, case.home);
        const current = if (decoy) &children[0].? else &actors[0];
        current.position_q12 = case.first;
        current.shared_value = case.state;
        if (decoy) actors[0].position_q12 = case.owner;
        var observer = DecoyObserver{};
        var controller = try @import("battle_camera").ActorController.init(@import("battle_camera").standard_battle);
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .camera_controller = &controller, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = DecoyObserver.command, .decoy_contact = DecoyObserver.contact } };
        const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .binding = .shared, .id = if (decoy) "decoy_retaliation" else "airborne_recipient" } } }, .{ .halt = {} } };
        try runtime.dispatch(id, if (decoy) @as(u16, 0) else 1, .{ .id = "callback", .instructions = &code });
        try runtime.stepActor(id);
        try std.testing.expectEqualDeep(case.first, current.position_q12);
        try std.testing.expectEqualDeep(case.destination, current.movement.?.destination);
        try std.testing.expectEqualDeep(case.velocity, current.velocity_q12);
        try std.testing.expectEqualDeep(case.acceleration, current.acceleration_q12);
        for (case.samples) |sample| {
            try runtime.stepActor(id);
            try std.testing.expectEqualDeep(sample.position, current.position_q12);
            try std.testing.expectEqualDeep(sample.velocity, current.velocity_q12);
        }
        try std.testing.expect(current.movement == null);
        try std.testing.expectEqual(@as(u16, 0), observer.contacts);
    }
}

test "Physical rune Shrike recipient preserves flip camera pulses hit and cleanup clocks" {
    const parsed = try physicalFixture();
    defer parsed.deinit();
    const reference = try physicalCallbackReference();
    defer reference.deinit();
    const expected = reference.value.shrike;
    const actor_resource = parsed.value.animations.find("bonbon").?;
    const home = [3]i32{ 200 * 4096, 40 * 4096, -30 * 4096 };
    var actors = [_]host.Actor{ try host.Actor.init(actor_resource, .{ 0, 0, 0 }), try host.Actor.init(actor_resource, home) };
    actors[1].highlights = 8;
    var children: [17]?host.Actor = @splat(null);
    var observer = Observer{};
    var controller = try @import("battle_camera").ActorController.init(@import("battle_camera").standard_battle);
    controller.velocity[0][0] = 7;
    controller.velocity[0][1] = -11;
    const original_target = controller.target;
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .camera_controller = &controller, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = Observer.command } };
    try runtime.dispatch(1, 0, parsed.value.programs.find("physical/shrike/recipient").?);
    var contact: u16 = 0;
    var completed: u16 = 0;
    var child_finished: u16 = 0;
    var child_seen = false;
    for (1..201) |tick| {
        runtime.beginUpdate();
        actors[1].signals &= ~@as(u16, 2);
        try runtime.stepActor(1);
        for (0..children.len) |child| if (children[child] != null) {
            child_seen = true;
            try runtime.stepActor(@intCast(actors.len + child));
        };
        if (child_seen and child_finished == 0) {
            var alive = false;
            for (children) |child| alive = alive or child != null;
            if (!alive) child_finished = @intCast(tick);
        }
        if (contact == 0 and actors[1].signals & 2 != 0) contact = @intCast(tick);
        if (completed == 0 and actors[1].highlights == 0) completed = @intCast(tick);
        const flipped = tick >= expected.flip and tick < expected.restore;
        try std.testing.expectEqual(@as(i16, if (flipped) 2048 else 0), actors[1].draw_angles[1]);
        try std.testing.expectEqual(@as(i16, if (flipped) 2048 else 0), actors[1].draw_angles[2]);
        try std.testing.expectEqualDeep(original_target, controller.target);
        if (tick == expected.pulse_positive or tick == expected.pulse_negative) {
            try std.testing.expectEqual(@as(u16, 1), controller.remaining[0]);
            try std.testing.expectEqual(@as(i32, if (tick == expected.pulse_positive) 20480 else -20480), controller.velocity[0][2]);
            try std.testing.expectEqual(@as(i32, 7), controller.velocity[0][0]);
            try std.testing.expectEqual(@as(i32, -11), controller.velocity[0][1]);
        }
        const delta: i32 = if (tick == expected.pulse_positive + 1) 20480 else if (tick == expected.pulse_negative + 1) -20480 else 0;
        try std.testing.expectEqual(original_target[0][2] + delta, controller.current[0][2]);
    }
    try std.testing.expectEqual(expected.contact, contact);
    try std.testing.expectEqual(expected.complete, completed);
    try std.testing.expectEqual(expected.child_retired, child_finished);
    try std.testing.expectEqualDeep(home, actors[1].position_q12);
    try std.testing.expect(actors[1].machine.?.halted and actors[1].reaction_callback == null);
}

test "Physical rune Trick child consumes contact once and dispatches the real enemy hurt script" {
    const parsed = try physicalFixture();
    defer parsed.deinit();
    const reference = try physicalCallbackReference();
    defer reference.deinit();
    const expected = reference.value.trick;
    const child_resource = parsed.value.animations.find("juppo").?;
    const enemy_resource = parsed.value.animations.find("bonbon").?;
    const home = [3]i32{ -150 * 4096, 27 * 4096, 0 };
    var actors = [_]host.Actor{ try host.Actor.init(child_resource, .{ 90 * 4096, -50 * 4096, 0 }), try host.Actor.init(enemy_resource, home) };
    actors[1].highlights = 8;
    var children: [17]?host.Actor = @splat(null);
    const child_id: u16 = 18;
    var observer = DecoyObserver{};
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = DecoyObserver.command, .decoy_contact = DecoyObserver.contact } };
    const birth = [_]vm.Instruction{ .{ .command = .{ .child = .{ .program = "physical/trick/auxiliary/member_10", .resource = "juppo", .animation = 19, .owner = .owner, .draw_record = true, .offset = .{ 0, 0, 0 } } } }, .{ .halt = {} } };
    try runtime.dispatch(0, 1, .{ .id = "trick_birth", .instructions = &birth });
    var activated: ?u16 = null;
    var retired: ?u16 = null;
    var response_end: ?u16 = null;
    for (0..251) |tick| {
        try runtime.stepActor(0);
        try runtime.stepActor(1);
        for (0..children.len) |child| if (children[child] != null) try runtime.stepActor(@intCast(actors.len + child));
        if (children[16]) |current| {
            if (activated == null and current.reaction_callback != null) activated = @intCast(tick);
            if (tick >= expected.contact) try std.testing.expect(current.signals & 2 != 0);
        } else if (retired == null) retired = @intCast(tick);
        try std.testing.expectEqual(@as(u16, if (tick >= expected.contact) 1 else 0), observer.contacts);
        if (observer.contacts != 0 and response_end == null and actors[1].highlights & 8 == 0) response_end = @intCast(tick);
    }
    try std.testing.expectEqual(expected.callback, activated.?);
    try std.testing.expectEqual(expected.retired, retired.?);
    try std.testing.expectEqual(expected.response_complete, response_end.?);
    try std.testing.expectEqual(@as(u16, 1), observer.attacker);
    try std.testing.expectEqual(child_id, observer.child);
    try std.testing.expectEqualDeep(home, actors[1].position_q12);
    try std.testing.expect(actors[1].machine.?.halted);
}

test "Physical rune batch imports all six families and 78 character resources through the shared VM" {
    const parsed = try physicalFixture();
    defer parsed.deinit();
    const packet = parsed.value;
    try std.testing.expectEqualStrings("suikoden-physical-actors/2", packet.schema);
    try packet.programs.validate();
    try packet.animations.validate();
    try std.testing.expectEqual(@as(usize, 21), packet.programs.programs.len);
    try std.testing.expectEqual(@as(usize, 92), packet.animations.resources.len);
    try std.testing.expectEqual(@as(usize, 6), packet.techniques.len);
    for (packet.techniques) |technique| {
        const owner = packet.programs.find(technique.owner_program).?;
        try std.testing.expect(packet.programs.find(technique.recipient_program) != null);
        for (technique.members) |id| {
            const animation_resource = packet.animations.find(id).?;
            for (owner.instructions) |instruction| if (instruction == .command and instruction.command == .animation) {
                try std.testing.expect(animation_resource.find(instruction.command.animation) != null);
            };
        }
    }
    for (packet.programs.programs) |program| for (program.instructions) |instruction| if (instruction == .command and instruction.command == .child) {
        const child = instruction.command.child;
        try std.testing.expect(packet.programs.find(child.program) != null);
        try std.testing.expect(packet.animations.find(child.resource).?.find(child.animation) != null);
    };
}

test "Physical rune recipient programs keep source damage signals and home returns in the shared host" {
    const parsed = try physicalFixture();
    defer parsed.deinit();
    const packet = parsed.value;
    for ([_]struct { id: []const u8, impact: u16, release: u16 }{
        .{ .id = "physical/boar/recipient", .impact = 261, .release = 262 },
        .{ .id = "physical/clone/recipient", .impact = 7, .release = 37 },
        .{ .id = "physical/falcon/recipient", .impact = 95, .release = 128 },
        .{ .id = "physical/hate/recipient", .impact = 1, .release = 34 },
    }) |case| {
        const animation_resource = packet.animations.find("hero").?;
        const home = [3]i32{ 200 * 4096, 40 * 4096, -30 * 4096 };
        var actors = [_]host.Actor{ try host.Actor.init(animation_resource, .{ 0, 0, 0 }), try host.Actor.init(animation_resource, home) };
        actors[1].highlights = 8;
        var children: [17]?host.Actor = @splat(null);
        var observer = Observer{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = packet.programs, .resources = packet.animations }, .external = .{ .context = &observer, .command = Observer.command } };
        try runtime.dispatch(1, 0, packet.programs.find(case.id).?);
        var impact: u16 = 0;
        var released: u16 = 0;
        for (1..401) |tick| {
            actors[1].signals &= ~@as(u16, 2);
            try runtime.stepActor(1);
            for (0..children.len) |child| if (children[child] != null) try runtime.stepActor(@intCast(actors.len + child));
            if (impact == 0 and actors[1].signals & 2 != 0) impact = @intCast(tick);
            if (actors[1].highlights & 8 == 0) {
                released = @intCast(tick);
                break;
            }
        }
        try std.testing.expectEqual(case.impact, impact);
        try std.testing.expectEqual(case.release, released);
        var destination = home;
        if (case.impact == 261) destination[2] = 0;
        try std.testing.expectEqualDeep(destination, actors[1].position_q12);
        try std.testing.expect(actors[1].machine.?.halted);
        try std.testing.expect(actors[1].palette == .resource);
        for (children) |child| try std.testing.expect(child == null);
    }
}
