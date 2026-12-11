const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const canonical_field_input = @import("canonical/field_input.zig");
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const walkTo = canonical_field_input.walkTo;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;

test "Japanese field package opens a resident conversation and draws a source glyph" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const language = harness.bundle.field_locale orelse return error.SkipZigTest;
    if (language.authored) return error.SkipZigTest;
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const rooms = state.room_battles.?;
    const binding = rooms.bindingFor("va3_room_3").?;
    const resident = binding.ordinary.?.actors[0];
    state.field_state.enterRoom(state.package.roomIndex(binding.room).?, .{ .x = resident.x, .y = resident.y + 16 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    const target = binding.interactionPosition(resident.entity, &rooms.settled_actors.?.state).?;
    state.field_state.x = target.x;
    state.field_state.y = target.y - state.package.interaction_offsets[@backingInt(field.Direction.up)].y;
    state.field_state.destination = .{ .x = target.x, .y = state.field_state.y };
    state.field_state.facing = .up;
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    const list = try std.testing.allocator.create(journey.field_dialogue_view.presentation.List);
    defer std.testing.allocator.destroy(list);
    list.* = .{};
    for (0..300) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        const job = state.field_event.?.session.text_job orelse continue;
        if (job.state.length == 0) continue;
        try std.testing.expectEqualStrings("「", job.state.visible());
        try state.composeFieldBattleDialogue(harness.bundle.ui.?, list);
        const glyph = harness.bundle.ui.?.fieldGlyph("「").?;
        const rect = glyph.rect.?;
        for (list.pieces[0..list.length]) |piece| {
            if (piece == .sprite and piece.sprite.field_font and std.meta.eql(rect, piece.sprite.rect)) break;
        } else return error.MissingJapaneseGlyphDraw;
        const pixels = try language.pixels(std.testing.allocator);
        defer std.testing.allocator.free(pixels);
        var ink: usize = 0;
        for (0..12) |y| for (0..12) |x| {
            const offset = (@as(usize, @intCast(rect.y)) + y) * @TypeOf(language).width + @as(usize, @intCast(rect.x)) + x;
            if (pixels[offset][0] == 255) ink += 1;
        };
        try std.testing.expect(ink != 0);
        const owner = state.field_event.?;
        const checkpoint = try @import("field_events").Checkpoint.capture(owner.session.*, state.field_state);
        _ = try state.tickWithFieldEvents(.{}, .{});
        try checkpoint.apply(std.testing.allocator, owner.binding.*, owner.session, &state.field_state);
        try std.testing.expectEqualStrings("「", owner.session.text_job.?.state.visible());
        return;
    }
    return error.JapaneseConversationDidNotReveal;
}

test "Japanese field substitutions and speed selectors preserve UTF-8 reveal and page waits" {
    const playback = @import("field_dialogue");
    const text: playback.Text = .{ .id = "fixture", .tokens = &.{
        .{ .kind = .timing, .value = 9 },
        .{ .kind = .glyph, .text = "城" },
        .{ .kind = .page },
        .{ .kind = .player_name },
        .{ .kind = .castle_name },
        .{ .kind = .recruits_needed },
        .{ .kind = .levels_needed },
    } };
    const values: playback.Substitutions = .{ .player = "Tir", .castle = "Lake", .recruits = 78, .level = 39, .timing = .{ .pace_multiplier = 1, .wait_multiplier = 5 } };
    var state = playback.TextState.start(text, 0);
    try state.tickField(text, values);
    try std.testing.expectEqual(@as(u8, 45), state.countdown);
    for (0..45) |_| try state.tickField(text, values);
    try std.testing.expectEqualStrings("", state.visible());
    try state.tickField(text, values);
    try std.testing.expectEqualStrings("城", state.visible());
    try state.tickField(text, values);
    try std.testing.expect(state.page_wait);
    state.acknowledge();
    for (0..4) |_| try state.tickField(text, values);
    try std.testing.expectEqualStrings("TirLake21", state.visible());
    try std.testing.expect(state.done);
}

test "every untranslated field entry plays and draws with the base font in a Japanese package" {
    const playback = @import("field_dialogue");
    const presentation = journey.field_dialogue_view.presentation;
    const a = std.testing.allocator;
    var harness = try CanonicalHarness.load(a, std.testing.io);
    defer harness.deinit();
    const language = harness.bundle.field_locale orelse return error.SkipZigTest;
    if (language.authored) return error.SkipZigTest;
    const draw = try a.create(presentation.List);
    defer a.destroy(draw);
    draw.* = .{};
    var localized: usize = 0;
    var fallback: usize = 0;
    for (harness.bundle.room_battles.?.bindings) |binding| {
        for (binding.dialogue.texts, 0..) |entry, index| {
            if (binding.localized_texts.len != 0 and binding.localized_texts[index]) {
                localized += 1;
                continue;
            }
            errdefer std.debug.print("English fallback failed in {s} at {s}\n", .{ binding.room, entry.id });
            var reader = playback.TextState.start(entry, 0);
            while (!reader.done) {
                reader.acknowledge();
                try reader.tickField(entry, .{ .player = "Tir", .castle = "Toran" });
                if (reader.page_wait or reader.done) {
                    draw.length = 0;
                    try presentation.glyphs(draw, harness.bundle.ui.?, reader.visible(), 0, 0, null);
                }
            }
            fallback += 1;
        }
    }
    try std.testing.expect(localized != 0);
    std.debug.print("Japanese package played and drew {d} English fallback entries alongside {d} localized entries\n", .{ fallback, localized });
}

test "Japanese field audience choices advance the opening story" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    const language = harness.bundle.field_locale orelse return error.SkipZigTest;
    if (language.authored) return error.SkipZigTest;
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    try walkTo(std.testing.allocator, &state, null, 464, 632, &.{});
    state.field_state.facing = .up;
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    var saw_prompt = false;
    for (0..15000) |ticks| {
        const active = state.field_event orelse break;
        if (active.session.instance) |instance| if (instance.execution.wait) |wait| if (wait.kind == .choice) {
            const job = active.session.text_job orelse return error.MissingAudienceChoice;
            const options = instance.choiceOptions(active.binding.content) orelse return error.InvalidFieldChoices;
            try std.testing.expectEqual(@as(u8, 2), options);
            try std.testing.expect(active.binding.localized_texts[job.text]);
            try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, job.state.visible(), "\n"));
            const list = try std.testing.allocator.create(journey.field_dialogue_view.presentation.List);
            defer std.testing.allocator.destroy(list);
            list.* = .{};
            try state.composeFieldBattleDialogue(harness.bundle.ui.?, list);
            var glyphs: usize = 0;
            for (list.pieces[0..list.length]) |piece| {
                if (piece == .sprite and piece.sprite.field_font) glyphs += 1;
            }
            try std.testing.expect(glyphs > 2);
            saw_prompt = true;
        };
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = ticks % 2 == 0 } }, .{});
    } else return error.FieldEventTimeout;
    try std.testing.expect(saw_prompt);
    try std.testing.expect(scenarioBitSet(&state, 0, 64));
}
