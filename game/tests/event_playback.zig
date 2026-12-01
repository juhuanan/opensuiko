const std = @import("std");
const runtime = @import("event_runtime");
const adapter = @import("opening_event_adapter");
const audience = @import("opening_audience");
const allocator = std.testing.allocator;
const support = @import("event_fixtures.zig");
const load = support.load;
const roundTrip = support.roundTrip;
const CoreSnapshot = support.CoreSnapshot;
const Host = support.Host;
const reviewContent = support.reviewContent;

test "wandering residents use the field roll thresholds and turn inside their home range" {
    const actors = @import("field_actors");
    const Rolls = struct {
        values: []const u15,
        cursor: usize = 0,

        pub fn int(self: *@This(), comptime T: type) T {
            defer self.cursor += 1;
            return self.values[self.cursor];
        }
    };
    var rolls: Rolls = .{ .values = &.{ 203, 202, 8190, 0, 8191, 6552, 0, 8191, 6553, 0, 8191, 32767 } };
    try std.testing.expectEqual(@as(?u2, null), actors.wanderDirection(&rolls, 2));
    try std.testing.expectEqual(@as(?u2, 2), actors.wanderDirection(&rolls, 2));
    try std.testing.expectEqual(@as(?u2, 0), actors.wanderDirection(&rolls, 2));
    try std.testing.expectEqual(@as(?u2, 1), actors.wanderDirection(&rolls, 2));
    try std.testing.expectEqual(@as(?u2, 1), actors.wanderDirection(&rolls, 2));
    try std.testing.expectEqual(rolls.values.len, rolls.cursor);
    var resident: actors.Definition = .{ .id = "resident", .resource = "local", .graphic = "local", .entity = 0, .slot = 0, .x = 80, .y = 80, .speed = 1, .variant = 0, .auto_animate = false, .conditions = &.{}, .wandering = .near_home };
    try std.testing.expectEqual(@as(u2, 3), actors.boundedDirection(2, .{ .x = 32, .y = 80, .speed = 1 }, resident, 160, 160));
    try std.testing.expectEqual(@as(u2, 1), actors.boundedDirection(0, .{ .x = 80, .y = 128, .speed = 1 }, resident, 160, 160));
    resident.x = 24;
    try std.testing.expectEqual(@as(u2, 3), actors.boundedDirection(2, .{ .x = 24, .y = 80, .speed = 1 }, resident, 160, 160));
    resident.wandering = .room;
    try std.testing.expectEqual(@as(u2, 2), actors.boundedDirection(2, .{ .x = 24, .y = 80, .speed = 1 }, resident, 160, 160));
}

test "recruitment registration refreshes the castle tier" {
    var story: runtime.StoryState = .{ .castle_tier = 1 };
    @memset(story.recruit_flags[0..24], 1);
    story.toggleRecruit(24, false);
    try std.testing.expectEqual(@as(u8, 1), story.castle_tier);
    story.scenario[15] = 2;
    story.toggleRecruit(25, true);
    try std.testing.expectEqual(@as(u8, 1), story.castle_tier);
    story.toggleRecruit(25, false);
    try std.testing.expectEqual(@as(u8, 2), story.castle_tier);
}

test "camera push holds the issuing command and checks its operands" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const request: runtime.camera_push.Request = .{ .dx = -16, .dy = -8, .updates = 8, .repeats = 1 };
    var commands = [_]runtime.Command{
        .{ .kind = .camera_push, .push = request, .wait = .{ .kind = .camera_push, .id = "camera_push" } },
        .{ .kind = .end_stream },
    };
    var content: runtime.Content = .{
        .schema = runtime.schema,
        .id = "push_control",
        .content_sha256 = "0000000000000000000000000000000000000000000000000000000000000000",
        .forward_branches = true,
        .programs = &.{.{ .id = "push", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }},
    };
    content = try content.prepare(program_arena.allocator());
    try content.validate();
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "push");
    const first = try runtime.step(content, &instance, &story, .{});
    try std.testing.expectEqual(.camera_push, first.batch.?.slice()[0].kind);
    try runtime.acknowledge(content, &instance, &story, first.batch.?.id);
    const waiting = try runtime.step(content, &instance, &story, .{});
    try std.testing.expect(waiting.batch == null and instance.execution.pc == 1 and instance.execution.active);
    var malformed = instance;
    malformed.execution.wait.?.id = "other_clock";
    try std.testing.expectError(error.InvalidEventWait, malformed.validate(content));
    const completed = try runtime.step(content, &instance, &story, .{ .completions = &.{"camera_push"} });
    try std.testing.expectEqual(.end_stream, completed.batch.?.slice()[0].kind);
    try runtime.acknowledge(content, &instance, &story, completed.batch.?.id);
    try std.testing.expect(!instance.execution.active);
    content.schema = runtime.schema;
    commands[0].push.?.repeats = 0;
    try std.testing.expectError(error.InvalidEventCommand, content.validate());
    const legacy = try std.json.Stringify.valueAlloc(allocator, runtime.Command{ .kind = .end_stream }, .{});
    defer allocator.free(legacy);
    try std.testing.expect(std.mem.indexOf(u8, legacy, "\"push\"") == null);
}

test "battle dice and party selection requests remain isolated across a core restart" {
    for ([_]runtime.Command{ .{ .kind = .battle, .battle = "trial" }, .{ .kind = .fixed_dice }, .{ .kind = .party_select } }) |request| {
        const commands: []const runtime.Command = &.{
            .{ .kind = .continue_tick },
            .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 1 } },
            request,
            .{ .kind = .story_or, .flag = .{ .id = "scenario_0001", .mask = 2 } },
            .{ .kind = .end_stream },
        };
        var content: runtime.Content = .{
            .schema = runtime.schema,
            .id = "battle_test",
            .content_sha256 = "0000000000000000000000000000000000000000000000000000000000000000",
            .story_values = &.{.{ .id = "scenario_0001", .storage = .scenario, .byte_index = 1, .initial = 0 }},
            .programs = &.{.{ .id = "battle_test", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = commands }},
        };
        var program_arena = std.heap.ArenaAllocator.init(allocator);
        defer program_arena.deinit();
        content = try content.prepare(program_arena.allocator());
        var story = try runtime.StoryState.init(&.{content});
        var instance = try runtime.start(content, &story, "battle_test");
        const prefix = (try runtime.step(content, &instance, &story, .{})).batch.?;
        try std.testing.expectEqual(@as(u16, 1), prefix.effect_count);
        try runtime.acknowledge(content, &instance, &story, prefix.id);
        try std.testing.expect((try runtime.step(content, &instance, &story, .{ .mode_ready = false })).batch == null);
        const battle = (try runtime.step(content, &instance, &story, .{})).batch.?;
        try std.testing.expectEqual(request.kind == .fixed_dice, instance.pendingFixedDice());
        try std.testing.expectEqual(request.kind == .party_select, instance.pendingPartySelect());
        if (request.kind == .battle) try std.testing.expectEqualStrings("trial", instance.pendingBattle().?);
        var restored = try roundTrip(CoreSnapshot, .{ .instance = instance, .story = story });
        defer restored.deinit();
        const saved = &restored.value;
        try std.testing.expectEqual(battle.id, (try runtime.step(content, &saved.instance, &saved.story, .{ .confirm = true })).batch.?.id);
        try std.testing.expectEqual(@as(u8, 1), saved.story.scenario[1]);
        var forged = saved.instance;
        forged.pending.?.batch.effects[0].kind = .end_stream;
        try std.testing.expectError(error.InvalidEventBatch, forged.validate(content));
        try runtime.acknowledge(content, &saved.instance, &saved.story, battle.id);
        const continuation = (try runtime.step(content, &saved.instance, &saved.story, .{})).batch.?;
        try runtime.acknowledge(content, &saved.instance, &saved.story, continuation.id);
        try std.testing.expectEqual(@as(u8, 3), saved.story.scenario[1]);
        try std.testing.expect(!saved.instance.execution.active);
    }
}

test "village world exit commits its story prefix before waiting and resumes once" {
    const parsed = try load(runtime.Content, "game/assets/events/vb6_room0_world_exit.zon");
    defer parsed.deinit();
    const content = parsed.value;
    var story = try runtime.StoryState.init(&.{content});
    story.scenario[39] = 0x80;
    var instance = try runtime.start(content, &story, "vb6_room0_world_exit");
    const prefix = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expectEqual(.story_or, prefix.effects[0].kind);
    try std.testing.expectEqual(@as(u8, 0x80), story.scenario[39]);
    var before_ack = try roundTrip(CoreSnapshot, .{ .instance = instance, .story = story });
    defer before_ack.deinit();
    try std.testing.expectError(error.EventBatchIdentityMismatch, runtime.acknowledge(content, &before_ack.value.instance, &before_ack.value.story, prefix.id + 1));
    try runtime.acknowledge(content, &before_ack.value.instance, &before_ack.value.story, prefix.id);
    try std.testing.expectEqual(@as(u8, 0x90), before_ack.value.story.scenario[39]);
    try std.testing.expectError(error.NoPendingEventBatch, runtime.acknowledge(content, &before_ack.value.instance, &before_ack.value.story, prefix.id));
    try std.testing.expectEqual(.waiting, (try runtime.step(content, &before_ack.value.instance, &before_ack.value.story, .{})).status);
    var waiting = try roundTrip(CoreSnapshot, before_ack.value);
    defer waiting.deinit();
    try std.testing.expectEqual(.waiting, (try runtime.step(content, &waiting.value.instance, &waiting.value.story, .{})).status);
    const exit = (try runtime.step(content, &waiting.value.instance, &waiting.value.story, .{ .completions = &.{"dialogue_flags"} })).batch.?;
    try std.testing.expectEqual(.world_transition, exit.effects[0].kind);
    try std.testing.expectEqualStrings("region_b", exit.effects[0].destination.?);
    try std.testing.expectEqual(@as(?i32, 86), exit.effects[0].x);
    try std.testing.expectEqual(@as(?i32, 85), exit.effects[0].y);
    var forged = waiting.value.instance;
    forged.pending.?.batch.effects[0].x = 87;
    try std.testing.expectError(error.InvalidEventBatch, forged.validate(content));
    try std.testing.expectError(error.EventBatchIdentityMismatch, runtime.acknowledge(content, &waiting.value.instance, &waiting.value.story, prefix.id));
    try runtime.acknowledge(content, &waiting.value.instance, &waiting.value.story, exit.id);
    try std.testing.expectEqual(.completed, (try runtime.step(content, &waiting.value.instance, &waiting.value.story, .{})).status);
    try std.testing.expectEqual(@as(u8, 0x90), waiting.value.story.scenario[39]);
}

test "castle tier branches resume at the matching transition" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    var commands = [_]runtime.Command{
        .{ .kind = .branch_castle_tier, .targets = &.{ 1, 3, 5 } },
        .{ .kind = .room_transition, .destination = "lower", .x = 8, .y = 8 },
        .{ .kind = .end_stream },
        .{ .kind = .room_transition, .destination = "middle", .x = 8, .y = 8 },
        .{ .kind = .end_stream },
        .{ .kind = .room_transition, .destination = "upper", .x = 8, .y = 8 },
    };
    const raw_content: runtime.Content = .{
        .schema = runtime.schema,
        .forward_branches = true,
        .id = "castle_entry",
        .content_sha256 = "0000000000000000000000000000000000000000000000000000000000000000",
        .programs = &.{.{ .id = "castle_entry", .entry = .ordinary, .entity = 0, .trigger = .none, .commands = &commands }},
    };
    for ([_]?u8{ null, 1 }) |first_tier| {
        commands[0].parameter = first_tier;
        const content = try raw_content.prepare(program_arena.allocator());
        const destinations: [5][]const u8 = if (first_tier != null)
            .{ "lower", "lower", "middle", "upper", "upper" }
        else
            .{ "lower", "lower", "lower", "middle", "upper" };
        for (destinations, 0..) |room, tier| {
            var story = try runtime.StoryState.init(&.{content});
            story.castle_tier = @intCast(tier);
            var instance = try runtime.start(content, &story, "castle_entry");
            _ = try runtime.step(content, &instance, &story, .{});
            const result = try runtime.step(content, &instance, &story, .{ .completions = &.{"dialogue_flags"} });
            const batch = result.batch orelse return error.MissingCastleTransition;
            try std.testing.expectEqual(1, batch.effect_count);
            try std.testing.expectEqualStrings(room, batch.effects[0].destination.?);
            try runtime.acknowledge(content, &instance, &story, batch.id);
            try instance.validate(content);
        }
    }
}

test "inline room transition waits, commits once and exits without a second terminal" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{
        .{ .kind = .continue_tick },
        .{ .kind = .story_or, .flag = .{ .id = "scenario_0015", .mask = 0x40 } },
        .{ .kind = .room_transition, .destination = "vb6_kobold_village", .x = 216, .y = 200 },
    };
    const programs = [_]runtime.Program{.{ .id = "transition_test", .entry = .ordinary, .entity = 7, .trigger = .none, .commands = &commands }};
    const values = [_]runtime.StoryValue{.{ .id = "scenario_0015", .storage = .scenario, .byte_index = 15, .initial = 0x28 }};
    const raw_content: runtime.Content = .{ .schema = runtime.schema, .id = "transition_test", .content_sha256 = "0000000000000000000000000000000000000000000000000000000000000000", .story_values = &values, .programs = &programs };
    const content = try raw_content.prepare(program_arena.allocator());
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "transition_test");
    const prefix = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expectEqual(@as(u16, 1), prefix.effect_count);
    try std.testing.expectEqual(.story_or, prefix.effects[0].kind);
    try std.testing.expectEqual(@as(u8, 0x28), story.scenario[15]);
    try runtime.acknowledge(content, &instance, &story, prefix.id);
    try std.testing.expectEqual(@as(u8, 0x68), story.scenario[15]);
    try std.testing.expectEqual(@as(u16, 2), instance.execution.pc);
    try std.testing.expectEqual(.waiting, (try runtime.step(content, &instance, &story, .{})).status);
    var waiting = try roundTrip(CoreSnapshot, .{ .instance = instance, .story = story });
    defer waiting.deinit();
    const transition = (try runtime.step(content, &waiting.value.instance, &waiting.value.story, .{ .completions = &.{"dialogue_flags"} })).batch.?;
    try std.testing.expectEqual(@as(u16, 1), transition.effect_count);
    try std.testing.expectEqual(.room_transition, transition.effects[0].kind);
    try std.testing.expectEqualStrings("vb6_kobold_village", transition.effects[0].destination.?);
    try std.testing.expectEqual(@as(u16, 2), transition.effects[0].origin);
    try std.testing.expect(waiting.value.instance.execution.active);
    var pending = try roundTrip(CoreSnapshot, .{ .instance = waiting.value.instance, .story = waiting.value.story });
    defer pending.deinit();
    try std.testing.expectEqual(transition.id, (try runtime.step(content, &pending.value.instance, &pending.value.story, .{})).batch.?.id);
    var tampered = pending.value.instance;
    tampered.pending.?.batch.effects[0].origin = 0;
    try std.testing.expectError(error.InvalidEventBatch, tampered.validate(content));
    tampered = pending.value.instance;
    tampered.pending.?.batch.effects[0].destination = "vb6_village";
    try std.testing.expectError(error.InvalidEventBatch, tampered.validate(content));
    tampered = pending.value.instance;
    tampered.pending.?.batch.effects[0].x = 208;
    try std.testing.expectError(error.InvalidEventBatch, tampered.validate(content));
    tampered = pending.value.instance;
    tampered.pending.?.batch.effects[0].y = 192;
    try std.testing.expectError(error.InvalidEventBatch, tampered.validate(content));
    tampered = pending.value.instance;
    tampered.pending.?.story_write_count = 1;
    tampered.pending.?.story_writes[0] = .{ .flag = .{ .id = "scenario_0015", .mask = 1 } };
    try std.testing.expectError(error.InvalidEventBatch, tampered.validate(content));
    try std.testing.expectError(error.InvalidEventBatch, runtime.acknowledge(content, &tampered, &pending.value.story, transition.id));
    try std.testing.expectEqual(@as(u8, 0x68), pending.value.story.scenario[15]);
    try std.testing.expectError(error.EventBatchIdentityMismatch, runtime.acknowledge(content, &pending.value.instance, &pending.value.story, transition.id + 1));
    try runtime.acknowledge(content, &pending.value.instance, &pending.value.story, transition.id);
    try std.testing.expectEqual(.completed, (try runtime.step(content, &pending.value.instance, &pending.value.story, .{})).status);
    try std.testing.expectError(error.NoPendingEventBatch, runtime.acknowledge(content, &pending.value.instance, &pending.value.story, transition.id));
    try std.testing.expectEqual(@as(u8, 0x68), pending.value.story.scenario[15]);

    const legacy = try std.json.Stringify.valueAlloc(allocator, runtime.Command{ .kind = .end_stream }, .{});
    defer allocator.free(legacy);
    try std.testing.expect(std.mem.indexOf(u8, legacy, "destination") == null);
    const compact = try std.json.Stringify.valueAlloc(allocator, runtime.Command{ .kind = .end_stream }, .{ .emit_null_optional_fields = false });
    defer allocator.free(compact);
    try std.testing.expect(std.mem.indexOf(u8, compact, "actor") == null);

    var together_story = try runtime.StoryState.init(&.{content});
    var together = try runtime.start(content, &together_story, "transition_test");
    const combined = (try runtime.step(content, &together, &together_story, .{ .completions = &.{"dialogue_flags"} })).batch.?;
    try std.testing.expectEqual(@as(u16, 2), combined.effect_count);
    try together.validate(content);
    tampered = together;
    tampered.pending.?.batch.effects[0].flag.?.mask = 1;
    tampered.pending.?.story_writes[0].flag.mask = 1;
    try std.testing.expectError(error.InvalidEventBatch, tampered.validate(content));
    tampered = together;
    tampered.pending.?.next.active = true;
    tampered.pending.?.next.pc = 2;
    try std.testing.expectError(error.InvalidEventBatch, tampered.validate(content));
    try runtime.acknowledge(content, &together, &together_story, combined.id);
    try std.testing.expectEqual(@as(u8, 0x68), together_story.scenario[15]);

    var invalid = commands;
    invalid[2].x = 217;
    var malformed_programs = programs;
    malformed_programs[0].commands = &invalid;
    var malformed_content = content;
    malformed_content.programs = &malformed_programs;
    try std.testing.expectError(error.InvalidEventCommand, malformed_content.validate());
    invalid[2].x = 216;
    invalid[2].destination = null;
    try std.testing.expectError(error.InvalidEventCommand, malformed_content.validate());
    const nonterminal = [_]runtime.Command{ commands[2], .{ .kind = .end_stream } };
    malformed_programs[0].commands = &nonterminal;
    try std.testing.expectError(error.InvalidEventEnd, malformed_content.validate());
}

test "source-derived E7 candidate reaches a single inline transition under supplied completions" {
    const content = try load(runtime.Content, "game/assets/events/vb6_room6_e7.zon");
    defer content.deinit();
    var story = try runtime.StoryState.init(&.{content.value});
    try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, "vb6_r06_entity07_followon"));
    story.scenario[15] = 0x28;
    var instance = try runtime.start(content.value, &story, "vb6_r06_entity07_followon");
    var transitions: usize = 0;
    for (0..100) |_| {
        const result = try runtime.step(content.value, &instance, &story, .{
            .confirm = true,
            .completions = &.{ "dialogue_flags", "tracks", "box_0", "vb6_e7_text_0_6" },
        });
        if (result.batch) |batch| {
            for (batch.slice()) |effect| if (effect.kind == .room_transition) {
                transitions += 1;
                try std.testing.expectEqual(@as(u8, 0x68), story.scenario[15]);
                try std.testing.expectEqualStrings("vb6_kobold_village", effect.destination.?);
                try std.testing.expectEqual(@as(?i32, 216), effect.x);
                try std.testing.expectEqual(@as(?i32, 200), effect.y);
            };
            try runtime.acknowledge(content.value, &instance, &story, batch.id);
        }
        if (!instance.execution.active) break;
    }
    try std.testing.expect(!instance.execution.active);
    try std.testing.expectEqual(@as(usize, 1), transitions);
}

test "source-derived initializer8 is gated and pumps its setup once" {
    const content = try load(runtime.Content, "game/assets/events/vb6_room6_e7.zon");
    defer content.deinit();
    var story = try runtime.StoryState.init(&.{content.value});
    try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, "vb6_r06_init_08"));
    story.scenario[15] = 0x68;
    story.scenario[16] = 1;
    try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, "vb6_r06_init_08"));
    story.scenario[16] = 0;
    var instance = try runtime.start(content.value, &story, "vb6_r06_init_08");
    const batch = (try runtime.step(content.value, &instance, &story, .{})).batch.?;
    try std.testing.expectEqual(@as(u16, 4), batch.effect_count);
    try std.testing.expectEqual(.actor_x, batch.effects[0].kind);
    try std.testing.expectEqual(@as(?u8, 24), batch.effects[0].value);
    try std.testing.expectEqual(.actor_y, batch.effects[1].kind);
    try std.testing.expectEqual(@as(?u8, 25), batch.effects[1].value);
    try std.testing.expectEqual(.actor_transition, batch.effects[2].kind);
    try std.testing.expectEqual(.actor_transition, batch.effects[3].kind);
    try runtime.acknowledge(content.value, &instance, &story, batch.id);
    try std.testing.expect(instance.execution.active);
    try std.testing.expectEqual(@as(u16, 6), instance.execution.pc);
}

test "village initializer gates and releases the source-selected actor once" {
    const content = try load(runtime.Content, "game/assets/events/vb6_room0_initializer.zon");
    defer content.deinit();
    var story = try runtime.StoryState.init(&.{content.value});
    story.scenario[15] = 0;
    try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, "vb6_r00_init_06"));
    story.scenario[15] = 0x18;
    try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, "vb6_r00_init_06"));
    story.scenario[15] = 0x08;
    var instance = try runtime.start(content.value, &story, "vb6_r00_init_06");
    const batch = (try runtime.step(content.value, &instance, &story, .{})).batch.?;
    try std.testing.expectEqual(@as(u16, 1), batch.effect_count);
    try std.testing.expectEqual(.release_actor, batch.effects[0].kind);
    try std.testing.expectEqualStrings("vb6_room0_entity_08", batch.effects[0].actor.?);
    try std.testing.expectEqual(batch.id, (try runtime.step(content.value, &instance, &story, .{})).batch.?.id);
    try runtime.acknowledge(content.value, &instance, &story, batch.id);
    try std.testing.expectEqual(@as(u16, 3), instance.execution.pc);
    try std.testing.expectError(error.NoPendingEventBatch, runtime.acknowledge(content.value, &instance, &story, batch.id));
}

test "initialization keeps source order, one pump, story gate and resumable yield batch" {
    const content = try load(runtime.Content, "game/assets/events/vaa_audience_choice.zon");
    defer content.deinit();
    const script = try audience.load(allocator, audience.zon);
    defer script.deinit();
    const stage = try audience.State.start(script.value, .{
        .hero = .{ .x = 64 * 8, .y = 73 * 8 },
        .camera = .{ .x = 0, .y = 0 },
        .width = 640,
        .height = 480,
        .player_name = "Tir",
    });
    var story = try runtime.StoryState.init(&.{content.value});
    try std.testing.expectError(error.EventConditionFalse, runtime.start(content.value, &story, "vaa_room2_init_24"));
    var initialized_stage = stage;
    const initial = try adapter.initializeRoom(content.value, &initialized_stage, &story);
    try std.testing.expectEqual(@as(u8, 1), initial.count);
    try std.testing.expectEqual(@as(?u16, 129), initial.cues[0]);

    story.scenario[0] = 64;
    var instance = try runtime.start(content.value, &story, "vaa_room2_init_24");
    const yielded = try runtime.step(content.value, &instance, &story, .{});
    try std.testing.expectEqual(@as(u16, 7), yielded.batch.?.effect_count);
    try std.testing.expect(yielded.batch.?.effects[0].actor.?.len != 0);
    try std.testing.expect(!instance.pending.?.next.reloop);
    var restored = try roundTrip(CoreSnapshot, .{ .instance = instance, .story = story });
    defer restored.deinit();
    const repeated = try runtime.step(content.value, &restored.value.instance, &restored.value.story, .{});
    try std.testing.expectEqual(yielded.batch.?.id, repeated.batch.?.id);
    try std.testing.expectEqual(yielded.batch.?.effect_count, repeated.batch.?.effect_count);
    try runtime.acknowledge(content.value, &restored.value.instance, &restored.value.story, yielded.batch.?.id);
    try std.testing.expect(restored.value.instance.pending == null);
    try std.testing.expect(restored.value.instance.execution.active);
    const prop_commands = [_]runtime.Command{ .{ .kind = .continue_tick }, .{ .kind = .show_prop, .prop = 0 }, .{ .kind = .yield_tick }, .{ .kind = .end_stream } };
    var prop_content = reviewContent(&.{.{ .id = "ladder_init", .entry = .initialization, .entity = 5, .trigger = .none, .commands = &prop_commands }});
    prop_content.schema = runtime.schema;
    var prop_story = try runtime.StoryState.init(&.{prop_content});
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    prop_content = try prop_content.prepare(program_arena.allocator());
    var prop_instance = try runtime.start(prop_content, &prop_story, "ladder_init");
    const prop_batch = (try runtime.step(prop_content, &prop_instance, &prop_story, .{})).batch.?;
    try std.testing.expectEqual(@as(u16, 1), prop_batch.effect_count);
    try std.testing.expectEqual(.show_prop, prop_batch.effects[0].kind);
    try runtime.acknowledge(prop_content, &prop_instance, &prop_story, prop_batch.id);
    try std.testing.expect(prop_instance.execution.active);
    try std.testing.expectEqual(@as(u16, 3), prop_instance.execution.pc);
}

test "area party prefix uses logical active count for exact source cases" {
    const content = try load(runtime.Content, "game/assets/events/vb6_room6_arrival.zon");
    defer content.deinit();
    var story = try runtime.StoryState.init(&.{content.value});
    story.scenario[15] = 8;
    for ([_]struct { count: u8, expected: [6]u8 }{
        .{ .count = 3, .expected = .{ 8, 2, 4, 0xFF, 0xFF, 0xFF } },
        .{ .count = 6, .expected = .{ 8, 2, 4, 13, 12, 11 } },
    }) |case| {
        var host: Host = .{
            .instance = try runtime.start(content.value, &story, "vb6_r06_first_arrival"),
            .party = .{ 13, 12, 11, 4, 2, 8 },
            .active_party_count = case.count,
        };
        var batch: runtime.EventBatch = .{ .id = 1, .effect_count = 1 };
        batch.effects[0] = .{ .kind = .request_area_party_prefix, .requested_prefix = &.{ 8, 2, 4 }, .scope = "area_transient" };
        try host.apply(batch);
        try std.testing.expectEqual(case.expected, host.party);
    }
}

test "scene actor lifetime starts absent and preserves creation and release across JSON" {
    const actors = @import("field_actors");
    const hash = "0000000000000000000000000000000000000000000000000000000000000000";
    const animation: audience.Animation = .{ .graphic = "scene_viktor", .clips = @splat(.{ .flags = 3, .ticks = &.{ 8, 8, 8, 8 }, .bounds = &@as([4]audience.Bounds, @splat(.{ .width = 24, .height = 48 })) }) };
    const packet: actors.Packet = .{ .schema = "suikoden-field-ordinary-actors/2", .scene = "kouan", .binding_sha256 = hash, .population_sha256 = hash, .event_sha256 = hash, .content_sha256 = hash, .actors = &.{.{ .id = "scene_viktor", .entity = 12, .slot = 0, .resource = "viktor", .graphic = "scene_viktor", .x = 96, .y = 424, .speed = 2, .variant = 0, .auto_animate = false, .conditions = &.{}, .scene_owned = true }} };
    var state = try actors.State.construct(packet, &.{animation}, .{});
    try std.testing.expectError(error.FieldActorNotConstructed, state.actor(packet, "scene_viktor"));
    try state.spawn(packet, &.{animation}, "scene_viktor");
    try std.testing.expectEqual(@as(i32, 96), (try state.actor(packet, "scene_viktor")).motion.x);
    try std.testing.expectEqual(@as(u8, 2), (try state.actor(packet, "scene_viktor")).motion.speed);
    try std.testing.expectError(error.InvalidFieldActorLifetime, state.spawn(packet, &.{animation}, "scene_viktor"));
    const active = try roundTrip(actors.State, state);
    defer active.deinit();
    var restored = active.value;
    try std.testing.expectError(error.InvalidFieldActorLifetime, restored.validate(packet, &.{animation}));
    try std.testing.expectError(error.UnsupportedSettledFieldActor, restored.settle(packet, &.{animation}));
    try restored.release(packet, "scene_viktor");
    const released = try roundTrip(actors.State, restored);
    defer released.deinit();
    restored = released.value;
    try restored.validate(packet, &.{animation});
    try std.testing.expectError(error.FieldActorReleased, restored.actor(packet, "scene_viktor"));
    const quiet = try restored.settle(packet, &.{animation});
    try std.testing.expectEqual(.absent, quiet.slots[0].?.phase);
    restored.clearSceneActors(packet);
    try restored.validate(packet, &.{animation});
    try std.testing.expectError(error.FieldActorNotConstructed, restored.actor(packet, "scene_viktor"));
    var commands = [_]runtime.Command{
        .{ .kind = .choice, .box = 0, .options = 2 },       .{ .kind = .branch_choice, .target = 3 },
        .{ .kind = .jump, .target = 4 },                    .{ .kind = .end_stream },
        .{ .kind = .spawn_actor, .actor = "scene_viktor" }, .{ .kind = .release_actor, .actor = "scene_viktor" },
        .{ .kind = .end_stream },
    };
    const control: runtime.Content = .{ .schema = runtime.schema, .id = "scene_choice", .content_sha256 = hash, .actors = &.{.{ .id = "scene_viktor" }}, .programs = &.{.{ .id = "scene_choice", .entry = .ordinary, .entity = 5, .trigger = .none, .commands = &commands }} };
    try control.validate();
    commands[2].target = 6;
    try std.testing.expectError(error.InvalidEventCommand, control.validate());
}

test "Hero visibility follows acknowledged release and restoration across serialization" {
    var program_arena = std.heap.ArenaAllocator.init(allocator);
    defer program_arena.deinit();
    const commands = [_]runtime.Command{ .{ .kind = .hide_hero }, .{ .kind = .wait_for_accept }, .{ .kind = .place_hero, .x = 168, .y = 328 }, .{ .kind = .end_stream } };
    const programs = [_]runtime.Program{.{ .id = "p", .entry = .ordinary, .entity = 3, .trigger = .none, .commands = &commands }};
    var content = reviewContent(&programs);
    content.schema = runtime.schema;
    content = try content.prepare(program_arena.allocator());
    var story = try runtime.StoryState.init(&.{content});
    var instance = try runtime.start(content, &story, "p");
    const hidden = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expect(instance.heroVisible(content));
    try runtime.acknowledge(content, &instance, &story, hidden.id);
    try std.testing.expect(!instance.heroVisible(content));
    const restored = try roundTrip(runtime.Instance, instance);
    defer restored.deinit();
    try std.testing.expect(!restored.value.heroVisible(content));
    _ = try runtime.step(content, &instance, &story, .{ .confirm = true });
    const placed = (try runtime.step(content, &instance, &story, .{})).batch.?;
    try std.testing.expect(!instance.heroVisible(content));
    try runtime.acknowledge(content, &instance, &story, placed.id);
    try std.testing.expect(instance.heroVisible(content));
}
