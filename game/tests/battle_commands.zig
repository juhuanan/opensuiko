const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const allocator = std.testing.allocator;
const choose = @import("battle_fixtures.zig").choose;

fn fightTrial(state: *battle.State) !void {
    var wins: usize = 0;
    var expected_money: u32 = 350;
    for (0..30000) |_| {
        try state.progress.validate();
        for (0..state.enemyCount()) |index| try std.testing.expect(state.enemy_hp[index] <= state.enemy(index).max_hp);
        switch (state.phase) {
            .intro, .target, .item, .item_target, .confirm_round => state.tick(.{ .confirm = true }),
            .command => {
                const member = state.progress.party.at(state.actor).*;
                const command: @import("game").Command = if (member.hp < 70 and member.inventory.count() > 0) .item else if (state.encounter == 1 and state.round == 1) .defend else .attack;
                try choose(state, command);
            },
            .resolving => state.tick(.{}),
            .victory => {
                wins += 1;
                try std.testing.expectEqual(wins - 1, state.encounter);
                expected_money += state.reward_money;
                try std.testing.expectEqual(expected_money, state.progress.money);
                const before = state.progress.party.at(0).*;
                const other = state.progress.party.at(1).*;
                const experience = state.activeCharacters().experience;
                for (0..100) |_| state.tick(.{});
                try std.testing.expectEqual(expected_money, state.progress.money);
                try std.testing.expectEqualDeep(experience, state.activeCharacters().experience);
                state.tick(.{ .confirm = true });
                try std.testing.expectEqualDeep(before, state.progress.party.at(0).*);
                try std.testing.expectEqualDeep(other, state.progress.party.at(1).*);
            },
            .complete => {
                try std.testing.expectEqual(@as(usize, 3), wins);
                try std.testing.expectEqual(@as(u32, 930), state.progress.money);
                try std.testing.expect(state.characterMut(0).experience <= 850 and state.characterMut(1).experience <= 850);
                return;
            },
            else => return error.TrialFailed,
        }
    }
    return error.TrialDidNotFinish;
}

test "three fights carry HP, inventory, money and EXP with no duplicate victory rewards" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    for (0..20) |case| {
        const seed = if (case == 19) battle.trial_seed else case;
        var members: [2]battle.Member = undefined;
        var state = try battle.State.init(content.value, rules.value, &members, seed);
        try fightTrial(&state);
        state.tick(.{ .restart = true });
        try std.testing.expectEqual(@as(usize, 0), state.encounter);
        try std.testing.expectEqual(@as(u32, 350), state.progress.money);
        try std.testing.expectEqual(@as(u16, 100), members[0].hp);
        try std.testing.expectEqual(@as(u16, 120), members[1].hp);
        try std.testing.expectEqual(@as(u16, 6), members[0].inventory.slots[0].?.uses);
        try std.testing.expectEqualSlices(u32, &.{ 0, 0 }, state.activeCharacters().experience[0..2]);
    }
}

test "cancel target, item target, earlier actor, round and quit without mutating progress" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [2]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    const bag = &members[0].inventory;
    const original = bag.*;
    bag.slots = @splat(null);
    bag.slots[0] = .{ .id = .bandanna, .uses = 0 };
    state.tick(.{ .confirm = true });
    try std.testing.expect(!state.picker.enabled[@backingInt(@import("game").Command.item)]);
    bag.slots[1] = original.slots[0];
    bag.slots[2] = .{ .id = .sacrificial_buddha, .uses = 0 };
    bag.slots[3] = original.slots[1];
    const mixed_bag = bag.*;
    state.choose(0);
    try choose(&state, .attack);
    try std.testing.expectEqual(state.partyCount() + state.selection, state.selectedTargetActor().?);
    try std.testing.expectEqual(state.enemyCount(), state.targetSelection().?.count);
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(.command, state.phase);
    try choose(&state, .attack);
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(@as(usize, 1), state.actor);
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(@as(usize, 0), state.actor);
    try choose(&state, .item);
    try std.testing.expectEqual(@as(usize, 1), state.selection);
    state.tick(.{ .down = true });
    state.tick(.{ .confirm = true });
    state.tick(.{ .up = true });
    try std.testing.expectEqual(state.selection, state.selectedTargetActor().?);
    try std.testing.expectEqual(state.partyCount(), state.targetSelection().?.count);
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(.item, state.phase);
    try std.testing.expectEqual(@as(usize, 3), state.selection);
    state.tick(.{ .cancel = true });
    try choose(&state, .defend);
    try choose(&state, .defend);
    try std.testing.expectEqual(.confirm_round, state.phase);
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(.command, state.phase);
    try std.testing.expectEqual(@as(u16, 100), members[0].hp);
    try std.testing.expectEqualDeep(mixed_bag, bag.*);
    try std.testing.expectEqual(@as(u32, 350), state.progress.money);
    state.tick(.{ .cancel = true });
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(.confirm_quit, state.phase);
    state.tick(.{ .confirm = true });
    try std.testing.expect(!state.quit_requested);
    state.tick(.{ .cancel = true });
    state.tick(.{ .left = true });
    state.tick(.{ .confirm = true });
    try std.testing.expect(state.quit_requested);
}

test "battle command flow follows formation through sleep, Unite and backtracking" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    state.setFormation(.{ 3, 2, 0, 1, 5, 4 });
    members[3].hp = 0;
    state.asleep[0] = 1;
    state.departed[4] = true;
    state.enterRoundMenu();
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(@as(usize, 2), state.actor);
    try choose(&state, .unite);
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(@as(usize, 2), state.actions[1].?.assist);
    try std.testing.expectEqual(@as(usize, 5), state.actor);
    try choose(&state, .defend);
    try std.testing.expectEqual(.confirm_round, state.phase);

    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(@as(usize, 5), state.actor);
    try std.testing.expectEqual(.defend, state.picker.selected);
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(@as(usize, 0), state.actor);
    try std.testing.expectEqual(.defend, state.picker.selected);
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(@as(usize, 2), state.actor);
    try std.testing.expectEqual(.unite, state.picker.selected);
    try std.testing.expect(state.actions[1] == null);

    try choose(&state, .defend);
    for ([_]usize{ 0, 1, 5 }) |member| {
        try std.testing.expectEqual(member, state.actor);
        try choose(&state, .defend);
    }
    try std.testing.expectEqual(.confirm_round, state.phase);
}

test "battle command flow keeps a disabled previous item on Defend and handles an all-asleep party" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    state.tick(.{ .confirm = true });
    state.tick(.{ .confirm = true });
    try choose(&state, .item);
    state.tick(.{ .confirm = true });
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(@as(usize, 1), state.actor);
    members[0].inventory.slots = @splat(null);
    state.tick(.{ .cancel = true });
    try std.testing.expect(state.picker.enabled[0]);
    try std.testing.expectEqual(.defend, state.picker.selected);

    state.asleep = @splat(1);
    state.enterRoundMenu();
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(.confirm_round, state.phase);
    const random = state.random;
    state.tick(.{ .cancel = true });
    try std.testing.expectEqual(.command, state.phase);
    try std.testing.expectEqual(@as(usize, 5), state.actor);
    try std.testing.expectEqualDeep(random, state.random);
    try choose(&state, .defend);
    state.tick(.{ .confirm = true });
    for (state.acted[0..state.partyCount()]) |acted| try std.testing.expect(acted);
}

test "battle command flow lets the player review or cancel Free Will before combat starts" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [6]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    state.tick(.{ .confirm = true });
    const random = state.random;
    const enemy_hp = state.enemy_hp;
    for (0..3) |choice| {
        state.tick(.{ .up = true });
        state.tick(.{ .confirm = true });
        try std.testing.expectEqual(.confirm_round, state.phase);
        try std.testing.expect(state.yes);
        try std.testing.expect(state.actions[0].? == .attack);
        state.tick(.{});
        try std.testing.expectEqualDeep(random, state.random);
        try std.testing.expectEqual(enemy_hp, state.enemy_hp);
        if (choice == 2) break;
        if (choice == 0) state.tick(.{ .cancel = true }) else {
            state.tick(.{ .down = true });
            state.tick(.{ .confirm = true });
        }
        try std.testing.expectEqual(.battle_menu, state.phase);
        for (state.actions) |action| try std.testing.expect(action == null);
    }
    state.tick(.{ .confirm = true, .cancel = true });
    try std.testing.expectEqual(.resolving, state.phase);
}

fn finishRound(state: *battle.State) !void {
    for (0..1000) |_| {
        state.tick(.{});
        if (state.phase != .resolving) return;
    }
    return error.RoundStuck;
}

test "Medicine commits once, leaves full HP untouched and survives later frames" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    for ([_]u16{ 35, 100 }) |starting_hp| {
        var members: [2]battle.Member = undefined;
        var state = try battle.State.init(content.value, rules.value, &members, 17);
        members[0].hp = starting_hp;
        state.tick(.{ .confirm = true });
        try choose(&state, .item);
        state.tick(.{ .confirm = true });
        state.tick(.{ .confirm = true });
        try choose(&state, .attack);
        state.tick(.{ .confirm = true });
        state.tick(.{ .confirm = true });
        try finishRound(&state);
        try std.testing.expectEqual(@as(u16, 5), members[0].inventory.slots[0].?.uses);
        try std.testing.expectEqual(@as(u16, 100), members[0].hp);
        try std.testing.expectEqual(.victory, state.phase);
        for (0..500) |_| state.tick(.{});
        try std.testing.expectEqual(@as(u16, 5), members[0].inventory.slots[0].?.uses);
    }
}

test "all-defend can lose, skipped KO actors earn no EXP, and defeat can restart" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [2]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, 17);
    members[0].hp = 0;
    members[0].status = .unconscious;
    members[1].hp = 1;
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(@as(usize, 1), state.actor);
    for (0..10000) |_| {
        switch (state.phase) {
            .command => try choose(&state, .defend),
            .confirm_round => state.tick(.{ .confirm = true }),
            .resolving => state.tick(.{}),
            .defeat => break,
            else => return error.UnexpectedPhase,
        }
    }
    try std.testing.expectEqual(.defeat, state.phase);
    try std.testing.expectEqual(@as(u32, 350), state.progress.money);
    try std.testing.expectEqualSlices(u32, &.{ 0, 0 }, state.activeCharacters().experience[0..2]);
    state.tick(.{ .confirm = true });
    try std.testing.expectEqual(.intro, state.phase);
    try std.testing.expectEqual(@as(u16, 100), members[0].hp);
    try std.testing.expectEqual(.healthy, members[0].status);
}

fn startThreeBonBons(state: *battle.State) void {
    state.phase = .victory;
    state.tick(.{ .confirm = true });
}

fn selectAttack(state: *battle.State, target: usize) !void {
    try choose(state, .attack);
    for (0..3) |_| {
        if (state.selection == target) break;
        state.tick(.{ .down = true });
    }
    try std.testing.expectEqual(target, state.selection);
    state.tick(.{ .confirm = true });
}

test "each party member keeps their selected BonBon through execution and only hits that target" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    for (0..20) |seed| for (0..3) |hero_target| for (0..3) |gremio_target| {
        var members: [2]battle.Member = undefined;
        var state = try battle.State.init(content.value, rules.value, &members, seed);
        startThreeBonBons(&state);
        try selectAttack(&state, hero_target);
        try selectAttack(&state, gremio_target);
        try std.testing.expectEqual(hero_target, state.actions[0].?.attack);
        try std.testing.expectEqual(gremio_target, state.actions[1].?.attack);
        state.tick(.{ .confirm = true });
        var observed = false;
        for (0..1000) |_| {
            state.tick(.{});
            if (state.active) |effect| if (effect.actor == 1) {
                const expected = if (state.enemy_hp[gremio_target] > 0) gremio_target else blk: {
                    for (0..3) |index| if (state.enemy_hp[index] > 0) break :blk index;
                    return error.NoLivingBonBon;
                };
                try std.testing.expectEqual(expected + 2, effect.target);
                try std.testing.expectEqual(if (expected != gremio_target) @as(?usize, gremio_target + 2) else null, effect.retargeted_from);
                const before = state.enemy_hp;
                while (state.active != null) {
                    try std.testing.expectEqual(expected + 2, state.active.?.target);
                    state.tick(.{});
                }
                for (0..3) |index| {
                    const hp = if (index == expected) @as(u16, @intCast(@as(u32, before[index]) -| effect.amount)) else before[index];
                    try std.testing.expectEqual(hp, state.enemy_hp[index]);
                }
                observed = true;
                break;
            };
        }
        try std.testing.expect(observed);
    };
}

test "move and confirm together records the new target before choosing the next member" {
    const content = try battle.load(allocator, @embedFile("fixtures/battle_trial.json"));
    defer content.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    var members: [2]battle.Member = undefined;
    var state = try battle.State.init(content.value, rules.value, &members, battle.trial_seed);
    startThreeBonBons(&state);
    try choose(&state, .attack);
    state.tick(.{ .down = true, .confirm = true });
    try std.testing.expectEqual(@as(usize, 1), state.actions[0].?.attack);
    try choose(&state, .attack);
    state.tick(.{ .up = true, .confirm = true });
    try std.testing.expectEqual(@as(usize, 2), state.actions[1].?.attack);
    try std.testing.expectEqual(.confirm_round, state.phase);
}

test "legacy Unite eligibility uses the source poison sleep recovery mask for either member" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    for ([_]usize{ 1, 2 }) |member| for (0..8) |condition| {
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(parsed.value, rules.value, &members, 17);
        switch (condition) {
            0 => state.progress.party.at(member).status = .poisoned,
            1 => state.asleep[member] = 1,
            2 => state.unbalanced[member] = 1,
            3 => state.progress.party.at(member).balloons = 1,
            4 => state.accuracy_reduced[member] = true,
            5 => state.rune_blocked[member] = true,
            6 => state.protection[member] = 3,
            7 => {},
            else => unreachable,
        }
        try std.testing.expectEqual(condition >= 3, state.canUnite(2));
    };
}

test "legacy battle items consume on no effect and protection without changing field policy" {
    const parsed = try battle.load(allocator, @embedFile("fixtures/battle_canonical.json"));
    defer parsed.deinit();
    const rules = try field.items.load(allocator, field.items.zon);
    defer rules.deinit();
    for ([_]field.items.Id{ .medicine, .mega_medicine, .antitoxin, .needle }) |id| for (0..3) |condition| {
        var members: [6]battle.Member = undefined;
        var state = try battle.State.init(parsed.value, rules.value, &members, 17);
        state.progress.party.at(1).max_hp = 1000;
        state.progress.party.at(1).hp = if (condition == 0) 1000 else 1;
        state.progress.party.at(1).status = if (condition == 0) .healthy else .poisoned;
        state.progress.party.at(1).balloons = if (condition == 0) 0 else 3;
        state.protection[1] = if (condition == 1) 3 else 0;
        state.progress.party.at(0).inventory.slots = @splat(null);
        state.progress.party.at(0).inventory.slots[0] = .{ .id = id, .uses = 1 };
        state.progress.party.at(0).inventory.slots[1] = .{ .id = .bandanna, .uses = 0 };
        state.phase = .resolving;
        state.actions[0] = .{ .item = .{ .slot = 0, .target = 1, .id = id } };
        state.active = .{ .actor = 0, .target = 1, .kind = .item, .item_id = id };
        state.action_ticks = state.impactTick() - 1;
        state.tick(.{});
        try std.testing.expectEqual(field.items.Id.bandanna, state.progress.party.at(0).inventory.slots[0].?.id);
        const amount: u16 = if (condition == 2) rules.value.consumable(id).?.heal_hp else 0;
        try std.testing.expectEqual(@as(u16, if (condition == 0) 1000 else 1) + amount, state.progress.party.at(1).hp);
        if (condition != 0 and id == .antitoxin) try std.testing.expectEqual(field.game_state.Status.healthy, state.progress.party.at(1).status);
        if (condition != 0 and id == .needle) try std.testing.expectEqual(@as(u8, 2), state.progress.party.at(1).balloons);
    };
}
