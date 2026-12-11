const std = @import("std");
const field = @import("field");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_field_input = @import("field_input.zig");
const scenarioBitSet = canonical_field_input.scenarioBitSet;
const drainFieldEvent = canonical_field_input.drainFieldEvent;

fn nextMatchingCard(cards: journey.dice.games.contracts.KarutaSession) ?usize {
    if (cards.first) |selected| {
        for (cards.cells, 0..) |card, index| {
            if (card.state == .face_down and card.face == cards.cells[selected].face) return index;
        }
        return selected;
    }
    for (cards.cells, 0..) |first, i| {
        if (first.state != .face_down) continue;
        for (cards.cells[i + 1 ..]) |second| {
            if (second.state == .face_down and second.face == first.face) return i;
        }
    }
    return null;
}

pub fn advanceKakuPresentation(state: *journey.State) !void {
    for (0..8000) |_| {
        const active = state.dice_game orelse break;
        if (journey.dice.pendingMusic(state) != null) break;
        const dice = state.dice_host.?.session.?.dice;
        const aim = if (dice.phase == .player_roll) dice.throw_control else null;
        const pressed: journey.dice.Entry.Buttons = if (active.result != null or dice.phase == .proposal)
            .{ .confirm = true }
        else if (dice.phase == .fixed_prompt)
            .{ .cancel = true }
        else if (aim) |control|
            .{ .up = control.strength < 96, .confirm = control.strength >= 96 and @abs(control.horizontal_pixels - 160) < 5 }
        else
            .{};
        _ = try journey.dice.advanceFrame(state, .{}, .{ .pressed = pressed }, null);
    }
}

pub fn playFixedDiceWithInput(state: *journey.State) !struct { money: u32, won: bool } {
    for (0..20) |_| {
        if (state.dice_game != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expect(state.dice_game != null);
    try std.testing.expectEqual(.fixed, state.dice_host.?.session.?.dice.entry.variant);
    if (journey.dice.usesModel(state)) {
        _ = try journey.dice.advanceFrame(state, .{}, .{}, .entry);
        try advanceKakuPresentation(state);
        try std.testing.expectEqual(.exit, journey.dice.pendingMusic(state).?);
        _ = try journey.dice.advanceFrame(state, .{}, .{}, .exit);
        _ = try journey.dice.advanceFrame(state, .{}, .{}, .restore_area_b);
        try std.testing.expect(state.dice_game == null);
        _ = try drainFieldEvent(state, &.{});
        return .{ .money = state.combat.progress.money, .won = scenarioBitSet(state, 12, 1) };
    }
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    _ = try state.tickWithFieldEvents(action, .{});
    for (0..3000) |_| {
        const dice = state.dice_host.?.session.?.dice;
        if (dice.phase == .acknowledged) break;
        const aim = if (dice.phase == .player_roll) dice.throw_control else null;
        const raise_strength = if (aim) |control| control.strength < 96 else false;
        const input: pause_menu.Input = .{ .field = .{
            .action = dice.phase == .fixed_prompt or dice.phase == .tie_prompt or
                (aim != null and !raise_strength and @abs(aim.?.horizontal_pixels - 160) < 5),
            .menu_direction = if (raise_strength) .up else null,
        } };
        _ = try state.tickWithFieldEvents(input, .{});
    }
    try std.testing.expectEqual(.acknowledged, state.dice_host.?.session.?.dice.phase);
    const money = state.dice_host.?.wallet.money;
    const won = state.dice_host.?.wallet.dice_flags.fixed_won;
    _ = try state.tickWithFieldEvents(action, .{});
    try std.testing.expect(state.dice_game == null);
    _ = try drainFieldEvent(state, &.{});
    return .{ .money = money, .won = won };
}

pub fn finishCoinProfitGame(state: *journey.State, facing: field.Direction) !void {
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    const cancel: pause_menu.Input = .{ .field = .{ .cancel = true } };
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = facing } }, .{});
    for (0..32) |_| {
        if (state.side_game != null) break;
        if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
        if (state.side_game != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expect(state.side_game != null and state.dice_host.?.session.? == .coin);
    for (0..64) |_| {
        const coin = state.dice_host.?.session.?.coin;
        if (coin.phase == .exited) break;
        const stakes = coin.rules.stakes;
        const want_diff: u8 = if (state.combat.progress.money >= stakes[2]) 2 else if (state.combat.progress.money >= stakes[1]) 1 else 0;
        while (state.dice_host.?.session.?.coin.difficulty != want_diff) {
            _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        }
        _ = try state.tickWithFieldEvents(action, .{});
        for (0..500) |_| {
            if (state.dice_host.?.session.?.coin.phase == .choice and
                state.side_game.?.shuffle_ticks == journey.side_games.shuffle_frames) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
        }
        try std.testing.expectEqual(.choice, state.dice_host.?.session.?.coin.phase);
        const target = state.dice_host.?.session.?.coin.coin_position;
        while (state.dice_host.?.session.?.coin.cup != target) {
            _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        }
        _ = try state.tickWithFieldEvents(action, .{});
        for (0..500) |_| {
            if (state.dice_host.?.session.?.coin.phase == .acknowledged) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
        }
        const done = state.dice_host.?.session.?.coin;
        try std.testing.expectEqual(.acknowledged, done.phase);
        try std.testing.expect(done.win);
        if (done.consequence == .profit_flag) {
            _ = try state.tickWithFieldEvents(action, .{});
            break;
        }
        _ = try state.tickWithFieldEvents(action, .{});
    }
    if (state.side_game != null) _ = try state.tickWithFieldEvents(cancel, .{});
    try std.testing.expect(state.side_game == null);
    for (0..12) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
    }
}

pub fn finishKarutaWinGame(state: *journey.State, facing: field.Direction) !void {
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    const cancel: pause_menu.Input = .{ .field = .{ .cancel = true } };
    for (0..8) |_| {
        try startKarutaGame(state, facing);
        playKarutaRound(state) catch |err| switch (err) {
            // A chain can leave this deal without a selectable matching pair.
            // Leave through the card game's Cancel action and talk to Georges again.
            error.NoCardPair => {
                _ = try state.tickWithFieldEvents(cancel, .{});
                try finishKarutaConversation(state);
                continue;
            },
            else => return err,
        };
        if (state.dice_host.?.session.?.karuta.consequence == .story_flag) {
            _ = try state.tickWithFieldEvents(action, .{});
        } else {
            _ = try state.tickWithFieldEvents(cancel, .{});
        }
        return finishKarutaConversation(state);
    }
    return error.NoWinningCardDeal;
}

fn startKarutaGame(state: *journey.State, facing: field.Direction) !void {
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = facing } }, .{});
    for (0..32) |_| {
        if (state.side_game != null) break;
        if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
        if (state.side_game != null) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expect(state.side_game != null and state.dice_host.?.session.? == .karuta);
}

fn finishKarutaConversation(state: *journey.State) !void {
    try std.testing.expect(state.side_game == null);
    for (0..12) |_| {
        _ = try state.tickWithFieldEvents(.{}, .{});
        if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
    }
}

pub fn playKarutaRound(state: *journey.State) !void {
    const action: pause_menu.Input = .{ .field = .{ .action = true } };
    _ = try state.tickWithFieldEvents(action, .{});
    for (0..300) |_| {
        if (state.dice_host.?.session.?.karuta.phase == .play) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(.play, state.dice_host.?.session.?.karuta.phase);
    for (0..2 * journey.dice.games.contracts.cell_count) |_| {
        const cards = state.dice_host.?.session.?.karuta;
        if (cards.phase == .proposal or cards.phase == .acknowledged) break;
        const index = nextMatchingCard(cards) orelse return error.NoCardPair;
        const target_row = index / cards.rules.columns;
        const target_col = index % cards.rules.columns;
        while (state.dice_host.?.session.?.karuta.cursor_row < target_row)
            _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
        while (state.dice_host.?.session.?.karuta.cursor_row > target_row)
            _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .up } }, .{});
        while (state.dice_host.?.session.?.karuta.cursor_column < target_col)
            _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
        while (state.dice_host.?.session.?.karuta.cursor_column > target_col)
            _ = try state.tickWithFieldEvents(.{ .left = true }, .{});
        _ = try state.tickWithFieldEvents(action, .{});
        // A match can start further matches among its neighbours. Allow time
        // for the whole board to resolve before choosing the next pair.
        const rules = cards.rules;
        const per_card = 2 * @as(usize, rules.flip_frames) + rules.resolve_frames +
            2 * @as(usize, rules.matched_scale_frames) + rules.matched_fade_frames;
        for (0..cards.cells.len * per_card) |_| {
            const now = state.dice_host.?.session.?.karuta;
            if (now.phase != .play or now.boardStable()) break;
            _ = try state.tickWithFieldEvents(.{}, .{});
        } else return error.CardAnimationDidNotFinish;
    }
    for (0..4) |_| {
        if (state.dice_host.?.session.?.karuta.phase == .acknowledged) break;
        _ = try state.tickWithFieldEvents(.{}, .{});
    }
    try std.testing.expectEqual(.acknowledged, state.dice_host.?.session.?.karuta.phase);
}

pub fn interactService(state: *journey.State, facing: field.Direction) !void {
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true, .direction = facing } }, .{});
    if (state.field_event != null) _ = try drainFieldEvent(state, &.{});
}

pub fn buyStockItem(state: *journey.State, item: field.items.Id, member: usize) !void {
    errdefer std.debug.print("Purchase of {s} for party slot {d} failed, {d} potch, menu {s}: {s}\n", .{
        @tagName(item), member, state.combat.progress.money, @tagName(state.menu.phase), state.menu.message,
    });
    try std.testing.expectEqual(.shop, state.menu.phase);
    const rules = state.field_state.item_rules.?;
    const stock_index = std.mem.indexOfScalar(field.items.Id, state.menu.shopStock(rules), item) orelse return error.MissingShopItem;
    const price = rules.offerGood(item).?.price;
    const money = state.combat.progress.money;
    try std.testing.expect(money >= price);
    const confirm: pause_menu.Input = .{ .field = .{ .action = true } };
    _ = try state.tickWithFieldEvents(confirm, .{});
    while (state.menu.member != member) _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    while (state.menu.stock_slot != stock_index) _ = try state.tickWithFieldEvents(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    _ = try state.tickWithFieldEvents(.{ .right = true }, .{});
    _ = try state.tickWithFieldEvents(confirm, .{});
    try std.testing.expectEqual(money - price, state.combat.progress.money);
    _ = try state.tickWithFieldEvents(confirm, .{});
    try std.testing.expectEqual(.shop, state.menu.phase);
}
