const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const field = h.field;
const world_battle = h.world_battle;
const stateBytes = h.stateBytes;
const sourceRoundBoundary = h.sourceRoundBoundary;

test "simultaneous Buddha revival consumes first slots preserves ailments and retains queued turns" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.phase = .resolving;
    combat.round_menu_pending = true;
    combat.active = null;
    combat.coordinator = null;
    for (0..6) |actor| {
        const member = combat.progress.party.at(actor);
        member.max_hp = 101;
        member.hp = 0;
        member.status = .poisoned;
        member.balloons = 2;
        member.inventory.slots[0] = .{ .id = .medicine, .uses = 6 };
        member.inventory.slots[1] = .{ .id = .sacrificial_buddha, .uses = 0 };
        member.inventory.slots[2] = .{ .id = .needle, .uses = 4 };
        member.inventory.slots[3] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.asleep[actor] = 2;
        combat.unbalanced[actor] = 2;
        combat.accuracy_reduced[actor] = true;
        combat.rune_blocked[actor] = true;
        combat.actions[actor] = if (actor == 0) null else .defend;
        combat.markPartyKnockout(actor);
    }
    var draws = rules.Draws{ .values = &.{} };
    try combat.tickReplay(.{}, &draws);
    const birth = combat.camera_ticks;
    for (0..6) |actor| {
        try std.testing.expect(combat.revivals[actor] != null);
        try std.testing.expectEqual(field.items.Id.needle, combat.progress.party.at(actor).inventory.slots[1].?.id);
        try std.testing.expectEqual(field.items.Id.sacrificial_buddha, combat.progress.party.at(actor).inventory.slots[2].?.id);
    }
    for (1..124) |age| {
        try combat.tickReplay(.{}, &draws);
        try std.testing.expectEqual(birth + age, combat.camera_ticks);
        try std.testing.expectEqual(battle.Phase.resolving, combat.phase);
        for (0..6) |actor| {
            try std.testing.expectEqual(@as(u16, if (age < 113) 0 else 50), combat.hp(actor));
            if (age < 113) {
                try std.testing.expect(combat.recentItemImpact(actor) == null);
            } else {
                const impact = combat.recentItemImpact(actor).?;
                try std.testing.expect(impact.revived);
                try std.testing.expectEqual(@as(u16, 50), impact.recovered_hp);
            }
            try std.testing.expectEqual(field.game_state.Status.poisoned, if (age < 113) combat.knockout_status[actor].? else combat.progress.party.at(actor).status);
            try std.testing.expectEqual(@as(u8, 2), combat.progress.party.at(actor).balloons);
            try std.testing.expectEqual(@as(u8, 2), combat.asleep[actor]);
            try std.testing.expectEqual(@as(u8, 2), combat.unbalanced[actor]);
            try std.testing.expect(combat.accuracy_reduced[actor] and combat.rune_blocked[actor]);
            try std.testing.expectEqual(actor == 0 and age >= 113, combat.acted[actor]);
            try std.testing.expectEqual(if (actor == 0) null else @as(?battle.Action, .defend), combat.actions[actor]);
            try std.testing.expectEqual(age < 123, combat.coordinatorLocked(actor));
            try std.testing.expectEqual(@as(usize, 3), combat.progress.party.at(actor).inventory.count());
        }
    }
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
}

test "Buddha protected failure retries the next whole slot and zero half HP commits ordinary KO" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    for ([_]u16{ 1, 101 }) |maximum| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.active = null;
        combat.phase = .resolving;
        combat.round_menu_pending = true;
        combat.progress.party.at(0).max_hp = maximum;
        combat.progress.party.at(0).hp = 0;
        combat.progress.party.at(0).status = .poisoned;
        combat.progress.party.at(0).balloons = 2;
        combat.progress.party.at(0).inventory = .{};
        combat.progress.party.at(0).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.progress.party.at(0).inventory.slots[1] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.protection[0] = 2;
        combat.advanceRevivals();
        try std.testing.expect(combat.revivals[0] == null);
        try std.testing.expectEqual(@as(usize, 2), combat.progress.party.at(0).inventory.count());
        combat.markPartyKnockout(0);
        var draws = rules.Draws{ .values = &.{} };
        try combat.tickReplay(.{}, &draws);
        for (1..124) |age| {
            try combat.tickReplay(.{}, &draws);
            if (age == 112) combat.protection[0] = 0;
            try std.testing.expectEqual(@as(u16, 0), combat.hp(0));
        }
        try std.testing.expectEqual(@as(usize, 0), combat.progress.party.at(0).inventory.count());
        try std.testing.expectEqual(@as(?u32, 0), combat.revivalAge(0));
        for (1..124) |age| {
            try combat.tickReplay(.{}, &draws);
            try std.testing.expectEqual(@as(u16, if (age >= 113) maximum / 2 else 0), combat.hp(0));
        }
        try std.testing.expect(combat.revivals[0] == null);
        try std.testing.expect(!combat.knockout_pending[0]);
        try std.testing.expectEqual(@as(u8, if (maximum == 1) 0 else 2), combat.progress.party.at(0).balloons);
        try std.testing.expectEqual(if (maximum == 1) field.game_state.Status.unconscious else .poisoned, combat.progress.party.at(0).status);
        try std.testing.expect(combat.acted[0]);
        try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    }
}

test "Buddha waits for lethal Roc hurt and holds the ward through protector revival" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const source = try world_battle.load(allocator, world_battle.zon);
    defer source.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.content.enemies = source.value.enemies;
    const roc_encounter = for (source.value.encounters) |encounter| {
        if (encounter.enemies.len == 1 and std.mem.eql(u8, encounter.enemies[0], "roc")) break encounter;
    } else return error.MissingRocFixture;
    var encounters = [_]battle.Encounter{roc_encounter};
    combat.content.encounters = &encounters;
    combat.content.protection = source.value.protection;
    combat.encounter = 0;
    combat.enemy_hp[0] = combat.enemy(0).max_hp;
    const timing = combat.enemy(0).ordinary_timing.?;
    combat.phase = .resolving;
    combat.active = .{ .actor = 6, .target = 0, .protector = 1, .kind = .attack, .damage_at_impact = true };
    combat.coordinator = .{ .stage = .select, .current_actor = 6, .completed = true, .remaining = 10000 };
    combat.action_ticks = timing.impact_tick - 1;
    combat.coordinator.?.elapsed = combat.action_ticks;
    combat.progress.party.at(1).hp = 1;
    combat.progress.party.at(1).max_hp = 101;
    combat.progress.party.at(1).status = .poisoned;
    combat.progress.party.at(1).balloons = 2;
    combat.progress.party.at(1).inventory = .{};
    combat.progress.party.at(1).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
    combat.actions[1] = .defend;
    const ward_hp = combat.hp(0);
    const release = combat.protectorReleaseTick(combat.active.?);
    var draws = rules.Draws{ .values = &.{100} };
    try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(@as(u16, 0), combat.hp(1));
    try std.testing.expect(combat.revivals[1] == null);
    while (combat.effectTicks() < release) {
        try std.testing.expectEqual(@as(usize, 1), combat.progress.party.at(1).inventory.count());
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expect(combat.revivals[1] != null);
    try std.testing.expectEqual(@as(usize, 0), combat.progress.party.at(1).inventory.count());
    try std.testing.expect(!combat.active.?.protector_down);
    const ward_start = release + 123 + 1;
    try std.testing.expectEqual(ward_start, combat.wardReturnTick(combat.active.?));
    while (combat.effectTicks() < ward_start) {
        try std.testing.expect(!combat.active.?.ward_returning);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expect(combat.active.?.ward_returning);
    try std.testing.expectEqual(@as(u16, 50), combat.hp(1));
    try std.testing.expectEqual(ward_hp, combat.hp(0));
    try std.testing.expectEqual(field.game_state.Status.poisoned, combat.progress.party.at(1).status);
    try std.testing.expectEqual(@as(u8, 2), combat.progress.party.at(1).balloons);
    try std.testing.expect(!combat.acted[1]);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
}

test "Buddha composes twenty-four down-pose clones on the source plane and restores white" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/world_b_party_art.json", allocator, .limited(512 * 1024));
    defer allocator.free(bytes);
    const art = try battle.world_art.load(allocator, bytes);
    defer art.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.content.world_art = art.value;
    combat.active = null;
    var origins: [6]battle.Position = undefined;
    for (0..6) |actor| {
        combat.progress.party.at(actor).hp = 0;
        combat.progress.party.at(actor).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.markPartyKnockout(actor);
        try std.testing.expect(!combat.commitPartyKnockout(actor));
        origins[actor] = combat.revivals[actor].?.origin;
    }
    const spec = fixture.items.value.automatic_revival.?;
    var moved = art.value;
    moved.formation_slots[0].x += 100;
    for (1..124) |age| {
        combat.camera_ticks = @intCast(age);
        combat.advanceRevivals();
        const frame = battle.world_art.compose(moved, combat);
        var clones: usize = 0;
        for (frame.quads[0..frame.length]) |quad| {
            if (quad.medicine_particle) {
                clones += 1;
                try std.testing.expectEqualDeep([3]u8{ 128, 0, 0 }, quad.light);
                try std.testing.expectEqual(@as(f32, 0), quad.position.z);
                const row = spec.particles[@min(age - 18, spec.particles.len - 1)];
                var matched = false;
                for (0..6) |actor| for (row) |offset| {
                    if (@abs(quad.position.x - origins[actor].x - offset[0]) < 0.001 and @abs(quad.position.y - origins[actor].y - offset[1]) < 0.001) {
                        try std.testing.expectEqualDeep(moved.actors[actor].poses[moved.actors[actor].animations[3][0].pose], quad.sprite);
                        matched = true;
                    }
                };
                try std.testing.expect(matched);
            } else if (quad.actor) |actor| if (actor < 6 and age < 123) {
                try std.testing.expectEqualDeep(origins[actor], quad.position);
                const light: u8 = if (age >= 78 and age < 109) @intCast(255 - 4 * (age - 78)) else 128;
                try std.testing.expectEqualDeep([3]u8{ light, light, light }, quad.light);
                if (age < 113) try std.testing.expectEqualDeep(moved.actors[actor].poses[moved.actors[actor].animations[3][0].pose], quad.sprite);
            };
        }
        try std.testing.expectEqual(@as(usize, if (age >= 18 and age < 110) 24 else 0), clones);
    }
}

test "Buddha holds ordinary defeat and round boundary poison is applied only once" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const host = try hostFixture();
    defer host.deinit();
    const source = try world_battle.load(allocator, world_battle.zon_c);
    defer source.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try sourceRoundBoundary(&combat, source.value);
    combat.progress.party.at(0).max_hp = 101;
    combat.progress.party.at(0).hp = 1;
    combat.progress.party.at(0).status = .poisoned;
    combat.progress.party.at(0).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
    combat.unbalanced[0] = 2;
    var draws = rules.Draws{ .values = &.{100} };
    try combat.tickReplay(.{}, &draws);
    try combat.tickReplay(.{}, &draws);
    try std.testing.expect(combat.round_menu_pending);
    try std.testing.expectEqual(@as(u32, 2), combat.round);
    try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[0]);
    try std.testing.expectEqual(@as(u16, 0), combat.hp(0));
    for (0..124) |_| try combat.tickReplay(.{}, &draws);
    try std.testing.expectEqual(battle.Phase.battle_menu, combat.phase);
    try std.testing.expectEqual(@as(u16, 50), combat.hp(0));
    try std.testing.expectEqual(field.game_state.Status.poisoned, combat.progress.party.at(0).status);
    try std.testing.expectEqual(@as(u8, 1), combat.unbalanced[0]);
    try std.testing.expectEqual(@as(u32, 2), combat.round);

    combat.integration = null;
    combat.phase = .resolving;
    combat.round_menu_pending = false;
    combat.coordinator = .{ .stage = .round_ready, .current_actor = 0 };
    for (0..6) |actor| {
        combat.progress.party.at(actor).hp = 0;
        combat.progress.party.at(actor).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.markPartyKnockout(actor);
    }
    var empty = rules.Draws{ .values = &.{} };
    for (0..124) |_| {
        try combat.tickReplay(.{}, &empty);
        try std.testing.expectEqual(battle.Phase.resolving, combat.phase);
    }
    for (0..6) |actor| try std.testing.expectEqual(combat.progress.party.at(actor).max_hp / 2, combat.hp(actor));
    try std.testing.expect(!combat.hasPendingRevival());
    try std.testing.expectEqual(@as(usize, 0), empty.cursor);
}

test "Buddha inventory and ownership roll back when another scheduler draw fails" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.phase = .resolving;
    combat.active = null;
    combat.coordinator = .{ .stage = .select, .current_actor = 0 };
    combat.progress.party.at(0).hp = 0;
    combat.progress.party.at(0).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
    combat.markPartyKnockout(0);
    const before = try stateBytes(combat);
    defer allocator.free(before);
    var empty = rules.Draws{ .values = &.{} };
    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &empty));
    const after = try stateBytes(combat);
    defer allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
    try std.testing.expectEqual(@as(usize, 0), empty.cursor);
}

test "Buddha generic atlas clips and clones share source clocks independent of bearer scale" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.phase = .resolving;
    combat.round_menu_pending = true;
    combat.active = null;
    combat.coordinator = null;
    for (0..6) |actor| {
        combat.progress.party.at(actor).hp = 0;
        combat.progress.party.at(actor).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.markPartyKnockout(actor);
    }
    var draws = rules.Draws{ .values = &.{} };
    try combat.tickReplay(.{}, &draws);
    const spec = combat.rules.automatic_revival.?;
    const origin = combat.revivals[0].?.origin;
    combat.content.formation_slots[0].x += 100;
    combat.actor_sizes[0] = 8192;
    for (1..124) |age| {
        try combat.tickReplay(.{}, &draws);
        var clones: usize = 0;
        for (0..6) |actor| {
            if (age < 123) {
                const art = combat.partyProfile(actor).revival_art.?;
                const body = battle.layout.actorLayout(combat, actor);
                const expected = if (age < 113) art.down.sample(@intCast(age)) else art.recovery.sample(@intCast(age - 113));
                try std.testing.expectEqualDeep(expected, body.sprite);
            }
            const quads = battle.layout.revivalParticles(combat, actor);
            try std.testing.expectEqual(age >= 18 and age < 110, quads != null);
            if (quads) |values| {
                const row = spec.particles[@min(age - 18, spec.particles.len - 1)];
                for (values, row) |quad, offset| {
                    const captured = combat.revivals[actor].?.origin;
                    try std.testing.expectEqualDeep(combat.partyProfile(actor).revival_art.?.down.frames[0].pose, quad.sprite);
                    try std.testing.expectApproxEqAbs(captured.x + offset[0], quad.position.x, 0.001);
                    try std.testing.expectApproxEqAbs(captured.y + offset[1], quad.position.y, 0.001);
                    try std.testing.expectEqual(@as(f32, 0), quad.position.z);
                    try std.testing.expectEqualDeep([3]u8{ 128, 0, 0 }, quad.light);
                    const scale = battle.layout.actorLayout(combat, 1).scale;
                    try std.testing.expectApproxEqAbs(scale, quad.scale, 0.001);
                    clones += 1;
                }
            }
            const light: u8 = if (age >= 78 and age < 109) @intCast(255 - 4 * (age - 78)) else 128;
            try std.testing.expectEqual(light, battle.revival.revivalLight(combat, actor));
        }
        if (age < 123) try std.testing.expectEqualDeep(origin, battle.layout.worldPosition(&combat, 0));
        try std.testing.expectEqual(@as(usize, if (age >= 18 and age < 110) 24 else 0), clones);
    }
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
}

test "Buddha generic art admits every exported actor without a Unite script owner" {
    var fixture = try Fixture.open(null);
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/blacksmith_battle.json", allocator, .limited(1024 * 1024));
    defer allocator.free(bytes);
    const parsed = try battle.load(allocator, bytes);
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 44), parsed.value.party.len);
    for (parsed.value.party) |profile| {
        var content = parsed.value;
        var initial = [_][]const u8{profile.id};
        content.initial_party = &initial;
        content.party_positions = content.party_positions[0..1];
        var members: [1]battle.Member = undefined;
        var combat = try battle.State.init(content, fixture.items.value, &members, 17);
        combat.progress.party.at(0).hp = 0;
        combat.progress.party.at(0).inventory = .{};
        combat.progress.party.at(0).inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
        combat.markPartyKnockout(0);
        try std.testing.expect(!combat.commitPartyKnockout(0));
        for (1..124) |age| {
            combat.camera_ticks = @intCast(age);
            combat.advanceRevivals();
            if (age == 18) {
                const quads = battle.layout.revivalParticles(combat, 0).?;
                for (quads) |quad| try std.testing.expectEqualDeep(profile.revival_art.?.down.frames[0].pose, quad.sprite);
            }
            if (age == 113) {
                const body = battle.layout.actorLayout(combat, 0);
                try std.testing.expectEqualDeep(profile.revival_art.?.recovery.frames[0].pose, body.sprite);
            }
        }
        try std.testing.expectEqual(profile.max_hp / 2, combat.hp(0));
        try std.testing.expect(!combat.hasPendingRevival());
        combat.progress.party.at(0).hp = 0;
        combat.progress.party.at(0).status = .unconscious;
        const down = battle.layout.actorLayout(combat, 0);
        try std.testing.expectEqualDeep(profile.revival_art.?.down.frames[0].pose, down.sprite);
    }
}
