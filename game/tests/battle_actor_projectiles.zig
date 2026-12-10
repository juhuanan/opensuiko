const std = @import("std");
const a = std.testing.allocator;
const vm = @import("battle").actor_program;
const host = @import("battle").actor_host;
const support = @import("battle_actor_fixtures.zig");
const resource = support.resource;
const Observer = support.Observer;

test "actor projectile callbacks acquire target pose wait for result retain miss velocity and orient sprites" {
    for ([_][]const u8{ "aimed_projectile", "spinning_projectile" }) |effect| {
        for ([_]bool{ false, true }) |hit| {
            var actors = [_]host.Actor{ try host.Actor.init(resource, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 10 * 4096, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
            actors[0].owner = 1;
            actors[1].owner = 2;
            actors[2].animation = 1;
            actors[2].frame = 1;
            var runtime = host.Runtime{ .actors = &actors, .camera_angles = .{ -100, 200, -300 } };
            const code = [_]vm.Instruction{ .{ .command = .{ .effect = .{ .id = effect, .binding = .shared } } }, .{ .command = .{ .motion = .{ .anchor = .owner, .updates = 2, .offset = .{ 0, 0, 0 }, .velocity_q12 = .{ 0, 0, 0 }, .kind = .linear } } }, .{ .halt = {} } };
            try runtime.dispatch(0, 1, .{ .id = "projectile", .instructions = &code });
            try runtime.stepActor(0);
            try std.testing.expectEqual([2]i32{ -4, 3 }, actors[0].offset_destination);
            try std.testing.expectEqual(@as(i16, 1), actors[0].shared_value);
            try runtime.stepActor(0);
            try std.testing.expect(actors[0].movement == null);
            try std.testing.expectEqual([3]i32{ 5 * 4096, 0, 0 }, actors[0].velocity_q12);
            actors[2].frame = 0;
            actors[1].signals = 2 | (if (hit) @as(u16, 16) else 0);
            try runtime.stepActor(0);
            try std.testing.expectEqual(@as(i16, 2), actors[0].shared_value);
            try runtime.stepActor(0);
            if (hit) {
                try std.testing.expectEqual(@as(i16, 99), actors[0].shared_value);
                try std.testing.expect(actors[0].movement == null);
            } else {
                try std.testing.expectEqual(@as(i16, 3), actors[0].shared_value);
                try std.testing.expectEqual(@as(u16, 30), actors[0].movement.?.remaining);
                try std.testing.expectEqual([3]i32{ 160 * 4096, 0, 0 }, actors[0].movement.?.destination);
                for (0..30) |_| try runtime.stepActor(0);
                try std.testing.expectEqual([3]i32{ 160 * 4096, 0, 0 }, actors[0].position_q12);
                try std.testing.expectEqual(@as(i16, 99), actors[0].shared_value);
            }
            try std.testing.expectEqual([2]i32{ -4, 3 }, actors[0].offset_destination);
            const updates: i16 = if (hit) 4 else 34;
            try std.testing.expectEqual([3]i16{ -100, 200, if (std.mem.eql(u8, effect, "aimed_projectile")) -300 else updates *% 512 }, actors[0].draw_angles);
            const angles = actors[0].draw_angles;
            try runtime.stepActor(0);
            try std.testing.expect(actors[0].projectile == null);
            try std.testing.expectEqual(angles, actors[0].draw_angles);
        }
    }
}

test "all seven exported Unite projectile children execute their actual callbacks and teardown" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources };
    const parsed = try @import("zon_load").document.parse(Fixture, a, @embedFile("fixtures/unite_actor_vm.zon"), .{});
    defer parsed.deinit();
    for ([_]struct { member: []const u8, parent: []const u8, end: u16, miss_end: u16 }{
        .{ .member = "kirkis", .parent = "kirkis/unite_11", .end = 18, .miss_end = 48 },
        .{ .member = "sylvina", .parent = "sylvina/unite_11", .end = 18, .miss_end = 48 },
        .{ .member = "stallion", .parent = "stallion/unite_11", .end = 18, .miss_end = 48 },
        .{ .member = "fuma", .parent = "fuma/unite_11", .end = 18, .miss_end = 48 },
        .{ .member = "kage", .parent = "kage/unite_11", .end = 18, .miss_end = 48 },
        .{ .member = "krin", .parent = "krin/unite_10", .end = 9, .miss_end = 9 },
        .{ .member = "eileen", .parent = "eileen/unite_12", .end = 48, .miss_end = 78 },
    }) |case| {
        const parent = parsed.value.programs.find(case.parent).?;
        var child: ?vm.Child = null;
        for (parent.instructions) |instruction| if (instruction == .command and instruction.command == .child) {
            child = instruction.command.child;
            break;
        };
        for ([_]bool{ false, true }) |hit| {
            var actors = [_]host.Actor{ try host.Actor.init(parsed.value.animations.find(case.member).?, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ 0, 0, 0 }) };
            actors[1].animation = 1;
            actors[1].frame = 1;
            if (hit) actors[0].signals = 16;
            var children = [_]?host.Actor{null};
            var observer = Observer{};
            var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = Observer.command } };
            const code = [_]vm.Instruction{ .{ .command = .{ .child = child.? } }, .{ .halt = {} } };
            try runtime.dispatch(0, 1, .{ .id = "spawn", .instructions = &code });
            var ending: usize = 0;
            for (1..101) |update| {
                if (std.mem.eql(u8, case.member, "eileen") and update == 45) actors[0].signals |= 2;
                try runtime.stepActor(2);
                if (children[0] == null) {
                    ending = update;
                    break;
                }
                if (update == 1) try std.testing.expectEqual([2]i32{ -4, 3 }, children[0].?.offset_destination);
            }
            try std.testing.expectEqual(if (hit) case.end else case.miss_end, ending);
            try std.testing.expectEqual(@as(usize, 1), observer.sounds);
            try std.testing.expectEqual(@as(usize, 0), observer.effects);
        }
    }
}

test "Cleo and Ted ranged scripts spawn their source projectile and signal contact" {
    const Fixture = struct { programs: vm.Packet, animations: host.Resources };
    const parsed = try @import("zon_load").document.parse(Fixture, a, @embedFile("fixtures/party_ranged_actor_library.zon"), .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    var ranged_programs = parsed.value.programs;
    ranged_programs.schema = vm.Packet.current_schema;
    try ranged_programs.validate();
    try parsed.value.animations.validate();
    for ([_]struct { name: []const u8, attack: []const u8, back: []const u8, born: usize, contact: usize, retired: usize, ready: usize }{
        .{ .name = "cleo", .attack = "ranged/cleo/attack", .back = "ranged/cleo/return", .born = 26, .contact = 40, .retired = 43, .ready = 92 },
        .{ .name = "ted", .attack = "ranged/ted/attack", .back = "ranged/ted/return", .born = 34, .contact = 48, .retired = 51, .ready = 89 },
    }) |case| {
        var actors = [_]host.Actor{ try host.Actor.init(parsed.value.animations.find(case.name).?, .{ 0, 0, 0 }), try host.Actor.init(resource, .{ -128 * 4096, 0, 0 }) };
        var children = [_]?host.Actor{null};
        var observer = Observer{};
        var runtime = host.Runtime{ .actors = &actors, .auxiliary = &children, .library = .{ .programs = parsed.value.programs, .resources = parsed.value.animations }, .external = .{ .context = &observer, .command = Observer.command } };
        actors[1].animation = 1;
        actors[1].frame = 1;
        try runtime.dispatch(0, 1, parsed.value.programs.find(case.attack).?);
        var born: usize = 0;
        var contact: usize = 0;
        var retired: usize = 0;
        var ready: usize = 0;
        for (1..201) |tick| {
            try runtime.stepActor(0);
            if (children[0] != null) {
                if (born == 0) {
                    born = tick;
                    try std.testing.expectEqual(@as(u16, 17), children[0].?.animation);
                }
                try runtime.stepActor(2);
                if (tick == born) try std.testing.expectEqual([2]i32{ -4, 3 }, children[0].?.offset_destination);
                if (children[0] == null) retired = tick;
            }
            if (contact == 0 and actors[0].signals & 2 != 0) {
                contact = tick;
                actors[0].signals |= 16;
            }
            if (actors[0].signals & 4 != 0) {
                ready = tick;
                break;
            }
        }
        try std.testing.expectEqual(case.born, born);
        try std.testing.expectEqual(case.contact, contact);
        try std.testing.expectEqual(case.retired, retired);
        try std.testing.expectEqual(case.ready, ready);
        try std.testing.expectEqual(@as(usize, 1), observer.sounds);
        try runtime.dispatch(0, 1, parsed.value.programs.find(case.back).?);
        for (0..25) |_| try runtime.stepActor(0);
        try std.testing.expect(actors[0].machine.?.halted);
        try std.testing.expect(actors[0].released);
    }
}
