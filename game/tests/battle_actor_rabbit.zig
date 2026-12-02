const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const resource = @import("battle_actor_fixtures.zig").resource;

const RabbitSource = struct {
    ordinary: @import("battle").counter.MeleeEnemy,
    programs: vm.Packet,
    animations: host.Resources,
    projectile: struct { owner_program: []const u8, child_program: []const u8, resource: []const u8, animation: u16, position_z_q12: i32, spin_step: i16 },
    return_cases: []const struct {
        first: [3]i32,
        home: [3]i32,
        delta: [3]i32,
        hops: []const struct {
            start: [3]i32,
            destination: [3]i32,
            velocity: [3]i32,
            acceleration: [3]i32,
            samples: []const struct { position: [3]i32, velocity: [3]i32 },
        },
    },
};

test "Rabbit source projectile scripts publish source clocks and spin without shared aiming" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const data = try std.json.parseFromSlice(RabbitSource, arena.allocator(), @embedFile("fixtures/enemy_rabbit_source.json"), .{ .ignore_unknown_fields = true });
    const source = data.value;
    const packet = try rabbitOrdinaryPacket(arena.allocator(), source);
    var actors = [_]host.Actor{
        try host.Actor.init(packet.animations.find("hero").?, .{ 128 * 4096, 13 * 4096, 7 * 4096 }),
        try host.Actor.init(packet.animations.find("killer_rabbit").?, .{ -128 * 4096, 0, 0 }),
    };
    actors[0].position_q12 = .{ 71 * 4096, -9 * 4096, 0 };
    actors[1].position_q12 = .{ -117 * 4096, 11 * 4096, -37 * 4096 };
    var children: [1]?host.Actor = @splat(null);
    const RabbitProjectileObserver = struct {
        fn command(_: *anyopaque, _: u16, request: vm.Command, _: bool) !bool {
            if (request != .sound) return error.UnexpectedRabbitCommand;
            return true;
        }
    };
    var context: u8 = 0;
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .camera_angles = .{ 101, 202, 303 }, .external = .{ .context = &context, .command = RabbitProjectileObserver.command } };
    try runtime.dispatch(1, 0, packet.programs.find(source.projectile.owner_program).?);
    try std.testing.expect(try runtime.spawn(1, .{ .program = source.projectile.child_program, .resource = source.projectile.resource, .animation = source.projectile.animation, .owner = .self, .home = .spawn, .draw_record = true, .offset = .{ 0, 0, 0 } }, null));
    // The source initializer captures target HOME and uses absolute Z, before the first actor sweep.
    children[0].?.home_q12 = actors[0].home_q12;
    children[0].?.position_q12[2] = source.projectile.position_z_q12;
    children[0].?.draw_angles = .{ 17, -29, 32512 };
    try std.testing.expect(!children[0].?.visible);
    const first_position = children[0].?.position_q12;
    var contact: ?u16 = null;
    var returned: ?u16 = null;
    var retired: ?u16 = null;
    var finished: ?u16 = null;
    var spins: i32 = 0;
    for (1..130) |update| {
        try runtime.stepActor(1);
        if (children[0] != null) {
            try runtime.stepActor(2);
            if (children[0]) |child| {
                if (child.projectile == .rabbit_spin) {
                    spins += 1;
                    try std.testing.expectEqualDeep([2]i16{ 17, -29 }, child.draw_angles[0..2].*);
                    try std.testing.expectEqual(@as(i16, @truncate(32512 + spins * 512)), child.draw_angles[2]);
                    try std.testing.expectEqual(@as(i16, 0), child.shared_value);
                } else {
                    try std.testing.expectEqualDeep(first_position, child.position_q12);
                }
                if (child.movement) |move| {
                    if (actors[1].signals & 2 == 0) try std.testing.expectEqualDeep([3]i32{ actors[0].home_q12[0], actors[0].home_q12[1], -24 * 4096 }, move.destination);
                }
            } else retired = @intCast(update);
        }
        if (contact == null and actors[1].signals & 2 != 0) contact = @intCast(update);
        if (returned == null and actors[1].signals & 4 != 0) returned = @intCast(update);
        if (finished == null and actors[1].highlights == 0) finished = @intCast(update);
    }
    try std.testing.expectEqual(@as(?u16, 63), contact);
    try std.testing.expectEqual(@as(?u16, 94), retired);
    try std.testing.expectEqual(@as(?u16, 93), returned);
    try std.testing.expectEqual(@as(?u16, 117), finished);
    try std.testing.expect(children[0] == null and actors[1].machine.?.halted);
    const Retained = struct { impact_tick: ?u16 = null, release_tick: ?u16 = null, duration: ?u16 = null };
    const retained = try std.json.parseFromSlice([]const Retained, arena.allocator(), @embedFile("fixtures/world_rabbit_projectile.json"), .{ .ignore_unknown_fields = true });
    var matched: usize = 0;
    for (retained.value) |row| if (row.impact_tick != null) {
        try std.testing.expectEqual(row.impact_tick.?, contact.? + 1);
        try std.testing.expectEqual(row.release_tick.?, returned.? + 1);
        try std.testing.expectEqual(row.duration, finished);
        matched += 1;
    };
    try std.testing.expect(matched > 0);
}

test "Rabbit source projectile spin restores and refuses an overlapping callback" {
    var actors = [_]host.Actor{try host.Actor.init(resource, .{ 0, 0, 0 })};
    var runtime = host.Runtime{ .actors = &actors, .camera_angles = .{ 111, 222, 333 } };
    const install = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .id = "rabbit_projectile_spin", .binding = .self } } }, .{ .halt = {} } };
    try runtime.dispatch(0, null, .{ .id = "spin", .instructions = &install });
    actors[0].draw_angles = .{ 12, -34, 32512 };
    try runtime.stepActor(0);
    const bytes = try std.json.Stringify.valueAlloc(a, actors[0], .{});
    defer a.free(bytes);
    const restored = try std.json.parseFromSlice(host.Actor, a, bytes, .{});
    defer restored.deinit();
    var copies = [_]host.Actor{restored.value};
    var replay = host.Runtime{ .actors = &copies, .camera_angles = .{ -111, -222, -333 } };
    for (0..130) |_| {
        try runtime.stepActor(0);
        try replay.stepActor(0);
        try std.testing.expectEqualDeep(actors[0].draw_angles, copies[0].draw_angles);
        try std.testing.expectEqualDeep([2]i16{ 12, -34 }, actors[0].draw_angles[0..2].*);
        try std.testing.expectEqualDeep([3]i32{ 0, 0, 0 }, actors[0].position_q12);
        try std.testing.expectEqual(@as(i16, 0), actors[0].shared_value);
    }
    try std.testing.expectError(error.ActorEffectAlreadyActive, runtime.dispatch(0, null, .{ .id = "spin", .instructions = &install }));
}

test "Rabbit source return follows every independent hop sample and preserves division residues" {
    const parsed = try std.json.parseFromSlice(RabbitSource, a, @embedFile("fixtures/enemy_rabbit_source.json"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const data = parsed.value;
    const install = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .id = "rabbit_return", .binding = .self } } }, .{ .halt = {} } };
    for (data.return_cases) |row| {
        var actors = [_]host.Actor{try host.Actor.init(data.animations.resources[0], row.home)};
        actors[0].position_q12 = row.first;
        actors[0].shared_value = 1;
        var runtime = host.Runtime{ .actors = &actors };
        try runtime.dispatch(0, null, .{ .id = "install", .instructions = &install });
        try runtime.stepActor(0);
        try std.testing.expectEqualDeep(row.delta, actors[0].rabbit_return.?.delta_q12);
        try std.testing.expectEqual(@as(i16, 2), actors[0].shared_value);
        for (row.hops) |hop| {
            actors[0].shared_value = 3;
            try runtime.stepActor(0);
            try std.testing.expectEqualDeep(hop.start, actors[0].position_q12);
            try std.testing.expectEqualDeep(hop.destination, actors[0].movement.?.destination);
            try std.testing.expectEqualDeep(hop.velocity, actors[0].velocity_q12);
            try std.testing.expectEqualDeep(hop.acceleration, actors[0].acceleration_q12);
            for (hop.samples) |sample| {
                try runtime.stepActor(0);
                try std.testing.expectEqualDeep(sample.position, actors[0].position_q12);
                try std.testing.expectEqualDeep(sample.velocity, actors[0].velocity_q12);
            }
            try std.testing.expect(actors[0].movement == null);
        }
        actors[0].shared_value = 3;
        try std.testing.expectError(error.InvalidRabbitReturnState, runtime.stepActor(0));
        actors[0].shared_value = 4;
        try runtime.stepActor(0);
        try std.testing.expect(actors[0].rabbit_return == null);
        try std.testing.expectEqualDeep(row.hops[2].destination, actors[0].position_q12);
    }
}

test "Rabbit source return persists through JSON and keeps absent callback serialization unchanged" {
    const parsed = try std.json.parseFromSlice(RabbitSource, a, @embedFile("fixtures/enemy_rabbit_source.json"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const data = parsed.value;
    const row = data.return_cases[1];
    var actors = [_]host.Actor{try host.Actor.init(data.animations.resources[0], row.home)};
    const empty = try std.json.Stringify.valueAlloc(a, actors[0], .{});
    defer a.free(empty);
    try std.testing.expect(std.mem.indexOf(u8, empty, "rabbit_return") == null);
    var invalid = actors;
    invalid[0].rabbit_return = .{};
    invalid[0].shared_value = 3;
    var invalid_runtime = host.Runtime{ .actors = &invalid };
    try std.testing.expectError(error.InvalidRabbitReturnState, invalid_runtime.stepActor(0));
    actors[0].position_q12 = row.first;
    actors[0].shared_value = 1;
    const install = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .id = "rabbit_return", .binding = .self } } }, .{ .halt = {} } };
    var runtime = host.Runtime{ .actors = &actors };
    try runtime.dispatch(0, null, .{ .id = "install", .instructions = &install });
    const machine = actors[0].machine;
    try std.testing.expectError(error.ActorEffectAlreadyActive, runtime.dispatch(0, null, .{ .id = "install", .instructions = &install }));
    actors[0].machine = machine;
    try runtime.stepActor(0);
    actors[0].shared_value = 3;
    try runtime.stepActor(0);
    for (0..5) |_| try runtime.stepActor(0);
    const bytes = try std.json.Stringify.valueAlloc(a, actors[0], .{});
    defer a.free(bytes);
    const restored = try std.json.parseFromSlice(host.Actor, a, bytes, .{});
    defer restored.deinit();
    var copies = [_]host.Actor{restored.value};
    var replay = host.Runtime{ .actors = &copies };
    for (0..5) |_| {
        try runtime.stepActor(0);
        try replay.stepActor(0);
        try std.testing.expectEqualDeep(actors[0].position_q12, copies[0].position_q12);
        try std.testing.expectEqualDeep(actors[0].velocity_q12, copies[0].velocity_q12);
        try std.testing.expectEqualDeep(actors[0].rabbit_return, copies[0].rabbit_return);
    }
    try std.testing.expectEqualDeep(row.hops[0].destination, copies[0].position_q12);
}

fn rabbitOrdinaryPacket(alloc: std.mem.Allocator, data: RabbitSource) !@import("battle").counter.Packet {
    const bundle = try battle_fixtures.loadUnitesActorsAlloc(alloc);
    const packet = bundle.value.counterPacket().?;
    try std.testing.expectEqualStrings(data.ordinary.attack_program, packet.meleeEnemy(data.ordinary.id).?.attack_program);
    return packet;
}

test "Rabbit source projectile allocation restores failed startup and captures source placement" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const alloc = arena.allocator();
    const data = try std.json.parseFromSlice(RabbitSource, alloc, @embedFile("fixtures/enemy_rabbit_source.json"), .{ .ignore_unknown_fields = true });
    const Counter = @import("battle").counter;
    const packet = try rabbitOrdinaryPacket(alloc, data.value);
    var actors = [_]host.Actor{
        try host.Actor.init(packet.animations.find("hero").?, .{ 128 * 4096, 13 * 4096, 7 * 4096 }),
        try host.Actor.init(packet.animations.find("killer_rabbit").?, .{ -128 * 4096, 0, 0 }),
    };
    actors[0].position_q12 = .{ 71 * 4096, -9 * 4096, 0 };
    actors[1].position_q12 = .{ -117 * 4096, 11 * 4096, -37 * 4096 };
    actors[1].signals = 0x4242;
    var runtime = host.Runtime{ .actors = &actors, .library = packet.library() };
    const before = actors;
    try std.testing.expectError(error.NoProjectileActor, Counter.Action.beginFor(packet, &runtime, 1, 0, .projectile));
    try std.testing.expectEqualDeep(before, actors);
    var children: [2]?host.Actor = @splat(null);
    runtime.auxiliary = &children;
    const programs = try alloc.dupe(vm.Program, packet.programs.programs);
    var broken = packet;
    broken.programs.programs = programs;
    const invalid = [_]vm.Instruction{ .{ .command = .{ .animation = 65535 } }, .{ .halt = {} } };
    for (programs) |*program| if (std.mem.eql(u8, program.id, data.value.projectile.child_program)) {
        program.instructions = &invalid;
    };
    try std.testing.expectError(error.MissingActorAnimation, Counter.Action.beginFor(broken, &runtime, 1, 0, .projectile));
    try std.testing.expectEqualDeep(before, actors);
    try std.testing.expectEqualDeep([2]?host.Actor{ null, null }, children);
    const unknown_effect = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .id = "invalid_rabbit_callback", .binding = .self } } }, .{ .halt = {} } };
    for (programs) |*program| if (std.mem.eql(u8, program.id, data.value.projectile.child_program)) {
        program.instructions = &unknown_effect;
    };
    try std.testing.expectError(error.UnsupportedActorCommand, Counter.Action.beginFor(broken, &runtime, 1, 0, .projectile));
    try std.testing.expectEqualDeep(before, actors);
    try std.testing.expectEqualDeep([2]?host.Actor{ null, null }, children);
    _ = try Counter.Action.beginFor(packet, &runtime, 1, 0, .projectile);
    try std.testing.expect(children[0] == null and children[1] != null);
    const child = children[1].?;
    try std.testing.expectEqualDeep(actors[0].home_q12, child.home_q12);
    try std.testing.expectEqualDeep([3]i32{ -117 * 4096, 11 * 4096, -81920 }, child.position_q12);
    try std.testing.expectEqual(@as(?u16, 1), child.owner);
    try std.testing.expect(child.animation == 16 and !child.visible and child.has_draw_record);
    try std.testing.expectEqual(@as(u16, 0), actors[1].signals);
}

test "Rabbit source ordinary action records contact return and complete actor release" {
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const data = try std.json.parseFromSlice(RabbitSource, arena.allocator(), @embedFile("fixtures/enemy_rabbit_source.json"), .{ .ignore_unknown_fields = true });
    const Counter = @import("battle").counter;
    const packet = try rabbitOrdinaryPacket(arena.allocator(), data.value);
    var actors = [_]host.Actor{
        try host.Actor.init(packet.animations.find("hero").?, .{ 128 * 4096, 0, 0 }),
        try host.Actor.init(packet.animations.find("killer_rabbit").?, .{ -128 * 4096, 0, 0 }),
    };
    var children: [17]?host.Actor = @splat(null);
    const RabbitSoundObserver = struct {
        fn command(_: *anyopaque, _: u16, request: vm.Command, _: bool) !bool {
            if (request != .sound) return error.UnexpectedRabbitCommand;
            return true;
        }
    };
    var context: u8 = 0;
    var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = packet.library(), .external = .{ .context = &context, .command = RabbitSoundObserver.command } };
    var action = try Counter.Action.beginFor(packet, &runtime, 1, 0, .ordinary_hit);
    var contact: ?u16 = null;
    var returning: ?u16 = null;
    var unlocked: ?u16 = null;
    for (1..180) |update| {
        try action.advance(packet, &runtime);
        if (action.stage == .contact) {
            contact = @intCast(update);
            try action.acknowledgeContact(packet, &runtime);
        }
        if (action.returnReady(runtime)) {
            returning = @intCast(update);
            try action.beginReturn(packet, &runtime);
        }
        for (0..actors.len) |actor| try runtime.stepActor(@intCast(actor));
        for (0..children.len) |slot| if (children[slot] != null) try runtime.stepActor(@intCast(actors.len + slot));
        if (returning != null and unlocked == null and actors[1].highlights == 0) unlocked = @intCast(update);
    }
    try std.testing.expectEqual(@as(?u16, 79), contact);
    try std.testing.expectEqual(@as(?u16, 99), returning);
    try std.testing.expectEqual(@as(?u16, 134), unlocked);
    const Retained = struct { impact_tick: ?u16 = null, return_tick: ?u16 = null, duration: ?u16 = null };
    const retained = try std.json.parseFromSlice([]const Retained, arena.allocator(), @embedFile("fixtures/world_rabbit_ordinary.json"), .{ .ignore_unknown_fields = true });
    var matched: usize = 0;
    for (retained.value) |row| if (row.return_tick != null and row.return_tick.? == 99) {
        try std.testing.expectEqual(row.impact_tick, contact);
        try std.testing.expectEqual(row.return_tick, returning);
        try std.testing.expectEqual(row.duration, unlocked);
        matched += 1;
    };
    try std.testing.expect(matched > 0 and action.stage == .released);
    for (children) |child| try std.testing.expect(child == null);
    try std.testing.expect(actors[0].machine.?.halted and actors[1].machine.?.halted and actors[1].rabbit_return == null);
}
