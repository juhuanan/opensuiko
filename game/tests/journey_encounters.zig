const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const pause = @import("pause_menu");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const support = @import("journey_fixtures.zig");
const Fixtures = support.Fixtures;
const confirm = support.confirm;
const finishBattle = support.finishBattle;
const spellIndex = support.spellIndex;

test "battle entrance rotates into formation before the first command accepts input" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    state.combat.presentation_refusal = "InvalidUniteSceneBinding";
    state.combat.unite_trails[0].visible = true;
    const random = state.combat.random;
    try state.beginEncounter(0);
    try expect(state.combat.presentation_refusal.len == 0 and !state.combat.unite_trails[0].visible);

    const Sample = struct { tick: u32, pitch: i32, rotation: i32, x: f32, y: f32 };
    for ([_]Sample{
        .{ .tick = 0, .pitch = 0, .rotation = 0, .x = 480, .y = 360 },
        .{ .tick = 1, .pitch = -13, .rotation = 10, .x = 476, .y = 358 },
        .{ .tick = 30, .pitch = -384, .rotation = 303, .x = 400, .y = 300 },
        .{ .tick = 60, .pitch = -768, .rotation = 607, .x = 320, .y = 240 },
        .{ .tick = 61, .pitch = -768, .rotation = 608, .x = 320, .y = 240 },
        .{ .tick = 82, .pitch = -768, .rotation = 608, .x = 320, .y = 240 },
    }) |sample| {
        while (state.combat.camera_ticks < sample.tick) {
            try equal(battle.Phase.entering, state.combat.phase);
            _ = state.tick(.{}, .{ .down = true, .confirm = true, .cancel = true });
        }
        const pose = battle.layout.currentCamera(state.combat);
        try equal([3]i32{ sample.pitch, 0, sample.rotation }, pose.angles);
        const origin = battle.layout.worldPoint(state.combat, .{ .x = 0, .y = 0, .z = 0 });
        try equal(sample.x, origin.x);
        try equal(sample.y, origin.y);
    }
    try equal(battle.Phase.battle_menu, state.combat.phase);
    try equal(@as(usize, 0), state.combat.selection);
    try std.testing.expectEqualDeep(random, state.combat.random);
    _ = state.tick(.{}, .{ .confirm = true });
    try equal(battle.Phase.command, state.combat.phase);
}

test "defeat departure advances behind retry and preserves checkpoint" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try state.beginEncounter(0);
    const hp = state.combat.hp(0);
    const random = state.combat.random;
    state.combat.progress.party.at(0).balloons = 3;
    state.combat.beginDeparture(0);
    state.combat.phase = .defeat;
    state.mode = .defeat;
    const start = state.combat.camera_ticks;
    const origin = battle.layout.worldPosition(&state.combat, 0);
    for (0..96) |_| _ = state.tick(.{}, .{});
    try expect(battle.layout.worldPosition(&state.combat, 0).z < origin.z);
    try equal(start + 96, state.combat.camera_ticks);
    try equal(.defeat, state.mode);
    try equal(hp, state.combat.hp(0));
    try std.testing.expectEqualDeep(random, state.combat.random);
    _ = state.tick(.{}, .{});
    try equal(start + 97, state.combat.camera_ticks);
    try expect(state.combat.departures[0] == null);
    _ = state.tick(.{}, .{ .confirm = true });
    try equal(.battle, state.mode);
    try equal(battle.Phase.entering, state.combat.phase);
    try equal([3]i32{ 80, 60, 1024 }, battle.layout.currentCamera(state.combat).translation);
    try expect(!state.combat.departed[0] and state.combat.departures[0] == null);
    try equal(@as(u8, 0), state.combat.progress.party.at(0).balloons);
}

test "two hundred scene battle menu and save cycles preserve owned state and clean parsed data" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const baseline = try journey.Snapshot.capture(state);
    var directory = std.testing.tmpDir(.{ .iterate = true });
    defer directory.cleanup();
    for (0..200) |iteration| {
        try baseline.apply(&state);
        state.bind();
        state.menu.phase = .root;
        state.menu.selected = .setup;
        confirm(&state);
        try equal(.setup, state.menu.phase);
        _ = state.tick(.{ .field = .{ .cancel = true } }, .{});
        _ = state.tick(.{ .field = .{ .cancel = true } }, .{});
        try equal(.closed, state.menu.phase);
        try state.beginEncounter(iteration % state.data.encounters.len);
        if (iteration % 2 == 0) {
            try finishBattle(&state);
        } else {
            for (members[0..6]) |*member| member.hp = 0;
            state.combat.phase = .defeat;
            _ = state.tick(.{}, .{});
            try equal(.defeat, state.mode);
            confirm(&state);
            try equal(.battle, state.mode);
            for (members[0..6]) |member| try expect(member.hp > 0);
            try finishBattle(&state);
        }
        const saved = try journey.Snapshot.capture(state);
        const slot = iteration % pause.save_slots.count;
        try journey.saveSlot(std.testing.io, allocator, directory.dir, state, slot, pause.save_slots.defaultLabel(slot));
        try baseline.apply(&state);
        _ = try journey.restoreSlotWithSource(std.testing.io, allocator, directory.dir, &state, slot);
        try equal(saved.money, state.combat.progress.money);
        try std.testing.expectEqualDeep(saved.party, state.combat.progress.party.values());
        try equal(@as(?battle.Effect, null), state.combat.active);
        try equal(.field, state.mode);
        try state.combat.progress.validate();
    }
}

test "connected encounter returns to the same origin with persistent HP, items, money, XP and one reward" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try expect(state.combat.canCast(1, spellIndex(state.combat, "spell_30")));
    state.menu.phase = .root;
    state.menu.selected = .rune;
    state.menu.member = 1;
    confirm(&state);
    try equal(.rune, state.menu.phase);
    try equal(@as(usize, 1), state.menu.slot);
    state.menu.phase = .closed;
    const x = state.field_state.x;
    const y = state.field_state.y;
    const room = state.field_state.room;
    try state.combat.swapFormation(0, 3);
    members[1].inventory.slots[0].?.uses = 2;
    const money = state.combat.progress.money;
    try state.beginEncounter(0);
    try finishBattle(&state);
    try equal(room, state.field_state.room);
    try equal(x, state.field_state.x);
    try equal(y, state.field_state.y);
    try expect(state.combat.progress.money > money);
    try expect(state.combat.progress.story.forest_battle_one_won);
    try equal(@as(usize, 3), state.combat.formationSlot(0));
    try equal(@as(u16, 2), members[1].inventory.slots[0].?.uses);
    try equal(@as(u8, 6), state.combat.characterAt(0).level);
    for (0..6) |i| try expect(state.combat.award_exp[i] > 0);
    const final_money = state.combat.progress.money;
    const xp = state.combat.activeCharacters().experience;
    const rng = state.combat.random;
    state.combat.commitRewards();
    for (0..60) |_| _ = state.tick(.{}, .{});
    try equal(final_money, state.combat.progress.money);
    try equal(xp, state.combat.activeCharacters().experience);
    try std.testing.expectEqualDeep(rng, state.combat.random);
    try equal(members[0].hp, state.field_state.progress.party.at(0).hp);
}

test "battle selects exact item and rechecks target and item identity at a single impact" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    for ([_]field.items.Id{ .medicine, .mega_medicine, .antitoxin, .needle }) |id| {
        for (0..4) |failure| {
            var members: [battle.Party.roster_capacity]battle.Member = undefined;
            var state = try fixtures.session(&members);
            const combat = &state.combat;
            try state.beginEncounter(0);
            members[0].inventory.slots[0] = .{ .id = id, .uses = 2 };
            members[1].hp = 1;
            members[1].status = .poisoned;
            members[1].balloons = 2;
            combat.asleep[1] = 1;
            combat.unbalanced[1] = 1;
            combat.choose(0);
            combat.picker.selected = .item;
            combat.tick(.{ .confirm = true });
            combat.tick(.{ .confirm = true });
            try equal(.item_target, combat.phase);
            combat.tick(.{ .down = true });
            combat.tick(.{ .confirm = true });
            try equal(id, combat.actions[0].?.item.id);
            try equal(@as(usize, 1), combat.actions[0].?.item.target);
            if (failure == 1) {
                members[1].hp = 0;
                members[1].status = .unconscious;
            } else if (failure == 2) members[0].inventory.slots[0] = .{ .id = .water_rune_piece, .uses = 0 } else if (failure == 3) {
                members[1].hp = members[1].max_hp;
                members[1].status = .healthy;
                members[1].balloons = 0;
            }
            combat.phase = .resolving;
            combat.active = .{ .actor = 0, .target = 1, .kind = .item, .item_id = id };
            combat.action_ticks = combat.impactTick() - 1;
            combat.tick(.{});
            try equal(@as(u8, 1), combat.asleep[1]);
            try equal(@as(u8, 1), combat.unbalanced[1]);
            if (failure == 0) {
                const impact = combat.recentItemImpact(1).?;
                try equal(members[1].hp - 1, impact.recovered_hp);
                try equal(id == .antitoxin, impact.cured_poison);
                try equal(id == .needle, impact.removed_balloon);
            } else try expect(combat.recentItemImpact(1) == null);
            if (failure == 1 or failure == 2) {
                try equal(.unavailable, combat.active.?.kind);
                try equal(@as(u16, if (failure == 2) 0 else 2), members[0].inventory.slots[0].?.uses);
            } else {
                try equal(.item, combat.active.?.kind);
                try equal(@as(u16, 1), members[0].inventory.slots[0].?.uses);
                const definition = fixtures.items.value.consumable(id).?;
                try equal(if (failure == 3) members[1].max_hp else @min(members[1].max_hp, 1 + definition.heal_hp), members[1].hp);
                try equal(if (failure == 3 or id == .antitoxin) field.game_state.Status.healthy else .poisoned, members[1].status);
                try equal(@as(u8, if (failure == 3) 0 else if (id == .needle) 1 else 2), members[1].balloons);
                const after = members[0..6].*;
                for (0..10) |_| combat.tick(.{});
                try std.testing.expectEqualDeep(after, members[0..6].*);
            }
        }
    }
}

test "escape keeps the event pending, defeat restores the complete checkpoint and menus cannot advance the field" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    state.field_state.enterRoom(state.package.roomIndex("vb6_forest_edge").?, .{ .x = 192, .y = 48 });
    for (0..state.package.step_ticks) |_| _ = state.tick(.{ .field = .{ .direction = .right } }, .{});
    try equal(.battle, state.mode);
    const battle_scene = state.audioScene();
    try equal(.battle, battle_scene);
    state.combat.phase = .escaped;
    confirm(&state);
    try equal(.field, state.mode);
    try equal(.field, state.audioScene());
    try expect(!state.combat.progress.story.forest_battle_one_won);
    const checkpoint = try journey.Snapshot.capture(state);
    try state.beginEncounter(0);
    for (members[0..6]) |*member| {
        member.hp = 0;
        member.status = .unconscious;
    }
    state.combat.progress.money = 0;
    state.combat.phase = .defeat;
    _ = state.tick(.{}, .{});
    try equal(.defeat, state.mode);
    try equal(.defeat, state.audioScene());
    try equal(.defeat, state.audioScene().track(state.package.rooms[state.field_state.room].id, true, true));
    confirm(&state);
    try equal(.battle, state.mode);
    try equal(battle_scene, state.audioScene());
    try equal(checkpoint.money, state.combat.progress.money);
    try std.testing.expectEqualDeep(checkpoint.party, state.combat.progress.party.values());
    state.combat.phase = .escaped;
    confirm(&state);
    var saves = std.testing.tmpDir(.{});
    defer saves.cleanup();
    try journey.save(std.testing.io, allocator, saves.dir, state);
    state = try fixtures.session(&members);
    try journey.restore(std.testing.io, allocator, saves.dir, &state);
    for (0..state.package.step_ticks) |_| _ = state.tick(.{ .field = .{ .direction = .right } }, .{});
    try equal(@as(i32, 208), state.field_state.x);
    try equal(.field, state.mode);
    for (0..state.package.step_ticks) |_| _ = state.tick(.{ .field = .{ .direction = .right } }, .{});
    for (0..state.package.step_ticks) |_| _ = state.tick(.{ .field = .{ .direction = .left } }, .{});
    try equal(.battle, state.mode);
    state.combat.phase = .escaped;
    confirm(&state);
    const before = try journey.Snapshot.capture(state);
    _ = state.tick(.{ .menu = true }, .{});
    for (0..60) |_| _ = state.tick(.{ .field = .{ .direction = .left } }, .{});
    try equal(.root, state.menu.phase);
    try equal(before.x, state.field_state.x);
    try equal(before.y, state.field_state.y);
    try std.testing.expectEqualDeep(before.party, members[0..6].*);
}

test "room movement encounters charge actual movement and use ordered draws through battle return" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var package = fixtures.package.value;
    const rooms = try allocator.dupe(field.Room, package.rooms);
    defer allocator.free(rooms);
    package.rooms = rooms;
    package.step_ticks = 2;
    const room = &rooms[package.roomIndex(package.start_room).?];
    room.exits = &.{};
    room.events = &.{};
    const direction: field.Direction = if (room.canStand(package.start_x + 8, package.start_y)) .right else .left;
    const back: field.Direction = if (direction == .right) .left else .right;

    var data = fixtures.data.value;
    data.field_encounters = .{
        .schema = "suikoden-field-movement-encounters/2",
        .suppress_when = .{ .kind = .story_mask_set, .flag = .{ .id = "scenario_0001", .mask = 1 } },
        .rooms = &.{.{
            .room = room.id,
            .rate = 2,
            .counter_threshold = 2,
            .candidates = &.{
                .{ .id = "area_a_1", .enemy_level_sum = 5 },
                .{ .id = "area_a_2", .enemy_level_sum = 15 },
            },
        }},
    };
    const bytes = try @import("zon_load").stringifyExactAlloc(allocator, data);
    defer allocator.free(bytes);
    const admitted = try journey.load(allocator, bytes, package, fixtures.content.value);
    defer admitted.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try journey.State.init(package, admitted.value, fixtures.content.value, fixtures.items.value, fixtures.inn, &members, .episode);
    state.combat.random = std.Random.DefaultPrng.init(17);
    var after_rate_miss = state.combat.random;
    try equal(@as(u15, 24127), after_rate_miss.random().int(u15));

    const move = struct {
        fn step(s: *journey.State, heading: field.Direction) !void {
            _ = try s.tickWithFieldEvents(.{ .field = .{ .direction = heading } }, .{});
            try equal(@as(u16, 1), s.field_state.remaining);
            _ = try s.tickWithFieldEvents(.{}, .{});
            try equal(@as(u16, 0), s.field_state.remaining);
            try equal(.field, s.mode);
        }
    }.step;
    const initial_random = state.combat.random;
    for (0..4) |_| _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(initial_random, state.combat.random);
    try move(&state, direction);
    try equal(@as(u16, 2), state.field_encounter_clock.updates);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(initial_random, state.combat.random);
    try move(&state, back);
    try equal(@as(u16, 4), state.field_encounter_clock.updates);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(after_rate_miss, state.combat.random);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try std.testing.expectEqualDeep(after_rate_miss, state.combat.random);

    const pass_seed = std.Random.DefaultPrng.init(181);
    var after_selection = pass_seed;
    try equal(@as(u15, 32593), after_selection.random().int(u15));
    try equal(@as(u15, 30100), after_selection.random().int(u15));
    state.combat.random = pass_seed;
    const original_rune = state.combat.characterAt(0).rune;
    const original_level = state.combat.characterAt(0).level;
    state.combat.characterMut(0).rune = state.combat.content.systems.?.runeIndex("champion's").?;
    state.combat.characterMut(0).level = 99;
    try move(&state, direction);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try equal(.field, state.mode);
    try std.testing.expectEqualDeep(after_selection, state.combat.random);
    state.combat.characterMut(0).rune = original_rune;
    state.combat.characterMut(0).level = original_level;

    state.combat.random = pass_seed;
    try move(&state, back);
    state.menu.phase = .root;
    _ = try state.tickWithFieldEvents(.{}, .{});
    try expect(state.field_encounter_clock.ready);
    try std.testing.expectEqualDeep(pass_seed, state.combat.random);
    var saves = std.testing.tmpDir(.{});
    defer saves.cleanup();
    const saved_clock = state.field_encounter_clock;
    try journey.save(std.testing.io, allocator, saves.dir, state);
    state = try journey.State.init(package, admitted.value, fixtures.content.value, fixtures.items.value, fixtures.inn, &members, .episode);
    try journey.restore(std.testing.io, allocator, saves.dir, &state);
    try std.testing.expectEqualDeep(saved_clock, state.field_encounter_clock);
    try std.testing.expectEqualDeep(pass_seed, state.combat.random);
    state.combat.characterMut(0).extra.member_id = "mismatched_member";
    _ = try state.tickWithFieldEvents(.{}, .{});
    try equal(.field, state.mode);
    try equal(.notice, state.menu.phase);
    try expect(!state.field_encounter_clock.ready);
    try std.testing.expectEqualDeep(pass_seed, state.combat.random);
    state.combat.characterMut(0).extra.member_id = "";
    _ = try state.tickWithFieldEvents(.{ .field = .{ .action = true } }, .{});
    _ = try state.tickWithFieldEvents(.{ .field = .{ .cancel = true } }, .{});
    try move(&state, direction);
    const return_x = state.field_state.x;
    _ = try state.tickWithFieldEvents(.{}, .{});
    try equal(.battle, state.mode);
    try std.testing.expectEqualStrings("area_a_2", state.combat.content.encounters[state.combat.encounter].id);
    try expect(state.encounter_trigger == null);
    try std.testing.expectEqualDeep(after_selection, state.checkpoint.?.random);
    const field_scene_ticks = state.field_state.scene_ticks;
    const field_movement_updates = state.field_state.movement_updates;
    state.mode = .defeat;
    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
    try equal(.battle, state.mode);
    try std.testing.expectEqualStrings("area_a_2", state.combat.content.encounters[state.combat.encounter].id);
    try std.testing.expectEqualDeep(after_selection, state.combat.random);
    try equal(field_scene_ticks, state.field_state.scene_ticks);
    try equal(field_movement_updates, state.field_state.movement_updates);
    state.combat.phase = .escaped;
    _ = try state.tickWithFieldEvents(.{}, .{ .confirm = true });
    try equal(.field, state.mode);
    try expect(state.checkpoint == null);
    try equal(@as(u16, 0), state.field_encounter_clock.updates);
    try expect(!state.field_encounter_clock.ready);
    try equal(return_x, state.field_state.x);
    try equal(package.start_y, state.field_state.y);
    try journey.save(std.testing.io, allocator, saves.dir, state);
    state = try journey.State.init(package, admitted.value, fixtures.content.value, fixtures.items.value, fixtures.inn, &members, .episode);
    try journey.restore(std.testing.io, allocator, saves.dir, &state);
    try equal(return_x, state.field_state.x);
    try equal(package.start_y, state.field_state.y);
    try expect(!state.field_encounter_clock.ready);
    try std.testing.expectEqualDeep(after_selection, state.combat.random);

    var suppressed = try journey.Snapshot.capture(state);
    suppressed.auxiliary_party = null;
    suppressed.field_encounter_clock = null;
    suppressed.story.scenario = .{};
    suppressed.story.scenario.?.scenario[1] = 1;
    suppressed.random = pass_seed;
    try suppressed.apply(&state);
    state.combat.progress.story.scenario.?.scenario[1] = 0;
    const reopened = try journey.Snapshot.capture(state);
    try reopened.apply(&state);
    try move(&state, back);
    try move(&state, direction);
    _ = try state.tickWithFieldEvents(.{}, .{});
    try equal(.field, state.mode);
    try std.testing.expectEqualDeep(pass_seed, state.combat.random);
}

test "battle result ledger keeps each award once, records loot owner and reports the money ceiling" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const combat = &state.combat;
    try state.beginEncounter(0);
    combat.progress.money = field.game_state.max_money - 1;
    combat.reward_drop = true;
    combat.characterMut(0).loadout = .{};
    members[0].inventory.slots = @splat(.{ .id = .medicine, .uses = 6 });
    combat.enemy_hp = @splat(0);
    combat.phase = .resolving;
    combat.active = .{ .actor = 0, .target = combat.partyCount(), .kind = .defend };
    combat.action_ticks = combat.actionDuration() - 1;
    combat.tick(.{});
    try equal(.victory, combat.phase);
    try equal(@as(u32, 1), combat.reward_received);
    try expect(combat.reward_money > combat.reward_received);
    try equal(field.game_state.max_money, combat.progress.money);
    try equal(@as(?usize, 1), combat.loot_recipient);
    const inventories = members[0..6].*;
    const awards = combat.award_exp;
    const xp = combat.activeCharacters().experience;
    const levels = combat.activeCharacters().levels;
    for (0..60) |_| combat.tick(.{});
    try std.testing.expectEqualDeep(inventories, members[0..6].*);
    try equal(awards, combat.award_exp);
    try equal(xp, combat.activeCharacters().experience);
    try equal(levels, combat.activeCharacters().levels);
    try equal(field.game_state.max_money, combat.progress.money);
    for (0..6) |i| try expect(combat.award_exp[i] > 0);
}
