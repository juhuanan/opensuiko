const std = @import("std");
const runtime = @import("event_runtime");
const allocator = std.testing.allocator;
const support = @import("event_fixtures.zig");
const load = support.load;
const roundTrip = support.roundTrip;
const CoreSnapshot = support.CoreSnapshot;
const completions = support.completions;
const reviewContent = support.reviewContent;

test "choice local state and branch target survive content-identical snapshot" {
    const content = try load(runtime.Content, "game/assets/events/vaa_audience_choice.zon");
    defer content.deinit();
    var story = try runtime.StoryState.init(&.{content.value});
    var instance = try runtime.start(content.value, &story, "vaa_room2_audience");
    const ready = completions(content.value, true);
    const input: runtime.Input = .{
        .completions = ready[0 .. 8 + content.value.actors.len + content.value.texts.len],
        .confirm = true,
    };
    while (instance.execution.wait == null or instance.execution.wait.?.kind != .choice) {
        const result = try runtime.step(content.value, &instance, &story, input);
        if (result.batch) |batch| try runtime.acknowledge(content.value, &instance, &story, batch.id);
    }
    var saved = try roundTrip(CoreSnapshot, .{ .instance = instance, .story = story });
    defer saved.deinit();
    const result = try runtime.step(content.value, &saved.value.instance, &saved.value.story, .{
        .choice = 1,
        .choice_confirmed = true,
    });
    try std.testing.expectEqual(runtime.Status.running, result.status);
    try std.testing.expectEqual(@as(u1, 1), saved.value.instance.execution.choice);
    var selected = try roundTrip(CoreSnapshot, saved.value);
    defer selected.deinit();
    const program = content.value.program("vaa_room2_audience").?;
    while (program.commands[selected.value.instance.execution.pc].kind != .branch_choice) {
        const next = try runtime.step(content.value, &selected.value.instance, &selected.value.story, input);
        if (next.batch) |batch| try runtime.acknowledge(content.value, &selected.value.instance, &selected.value.story, batch.id);
    }
    const target = program.commands[selected.value.instance.execution.pc].target.?;
    _ = try runtime.step(content.value, &selected.value.instance, &selected.value.story, input);
    try std.testing.expectEqual(target, selected.value.instance.execution.pc);
}

test "typed text queue waits preserve whether the queue is released" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const source = reviewContent(&.{.{
        .id = "p",
        .entry = .ordinary,
        .entity = 0,
        .trigger = .none,
        .commands = &.{
            .{ .kind = .wait_text_queue_empty },
            .{ .kind = .wait_text_queue_drain_and_release },
            .{ .kind = .end_stream },
        },
    }});
    const content = try source.prepare(arena.allocator());
    const instructions = try content.program("p").?.instructions();
    var story: runtime.StoryState = .{};
    var instance = try runtime.start(content, &story, "p");
    for (instructions[0..2], 0..) |instruction, index| {
        const wait = instruction.operation.wait;
        try std.testing.expectEqual(index == 1, wait.release_party_queue);
        try std.testing.expectEqual(.text_queue, wait.condition.kind);
        try std.testing.expectEqual(.waiting, (try runtime.step(content, &instance, &story, .{})).status);
        try std.testing.expectEqual(index, instance.execution.pc);
        try std.testing.expect((try runtime.step(content, &instance, &story, .{ .completions = &.{"text_queue"} })).batch == null);
        try std.testing.expectEqual(index + 1, instance.execution.pc);
    }
}

test "blocked open emits staged close once and rechecks after acknowledgement" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{
        .{ .kind = .continue_tick },
        .{ .kind = .close_box, .box = 0 },
        .{ .kind = .open_box, .box = 0, .requires = .{ .kind = .box_closed, .id = "box_0" } },
        .{ .kind = .end_stream },
    };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    const raw_content = reviewContent(&programs);
    const content = try raw_content.prepare(program_arena.allocator());
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "p");
    const closed = try runtime.step(content, &instance, &story, .{});
    try std.testing.expectEqual(runtime.Status.running, closed.status);
    try std.testing.expectEqual(@as(u16, 1), closed.batch.?.effect_count);
    try std.testing.expect(closed.batch.?.effects[0].kind == .close_box);
    try std.testing.expectEqual(@as(u16, 1), closed.batch.?.effects[0].origin);
    try std.testing.expectEqual(@as(u16, 0), instance.execution.pc);
    try std.testing.expectEqual(@as(u16, 2), instance.pending.?.next.pc);
    const batch_id = closed.batch.?.id;

    const retry = try runtime.step(content, &instance, &story, .{});
    try std.testing.expectEqual(batch_id, retry.batch.?.id);
    try std.testing.expectEqual(@as(u16, 1), retry.batch.?.effect_count);
    try std.testing.expectError(error.EventBatchIdentityMismatch, runtime.acknowledge(content, &instance, &story, batch_id + 1));
    try std.testing.expectEqual(batch_id, instance.pending.?.batch.id);
    try runtime.acknowledge(content, &instance, &story, batch_id);
    try std.testing.expectEqual(@as(u16, 2), instance.execution.pc);
    try std.testing.expectError(error.NoPendingEventBatch, runtime.acknowledge(content, &instance, &story, batch_id));

    const still_closed = try runtime.step(content, &instance, &story, .{});
    try std.testing.expectEqual(runtime.Status.waiting, still_closed.status);
    try std.testing.expect(still_closed.batch == null);
    try std.testing.expectEqual(@as(u16, 2), instance.execution.pc);
    const opened = try runtime.step(content, &instance, &story, .{ .completions = &.{"box_0"} });
    try std.testing.expectEqual(@as(u16, 2), opened.batch.?.effect_count);
    try std.testing.expect(opened.batch.?.effects[0].kind == .open_box);
    try std.testing.expect(opened.batch.?.effects[1].kind == .end_stream);
    try runtime.acknowledge(content, &instance, &story, opened.batch.?.id);
    try std.testing.expect(!instance.execution.active);
}
