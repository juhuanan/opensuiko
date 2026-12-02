const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const setScenarioBit = canonical_field_input.setScenarioBit;
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;
const walkTo = canonical_field_input.walkTo;
const interactFacing = canonical_field_input.interactFacing;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;
const canonical_services = @import("canonical/services.zig");
const advanceKakuPresentation = canonical_services.advanceKakuPresentation;
const playFixedDiceWithInput = canonical_services.playFixedDiceWithInput;
const finishCoinProfitGame = canonical_services.finishCoinProfitGame;
const finishKarutaWinGame = canonical_services.finishKarutaWinGame;
const playKarutaRound = canonical_services.playKarutaRound;
const interactService = canonical_services.interactService;
const buyStockItem = canonical_services.buyStockItem;

test "packaged optional games admit from field input and settle before returning" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var save_dir = std.testing.tmpDir(.{});
    defer save_dir.cleanup();
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.combat.progress.money = 1500;
    state.field_state.progress.money = 1500;
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    const cancel: pause_menu.Input = .{ .field = .{ .cancel = true } };

    try openSideGame(&state, "va2_room_0", .{ .x = 416, .y = 520 });
    try std.testing.expect(state.dice_host.?.session.? == .coin);
    try std.testing.expect(state.field_event != null);
    try std.testing.expectEqual(@as(i32, 416), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 520), state.field_state.y);
    try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(state));
    _ = try state.tickWithFieldEvents(action, .{});
    for (0..500) |_| {
        if (state.dice_host.?.session.?.coin.phase == .choice and
            state.side_game.?.shuffle_ticks == journey.side_games.shuffle_frames) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(.choice, state.dice_host.?.session.?.coin.phase);
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    for (0..500) |_| {
        if (state.dice_host.?.session.?.coin.phase == .acknowledged) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    const coin = state.dice_host.?.session.?.coin;
    try std.testing.expectEqual(.acknowledged, coin.phase);
    try std.testing.expectEqual(if (coin.win) @as(u32, 1500) + coin.stake else 1500 - coin.stake, state.combat.progress.money);
    try std.testing.expectEqual(state.combat.progress.money, state.field_state.progress.money);
    _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expect(state.side_game == null);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("va2_room_0", currentRoomName(&state));
    try std.testing.expectEqual(@as(i32, 55 * 8), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 67 * 8), state.field_state.y);

    // Marco and Georges staff the castle games after recruitment.
    var castle_story = state.field_state.progress.story.scenario.?;
    castle_story.recruit_flags[103] |= 1;
    castle_story.recruit_flags[84] |= 1;
    state.setScenarioStory(castle_story);
    try openSideGame(&state, "vb5c3_room_0", .{ .x = 360, .y = 312 });
    try std.testing.expect(state.dice_host.?.session.? == .coin);
    _ = try state.tickWithFieldEvents(cancel, .{});
    try openSideGame(&state, "vb5c3_room_0", .{ .x = 440, .y = 248 });
    try std.testing.expect(state.dice_host.?.session.? == .karuta);
    const money = state.combat.progress.money;
    try playKarutaRound(&state);
    try std.testing.expect(state.optional_games.card_records[0] != 0);
    try std.testing.expectEqual(money, state.combat.progress.money);
    _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expect(state.side_game == null);
    try std.testing.expectEqualStrings("vb5c3_room_0", currentRoomName(&state));

    try journey.saveSlot(io, allocator, save_dir.dir, state, 0, state.menu.save_label);
    var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&restored_members);
    _ = try journey.restoreSlotWithSource(io, allocator, save_dir.dir, &restored, 0);
    try std.testing.expectEqualDeep(state.optional_games, restored.optional_games);
    try std.testing.expectEqual(money, restored.combat.progress.money);
}

fn openSideGame(state: *journey.State, room: []const u8, point: field.Point) !void {
    state.field_state.enterRoom(state.package.roomIndex(room).?, point);
    state.enterEncounterRoom();
    try state.initializeRoomVisit();
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    for (0..16) |_| {
        if (state.side_game != null) return;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    std.debug.print("Expected a minigame in {s} at ({d},{d}), reached {s} at ({d},{d}) in {t}\n", .{
        room, point.x, point.y, currentRoomName(state), state.field_state.x, state.field_state.y, state.mode,
    });
    return error.MissingOptionalGame;
}

test "packaged vault opens from its attendant and returns a deposited item" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.combat.progress.story.scenario.?.recruit_flags[85] = 1;
    state.field_state.progress = state.combat.progress;
    state.field_state.enterRoom(state.package.roomIndex("vb5b2_room_0").?, .{ .x = 88, .y = 240 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    const cancel: pause_menu.Input = .{ .field = .{ .cancel = true } };
    const bag = &state.combat.progress.party.at(0).inventory;
    const slot = bag.count();
    try std.testing.expect(try bag.receive(.medicine));
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(.storage, state.menu.phase);

    _ = try state.tickWithFieldEvents(action, .{});
    for (0..slot) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(@as(usize, 1), state.combat.progress.storage.count());
    try std.testing.expectEqual(slot, bag.count());
    for (0..2) |_| _ = try state.tickWithFieldEvents(cancel, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(@as(usize, 0), state.combat.progress.storage.count());
    try std.testing.expectEqual(slot + 1, bag.count());
    for (0..3) |_| _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);
}

test "packaged headquarters tablets browse the live roster and return to the field" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.combat.progress.story.scenario.?.recruit_flags = @splat(0);
    state.combat.progress.story.scenario.?.recruit_flags[8] = 1;
    state.combat.progress.story.scenario.?.recruit_flags[26] = 1;
    state.combat.progress.story.scenario.?.recruit_flags[30] = 2;
    state.field_state.progress = state.combat.progress;
    const story = state.combat.progress.story;
    const rooms = [_]struct { id: []const u8, positions: [4]field.Point }{
        .{ .id = "vb5a2_room_0", .positions = .{ .{ .x = 296, .y = 152 }, .{ .x = 312, .y = 152 }, .{ .x = 328, .y = 152 }, .{ .x = 312, .y = 168 } } },
        .{ .id = "vb5b3_room_0", .positions = .{ .{ .x = 56, .y = 80 }, .{ .x = 72, .y = 80 }, .{ .x = 88, .y = 80 }, .{ .x = 88, .y = 128 } } },
        .{ .id = "vb5c3_room_0", .positions = .{ .{ .x = 80, .y = 80 }, .{ .x = 96, .y = 80 }, .{ .x = 112, .y = 80 }, .{ .x = 272, .y = 216 } } },
    };
    for (rooms) |room| {
        for (room.positions) |position| {
            errdefer std.debug.print("Tablet caller {s} at ({d}, {d})\n", .{ room.id, position.x, position.y });
            state.field_state.enterRoom(state.package.roomIndex(room.id).?, position);
            _ = try state.tickWithFieldEvents(.{}, .{});
            try interactFacing(&state, .up, &.{});
            try std.testing.expectEqual(.tablet, state.menu.phase);
            try std.testing.expectEqual(@as(u16, 3), state.menu.tablet_view.?.listedCount());
            _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
            try std.testing.expect(state.menu.tablet_view.?.listed(1));
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
            try std.testing.expect(state.menu.tablet_view.?.lastReveal() == null);
            _ = try state.tickWithFieldEvents(.{ .left = true }, .{});
            _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
            try std.testing.expectEqual(@as(u8, 8), state.menu.tablet_view.?.lastReveal().?.recruit_index);
            _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
            try std.testing.expectEqual(.closed, state.menu.phase);
            try std.testing.expect(state.menu.tablet_view == null);
            try std.testing.expectEqualDeep(story, state.combat.progress.story);
        }
    }
}

test "packaged library collects books and reopens donated volumes after reload" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var save_dir = std.testing.tmpDir(.{});
    defer save_dir.cleanup();
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const room = state.package.roomIndex("vb5c3_room_0").?;
    var checkpoint: []const u8 = "availability";
    errdefer std.debug.print("Library check {s} in {s} at ({d}, {d}), menu {s}, visit {d}\n", .{
        checkpoint, currentRoomName(&state), state.field_state.x, state.field_state.y, @tagName(state.menu.phase), state.field_state.room_entries,
    });
    state.field_state.enterRoom(room, .{ .x = 72, .y = 448 });
    state.field_state.facing = .up;
    const action: pause_menu.Input = .{ .field = .{ .action = true, .direction = .up } };
    const cancel: pause_menu.Input = .{ .field = .{ .cancel = true } };
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expect(state.field_event == null);
    try std.testing.expectEqual(.closed, state.menu.phase);
    state.combat.progress.story.scenario.?.recruit_flags[93] = 1;
    state.field_state.progress = state.combat.progress;
    // The librarian joins the room population on the first visit after recruitment.
    state.field_state.enterRoom(room, .{ .x = 72, .y = 448 });
    try state.initializeRoomVisit();
    checkpoint = "empty shelf";
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(.library, state.menu.phase);
    try std.testing.expectEqual(@as(u8, 0), state.combat.progress.story.scenario.?.library_books);
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.library, state.menu.phase);
    _ = try state.tickWithFieldEvents(cancel, .{});

    checkpoint = "donation";
    state.shared_items = try state.bindSharedItems(.{ "old_book_vol_2", "water_crystal", "old_book_vol_8", "old_book_vol_2", null, null, null });
    const bag = &state.combat.progress.party.at(0).inventory;
    const previous_count = bag.count();
    try std.testing.expect(try bag.receive(.old_book_vol_3));
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(@as(u8, 0b10000110), state.combat.progress.story.scenario.?.library_books);
    try std.testing.expectEqual(previous_count, bag.count());
    try std.testing.expectEqualStrings("water_crystal", state.shared_items[0].?);
    try std.testing.expect(state.shared_items[1] == null);
    try std.testing.expectEqual(@as(usize, 1), state.menu.slot);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
    try std.testing.expectEqual(@as(usize, 7), state.menu.slot);
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.library_reading, state.menu.phase);
    _ = try state.tickWithFieldEvents(cancel, .{});
    _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);

    checkpoint = "reload";
    try journey.saveSlot(io, allocator, save_dir.dir, state, 0, state.menu.save_label);
    var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&restored_members);
    _ = try journey.restoreSlotWithSource(io, allocator, save_dir.dir, &restored, 0);
    try std.testing.expectEqual(@as(u8, 0b10000110), restored.combat.progress.story.scenario.?.library_books);
    try std.testing.expectEqualDeep(state.shared_items, restored.shared_items);
    _ = try restored.tickWithFieldEvents(action, .{});
    _ = try drainFieldEvent(&restored, &.{});
    try std.testing.expectEqual(.library, restored.menu.phase);
    try std.testing.expectEqual(@as(usize, 1), restored.menu.slot);
    _ = try restored.tickWithFieldEvents(cancel, .{});
    checkpoint = "second caller";
    try walkTo(allocator, &restored, null, 64, 376, &.{});
    try interactFacing(&restored, .up, &.{});
    try std.testing.expectEqual(.library, restored.menu.phase);
    try std.testing.expectEqual(@as(u8, 0b10000110), restored.combat.progress.story.scenario.?.library_books);
}

test "packaged window styles collect sets, skip locked choices, and persist appearance" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var story = state.combat.progress.story.scenario.?;
    story.recruit_flags[87] |= 1; // Window
    story.scenario[36] |= 0x80;
    state.setScenarioStory(story);
    state.field_state.enterRoom(state.package.roomIndex("vb5ca_room_3").?, .{ .x = 56, .y = 144 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    const bag = &state.combat.progress.party.at(0).inventory;
    const count = bag.count();
    try std.testing.expect(try bag.receive(.window_setting_0));
    state.shared_items = try state.bindSharedItems(.{ "window_setting_2", "water_crystal", null, null, null, null, null });
    try interactFacing(&state, .up, &.{1});
    try std.testing.expectEqual(.closed, state.menu.phase);
    try std.testing.expectEqual(count + 1, bag.count());
    try std.testing.expectEqual(@as(u8, 0x80), state.combat.progress.story.scenario.?.scenario[36]);
    try interactFacing(&state, .up, &.{0});
    try std.testing.expectEqual(.window_style, state.menu.phase);
    try std.testing.expectEqual(count, bag.count());
    try std.testing.expectEqualStrings("water_crystal", state.shared_items[0].?);
    try std.testing.expect(state.shared_items[1] == null);
    try std.testing.expectEqual(@as(u8, 0x85), state.combat.progress.story.scenario.?.scenario[36]);
    const appearance = &state.combat.progress.story.scenario.?.window_appearance;
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    try std.testing.expect(appearance.isDefault());
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    try std.testing.expectEqual(.rounded, appearance.style);
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    try std.testing.expectEqual(.corners, appearance.style);
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.window_color, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    try std.testing.expectEqual(.plum, appearance.color);
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);

    try journey.saveSlot(io, allocator, directory.dir, state, 0, state.menu.save_label);
    var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&restored_members);
    _ = try journey.restoreSlotWithSource(io, allocator, directory.dir, &restored, 0);
    try std.testing.expectEqualDeep(appearance.*, restored.combat.progress.story.scenario.?.window_appearance);
    try std.testing.expectEqual(@as(u8, 0x85), restored.combat.progress.story.scenario.?.scenario[36]);
    var invalid = try journey.Snapshot.capture(restored);
    invalid.story.scenario.?.window_appearance.style = .inset;
    try std.testing.expectError(error.InvalidSave, invalid.validate(&restored));

    _ = try restored.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    for (0..32) |_| _ = try restored.tickWithFieldEvents(.{}, .{});
    var draw_list: journey.field_dialogue_view.presentation.List = .{};
    try restored.composeFieldBattleDialogue(harness.bundle.ui.?, &draw_list);
    const displayed = for (draw_list.pieces[0..draw_list.length]) |piece| {
        if (piece == .styled_window) break piece.styled_window.appearance;
    } else return error.MissingStyledWindow;
    try std.testing.expectEqualDeep(appearance.*, displayed);
}

test "packaged sound themes admit from both Melodye callers and restore the confirmed theme" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var story = state.combat.progress.story.scenario.?;
    story.recruit_flags[86] |= 1; // Melodye
    story.scenario[36] |= 1;
    state.setScenarioStory(story);
    state.field_state.enterRoom(state.package.roomIndex("vb5ba_room_3").?, .{ .x = 88, .y = 112 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    const bag = &state.combat.progress.party.at(0).inventory;
    const count = bag.count();
    try std.testing.expect(try bag.receive(.sound_setting_0));
    state.shared_items = try state.bindSharedItems(.{ "sound_setting_2", "water_crystal", null, null, null, null, null });
    try interactFacing(&state, .up, &.{1});
    try std.testing.expectEqual(.closed, state.menu.phase);
    try std.testing.expectEqual(count + 1, bag.count());
    try interactFacing(&state, .up, &.{0});
    try std.testing.expectEqual(.sound_theme, state.menu.phase);
    try std.testing.expectEqual(count, bag.count());
    try std.testing.expectEqualStrings("water_crystal", state.shared_items[0].?);
    try std.testing.expect(state.shared_items[1] == null);
    try std.testing.expectEqual(@as(u8, 0x51), state.combat.progress.story.scenario.?.scenario[36]);

    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    try std.testing.expectEqual(.chime, state.menu.sound_theme_cursor);
    try std.testing.expectEqual(@as(?u16, 0x502), state.takeFieldSound());
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    try std.testing.expectEqual(.pulse, state.menu.sound_theme_cursor);
    try std.testing.expectEqual(.standard, state.combat.progress.story.scenario.?.sound_theme);
    try std.testing.expectEqual(@as(?u16, 0x502), state.takeFieldSound());
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(.pulse, state.combat.progress.story.scenario.?.sound_theme);
    try std.testing.expectEqual(.sound_theme, state.menu.phase);
    try std.testing.expectEqual(@as(?u16, 0x504), state.takeFieldSound());
    const cancel: pause_menu.Input = .{ .field = .{ .cancel = true } };
    _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);
    try std.testing.expectEqual(@as(?u16, 0x503), state.takeFieldSound());
    try std.testing.expect(state.takeFieldSound() == null);

    try journey.saveSlot(io, allocator, directory.dir, state, 0, state.menu.save_label);
    var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&restored_members);
    _ = try journey.restoreSlotWithSource(io, allocator, directory.dir, &restored, 0);
    try std.testing.expectEqual(.pulse, restored.combat.progress.story.scenario.?.sound_theme);
    var invalid = try journey.Snapshot.capture(restored);
    invalid.story.scenario.?.sound_theme = .pluck;
    try std.testing.expectError(error.InvalidSave, invalid.validate(&restored));

    restored.field_state.enterRoom(restored.package.roomIndex("vb5ca_room_3").?, .{ .x = 144, .y = 96 });
    _ = try restored.tickWithFieldEvents(.{}, .{});
    try interactFacing(&restored, .up, &.{0});
    try std.testing.expectEqual(.pulse, restored.menu.sound_theme_cursor);
    _ = try restored.tickWithFieldEvents(.{ .left = true }, .{});
    try std.testing.expectEqual(.chime, restored.menu.sound_theme_cursor);
    _ = try restored.tickWithFieldEvents(cancel, .{});
    try std.testing.expectEqual(.closed, restored.menu.phase);
    try std.testing.expectEqual(.pulse, restored.combat.progress.story.scenario.?.sound_theme);
}

test "packaged Kasios offers all 16 tracks and clears playback on exit" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    var story = state.combat.progress.story.scenario.?;
    story.recruit_flags[100] |= 1; // Kasios
    state.setScenarioStory(story);
    state.field_state.enterRoom(state.package.roomIndex("vb5a1_room_1").?, .{ .x = 232, .y = 192 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    try interactFacing(&state, .up, &.{1});
    try std.testing.expectEqual(.closed, state.menu.phase);
    try interactFacing(&state, .up, &.{0});
    try std.testing.expectEqual(.jukebox, state.menu.phase);
    try std.testing.expect(state.menu.jukeboxTrack() == null);

    const catalogue = state.menu.region_bgm.?;
    try std.testing.expectEqual(16, catalogue.jukebox.len);
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    const down: pause_menu.Input = .{ .field = .{ .menu_direction = .down } };
    for (catalogue.jukebox, 0..) |track, index| {
        _ = try state.tickWithFieldEvents(action, .{});
        try std.testing.expectEqualStrings(track, state.menu.jukeboxTrack().?);
        try std.testing.expect(catalogue.trackById(track) != null);
        if (index + 1 < catalogue.jukebox.len) _ = try state.tickWithFieldEvents(down, .{});
    }
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expect(state.menu.jukeboxTrack() == null);
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);
    try std.testing.expect(state.menu.jukeboxTrack() == null);

    try journey.saveSlot(io, allocator, directory.dir, state, 0, state.menu.save_label);
    var restored_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&restored_members);
    _ = try journey.restoreSlotWithSource(io, allocator, directory.dir, &restored, 0);
    try std.testing.expectEqual(16, restored.menu.region_bgm.?.jukebox.len);
    restored.mode = .battle;
    restored.combat.phase = .escaped;
    _ = try restored.tickWithFieldEvents(.{}, .{ .confirm = true });
    try std.testing.expectEqual(.field, restored.mode);
    try interactFacing(&restored, .up, &.{0});
    try std.testing.expectEqual(.jukebox, restored.menu.phase);
    try std.testing.expect(restored.menu.jukeboxTrack() == null);
    _ = try restored.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try restored.tickWithFieldEvents(action, .{});
    try std.testing.expectEqualStrings(catalogue.jukebox[8], restored.menu.jukeboxTrack().?);
}

test "packaged teleport has a cancel path and the Blinking Mirror returns to headquarters" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.combat.progress.story.scenario.?.recruit_flags[97] = 1;
    state.field_state.progress = state.combat.progress;
    setScenarioBit(&state, 39, 1);
    state.field_state.enterRoom(state.package.roomIndex("vb5ag_room_2").?, .{ .x = 176, .y = 72 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    const talk: pause_menu.Input = .{ .field = .{ .direction = .up, .action = true } };
    _ = try state.tickWithFieldEvents(talk, .{});
    try std.testing.expect(state.field_event != null);
    _ = try drainFieldEvent(&state, &.{1});
    try std.testing.expect(state.teleport_session == null);
    _ = try state.tickWithFieldEvents(talk, .{});
    _ = try drainFieldEvent(&state, &.{0});
    try std.testing.expectEqual(@as(usize, 1), state.teleport_session.?.visibleCount());
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expect(state.teleport_session == null);
    try std.testing.expectEqualStrings("vb5ag_room_2", currentRoomName(&state));
    _ = try state.tickWithFieldEvents(talk, .{});
    _ = try drainFieldEvent(&state, &.{0});
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqualStrings("vb1_room_0", currentRoomName(&state));
    try std.testing.expectEqualStrings("world_b_point_0", state.field_state.worldEntry(state.package).?.id);

    const bag = &state.combat.progress.party.at(0).inventory;
    const slot = bag.count();
    try std.testing.expect(try bag.receive(.blinking_mirror));
    state.menu.phase = .item_action;
    state.menu.member = 0;
    state.menu.slot = slot;
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expectEqual(.item_notice, state.menu.phase);
    try std.testing.expectEqualStrings("vb1_room_0", currentRoomName(&state));

    const world = state.field_state.worldEntry(state.package).?;
    for ([_][]const u8{ "vb7a_room_2", "vb5ag_room_2" }, 0..) |destination, tier| {
        state.field_state.enterRoom(state.package.roomIndex(world.world_room).?, .{ .x = world.return_x, .y = world.return_y });
        state.field_state.progress.story.scenario.?.castle_tier = @intCast(tier);
        state.combat.progress.story.scenario.?.castle_tier = @intCast(tier);
        state.menu.phase = .item_action;
        _ = try state.tickWithFieldEvents(action, .{});
        try std.testing.expectEqual(.closed, state.menu.phase);
        try std.testing.expectEqualStrings(destination, currentRoomName(&state));
        try std.testing.expect(state.package.rooms[state.field_state.room].canStand(state.field_state.x, state.field_state.y));
        try std.testing.expectEqual(.blinking_mirror, bag.slots[slot].?.id);
    }
}

test "modeled Kaku dice matches plain settlement and RNG through headless acknowledgements" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    try std.testing.expect(state.dice_model != null);
    state.combat.progress.money = 5000;
    state.field_state.progress.money = 5000;
    state.field_state.enterRoom(state.package.roomIndex("vb2_room_8").?, .{ .x = 176, .y = 120 });
    for (0..20) |_| {
        if (state.dice_game != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expect(state.dice_game != null);
    const entry_music = journey.dice.pendingMusic(&state).?;
    try std.testing.expectEqual(.entry, entry_music);
    const random = state.combat.random;
    _ = try journey.dice.advanceFrame(&state, .{}, .{}, null);
    try std.testing.expect(!state.dice_game.?.entry_audio_ready);
    const waiting_tick = state.elapsed_ticks;
    try std.testing.expectError(error.UnexpectedDiceMusicAcknowledgment, journey.dice.advanceFrame(&state, .{}, .{}, .exit));
    try std.testing.expectEqual(waiting_tick, state.elapsed_ticks);
    _ = try journey.dice.advanceFrame(&state, .{}, .{}, entry_music);
    try std.testing.expectEqual(waiting_tick + 1, state.elapsed_ticks);
    try std.testing.expect(state.dice_game.?.entry_audio_ready);
    try std.testing.expect(journey.dice.pendingMusic(&state) == null);
    try std.testing.expectEqual(.allocate, state.dice_game.?.dialogue.phase);
    const step = try journey.dice.advanceFrame(&state, .{}, .{}, null);
    try std.testing.expectEqual(.opening, state.dice_game.?.dialogue.phase);
    try std.testing.expect(step.box_opened);
    try std.testing.expectEqualDeep(random, state.combat.random);

    try advanceKakuPresentation(&state);
    try std.testing.expectEqual(.exit, journey.dice.pendingMusic(&state).?);
    _ = try journey.dice.advanceFrame(&state, .{}, .{}, .exit);
    try std.testing.expect(state.dice_game.?.exit_ready);
    try std.testing.expectEqual(.restore_area_b, journey.dice.pendingMusic(&state).?);
    try std.testing.expectError(error.UnexpectedDiceMusicAcknowledgment, journey.dice.advanceFrame(&state, .{}, .{}, .exit));
    _ = try journey.dice.advanceFrame(&state, .{}, .{}, null);
    try std.testing.expect(state.dice_game != null);
    _ = try journey.dice.advanceFrame(&state, .{}, .{}, .restore_area_b);
    try std.testing.expect(state.dice_game == null);
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("vb2_room_6", currentRoomName(&state));
    const money = state.combat.progress.money;
    const won = scenarioBitSet(&state, 12, 1);
    const final_random = state.combat.random;

    var plain_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var plain = try harness.newState(&plain_members);
    plain.dice_model = null;
    plain.combat.progress.money = 5000;
    plain.field_state.progress.money = 5000;
    plain.field_state.enterRoom(plain.package.roomIndex("vb2_room_8").?, .{ .x = 176, .y = 120 });
    const plain_result = try playFixedDiceWithInput(&plain);
    try std.testing.expectEqual(plain_result.money, money);
    try std.testing.expectEqual(plain_result.won, won);
    try std.testing.expectEqualDeep(plain.combat.random, final_random);
    try std.testing.expectEqualStrings(currentRoomName(&plain), currentRoomName(&state));
}

test "packaged Kaku dice settles the story wager and offers the follow-up game" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.combat.progress.money = 5000;
    state.field_state.progress.money = 5000;
    const dice_room = state.package.roomIndex("vb2_room_8").?;
    state.field_state.enterRoom(dice_room, .{ .x = 176, .y = 120 });
    const result = try playFixedDiceWithInput(&state);
    const money = result.money;
    try std.testing.expectEqual(money, state.combat.progress.money);
    try std.testing.expectEqual(result.won, scenarioBitSet(&state, 12, 1));
    try std.testing.expectEqualStrings("vb2_room_6", currentRoomName(&state));

    setScenarioBit(&state, 12, 1);
    state.combat.progress.story.scenario.?.recruit_flags[32] = 1;
    state.field_state.progress = state.combat.progress;
    state.field_state.enterRoom(dice_room, .{ .x = 176, .y = 120 });
    for (0..20) |_| {
        if (state.dice_game != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expect(state.dice_game != null);
    try std.testing.expectEqual(.profit, state.dice_host.?.session.?.dice.entry.variant);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("vb2_room_6", currentRoomName(&state));
    try std.testing.expectEqual(money, state.combat.progress.money);
}

test "packaged elevator serves both destinations and the bathhouse returns to the field" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.combat.progress.story.scenario.?.recruit_flags[92] = 1;
    state.combat.progress.story.scenario.?.recruit_flags[95] = 1;
    state.field_state.progress = state.combat.progress;
    const lift = state.package.roomIndex("vb5ag_room_8").?;
    for ([_][]const u8{ "vb5a1_room_0", "vb5a2_room_0" }, 0..) |destination, choice| {
        state.field_state.enterRoom(lift, .{ .x = 176, .y = 160 });
        _ = try state.tickWithFieldEvents(.{}, .{});
        try std.testing.expect(state.field_event != null);
        _ = try drainFieldEvent(&state, &.{@intCast(choice)});
        try std.testing.expectEqualStrings(destination, currentRoomName(&state));
    }
    state.field_state.enterRoom(state.package.roomIndex("vb5b2_room_0").?, .{ .x = 152, .y = 432 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqual(.bathhouse, state.menu.phase);
    const progress = state.combat.progress;
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try drainFieldEvent(&state, &.{});
    _ = try state.tickWithFieldEvents(.{ .left = true, .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(.bath, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);
    try std.testing.expect(progress.equal(state.combat.progress));
}

test "packaged floating orb saves and restores field progress" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var save_dir = std.testing.tmpDir(.{});
    defer save_dir.cleanup();
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const room_index = state.package.roomIndex("vc5_room_0").?;
    state.field_state.enterRoom(room_index, .{ .x = 40, .y = 248 });
    _ = try state.tickWithFieldEvents(.{}, .{});
    var effect = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
    for (0..8) |_| {
        if (state.menu.phase != .closed) break;
        effect = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(.inspect_saves, effect);
    try std.testing.expectEqual(.save_slots, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);

    var shared: @TypeOf(state.shared_items) = @splat(null);
    shared[0] = "water_crystal";
    state.shared_items = try state.bindSharedItems(shared);
    setScenarioBit(&state, 1, 16);
    state.field_state.progress.story.scenario.?.recruit_flags[59] = 1;
    state.field_state.progress.money = 4567;
    const inventory = &state.field_state.progress.party.at(0).inventory;
    const slot = inventory.count();
    try std.testing.expect(try inventory.receive(.medicine));
    try state.field_state.progress.storage.deposit(inventory, slot);
    state.combat.progress = state.field_state.progress;

    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    _ = try state.tickWithFieldEvents(action, .{});
    for (0..8) |_| {
        if (state.menu.phase != .closed) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(.save_slots, state.menu.phase);
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(action, .{});
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    try std.testing.expectEqual(.save, try state.tickWithFieldEvents(action, .{}));
    const checkpoint = try journey.Snapshot.capture(state);
    try journey.saveSlot(io, allocator, save_dir.dir, state, state.menu.save_slot, state.menu.save_label);

    var reloaded_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var reloaded = try harness.newState(&reloaded_members);
    _ = try journey.restoreSlotWithSource(io, allocator, save_dir.dir, &reloaded, state.menu.save_slot);
    try std.testing.expectEqualStrings("vc5_room_0", currentRoomName(&reloaded));
    try std.testing.expectEqual(checkpoint.money, reloaded.field_state.progress.money);
    try std.testing.expectEqualDeep(checkpoint.story, reloaded.field_state.progress.story);
    try std.testing.expectEqualDeep(checkpoint.party[0..checkpoint.party_count], reloaded.combat.progress.party.values()[0..checkpoint.party_count]);
    try std.testing.expectEqualDeep(checkpoint.storage.?, reloaded.field_state.progress.storage);
    try std.testing.expectEqualDeep(checkpoint.shared_items.?, reloaded.shared_items);
}

test "packaged floating orb interaction opens save slots at every bound endpoint" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    // The mansion's first visit runs an automatic scene before accepting field actions.
    setScenarioBit(&state, 0, 128);
    var count: usize = 0;
    for (state.room_battles.?.bindings) |binding| {
        for (binding.content.programs) |program| {
            if (program.commands.len != 2) continue;
            const saves = for (program.commands) |command| {
                if (command.kind == .service and command.facility == .save_point) break true;
            } else false;
            if (!saves) continue;
            errdefer std.debug.print("Save orb {s}/{d}\n", .{ binding.room, program.entity });
            const point = binding.interactionPosition(program.entity, null) orelse return error.MissingSaveOrbPosition;
            const room_index = state.package.roomIndex(binding.room).?;
            const room = state.package.rooms[room_index];
            for (std.enums.values(field.Direction)) |direction| {
                const offset = state.package.interaction_offsets[@backingInt(direction)];
                const stand: field.Point = .{ .x = point.x - offset.x, .y = point.y - offset.y };
                if (!room.canStand(stand.x, stand.y)) continue;
                state.field_state.enterRoom(room_index, stand);
                var effect = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = direction } }, .{});
                if (state.field_event) |event| try std.testing.expectEqualStrings(program.id, event.session.instance.?.program_id);
                for (0..8) |_| {
                    if (state.menu.phase != .closed) break;
                    effect = try state.tickWithFieldEvents(.{}, .{});
                }
                try std.testing.expectEqual(.inspect_saves, effect);
                try std.testing.expectEqual(.save_slots, state.menu.phase);
                _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
                try std.testing.expectEqual(.closed, state.menu.phase);
                count += 1;
                break;
            } else return error.UnreachableSaveOrb;
        }
    }
    try std.testing.expectEqual(@as(usize, 16), count);
}

test "packaged field attendants let the party rest, decline, or open save slots" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const offers = [_]struct { room: []const u8, position: field.Point, rest: u8, leave: u8, save: u8 }{
        .{ .room = "vf3_room_1", .position = .{ .x = 304, .y = 144 }, .rest = 0, .leave = 1, .save = 2 },
        .{ .room = "vh1_room_1", .position = .{ .x = 424, .y = 96 }, .rest = 2, .leave = 0, .save = 1 },
    };
    for (offers) |offer| {
        const money = state.combat.progress.money;
        state.combat.progress.party.at(0).hp = 1;
        state.field_state.enterRoom(state.package.roomIndex(offer.room).?, offer.position);
        _ = try state.tickWithFieldEvents(.{}, .{});
        try interactFacing(&state, .up, &.{offer.leave});
        try std.testing.expectEqual(.closed, state.menu.phase);
        try std.testing.expectEqual(@as(u16, 1), state.combat.progress.party.at(0).hp);
        try interactFacing(&state, .up, &.{offer.save});
        try std.testing.expectEqual(.save_slots, state.menu.phase);
        _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
        try std.testing.expectEqual(.closed, state.menu.phase);
        try std.testing.expectEqual(@as(u16, 1), state.combat.progress.party.at(0).hp);
        try interactFacing(&state, .up, &.{offer.rest});
        try std.testing.expectEqual(.closed, state.menu.phase);
        try std.testing.expectEqual(state.combat.progress.party.at(0).max_hp, state.combat.progress.party.at(0).hp);
        try std.testing.expectEqual(money, state.combat.progress.money);
    }
}

test "packaged closed inn variants return to the field without opening a service menu" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    const variants = [_]struct { room: []const u8, position: field.Point, story9: u8, story10: u8, program: []const u8 }{
        .{ .room = "va3_room_2", .position = .{ .x = 336, .y = 208 }, .story9 = 0, .story10 = 0, .program = "va3_room_2_e10_interaction" },
        .{ .room = "va3_room_2", .position = .{ .x = 288, .y = 256 }, .story9 = 16 | 32, .story10 = 0, .program = "va3_room_2_e26_interaction" },
        .{ .room = "va3_room_2", .position = .{ .x = 336, .y = 208 }, .story9 = 0, .story10 = 2 | 4, .program = "va3_room_2_e27_interaction" },
        .{ .room = "vz3_room_2", .position = .{ .x = 336, .y = 208 }, .story9 = 0, .story10 = 4, .program = "vz3_room_2_e04_interaction" },
    };
    for (variants) |variant| {
        errdefer std.debug.print("Closed inn variant {s}\n", .{variant.program});
        state.combat.progress.story.scenario.?.scenario[9] = variant.story9;
        state.combat.progress.story.scenario.?.scenario[10] = variant.story10;
        state.field_state.progress = state.combat.progress;
        state.field_state.enterRoom(state.package.roomIndex(variant.room).?, variant.position);
        _ = try state.tickWithFieldEvents(.{}, .{});
        _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = .up } }, .{});
        const event = state.field_event orelse return error.MissingInnResponse;
        try std.testing.expectEqualStrings(variant.program, event.session.instance.?.program_id);
        _ = try drainFieldEvent(&state, &.{});
        try std.testing.expectEqual(.closed, state.menu.phase);
        try std.testing.expect(state.field_state.pending_service == null);
    }
}

test "canonical Marco cup game, Georges card game, and Kirov sugar purchase" {
    var harness = try CanonicalHarness.load(std.testing.allocator, std.testing.io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    defer state.deinitActiveModes();

    state.combat.progress.story.scenario.?.castle_tier = 3;
    state.combat.progress.money = 2000;
    state.field_state.progress = state.combat.progress;

    // 1. Marco in Warriors' Village (ve1_room_0): cup game profit >= 5000 recruits slot 103.
    state.field_state.enterRoom(state.package.roomIndex("ve1_room_0").?, .{ .x = 648, .y = 392 });
    state.enterEncounterRoom();
    try finishCoinProfitGame(&state, .up);
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[103] & 3);

    // 2. Kirov sugar purchase (vg1_room_3).
    state.field_state.enterRoom(state.package.roomIndex("vg1_room_3").?, .{ .x = 168, .y = 112 });
    state.enterEncounterRoom();
    try interactService(&state, .up);
    try buyStockItem(&state, .sugar, 0);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(.closed, state.menu.phase);

    // 3. Georges in Kirov Inn (vg1_room_5): card game completion recruits slot 84.
    state.field_state.enterRoom(state.package.roomIndex("vg1_room_5").?, .{ .x = 192, .y = 176 });
    state.enterEncounterRoom();
    try finishKarutaWinGame(&state, .right);
    try std.testing.expectEqual(@as(u8, 1), state.combat.progress.story.scenario.?.recruit_flags[84] & 3);
}

test "canonical Chapter 1 Gregminster shops rune appraisal and optional Sarady crystal detour" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    state.combat.progress.money = 20000;
    state.field_state.progress = state.combat.progress;

    // Enter va1_room_0 from vaa_room_10, then visit Gregminster Item & Armor Shops (va1_room_6).
    state.field_state.enterRoom(state.package.roomIndex("va1_room_0").?, .{ .x = 1088, .y = 608 });
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("va1_room_6", currentRoomName(&state));

    // Armor shop counter at (408, 136): open shop -> [bandanna..wing_boots], buy wing_boots (index 6) and leather_coat (index 4).
    try walkTo(allocator, &state, null, 408, 152, &.{});
    try interactService(&state, .up);
    try std.testing.expectEqual(pause_menu.Phase.shop, state.menu.phase);
    const rules = state.field_state.item_rules.?;
    try std.testing.expectEqual(@as(usize, 7), state.menu.shopStock(rules).len);
    try std.testing.expectEqual(field.items.Id.wing_boots, state.menu.shopStock(rules)[6]);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.buy_member, state.menu.phase);
    for (0..6) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.confirm_buy, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.shop_notice, state.menu.phase);
    try std.testing.expectEqual(@as(u32, 9800), state.combat.progress.money);
    try std.testing.expectEqual(field.items.Id.wing_boots, members[0].inventory.slots[members[0].inventory.count() - 1].?.id);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.closed, state.menu.phase);

    // Item shop counter at (88, 136): [medicine, antitoxin]. Buy antitoxin (index 1 -> 200 bits).
    try walkTo(allocator, &state, null, 88, 152, &.{});
    try interactService(&state, .up);
    try std.testing.expectEqual(pause_menu.Phase.shop, state.menu.phase);
    try std.testing.expectEqual(@as(usize, 2), state.menu.shopStock(rules).len);
    try std.testing.expectEqual(field.items.Id.antitoxin, state.menu.shopStock(rules)[1]);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(@as(u32, 9600), state.combat.progress.money);
    try std.testing.expectEqual(field.items.Id.antitoxin, members[0].inventory.slots[members[0].inventory.count() - 1].?.id);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.closed, state.menu.phase);

    // Rune Shop (va1_room_8) counter at (184, 104).
    state.field_state.enterRoom(state.package.roomIndex("va1_room_8").?, .{ .x = 184, .y = 120 });
    try interactService(&state, .up);
    try std.testing.expectEqual(pause_menu.Phase.rune_service, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.closed, state.menu.phase);

    // Appraisal Shop (va1_room_11) counter at (120, 104).
    const urn_slot = members[0].inventory.count();
    members[0].inventory.slots[urn_slot] = .{ .id = .octopus_urn, .uses = 0, .identified = false };
    state.field_state.progress = state.combat.progress;
    state.field_state.enterRoom(state.package.roomIndex("va1_room_11").?, .{ .x = 120, .y = 120 });
    try interactService(&state, .up);
    try std.testing.expectEqual(pause_menu.Phase.appraisal, state.menu.phase);
    for (0..urn_slot) |_| _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.confirm_appraisal, state.menu.phase);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.appraisal_notice, state.menu.phase);
    try std.testing.expect(state.combat.progress.party.at(0).inventory.slots[urn_slot].?.identified);
    try std.testing.expectEqual(@as(u32, 9100), state.combat.progress.money);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.closed, state.menu.phase);

    // Chapter 1 optional Sarady trip: va5_room_0 -> va5_room_2 (Water crystal shop) & va5_room_3 (Fortune crystal).
    state.field_state.enterRoom(state.package.roomIndex("va5_room_0").?, .{ .x = 128, .y = 184 });
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try walkTo(allocator, &state, null, 128, 184, &.{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("va5_room_2", currentRoomName(&state));
    try walkTo(allocator, &state, null, 112, 120, &.{});
    try interactService(&state, .up);
    try std.testing.expectEqual(pause_menu.Phase.shop, state.menu.phase);
    try std.testing.expectEqual(@as(usize, 2), state.menu.shopStock(rules).len);
    try std.testing.expectEqual(field.items.Id.water_crystal, state.menu.shopStock(rules)[1]);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    try std.testing.expectEqual(@as(u32, 2100), state.combat.progress.money);
    try std.testing.expectEqual(field.items.Id.water_crystal, members[0].inventory.slots[members[0].inventory.count() - 1].?.id);
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try std.testing.expectEqual(pause_menu.Phase.closed, state.menu.phase);

    // Leave shop back to va5_room_0, enter va5_room_3 back room, claim Fortune crystal cleanly.
    state.field_state.enterRoom(state.package.roomIndex("va5_room_0").?, .{ .x = 416, .y = 144 });
    _ = try state.tickWithFieldEvents(.{ .field = .{ .direction = .up } }, .{});
    if (state.field_event != null) _ = try drainFieldEvent(&state, &.{});
    try std.testing.expectEqualStrings("va5_room_3", currentRoomName(&state));
    // Verify scenario[0]&128 clear -> Fortune crystal when space exists, refused without setting flag when full.
    var scenario = state.combat.progress.story.scenario.?;
    scenario.scenario[0] &= ~@as(u8, 128);
    scenario.scenario[47] &= ~@as(u8, 32);
    state.combat.progress.story.scenario = scenario;
    state.field_state.progress.story.scenario = scenario;
    const fill_start = @min(members[0].inventory.count(), 8);
    for (fill_start..9) |slot| members[0].inventory.slots[slot] = .{ .id = .medicine, .uses = 6 };
    state.field_state.progress = state.combat.progress;
    try walkTo(allocator, &state, null, 192, 112, &.{});
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(!scenarioBitSet(&state, 47, 32));
    for (fill_start..9) |slot| members[0].inventory.slots[slot] = null;
    state.field_state.progress = state.combat.progress;
    try interactFacing(&state, .up, &.{});
    try std.testing.expect(scenarioBitSet(&state, 47, 32));
    try std.testing.expectEqual(field.items.Id.fortune_crystal, members[0].inventory.slots[fill_start].?.id);
}
