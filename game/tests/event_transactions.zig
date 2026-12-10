const std = @import("std");
const runtime = @import("event_runtime");
const allocator = std.testing.allocator;
const support = @import("event_fixtures.zig");
const load = support.load;
const roundTrip = support.roundTrip;
const Host = support.Host;
const HostSnapshot = support.HostSnapshot;
const completions = support.completions;
const reviewContent = support.reviewContent;

const Vb6Fixture = struct {
    schema: []const u8,
    program: []const u8,
    initial_story: struct { byte_15: u8, byte_19: u8 },
    initial_active_party_count: u8,
    initial_party: [6]u8,
    expected: struct {
        story_byte_15: u8,
        party: [6]u8,
        descriptor_0_flags: u8,
        descriptor_1_flags: u8,
        completed: bool,
        placed_character_visibility_count_before: u8,
        placed_character_visibility_count_after_byte_19_mask_8: u8,
    },
    independent_witnesses: []const []const u8,
};

fn hostFromSnapshot(snapshot: HostSnapshot) Host {
    return .{
        .instance = snapshot.instance,
        .applied = snapshot.applied,
        .party = snapshot.party,
        .active_party_count = snapshot.active_party_count,
        .descriptor_flags = snapshot.descriptor_flags,
        .story_effect_applications = snapshot.story_effect_applications,
        .effect_count = snapshot.effect_count,
        .effects = snapshot.effects,
    };
}

fn visiblePlaced(content: runtime.Content, story: *const runtime.StoryState) u8 {
    var count: u8 = 0;
    for (content.actors) |actor| if (actor.x < 1000 and runtime.actorVisible(story, actor)) {
        count += 1;
    };
    return count;
}

test "VB6 arrival and conditional population use the same core and preserve area party order" {
    const fixture = try load(Vb6Fixture, "game/tests/fixtures/synthetic/events/vb6_room6_arrival.zon");
    defer fixture.deinit();
    const content = try load(runtime.Content, "game/assets/events/vb6_room6_arrival.zon");
    defer content.deinit();
    try std.testing.expectEqual(@as(usize, 26), content.value.actors.len);
    const placed = [_]struct { id: []const u8, x: i32, y: i32 }{
        .{ .id = "vb6_r06_e33_char_154", .x = 216, .y = 144 },
        .{ .id = "vb6_r06_e34_char_154", .x = 272, .y = 232 },
        .{ .id = "vb6_r06_e35_char_153", .x = 64, .y = 192 },
    };
    var staged_count: usize = 0;
    for (content.value.actors) |actor| {
        var is_placed = false;
        for (placed) |expected| if (std.mem.eql(u8, actor.id, expected.id)) {
            try std.testing.expectEqual(expected.x, actor.x);
            try std.testing.expectEqual(expected.y, actor.y);
            is_placed = true;
        };
        if (!is_placed) {
            try std.testing.expectEqual(@as(i32, 2032), actor.x);
            try std.testing.expectEqual(@as(i32, 2032), actor.y);
            staged_count += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 23), staged_count);
    var story = try runtime.StoryState.init(&.{content.value});
    for ([_]u8{ 0, 0x20, 0x28 }) |value| {
        story.scenario[15] = value;
        try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, fixture.value.program));
    }
    story.scenario[15] = fixture.value.initial_story.byte_15;
    story.scenario[19] = fixture.value.initial_story.byte_19;
    try std.testing.expectEqual(fixture.value.expected.placed_character_visibility_count_before, visiblePlaced(content.value, &story));
    var host: Host = .{
        .instance = try runtime.start(content.value, &story, fixture.value.program),
        .party = fixture.value.initial_party,
        .active_party_count = fixture.value.initial_active_party_count,
    };
    const ids = completions(content.value, false);
    var steps: usize = 0;
    while (steps < 128) : (steps += 1) {
        const result = try host.pump(content.value, &story, .{
            .completions = ids[0 .. 7 + content.value.actors.len + content.value.texts.len],
            .confirm = true,
        });
        if (host.instance.execution.pc == 9 and host.instance.execution.wait != null) {
            try std.testing.expectEqual(runtime.Status.waiting, result.status);
            try std.testing.expectEqual(@as(u8, 8), story.scenario[15]);
            break;
        }
    }
    try std.testing.expectEqual(@as(u16, 9), host.instance.execution.pc);
    const ready = completions(content.value, true);
    while (steps < 128) : (steps += 1) {
        const result = try host.pump(content.value, &story, .{
            .completions = ready[0 .. 8 + content.value.actors.len + content.value.texts.len],
            .confirm = true,
        });
        if (result.status == .completed) break;
    }
    try std.testing.expect(steps < 128);
    try std.testing.expectEqual(fixture.value.expected.story_byte_15, story.scenario[15]);
    try std.testing.expectEqual(fixture.value.expected.party, host.party);
    try std.testing.expectEqual(fixture.value.expected.descriptor_0_flags, host.descriptor_flags[0]);
    try std.testing.expectEqual(fixture.value.expected.descriptor_1_flags, host.descriptor_flags[1]);
    try std.testing.expectEqual(@as(u8, 1), host.story_effect_applications);
    try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, fixture.value.program));
    story.scenario[19] = 8;
    try std.testing.expectEqual(fixture.value.expected.placed_character_visibility_count_after_byte_19_mask_8, visiblePlaced(content.value, &story));
}

const TransactionFixture = struct {
    schema: []const u8,
    program: []const u8,
    boundary: []const u8,
    before_apply: struct { pending: bool, applied_receipt: bool, story_byte_15: u8 },
    after_apply_before_ack: struct { pending: bool, applied_receipt: bool, story_byte_15: u8 },
    after_ack: struct { pending: bool, applied_receipt: bool, story_byte_15: u8 },
    required_atomic_snapshot: []const []const u8,
    expected_story_effect_applications: u8,
};

test "VB6 snapshots before apply after apply before ack and after ack are exactly once" {
    const fixture = try load(TransactionFixture, "game/tests/fixtures/synthetic/events/vb6_room6_arrival_1.zon");
    defer fixture.deinit();
    try std.testing.expectEqual(@as(usize, 4), fixture.value.required_atomic_snapshot.len);
    const content = try load(runtime.Content, "game/assets/events/vb6_room6_arrival.zon");
    defer content.deinit();
    var story = try runtime.StoryState.init(&.{content.value});
    story.scenario[15] = 8;
    var host: Host = .{
        .instance = try runtime.start(content.value, &story, fixture.value.program),
        .party = .{ 6, 35, 38, 32, 70, 0xFF },
    };
    const ready = completions(content.value, true);
    const input: runtime.Input = .{
        .completions = ready[0 .. 8 + content.value.actors.len + content.value.texts.len],
        .confirm = true,
    };
    while (host.instance.execution.pc != 26) _ = try host.pump(content.value, &story, input);
    const pending = try runtime.step(content.value, &host.instance, &story, input);
    const batch = pending.batch.?;
    try std.testing.expectEqual(@as(u16, 26), batch.effects[0].origin);
    try std.testing.expect(host.applied != batch.id);
    try std.testing.expectEqual(fixture.value.before_apply.story_byte_15, story.scenario[15]);

    var before = try roundTrip(HostSnapshot, host.snapshot(story));
    defer before.deinit();
    var before_host = hostFromSnapshot(before.value);
    const repeated_before = try runtime.step(content.value, &before_host.instance, &before.value.story, input);
    try std.testing.expectEqual(batch.id, repeated_before.batch.?.id);
    try std.testing.expectEqual(batch.effects[0].origin, repeated_before.batch.?.effects[0].origin);
    try std.testing.expectEqual(fixture.value.before_apply.story_byte_15, before.value.story.scenario[15]);

    try before_host.apply(batch);
    try std.testing.expectEqual(batch.id, before_host.applied.?);
    try std.testing.expectEqual(fixture.value.after_apply_before_ack.story_byte_15, story.scenario[15]);
    var applied = try roundTrip(HostSnapshot, before_host.snapshot(story));
    defer applied.deinit();
    var applied_host = hostFromSnapshot(applied.value);
    const repeated_applied = try runtime.step(content.value, &applied_host.instance, &applied.value.story, input);
    try std.testing.expectEqual(batch.id, repeated_applied.batch.?.id);
    try std.testing.expectEqual(fixture.value.after_apply_before_ack.story_byte_15, applied.value.story.scenario[15]);

    try applied_host.acknowledge(content.value, &applied.value.story, batch.id);
    try std.testing.expect(applied_host.instance.pending == null);
    try std.testing.expectEqual(fixture.value.after_ack.story_byte_15, applied.value.story.scenario[15]);
    var acknowledged = try roundTrip(HostSnapshot, applied_host.snapshot(applied.value.story));
    defer acknowledged.deinit();
    var finished_host = hostFromSnapshot(acknowledged.value);
    _ = try finished_host.pump(content.value, &acknowledged.value.story, input);
    try std.testing.expect(!finished_host.instance.execution.active);
    try std.testing.expectEqual(fixture.value.expected_story_effect_applications, finished_host.story_effect_applications);
}

test "wheel music emits an isolated receipt" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{ .{ .kind = .field_music, .music = .wheel }, .{ .kind = .end_stream } };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    content.schema = runtime.schema;
    try content.validate();
    content = try content.prepare(program_arena.allocator());
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "p");
    const batch = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expectEqual(@as(u8, 1), batch.effect_count);
    try std.testing.expectEqual(.wheel, batch.effects[0].music.?);
    try runtime.acknowledge(content, &instance, &story, batch.id);
}

test "scene experience emits an isolated receipt" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{ .{ .kind = .party_gain_experience }, .{ .kind = .party_lose_experience }, .{ .kind = .end_stream } };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    content.schema = runtime.schema;
    try content.validate();
    content = try content.prepare(program_arena.allocator());
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "p");
    const first = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expectEqual(@as(u8, 1), first.effect_count);
    try std.testing.expectEqual(.party_gain_experience, first.effects[0].kind);
    try runtime.acknowledge(content, &instance, &story, first.id);
    const second = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expectEqual(.party_lose_experience, second.effects[0].kind);
}

test "item overload holds its isolated receipt until the modal closes" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{ .{ .kind = .item_overload, .item_name = "medicine" }, .{ .kind = .end_stream } };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    content.schema = runtime.schema;
    content = try content.prepare(program_arena.allocator());
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "p");
    const request = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expect(instance.pendingItemOverload());
    try std.testing.expectEqual(@as(u8, 1), request.effect_count);
    const repeated = (try runtime.step(content, &instance, &story, .{ .confirm = true })).batch.?;
    try std.testing.expectEqual(request.id, repeated.id);
    try runtime.acknowledge(content, &instance, &story, request.id);
    try std.testing.expect(!instance.pendingItemOverload());
    try std.testing.expectError(error.NoPendingEventBatch, runtime.acknowledge(content, &instance, &story, request.id));
}
