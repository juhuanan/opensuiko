const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const world_battle = h.world_battle;
const Tape = h.Tape;
const tickToVictory = h.tickToVictory;

test "enemy knocked out after selection releases dispatch without taking an action" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    const enemy = combat.partyCount();
    combat.phase = .resolving;
    combat.coordinator = .{ .stage = .check, .current_actor = enemy, .cached = .{ .actor = enemy }, .completed = true };
    combat.advanceCoordinator();
    try std.testing.expectEqual(.dispatch, combat.coordinator.?.stage);

    combat.enemy_hp[0] = 0;
    const before = members;
    var draws = rules.Draws{ .values = &.{} };
    try combat.tickReplay(.{}, &draws);

    try std.testing.expect(combat.acted[enemy] and combat.coordinator.?.completed);
    try std.testing.expectEqual(.select, combat.coordinator.?.stage);
    try std.testing.expect(combat.active == null and combat.pending_enemy_actor == null);
    try std.testing.expectEqualDeep(before, members);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "queued item waits for its owner's knockout to settle and skips a downed owner" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    const owner = 0;
    const target = 1;
    members[owner].inventory.slots = @splat(null);
    members[owner].inventory.slots[0] = .{ .id = .medicine, .uses = 1 };
    combat.phase = .resolving;
    combat.actions[owner] = .{ .item = .{ .slot = 0, .target = target, .id = .medicine } };
    combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
    members[owner].hp = 0;
    combat.markPartyKnockout(owner);

    const before = combat.coordinator.?;
    combat.advanceCoordinator();
    try std.testing.expectEqualDeep(before, combat.coordinator.?);
    try std.testing.expect(!combat.acted[owner] and combat.medicine_action == null);
    try std.testing.expectEqual(@as(u16, 1), members[owner].inventory.slots[0].?.uses);

    try std.testing.expect(combat.commitPartyKnockout(owner));
    const settled = members;
    var draws = rules.Draws{ .values = &.{} };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.acted[owner] and combat.coordinator.?.completed);
    try std.testing.expectEqual(.select, combat.coordinator.?.stage);
    try std.testing.expect(combat.active == null and combat.medicine_action == null);
    try std.testing.expectEqualDeep(settled, members);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "queued item keeps its selected stack when automatic revival compacts inventory" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    const owner = 0;
    const target = 1;
    members[owner].inventory.slots = @splat(null);
    members[owner].inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
    members[owner].inventory.slots[1] = .{ .id = .medicine, .uses = 1 };
    members[owner].inventory.slots[2] = .{ .id = .medicine, .uses = 3 };
    combat.phase = .resolving;
    combat.actions[owner] = .{ .item = .{ .slot = 2, .target = target, .id = .medicine } };
    combat.coordinator = .{ .stage = .dispatch, .current_actor = owner };
    members[owner].hp = 0;
    combat.markPartyKnockout(owner);
    try std.testing.expect(!combat.commitPartyKnockout(owner));
    try std.testing.expectEqual(@as(usize, 1), combat.actions[owner].?.item.slot);

    var draws = rules.Draws{ .values = &.{} };
    while (combat.revivals[owner] != null) {
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.medicine_action == null);
        if (combat.camera_ticks > combat.rules.automatic_revival.?.release_delay + 1) return error.RevivalDidNotRelease;
    }
    try std.testing.expect(combat.hp(owner) > 0);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(.item_wait, combat.coordinator.?.stage);
    try std.testing.expectEqual(@as(usize, target), combat.medicine_action.?.target);
    try std.testing.expectEqual(@as(usize, 2), members[owner].inventory.count());
    try std.testing.expectEqual(@as(u16, 1), members[owner].inventory.slots[0].?.uses);
    try std.testing.expectEqual(@as(u16, 2), members[owner].inventory.slots[1].?.uses);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "queued single-target items wait for knockout and skip an inactive recipient without spending" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    for ([_]field.items.Id{ .medicine, .mega_medicine, .antitoxin, .needle }) |id| {
        for ([_]bool{ false, true }) |departed| {
            var members: [6]battle.Member = undefined;
            var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
            combat.progress.party.at(0).inventory.slots[0] = .{ .id = id, .uses = id.maxUses() };
            const inventory = combat.progress.party.at(0).inventory;
            const random = combat.random;
            combat.actions[0] = .{ .item = .{ .id = id, .slot = 0, .target = 1 } };
            combat.phase = .resolving;
            combat.acted = @splat(true);
            combat.acted[0] = false;
            combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
            if (departed) {
                combat.departed[1] = true;
            } else {
                combat.progress.party.at(1).hp = 0;
                combat.markPartyKnockout(1);
                combat.advanceCoordinator();
                try std.testing.expectEqual(.dispatch, combat.coordinator.?.stage);
                try std.testing.expect(!combat.acted[0]);
                try std.testing.expect(combat.replay_unsupported == null);
                try std.testing.expect(combat.commitPartyKnockout(1));
                combat.active = .{ .actor = 2, .target = 3, .kind = .attack };
                combat.advanceCoordinator();
                try std.testing.expectEqual(.dispatch, combat.coordinator.?.stage);
                try std.testing.expect(!combat.acted[0]);
                combat.active = null;
            }
            combat.advanceCoordinator();
            try std.testing.expectEqual(.select, combat.coordinator.?.stage);
            try std.testing.expect(combat.coordinator.?.completed);
            try std.testing.expect(combat.acted[0]);
            try std.testing.expect(combat.replay_unsupported == null);
            try std.testing.expect(combat.medicine_action == null);
            try std.testing.expectEqualDeep(inventory, combat.progress.party.at(0).inventory);
            try std.testing.expectEqualDeep(random, combat.random);
            combat.enemy_hp = @splat(0);
            var tape = Tape{};
            var draws = tape.init();
            try tickToVictory(&combat, &draws, 300);
            try std.testing.expectEqualDeep(inventory, combat.progress.party.at(0).inventory);
        }
    }
}

test "two queued items wait for the first action and both complete" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const Case = struct { first: field.items.Id, second: field.items.Id };
    for ([_]Case{
        .{ .first = .medicine, .second = .medicine },
        .{ .first = .medicine, .second = .antitoxin },
        .{ .first = .medicine, .second = .dragon_seal_incense },
        .{ .first = .antitoxin, .second = .medicine },
        .{ .first = .needle, .second = .medicine },
        .{ .first = .dragon_seal_incense, .second = .medicine },
    }) |case| {
        const first = case.first;
        const second = case.second;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.progress.party.at(0).inventory.slots[0] = .{ .id = first, .uses = first.maxUses() };
        combat.progress.party.at(1).inventory.slots[0] = .{ .id = second, .uses = second.maxUses() };
        combat.progress.party.at(2).hp = 1;
        if (first == .antitoxin) combat.progress.party.at(2).status = .poisoned;
        combat.progress.party.at(3).hp = 1;
        combat.progress.party.at(3).status = .poisoned;
        combat.actions[0] = .{ .item = .{ .id = first, .slot = 0, .target = 2 } };
        combat.actions[1] = .{ .item = .{ .id = second, .slot = 0, .target = 3 } };
        combat.phase = .resolving;
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.acted[1] = false;
        combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
        var tape = Tape{};
        var draws = tape.init();
        var waited = false;
        var started_second = false;
        for (0..400) |_| {
            const before = combat.medicine_action;
            const waiting = combat.coordinator != null and combat.coordinator.?.stage == .dispatch and combat.coordinator.?.current_actor == 1;
            const cursor = draws.cursor;
            try combat.tickReplay(.{}, &draws);
            if (waiting) try std.testing.expectEqual(cursor, draws.cursor);
            if (before) |item| if (item.actor == 0 and (!item.owner_released or !item.target_released)) {
                waited = true;
                try std.testing.expectEqual(second.maxUses(), combat.progress.party.at(1).inventory.slots[0].?.uses);
                try std.testing.expectEqual(@as(usize, 0), combat.medicine_action.?.actor);
            };
            if (combat.medicine_action) |item| if (item.actor == 1) {
                if (!started_second) {
                    try std.testing.expect(before.?.owner_released and before.?.target_released);
                    started_second = true;
                }
                if (item.owner_released and item.target_released) break;
            };
        }
        try std.testing.expect(waited and started_second);
        try std.testing.expect(combat.medicine_action.?.owner_released and combat.medicine_action.?.target_released);
        if (first == .antitoxin) try std.testing.expectEqual(.healthy, combat.progress.party.at(2).status) else if (first != .needle) try std.testing.expect(combat.progress.party.at(2).hp > 1);
        if (second == .antitoxin) try std.testing.expectEqual(.healthy, combat.progress.party.at(3).status) else try std.testing.expect(combat.progress.party.at(3).hp > 1);
        try std.testing.expectEqual(first.maxUses() -| 1, combat.progress.party.at(0).inventory.slots[0].?.uses);
        try std.testing.expectEqual(second.maxUses() -| 1, combat.progress.party.at(1).inventory.slots[0].?.uses);
    }
}

test "queued medicine waits for automatic revival before using its charge" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.progress.party.at(0).inventory.slots[0] = .{ .id = .medicine, .uses = 6 };
    combat.progress.party.at(1).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
    combat.actions[0] = .{ .item = .{ .id = .medicine, .slot = 0, .target = 1 } };
    combat.phase = .resolving;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    combat.progress.party.at(1).hp = 0;
    combat.markPartyKnockout(1);
    try std.testing.expect(!combat.commitPartyKnockout(1));
    const release = combat.rules.automatic_revival.?.release_delay;
    for (0..release) |_| {
        combat.advanceCoordinator();
        try std.testing.expectEqual(.dispatch, combat.coordinator.?.stage);
        try std.testing.expectEqual(@as(u16, 6), combat.progress.party.at(0).inventory.slots[0].?.uses);
        try std.testing.expect(combat.replay_unsupported == null);
        combat.camera_ticks += 1;
        combat.advanceRevivals();
    }
    try std.testing.expect(combat.progress.party.at(1).hp > 0);
    combat.advanceCoordinator();
    try std.testing.expectEqual(.item_wait, combat.coordinator.?.stage);
    try std.testing.expectEqual(@as(u16, 5), combat.progress.party.at(0).inventory.slots[0].?.uses);
}

test "queued Incense uses the active group even if its stored target is down" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.progress.party.at(0).inventory.slots[0] = .{ .id = .dragon_seal_incense, .uses = 0 };
    const inventory = combat.progress.party.at(0).inventory;
    combat.progress.party.at(1).hp = 0;
    combat.progress.party.at(1).status = .unconscious;
    combat.actions[0] = .{ .item = .{ .id = .dragon_seal_incense, .slot = 0, .target = 1 } };
    combat.phase = .resolving;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    combat.advanceCoordinator();
    try std.testing.expectEqual(.item_wait, combat.coordinator.?.stage);
    try std.testing.expect(combat.medicine_action.?.affects(0));
    try std.testing.expect(!combat.medicine_action.?.affects(1));
    try std.testing.expectEqualDeep(inventory, combat.progress.party.at(0).inventory);
}

test "Incense normal owners heal the active party once with protection and reusable inventory" {
    const world_data = try world_battle.load(allocator, world_battle.zon);
    defer world_data.deinit();
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var view = fixture.view;
    view.round_start = world_data.value.round_start;
    for (0..6) |owner| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(view, fixture.items.value, &members, 17);
        const ko = (owner + 4) % 6;
        const departed = (owner + 5) % 6;
        const protected = (owner + 1) % 6;
        const sleeping = (owner + 3) % 6;
        for (0..6) |index| {
            combat.progress.party.at(index).max_hp = 100;
            combat.progress.party.at(index).hp = if (index == ko) 0 else if (index == (owner + 2) % 6) 100 else if (index == sleeping) 99 else 1;
            combat.progress.party.at(index).status = if (index == ko) .unconscious else .healthy;
        }
        combat.departed[departed] = true;
        combat.protection[protected] = 2;
        combat.asleep[sleeping] = 2;
        combat.unbalanced[owner] = 1;
        combat.progress.party.at(owner).inventory.slots[0] = .{ .id = .dragon_seal_incense, .uses = 0 };
        combat.progress.party.at(owner).inventory.slots[1] = .{ .id = .medicine, .uses = 6 };
        const inventory = combat.progress.party.at(owner).inventory;
        var initial: [6]u16 = undefined;
        for (0..6) |index| initial[index] = combat.progress.party.at(index).hp;
        combat.actor = owner;
        combat.phase = .item;
        combat.selection = 0;
        var draws = rules.Draws{ .values = &.{} };
        try combat.tickReplay(.{ .confirm = true }, &draws);
        try std.testing.expect(combat.actions[owner].? == .item);
        try std.testing.expectEqual(owner, combat.actions[owner].?.item.target);
        combat.phase = .resolving;
        combat.round_start_pending = false;
        combat.acted = @splat(true);
        combat.coordinator = .{ .stage = .dispatch, .current_actor = owner, .elapsed = 100 };
        try combat.tickReplay(.{}, &draws);
        try std.testing.expect(combat.medicine_action != null);
        const timing = combat.medicine_action.?.timing;
        try std.testing.expectEqual(timing.target_start + 65, timing.target_release);
        try std.testing.expect(!combat.medicine_action.?.affects(ko));
        try std.testing.expect(!combat.medicine_action.?.affects(departed));
        const first_tick = combat.medicine_action.?.ticks;
        for (@as(usize, first_tick) + 1..@as(usize, timing.target_release) + 1) |age| {
            try combat.tickReplay(.{}, &draws);
            errdefer std.debug.print("Incense owner={d} age={d}\n", .{ owner, age });
            try std.testing.expectEqual(age, combat.medicine_action.?.ticks);
            for (0..6) |index| {
                const eligible = index != ko and index != departed and index != protected;
                const expected: u16 = if (eligible and age >= timing.impact_tick) @min(100, initial[index] + 50) else initial[index];
                try std.testing.expectEqual(expected, combat.progress.party.at(index).hp);
                if (age >= timing.target_start and age < timing.target_release and index != ko and index != departed) try std.testing.expect(combat.coordinatorLocked(index));
            }
            try std.testing.expectEqualDeep(inventory, combat.progress.party.at(owner).inventory);
            try std.testing.expectEqual(@as(usize, 0), draws.cursor);
        }
        try std.testing.expect(combat.medicine_action.?.target_released);
        try std.testing.expect(combat.medicine_action.?.owner_released);
        // The same tool remains usable for another action; interruption is local to one recipient.
        combat.medicine_action = null;
        combat.coordinator = null;
        combat.actions[owner] = .{ .item = .{ .slot = 0, .target = owner, .id = .dragon_seal_incense } };
        try std.testing.expect(combat.beginMedicine(owner));
        combat.medicine_action.?.interrupt(sleeping);
        try std.testing.expect(combat.medicine_action.?.interrupted(sleeping));
        try std.testing.expect(!combat.medicine_action.?.interrupted(owner));
        combat.progress.party.at(sleeping).hp = 1;
        for (0..combat.medicine_action.?.timing.target_release) |_| combat.advanceMedicine();
        try std.testing.expectEqual(@as(u16, 100), combat.progress.party.at(owner).hp);
        try std.testing.expectEqual(@as(u16, 1), combat.progress.party.at(sleeping).hp);
        try std.testing.expectEqual(@as(u16, 1), combat.progress.party.at(protected).hp);
        const finished = combat.medicine_action.?;
        for (0..5) |_| combat.advanceMedicine();
        try std.testing.expectEqualDeep(finished, combat.medicine_action.?);
        try std.testing.expectEqualDeep(inventory, combat.progress.party.at(owner).inventory);
    }
}

test "Incense feedback reports actual recovery when recipients change before impact" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    for (combat.progress.party.items()) |member| {
        member.max_hp = 100;
        member.hp = 1;
    }
    members[0].inventory.slots[0] = .{ .id = .dragon_seal_incense, .uses = 0 };
    combat.protection[4] = 2;
    combat.actions[0] = .{ .item = .{ .id = .dragon_seal_incense, .slot = 0, .target = 0 } };
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    var draws = rules.Draws{ .values = &.{} };
    try combat.tickReplay(.{}, &draws);
    const timing = combat.medicine_action.?.timing;
    for (combat.medicine_action.?.ticks..timing.pending_tick) |_| try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual([6]u16{ 50, 50, 50, 50, 0, 50 }, combat.medicine_action.?.amounts);

    members[0].hp = 90;
    members[1].hp = 100;
    members[2].hp = 0;
    combat.markPartyKnockout(2);
    combat.departed[3] = true;
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(timing.impact_tick, combat.medicine_action.?.ticks);
    try std.testing.expectEqual([6]u16{ 10, 0, 0, 0, 0, 50 }, combat.medicine_action.?.amounts);
    try std.testing.expectEqual(@as(u16, 10), combat.medicine_action.?.amount);
    const expected_hp = [6]u16{ 100, 100, 0, 1, 1, 51 };
    for (combat.progress.party.items(), expected_hp) |member, hp| try std.testing.expectEqual(hp, member.hp);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "Incense renders twelve frozen clones and restores white before its extra release wait" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/world_b_party_art.json", allocator, .limited(512 * 1024));
    defer allocator.free(bytes);
    const art = try battle.world_art.load(allocator, bytes);
    defer art.deinit();
    const view = fixture.view;
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(view, fixture.items.value, &members, 17);
    combat.content.world_art = art.value;
    combat.active = null;
    combat.progress.party.at(0).inventory.slots[0] = .{ .id = .dragon_seal_incense, .uses = 0 };
    combat.actions[0] = .{ .item = .{ .slot = 0, .target = 0, .id = .dragon_seal_incense } };
    try std.testing.expect(combat.beginMedicine(0));
    const timing = combat.medicine_action.?.timing;
    for (0..timing.target_start) |_| {
        combat.presentation_tick += 1;
        combat.advanceMedicine();
    }
    const item = combat.medicine_action.?;
    for (0..6) |index| {
        try std.testing.expect(item.particle_poses[index] != null);
        try std.testing.expect(item.particle_origins[index] != null);
    }
    combat.advanceMedicine();
    // Later actor changes must not move or reanimate the constructor's frozen copies.
    combat.presentation_tick += 111;
    var shifted = art.value;
    shifted.formation_slots[0].x += 100;
    combat.content.world_art = shifted;
    const frame = battle.world_art.compose(shifted, combat);
    const offsets = fixture.items.value.consumable(.dragon_seal_incense).?.battle.?.particles[0];
    var particles: usize = 0;
    var seen: [6]u8 = @splat(0);
    for (frame.quads[0..frame.length]) |quad| if (quad.medicine_particle) {
        particles += 1;
        try std.testing.expectEqualDeep([3]u8{ 64, 128, 0 }, quad.light);
        var matched = false;
        for (0..6) |index| for (offsets, 0..) |offset, side| {
            const origin = item.particle_origins[index].?;
            if (@abs(quad.position.x - (origin.x + offset[0])) < 0.001 and @abs(quad.position.y - (origin.y + offset[1])) < 0.001 and @abs(quad.position.z - (origin.z + offset[2])) < 0.001) {
                try std.testing.expectEqualDeep(shifted.actors[index].poses[item.particle_poses[index].?], quad.sprite);
                seen[index] |= @as(u8, 1) << @intCast(side);
                matched = true;
            }
        };
        try std.testing.expect(matched);
    };
    try std.testing.expectEqual(@as(usize, 12), particles);
    for (seen) |mask| try std.testing.expectEqual(@as(u8, 3), mask);
    combat.medicine_action.?.interrupt(2);
    const interrupted = battle.world_art.compose(shifted, combat);
    particles = 0;
    for (interrupted.quads[0..interrupted.length]) |quad| if (quad.medicine_particle) {
        particles += 1;
    };
    try std.testing.expectEqual(@as(usize, 10), particles);
    combat.medicine_action.?.ticks = timing.impact_tick + 31;
    const restored = battle.world_art.compose(shifted, combat);
    for (restored.quads[0..restored.length]) |quad| if (quad.actor != null and quad.actor.? < 6) try std.testing.expectEqualDeep([3]u8{ 128, 128, 128 }, quad.light);
    try std.testing.expect(!combat.medicine_action.?.target_released);
}
