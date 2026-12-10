const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;

const CommanderSource = struct {
    binding: @import("battle").commander.Binding,
    programs: vm.Packet,
    animations: host.Resources,
    ordered_ally: @import("battle").counter.Bindings,
};

const CommanderObserver = struct {
    update: u16 = 0,
    status_at: ?u16 = null,
    sounds: usize = 0,
    fn command(raw: *anyopaque, actor: u16, request: vm.Command, _: bool) !bool {
        const self: *@This() = @ptrCast(@alignCast(raw));
        switch (request) {
            .sound => |id| {
                try std.testing.expect((actor == 1 and id == 1383) or (actor == 0 and id == 1306));
                self.sounds += 1;
            },
            .status => |attempt| {
                try std.testing.expectEqual(@as(u16, 0), actor);
                try std.testing.expectEqual(.sleep, attempt.kind);
                try std.testing.expectEqual(@as(u8, 30), attempt.threshold_percent);
                try std.testing.expect(self.status_at == null);
                self.status_at = self.update;
            },
            else => return error.UnexpectedCommanderCommand,
        }
        return true;
    }
};

test "Commander source solo action uses the shared child signal and complete recipient lifecycle" {
    const parsed = try @import("zon_load").document.parse(CommanderSource, a, @embedFile("fixtures/enemy_order_source.zon"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    var data = parsed.value;
    data.programs.schema = vm.Packet.current_schema;
    try data.programs.validate();
    try data.animations.validate();
    var actors = [_]host.Actor{ try host.Actor.init(data.animations.find("hero").?, .{ 128 * 4096, 0, 0 }), try host.Actor.init(data.animations.find("beast_commander").?, .{ -128 * 4096, 0, 0 }) };
    var children: [1]?host.Actor = @splat(null);
    var observer: CommanderObserver = .{};
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = data.programs, .resources = data.animations }, .external = .{ .context = &observer, .command = CommanderObserver.command } };
    var action = try @import("battle").commander.Action.begin(data.binding, &runtime, 1, 0);
    var born: ?u16 = null;
    var released: ?u16 = null;
    var target_done: ?u16 = null;
    var child_gone: ?u16 = null;
    var reaction: ?u16 = null;
    for (1..144) |update| {
        observer.update = @intCast(update);
        const event = try action.advance(data.binding, &runtime);
        if (event != .none) {
            try std.testing.expectEqual(.recipient, event);
            try std.testing.expect(reaction == null);
            reaction = @intCast(update);
        }
        for (0..2) |actor| try runtime.stepActor(@intCast(actor));
        if (children[0] != null) {
            if (born == null) {
                born = @intCast(update);
                try std.testing.expectEqualDeep(actors[0].home_q12, children[0].?.home_q12);
                try std.testing.expect(children[0].?.color == null);
            }
            try runtime.stepActor(2);
            if (children[0] == null) child_gone = @intCast(update);
        }
        if (released == null and actors[1].released) released = @intCast(update);
        if (target_done == null and actors[0].machine != null and actors[0].machine.?.halted) target_done = @intCast(update);
    }
    try std.testing.expectEqual(@as(?u16, 24), born);
    try std.testing.expectEqual(@as(?u16, 85), reaction);
    try std.testing.expectEqual(@as(?u16, 85), child_gone);
    try std.testing.expectEqual(@as(?u16, 101), released);
    try std.testing.expectEqual(@as(?u16, 120), observer.status_at);
    try std.testing.expectEqual(@as(?u16, 130), target_done);
    try std.testing.expectEqual(@as(usize, 2), observer.sounds);
    try std.testing.expect(actors[0].highlights == 0 and actors[1].highlights == 0 and children[0] == null);
    try std.testing.expectEqualDeep(actors[0].home_q12, actors[0].position_q12);
}

test "Commander source order emits one launch before owner release and validates its bindings" {
    const parsed = try @import("zon_load").document.parse(CommanderSource, a, @embedFile("fixtures/enemy_order_source.zon"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const data = parsed.value;
    var actors = [_]host.Actor{ try host.Actor.init(data.animations.find("hero").?, .{ 128 * 4096, 0, 0 }), try host.Actor.init(data.animations.find("beast_commander").?, .{ -128 * 4096, 0, 0 }) };
    var runtime = host.Runtime{ .actors = &actors, .library = .{ .programs = data.programs, .resources = data.animations } };
    const Commander = @import("battle").commander;
    var invalid = data.binding;
    invalid.order_program = "missing";
    try std.testing.expectError(error.InvalidEnemyOrderBinding, Commander.Action.begin(invalid, &runtime, 1, null));
    invalid = data.binding;
    invalid.selection_delay = 59;
    try std.testing.expectError(error.InvalidEnemyOrderBinding, Commander.Action.begin(invalid, &runtime, 1, null));
    try std.testing.expectError(error.InvalidActorBinding, Commander.Action.begin(data.binding, &runtime, 0, null));
    try std.testing.expectError(error.InvalidActorBinding, Commander.Action.begin(data.binding, &runtime, 1, 1));
    try std.testing.expect(actors[1].machine == null);
    var action = try Commander.Action.begin(data.binding, &runtime, 1, null);
    var launched: ?u16 = null;
    var released: ?u16 = null;
    for (1..150) |update| {
        const event = try action.advance(data.binding, &runtime);
        if (event != .none) {
            try std.testing.expectEqual(.orders, event);
            try std.testing.expect(launched == null);
            launched = @intCast(update);
        }
        try runtime.stepActor(1);
        if (released == null and actors[1].released) released = @intCast(update);
    }
    try std.testing.expectEqual(@as(?u16, 12), launched);
    try std.testing.expectEqual(@as(?u16, 142), released);
    try std.testing.expect(actors[1].machine.?.halted and actors[1].highlights == 0);
    try std.testing.expect(actors[0].machine == null);
}

test "Commander source zero through three ally orders share ordinary actors without the acknowledgement flag" {
    const parsed = try @import("zon_load").document.parse(CommanderSource, a, @embedFile("fixtures/enemy_order_source.zon"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    var data = parsed.value;
    data.programs.schema = vm.Packet.current_schema;
    const Counter = @import("battle").counter;
    const packet = Counter.Packet{ .schema = Counter.Packet.current_schema, .programs = data.programs, .animations = data.animations, .defenders = data.ordered_ally.defenders, .enemies = data.ordered_ally.enemies, .parries = data.ordered_ally.parries, .melee = data.ordered_ally.melee };
    try packet.validate();
    const OrderObserver = struct {
        update: u16 = 0,
        statuses: [3]?u16 = @splat(null),
        sounds: usize = 0,
        fn command(raw: *anyopaque, actor: u16, request: vm.Command, _: bool) !bool {
            const self: *@This() = @ptrCast(@alignCast(raw));
            switch (request) {
                .sound => |id| {
                    try std.testing.expect((actor < 3 and id == 1304) or (actor >= 3 and actor < 6 and (id == 1296 or id == 1382)));
                    self.sounds += 1;
                },
                .status => |attempt| {
                    try std.testing.expect(actor < 3 and attempt.kind == .accuracy_reduced and attempt.threshold_percent == 20);
                    try std.testing.expect(self.statuses[actor] == null);
                    self.statuses[actor] = self.update;
                },
                else => return error.UnexpectedOrderCommand,
            }
            return true;
        }
    };
    for (0..4) |ordered_count| {
        var observer: OrderObserver = .{};
        var actors: [7]host.Actor = undefined;
        for (&actors, 0..) |*actor, index| actor.* = try host.Actor.init(data.animations.find(if (index < 3) "hero" else if (index < 6) "flying_squirrel" else "beast_commander").?, .{ (if (index < 3) @as(i32, 128) else -128) * 4096, @as(i32, @intCast(index % 3)) * 32 * 4096, 0 });
        var children: [12]?host.Actor = @splat(null);
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &observer, .command = OrderObserver.command } };
        var commander = try @import("battle").commander.Action.begin(data.binding, &runtime, 6, null);
        var allies: [3]?Counter.Action = @splat(null);
        var contact: [3]?u16 = @splat(null);
        var returning: [3]?u16 = @splat(null);
        var target_release: [3]?u16 = @splat(null);
        var ally_release: [3]?u16 = @splat(null);
        var owner_release: ?u16 = null;
        for (1..211) |update| {
            observer.update = @intCast(update);
            if (try commander.advance(data.binding, &runtime) == .orders) {
                try std.testing.expectEqual(@as(usize, 12), update);
                for (allies[0..ordered_count], 0..) |*ally, index| ally.* = try Counter.Action.beginFor(packet, &runtime, @intCast(index + 3), @intCast(index), .ordered);
            }
            for (&allies, 0..) |*maybe, index| if (maybe.*) |*ally| {
                try ally.advance(packet, &runtime);
                if (ally.stage == .contact) {
                    try std.testing.expect(contact[index] == null);
                    contact[index] = @intCast(update);
                    try ally.acknowledgeContact(packet, &runtime);
                    try std.testing.expectEqual(@as(u16, 0), actors[index + 3].signals & 16);
                }
                if (ally.returnReady(runtime)) {
                    returning[index] = @intCast(update);
                    try ally.beginReturn(packet, &runtime);
                }
            };
            for (0..actors.len) |index| try runtime.stepActor(@intCast(index));
            for (0..children.len) |index| if (children[index] != null) try runtime.stepActor(@intCast(actors.len + index));
            for (0..3) |index| {
                if (contact[index] != null and target_release[index] == null and actors[index].highlights == 0) target_release[index] = @intCast(update);
                if (returning[index] != null and ally_release[index] == null and actors[index + 3].highlights == 0) ally_release[index] = @intCast(update);
            }
            if (owner_release == null and actors[6].released) owner_release = @intCast(update);
        }
        for (0..3) |index| {
            if (index >= ordered_count) {
                try std.testing.expect(contact[index] == null and actors[index].machine == null and actors[index + 3].machine == null);
                continue;
            }
            try std.testing.expectEqual(@as(?u16, 117), contact[index]);
            try std.testing.expectEqual(@as(?u16, 118), returning[index]);
            try std.testing.expectEqual(@as(?u16, 119), observer.statuses[index]);
            try std.testing.expectEqual(@as(?u16, 153), target_release[index]);
            try std.testing.expectEqual(@as(?u16, 199), ally_release[index]);
            try std.testing.expectEqualDeep(actors[index + 3].home_q12, actors[index + 3].position_q12);
            try std.testing.expect(actors[index].machine.?.halted and actors[index + 3].machine.?.halted);
        }
        try std.testing.expectEqual(@as(?u16, 142), owner_release);
        try std.testing.expectEqual(ordered_count * 3, observer.sounds);
        for (children) |child| try std.testing.expect(child == null);
    }
}

const ColorObserver = struct {
    update: u16 = 0,
    sounds: usize = 0,
    status_at: ?u16 = null,
    fn command(raw: *anyopaque, _: u16, request: vm.Command, _: bool) !bool {
        const self: *@This() = @ptrCast(@alignCast(raw));
        switch (request) {
            .sound => |id| {
                try std.testing.expectEqual(@as(u16, 1306), id);
                self.sounds += 1;
            },
            .status => |attempt| {
                try std.testing.expectEqual(.sleep, attempt.kind);
                try std.testing.expectEqual(@as(u8, 30), attempt.threshold_percent);
                self.status_at = self.update;
            },
            else => return error.UnexpectedColorSideEffect,
        }
        return true;
    }
};

test "actor RGB executes the source Commander recipient with retained motion and status clocks" {
    const Source = struct { programs: vm.Packet, animations: host.Resources, clocks: struct { red: u16, restore: u16, status: u16, halt: u16 } };
    const source = try @import("zon_load").document.parse(Source, a, @embedFile("fixtures/actor_color_source.zon"), .{ .ignore_unknown_fields = true });
    defer source.deinit();
    var color_programs = source.value.programs;
    color_programs.schema = vm.Packet.current_schema;
    try color_programs.validate();
    var actors = [_]host.Actor{ try host.Actor.init(source.value.animations.resources[0], .{ 0, 0, 0 }), try host.Actor.init(source.value.animations.resources[0], .{ -128 * 4096, 0, 0 }) };
    var observer: ColorObserver = .{};
    var runtime = host.Runtime{ .actors = &actors, .external = .{ .context = &observer, .command = ColorObserver.command } };
    try runtime.dispatch(0, 1, source.value.programs.programs[0]);
    try std.testing.expect(actors[0].color == null);
    for (1..source.value.clocks.halt + 1) |update| {
        observer.update = @intCast(update);
        try runtime.stepActor(0);
        if (update < source.value.clocks.red) try std.testing.expect(actors[0].color == null) else try std.testing.expectEqualDeep(@as(?[3]u8, if (update < source.value.clocks.restore) .{ 255, 64, 64 } else @splat(128)), actors[0].color);
        try std.testing.expect(actors[1].color == null);
        try std.testing.expectEqual(update == source.value.clocks.halt, actors[0].machine.?.halted);
    }
    try std.testing.expectEqual(@as(usize, 1), observer.sounds);
    try std.testing.expectEqual(@as(?u16, source.value.clocks.status), observer.status_at);
    try std.testing.expectEqual(@as(u8, 0), actors[0].highlights);
    try std.testing.expect(actors[0].movement == null);
}
