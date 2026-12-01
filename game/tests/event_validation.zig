const std = @import("std");
const runtime = @import("event_runtime");
const allocator = std.testing.allocator;
const support = @import("event_fixtures.zig");
const load = support.load;
const reviewContent = support.reviewContent;

test "explicit targets must be strictly forward including choice and inventory failures" {
    const commands = [_]runtime.Command{
        .{ .kind = .jump, .target = 4 },
        .{ .kind = .branch_choice, .targets = &.{ 6, 4 } },
        .{ .kind = .battle, .escape_target = 4 },
        .{ .kind = .battle, .defeat_target = 4 },
        .{ .kind = .chest_grant, .failure_target = 4 },
        .{ .kind = .inventory_edit, .inventory = .{ .give = "medicine", .failure_target = 4 } },
    };
    for (commands) |command| {
        try std.testing.expect(command.targetsAreForward(3));
        try std.testing.expect(!command.targetsAreForward(4));
        try std.testing.expect(!command.targetsAreForward(5));
    }
}

test "identity, missing references and malformed cycles fail without mutation" {
    const content = try load(runtime.Content, "game/assets/events/vaa_audience_choice.zon");
    defer content.deinit();
    var story = try runtime.StoryState.init(&.{content.value});
    var instance = try runtime.start(content.value, &story, "vaa_room2_audience");
    const before = instance;
    var changed = content.value;
    changed.content_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expectError(error.EventContentIdentityMismatch, runtime.step(changed, &instance, &story, .{}));
    try std.testing.expect(std.meta.eql(before, instance));

    var missing = content.value;
    var missing_commands = try allocator.dupe(runtime.Command, missing.program("vaa_room2_audience").?.commands);
    defer allocator.free(missing_commands);
    missing_commands[0].text = "missing_text";
    var missing_programs = try allocator.dupe(runtime.Program, missing.programs);
    defer allocator.free(missing_programs);
    missing_programs[0].commands = missing_commands;
    missing.programs = missing_programs;
    try std.testing.expectError(error.UnknownEventText, runtime.validate(missing));
    try std.testing.expect(std.meta.eql(before, instance));

    var cyclic = content.value;
    const cycle_commands = [_]runtime.Command{
        .{ .kind = .continue_tick }, .{ .kind = .jump, .target = 0 }, .{ .kind = .end_stream },
    };
    const cycle_program = [_]runtime.Program{.{
        .id = "cycle",
        .entry = .ordinary,
        .entity = 0,
        .trigger = .none,
        .commands = &cycle_commands,
    }};
    cyclic.programs = &cycle_program;
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    cyclic = try cyclic.prepare(program_arena.allocator());
    var cycle = try runtime.start(cyclic, &story, "cycle");
    const cycle_before = cycle;
    try std.testing.expectError(error.EventCycleBound, runtime.step(cyclic, &cycle, &story, .{}));
    try std.testing.expect(std.meta.eql(cycle_before, cycle));
}

test "event asset lowering keeps serialized identity and resolves combat launch types" {
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const memory = arena.allocator();
    const commands = [_]runtime.Command{
        .{ .kind = .battle, .battle = "encounter" },
        .{ .kind = .battle, .battle = "duel:trial" },
        .{ .kind = .battle, .battle = "war:trial" },
        .{ .kind = .battle, .battle = "ending:credits" },
        .{ .kind = .end_stream },
    };
    const source = reviewContent(&.{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }});
    const bytes = try std.json.Stringify.valueAlloc(memory, source, .{});
    const loaded = try runtime.Content.load(allocator, bytes, .{ .allocate = .alloc_always });
    defer loaded.deinit();
    const program = loaded.value.program("p").?;
    try std.testing.expect(program.sameSource(source.programs[0]));
    try std.testing.expectEqualStrings(bytes, try std.json.Stringify.valueAlloc(memory, loaded.value, .{}));
    const instructions = try program.instructions();
    try std.testing.expectEqualStrings("encounter", instructions[0].operation.start_battle.launch.battle);
    try std.testing.expectEqualStrings("trial", instructions[1].operation.start_battle.launch.duel);
    try std.testing.expectEqualStrings("trial", instructions[2].operation.start_battle.launch.war);
    try std.testing.expectEqual(.ending, std.meta.activeTag(instructions[3].operation.start_battle.launch));
    try std.testing.expect(instructions[4].ends_stream);
}

test "canonical story identities and adjacent upper bytes validate before mutation" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{
        .{ .kind = .story_or, .flag = .{ .id = "scenario_0239", .mask = 32 } },
        .{ .kind = .end_stream },
    };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    content.story_values = &.{
        .{ .id = "scenario_0238", .storage = .scenario, .byte_index = 238, .initial = 7 },
        .{ .id = "scenario_0239", .storage = .scenario, .byte_index = 239, .initial = 8 },
    };
    try runtime.validate(content);
    content = try content.prepare(program_arena.allocator());
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "p");
    const result = try runtime.step(content, &instance, &story, .{});
    try runtime.acknowledge(content, &instance, &story, result.batch.?.id);
    try std.testing.expectEqual(@as(u8, 7), story.scenario[238]);
    try std.testing.expectEqual(@as(u8, 40), story.scenario[239]);

    var mismatched = content;
    mismatched.story_values = &.{.{ .id = "scenario_0001", .storage = .scenario, .byte_index = 0, .initial = 8 }};
    try std.testing.expectError(error.InvalidStoryValue, runtime.validate(mismatched));
    try std.testing.expectError(error.InvalidStoryValue, runtime.StoryState.init(&.{mismatched}));
    try std.testing.expectEqual(@as(u8, 7), story.scenario[238]);
    try std.testing.expectEqual(@as(u8, 40), story.scenario[239]);

    var outside = content;
    outside.story_values = &.{.{ .id = "scenario_0240", .storage = .scenario, .byte_index = 0, .initial = 8 }};
    try std.testing.expectError(error.InvalidStoryValue, runtime.validate(outside));
    try std.testing.expectError(error.InvalidStoryValue, runtime.StoryState.init(&.{outside}));
    try std.testing.expect(!story.matches(&.{.{ .kind = .story_mask_set, .flag = .{ .id = "scenario_0240", .mask = 1 } }}));
    try std.testing.expectEqual(@as(u8, 7), story.scenario[238]);
    try std.testing.expectEqual(@as(u8, 40), story.scenario[239]);
}

test "unterminated programs and invalid cursors fail before mutation" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const unterminated_commands = [_]runtime.Command{.{ .kind = .label }};
    const unterminated_programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &unterminated_commands }};
    const unterminated = reviewContent(&unterminated_programs);
    try std.testing.expectError(error.InvalidEventProgram, runtime.validate(unterminated));
    var story: runtime.StoryState = .{};
    try std.testing.expectError(error.InvalidEventProgram, runtime.StoryState.init(&.{unterminated}));
    try std.testing.expectError(error.InvalidEventProgram, unterminated.prepare(program_arena.allocator()));

    const commands = [_]runtime.Command{ .{ .kind = .label }, .{ .kind = .end_stream } };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }};
    const raw_content = reviewContent(&programs);
    try std.testing.expectError(error.EventContentNotPrepared, runtime.start(raw_content, &story, "p"));
    const content = try raw_content.prepare(program_arena.allocator());
    var instance = try runtime.start(content, &story, "p");
    instance.execution.pc = commands.len;
    const before = instance;
    try std.testing.expectError(error.InvalidEventCursor, runtime.step(content, &instance, &story, .{}));
    try std.testing.expect(std.meta.eql(before, instance));
}

test "event runtime rejects unknown formats and classifies commands" {
    var content = reviewContent(&.{});
    content.schema = "suikoden-event-ir/31";
    try std.testing.expectError(error.UnsupportedEventSchema, content.validate());

    try std.testing.expectEqual(runtime.Command.Category.control_flow, (runtime.Command{ .kind = .jump }).category());
    try std.testing.expectEqual(runtime.Command.Category.wait, (runtime.Command{ .kind = .wait_for_accept }).category());
    try std.testing.expectEqual(runtime.Command.Category.dialogue, (runtime.Command{ .kind = .open_box }).category());
    try std.testing.expectEqual(runtime.Command.Category.camera_visual, (runtime.Command{ .kind = .camera_push }).category());
    try std.testing.expectEqual(runtime.Command.Category.actor_track, (runtime.Command{ .kind = .queue_track }).category());
    try std.testing.expectEqual(runtime.Command.Category.party_inventory, (runtime.Command{ .kind = .party_join }).category());
    try std.testing.expectEqual(runtime.Command.Category.transition, (runtime.Command{ .kind = .battle }).category());
    try std.testing.expectEqual(runtime.Command.Category.story_flag, (runtime.Command{ .kind = .story_or }).category());
    try std.testing.expectEqual(runtime.Command.Category.service_minigame, (runtime.Command{ .kind = .fixed_dice }).category());
    try std.testing.expectEqual(runtime.Command.Category.source_record, (runtime.Command{ .kind = .source_move_batch }).category());
}
