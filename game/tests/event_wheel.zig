const std = @import("std");
const runtime = @import("event_runtime");
const allocator = std.testing.allocator;
const support = @import("event_fixtures.zig");
const roundTrip = support.roundTrip;
const reviewContent = support.reviewContent;

test "wheel motion branches all seven results under the existing reloop policy" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{
        .{ .kind = .wheel_spin },
        .{ .kind = .branch_wheel, .targets = &.{ 2, 4, 6, 8, 10, 12, 14 } },
        .{ .kind = .cue, .cue = 0 },
        .{ .kind = .end_stream },
        .{ .kind = .cue, .cue = 1 },
        .{ .kind = .end_stream },
        .{ .kind = .cue, .cue = 2 },
        .{ .kind = .end_stream },
        .{ .kind = .cue, .cue = 3 },
        .{ .kind = .end_stream },
        .{ .kind = .cue, .cue = 4 },
        .{ .kind = .end_stream },
        .{ .kind = .cue, .cue = 5 },
        .{ .kind = .end_stream },
        .{ .kind = .cue, .cue = 6 },
        .{ .kind = .end_stream },
    };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    for ([_]?bool{ null, true }) |forward| {
        content.forward_branches = forward;
        try content.validate();
        content = try content.prepare(program_arena.allocator());
        for (0..7) |outcome| {
            var story = try runtime.StoryState.init(&.{content});
            var instance = try runtime.start(content, &story, "p");
            instance.execution.reloop = true;
            const spin = (try runtime.step(content, &instance, &story, .{})).batch.?;
            try std.testing.expectEqual(@as(u8, 1), spin.effect_count);
            try std.testing.expectEqual(.wheel_spin, spin.effects[0].kind);
            try runtime.acknowledge(content, &instance, &story, spin.id);
            const before = instance;
            try std.testing.expectError(error.WheelResultNotReady, runtime.step(content, &instance, &story, .{}));
            try std.testing.expectEqualDeep(before, instance);
            const branch = (try runtime.step(content, &instance, &story, .{ .wheel_outcome = @intCast(outcome) })).batch.?;
            try std.testing.expectEqual(@as(u16, @intCast(outcome)), branch.effects[0].cue.?);
            try runtime.acknowledge(content, &instance, &story, branch.id);
            try std.testing.expect(!instance.execution.active);
            if (content.hasBranchHistory()) {
                var history: runtime.CommandHistory = .{ .commands = &commands, .execution = instance.execution };
                const expected = [_]u16{ 0, 1, @intCast(2 + outcome * 2), @intCast(3 + outcome * 2) };
                for (expected) |index| try std.testing.expectEqual(index, history.next().?.index);
                try std.testing.expect(history.next() == null);
                const restored = try roundTrip(runtime.Instance, instance);
                defer restored.deinit();
                try restored.value.validate(content);
                var invalid = restored.value;
                invalid.execution.path.?.edges[0].target = @intCast(2 + ((outcome + 1) % 7) * 2);
                try std.testing.expectError(error.InvalidEventBranchHistory, invalid.validate(content));
            }
        }
    }
}

test "wheel branch paths keep actor cleanup separate and reject a leaking arm" {
    var commands = [_]runtime.Command{
        .{ .kind = .spawn_actor, .actor = "proxy" },
        .{ .kind = .branch_wheel, .targets = &.{ 2, 4, 4, 4, 4, 4, 4 } },
        .{ .kind = .release_actor, .actor = "proxy" },
        .{ .kind = .end_stream },
        .{ .kind = .place_actor, .actor = "proxy", .x = 168, .y = 272 },
        .{ .kind = .release_actor, .actor = "proxy" },
        .{ .kind = .end_stream },
    };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 2, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    content.forward_branches = true;
    content.actors = &.{.{ .id = "proxy" }};
    try content.validate();
    commands[5] = .{ .kind = .label };
    try std.testing.expectError(error.InvalidEventActorLifetime, content.validate());
}

test "wheel complete source spin and return programs pass native admission" {
    const parsed = try @import("zon_load").parseFromSlice(runtime.Content, allocator, @import("wheel_data").event_zon, .{});
    defer parsed.deinit();
    var wheel_programs = parsed.value;
    wheel_programs.schema = runtime.schema;
    wheel_programs.forward_branches = true;
    try wheel_programs.validate();
    try std.testing.expectEqual(@as(usize, 4), parsed.value.programs.len);
    try std.testing.expectEqual(@as(usize, 141), parsed.value.programs[0].commands.len);
    try std.testing.expectEqual(@as(usize, 20), parsed.value.programs[1].commands.len);
    try std.testing.expectEqual(@as(usize, 141), parsed.value.programs[2].commands.len);
    for (parsed.value.programs[0..3], [_]i32{ 160, 0, 160 }) |program, initial_y| {
        var cameras: usize = 0;
        for (program.commands, 0..) |command, index| {
            if (command.kind != .set_camera) continue;
            try std.testing.expectEqual(@as(?i32, 16), command.x);
            try std.testing.expectEqual(@as(?i32, initial_y), command.y);
            try std.testing.expectEqual(.hide_hero, program.commands[index + 1].kind);
            cameras += 1;
        }
        try std.testing.expectEqual(@as(usize, 1), cameras);
    }
}

test "wheel timed controls preserve zero operand and reject durations above one byte" {
    var commands = [_]runtime.Command{ .{ .kind = .wheel_turn, .updates = 0 }, .{ .kind = .end_stream } };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    content.schema = runtime.schema;
    try content.validate();
    commands[0].updates = 255;
    try content.validate();
    commands[0].updates = 256;
    try std.testing.expectError(error.InvalidEventCommand, content.validate());
}
