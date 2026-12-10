const std = @import("std");
const battle_fixtures = @import("battle_fixtures.zig");
const world = @import("world");
const allocator = std.testing.allocator;
const battle = @import("battle");
const world_battle = @import("world_battle");
const field = @import("field");
const world_field = @import("world_field");
const world_view = @import("world_view");
const support = @import("world_fixtures.zig");
const CombatFixture = support.CombatFixture;
const finishEntrance = support.finishEntrance;

test "C region accepts every supported actor overlay schema" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    const map = try world.load(allocator, world.zon_c);
    defer map.deinit();
    const art = try world_view.load(allocator, world_view.zon_c);
    defer art.deinit();
    const source = try world_battle.load(allocator, try @import("canonical_fixtures.zig").readOptionalFixture("world_c_actor_library.zon"));
    defer source.deinit();
    try std.testing.expectEqualStrings(map.value.id, art.value.region);
    try source.value.actor_content.?.validate();
    var overlay = source.value;
    for ([_][]const u8{ "suikoden-world-battle/28", "suikoden-world-battle/29", "suikoden-world-battle/30", "suikoden-world-battle/31" }) |schema| {
        overlay.schema = schema;
        try std.testing.expect(overlay.supportsActorContent());
    }
    for ([_][]const u8{ "suikoden-world-battle/27", "suikoden-world-battle/32" }) |schema| {
        overlay.schema = schema;
        try std.testing.expectError(error.UnsupportedWorldBattleSchema, overlay.view(map.value, fixture.base.value));
    }
    try std.testing.expectError(error.WorldRegionMismatch, source.value.view(fixture.map.value, fixture.base.value));
}

test "C actor world binding preserves legacy identities and rejects missing or mismatched art" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    const legacy = try @import("zon_load").stringifyExactAlloc(allocator, fixture.overlay.value);
    defer allocator.free(legacy);
    try std.testing.expect(std.mem.indexOf(u8, legacy, "\"actor_content\"") == null);
    const map = try world.load(allocator, world.zon_c);
    defer map.deinit();
    const data = try world_battle.load(allocator, world_battle.zon_c);
    defer data.deinit();
    const complete = try world_battle.load(allocator, try @import("canonical_fixtures.zig").readOptionalFixture("world_c_actor_library.zon"));
    defer complete.deinit();
    const source = complete.value.actor_content.?;
    var overlay = data.value;
    const view = try overlay.view(map.value, fixture.base.value);
    var stale = overlay;
    stale.unsupported_enemies = &.{ "kobold_type_3", "strong_arm" };
    try std.testing.expectError(error.InvalidWorldBattleData, stale.view(map.value, fixture.base.value));
    try std.testing.expect(!overlay.supports(view.encounters[1]));
    var members: [6]battle.Member = undefined;
    const combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1);
    try std.testing.expectError(error.MissingSourceActorPresentation, overlay.bindPresentation(allocator, view, 1, combat.progress.party, combat.formationOrder()));
    overlay.actor_content = source;
    try std.testing.expectError(error.InvalidWorldBattleData, overlay.bindPresentation(allocator, view, 1, combat.progress.party, combat.formationOrder()));
    overlay.schema = complete.value.schema;
    try std.testing.expect(overlay.supports(view.encounters[1]));
    const bound = try overlay.bindPresentation(allocator, view, 1, combat.progress.party, combat.formationOrder());
    try std.testing.expect(bound.content.presentation_ready and bound.content.world_art == null);
    try std.testing.expectEqualStrings("world_c_encounter_2", bound.content.encounters[bound.encounter].id);
    try std.testing.expectEqual(@as(usize, 3), bound.content.encounters[bound.encounter].enemies.len);
    try std.testing.expect(!overlay.supports(view.encounters[0]));
    overlay.presentation = complete.value.presentation.?;
    try std.testing.expect(overlay.supports(view.encounters[0]));
    const existing = try overlay.bindPresentation(allocator, view, 0, combat.progress.party, combat.formationOrder());
    try std.testing.expect(existing.content.world_art != null and existing.content.presentation_ready);
    try std.testing.expectEqualDeep(source.ground, existing.content.ground);
    var profiles = try allocator.dupe(battle.Profile, source.party);
    defer allocator.free(profiles);
    overlay.actor_content.?.party = profiles;
    profiles[0].stats.attack += 1;
    try std.testing.expectError(error.WorldPartyArtMismatch, overlay.bindPresentation(allocator, view, 1, combat.progress.party, combat.formationOrder()));
    profiles[0] = source.party[0];
    var enemies = try allocator.dupe(battle.Profile, source.enemies);
    defer allocator.free(enemies);
    overlay.actor_content.?.enemies = enemies;
    enemies[0].stats.attack += 1;
    try std.testing.expectError(error.InvalidWorldBattleData, overlay.bindPresentation(allocator, view, 1, combat.progress.party, combat.formationOrder()));
    try std.testing.expect(overlay.supports(view.encounters[2]));
}

test "C actor world transactions run source melee cover Parry and counters through round and return boundaries" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    const map = try world.load(allocator, world.zon_c);
    defer map.deinit();
    const data = try world_battle.load(allocator, try @import("canonical_fixtures.zig").readOptionalFixture("world_c_actor_library.zon"));
    defer data.deinit();
    const actors = try @import("battle_fixtures.zig").loadBundle("cover_actor_library.zon", allocator);
    defer actors.deinit();
    const spells = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer spells.deinit();
    const overlay = data.value;
    for (0..4) |scenario| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1234);
        for (combat.progress.party.items()) |member| {
            member.max_hp = 5000;
            member.hp = 5000;
        }
        combat.progress.money = 1500;
        const initial_charges = combat.progress.party.at(0).rune_charges;
        var session = try world_field.Session.open(allocator, map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
        defer session.deinit();
        session.travel.mode = .battle;
        session.travel.selected = map.value.encounters[1].id;
        var values: [256]u15 = @splat(99);
        var draws: world.Draws = .{ .values = &values };
        var adapter: world_battle.Adapter = .{};
        defer adapter.deinit(allocator);
        var receipt: u64 = 0;
        const before = combat;
        try std.testing.expectError(error.MissingWorldActorLibrary, adapter.beginTransactional(&session, &combat, overlay, draws, receipt));
        try std.testing.expectEqualDeep(before, combat);
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&spells.value);
        try adapter.beginTransactional(&session, &combat, overlay, draws, receipt);
        try finishEntrance(&adapter, &session, &combat, &draws, &receipt);
        try std.testing.expectEqual(@as(usize, 3), combat.enemyCount());
        for (0..3) |enemy| try std.testing.expectEqual(enemy, combat.enemySourceSlot(enemy));
        if (scenario < 2) {
            _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
            for (0..combat.partyCount()) |member| {
                if (combat.phase != .command or combat.actor != member) std.debug.print("C commands scenario={d} expected_member={d} actor={d} phase={s}\n", .{ scenario, member, combat.actor, @tagName(combat.phase) });
                try std.testing.expect(combat.phase == .command and combat.actor == member);
                if (scenario == 1 and member == 0) {
                    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
                    _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
                    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
                } else {
                    if (combat.picker.selected != .defend) _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
                    _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
                }
            }
            try std.testing.expect(combat.phase == .confirm_round);
            _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
        } else {
            // Retained legal later-round checkpoints isolate lethal Counter and low-HP cover.
            const retained = &adapter.transaction.?.session.state;
            retained.phase = .resolving;
            retained.actions = @splat(.defend);
            retained.acted = @splat(true);
            if (scenario == 2) {
                retained.enemy_hp[0] = 0;
                retained.enemy_hp[1] = 1;
                retained.enemy_hp[2] = 0;
                retained.acted[retained.partyCount() + 1] = false;
            } else {
                retained.progress.party.at(0).hp = 1;
                retained.acted[retained.partyCount()] = false;
                values[0] = 0;
                values[1] = 99;
                values[2] = 0;
                values[3] = 24;
            }
            combat = retained.*;
        }
        var saw_parry = false;
        var saw_counter = false;
        var saw_melee = false;
        var saw_cover = false;
        var contact_rollback = false;
        for (0..1600) |_| {
            if (!contact_rollback) for (combat.unite_vm.counter_actions) |maybe| if (maybe) |action| {
                if (action.action == null) continue;
                const ready = if (action.kind == .cover) action.action.?.stage == .approach and combat.unite_vm.actors[action.attacker].signals & 2 != 0 else action.action.?.stage == .strike and combat.unite_vm.actors[action.defender].signals & 2 != 0;
                if (!ready) continue;
                const saved = combat;
                var saved_members: [6]battle.Member = undefined;
                combat.progress.party.copyTo(&saved_members);
                const cursor = draws.cursor;
                draws.values = values[0..cursor];
                try std.testing.expectError(error.RandomStreamMismatch, adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt));
                // Retained checkpoint with the same exhausted finite stream on both sides of the owner boundary.
                adapter.transaction.?.session.draws.values = draws.values;
                try std.testing.expectError(error.RandomInputExhausted, adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt));
                try std.testing.expectEqualDeep(saved, combat);
                try std.testing.expectEqualDeep(saved_members, combat.progress.party.values());
                try std.testing.expectEqual(cursor, draws.cursor);
                try std.testing.expectEqual(@as(u64, 0), receipt);
                draws.values = &values;
                adapter.transaction.?.session.draws.values = &values;
                contact_rollback = true;
            };
            _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
            for (combat.unite_vm.counter_actions) |maybe| if (maybe) |action| switch (action.kind) {
                .parry => saw_parry = true,
                .counter => saw_counter = true,
                .ordinary_hit, .ordinary_miss, .ranged_hit, .ranged_miss, .melee_hit, .melee_miss => saw_melee = true,
                .cover => saw_cover = true,
                .special => return error.UnexpectedAntSpecial,
                .ordered => return error.UnexpectedCommanderOrder,
                .projectile => return error.UnexpectedRabbitProjectile,
            };
            if (combat.phase != .resolving and !combat.unite_vm.hasActors()) break;
        }
        try std.testing.expectEqualDeep(initial_charges, combat.progress.party.at(0).rune_charges);
        try std.testing.expect(contact_rollback);
        try std.testing.expect(!combat.unite_vm.hasActors());
        if (scenario != 2) {
            try std.testing.expect(combat.phase == .battle_menu and combat.round == 2);
            if (scenario == 0) try std.testing.expect(saw_counter and saw_melee and !saw_parry) else if (scenario == 1) try std.testing.expect(saw_parry) else {
                try std.testing.expect(saw_cover);
                try std.testing.expectEqual(@as(u16, 1), combat.hp(0));
                try std.testing.expect(combat.hp(1) < 5000);
            }
            _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
            _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
            for (0..100) |_| {
                if (combat.phase == .escaped) break;
                _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
            }
            try std.testing.expect(combat.phase == .escaped and !combat.released_enemies);
        } else {
            try std.testing.expect(saw_counter and combat.phase == .victory);
            for (0..700) |_| {
                if (combat.rewardReady()) break;
                _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
            }
            try std.testing.expect(combat.rewardReady());
        }
        const remaining_hp = combat.hp(0);
        const cursor = draws.cursor;
        const result = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
        try std.testing.expect(result == .returned and receipt == 1 and session.travel.mode == .world);
        try std.testing.expectEqual(remaining_hp, members[0].hp);
        try std.testing.expectEqualDeep(initial_charges, members[0].rune_charges);
        try std.testing.expectEqual(cursor, draws.cursor);
        try std.testing.expectEqualDeep(fixture.base.value, combat.content);
    }
}

test "C archer knockout and Buddha survive the world battle transaction" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    const map = try world.load(allocator, world.zon_c);
    defer map.deinit();
    const data = try world_battle.load(allocator, try @import("canonical_fixtures.zig").readOptionalFixture("world_c_actor_library.zon"));
    defer data.deinit();
    const actors = try @import("battle_fixtures.zig").loadBundle("cover_actor_library.zon", allocator);
    defer actors.deinit();
    const spells = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer spells.deinit();
    for ([_]bool{ false, true }) |buddha| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 17);
        for (combat.progress.party.items(), 0..) |member, index| {
            member.max_hp = 100;
            member.hp = if (index == 1) 50 else 100;
            member.inventory.slots = @splat(null);
        }
        if (buddha) members[1].inventory.slots[0] = .{ .id = .sacrificial_buddha, .uses = 0 };
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&spells.value);
        var session = try world_field.Session.open(allocator, map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
        defer session.deinit();
        session.travel.mode = .battle;
        session.travel.selected = map.value.encounters[3].id;
        var values: [2048]u15 = @splat(51);
        values[0] = 0;
        var draws = world.Draws{ .values = &values };
        var adapter: world_battle.Adapter = .{};
        defer adapter.deinit(allocator);
        var receipt: u64 = 0;
        try adapter.beginTransactional(&session, &combat, data.value, draws, receipt);
        const retained = &adapter.transaction.?.session.state;
        try finishEntrance(&adapter, &session, &combat, &draws, &receipt);
        for (retained.progress.party.items(), 0..) |_, index| {
            retained.characterMut(index).stats.defense = 40;
            retained.characterMut(index).stats.skill = 0;
        }
        const owner = retained.partyCount();
        try std.testing.expectEqualStrings("kobold_type_2", retained.enemy(0).id);
        retained.phase = .resolving;
        retained.actions = @splat(.defend);
        retained.acted = @splat(true);
        retained.acted[owner] = false;
        retained.coordinator = .{ .stage = .dispatch, .current_actor = owner, .cached = .{ .actor = owner } };
        combat = retained.*;
        for (0..1000) |_| {
            if (combat.phase != .resolving) break;
            _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
        }
        try std.testing.expect(combat.phase == .battle_menu);
        try std.testing.expectEqual(@as(u16, if (buddha) 50 else 0), combat.hp(1));
        try std.testing.expectEqual(if (buddha) battle.Row.front else battle.Row.back, combat.partyRow(1));
        _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
        _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
        for (0..100) |_| {
            if (combat.phase == .escaped) break;
            _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
        }
        try std.testing.expect(combat.phase == .escaped);
        try std.testing.expect(try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt) == .returned);
        try std.testing.expectEqual(@as(u64, 1), receipt);
        try std.testing.expectEqual(@as(u16, if (buddha) 50 else 0), members[1].hp);
        try std.testing.expectEqual(if (buddha) field.game_state.Status.healthy else field.game_state.Status.unconscious, members[1].status);
        try std.testing.expectEqual(if (buddha) battle.Row.front else battle.Row.back, combat.partyRow(1));
        try std.testing.expectEqual(if (buddha) battle.Row.back else battle.Row.front, combat.partyRow(3));
        if (buddha) try std.testing.expectEqual(@as(usize, 0), members[1].inventory.count());
    }
}

test "C actor world transactions retain source archers mages and Strong Arm through two command rounds" {
    const fixture = try CombatFixture.open();
    defer fixture.deinit();
    const map = try world.load(allocator, world.zon_c);
    defer map.deinit();
    const data = try world_battle.load(allocator, try @import("canonical_fixtures.zig").readOptionalFixture("world_c_actor_library.zon"));
    defer data.deinit();
    const actors = try @import("battle_fixtures.zig").loadBundle("cover_actor_library.zon", allocator);
    defer actors.deinit();
    var legacy = actors.value;
    legacy.enemy_magic = null;
    const spells = try battle_fixtures.loadSpellScenesAlloc(allocator);
    defer spells.deinit();
    const values = try allocator.alloc(u15, 16384);
    defer allocator.free(values);
    @memset(values, 32767);
    for ([_]usize{ 2, 3, 4, 5, 6, 7 }) |encounter| {
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.base.value, fixture.items.value, &members, 1234);
        for (combat.progress.party.items()) |member| {
            member.max_hp = 5000;
            member.hp = 5000;
        }
        const charges = members[0].rune_charges;
        try combat.attachUniteActors(&actors.value);
        try combat.attachSpellScenes(&spells.value);
        var session = try world_field.Session.open(allocator, map.value, fixture.rooms.value, field.State.init(fixture.rooms.value, combat.progress), .south);
        defer session.deinit();
        session.travel.mode = .battle;
        session.travel.selected = map.value.encounters[encounter].id;
        var draws = world.Draws{ .values = values };
        var adapter: world_battle.Adapter = .{};
        defer adapter.deinit(allocator);
        var receipt: u64 = 0;
        if (encounter == 3 or encounter == 7) {
            combat.unite_actors = &legacy;
            const before = combat;
            try std.testing.expectError(error.MissingWorldActorLibrary, adapter.beginTransactional(&session, &combat, data.value, draws, receipt));
            try std.testing.expectEqualDeep(before, combat);
            try std.testing.expect(adapter.transaction == null);
            combat.unite_actors = &actors.value;
        }
        try adapter.beginTransactional(&session, &combat, data.value, draws, receipt);
        try finishEntrance(&adapter, &session, &combat, &draws, &receipt);
        var expected: u16 = 0;
        var expected_archers: u16 = 0;
        for (0..combat.enemyCount()) |enemy| if (std.mem.eql(u8, combat.enemy(enemy).id, "kobold_type_3")) {
            expected |= @as(u16, 1) << @intCast(combat.partyCount() + enemy);
        };
        for (0..combat.enemyCount()) |enemy| if (std.mem.eql(u8, combat.enemy(enemy).id, "kobold_type_2")) {
            expected_archers |= @as(u16, 1) << @intCast(combat.partyCount() + enemy);
        };
        try std.testing.expect(@popCount(expected) == (if (encounter < 5) @as(u8, 1) else 2));
        for (0..2) |_| {
            _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
            for (0..combat.partyCount()) |member| {
                try std.testing.expect(combat.phase == .command and combat.actor == member);
                if (combat.picker.selected != .defend) _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
                _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
            }
            try std.testing.expect(combat.phase == .confirm_round);
            _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
            var seen: u16 = 0;
            var seen_archers: u16 = 0;
            var seen_strong_arm = false;
            for (0..5000) |_| {
                if (combat.phase != .resolving) break;
                _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
                for (combat.unite_vm.enemy_magic_actions, 0..) |action, owner| if (action != null) {
                    seen |= @as(u16, 1) << @intCast(owner);
                };
                for (combat.unite_vm.counter_actions) |action| if (action) |playback| {
                    if (std.mem.eql(u8, combat.enemy(playback.attacker - combat.partyCount()).id, "strong_arm")) seen_strong_arm = true;
                    if (std.mem.eql(u8, combat.enemy(playback.attacker - combat.partyCount()).id, "kobold_type_2")) seen_archers |= @as(u16, 1) << @intCast(playback.attacker);
                };
            }
            try std.testing.expectEqual(expected, seen);
            try std.testing.expectEqual(expected_archers, seen_archers);
            try std.testing.expectEqual(encounter == 4 or encounter == 7, seen_strong_arm);
            try std.testing.expect(combat.phase == .battle_menu and !combat.unite_vm.hasActors() and combat.active == null);
            try std.testing.expectEqualDeep(charges, combat.progress.party.at(0).rune_charges);
            try std.testing.expect(receipt == 0 and session.travel.mode == .battle and adapter.transaction != null);
        }
        try std.testing.expect(combat.hp(0) > 0 and combat.hp(0) < 5000 and draws.cursor > 0);
        if (encounter == 3 or encounter == 4 or encounter == 6 or encounter == 7) {
            var remaining: [6]u16 = undefined;
            for (combat.progress.party.items(), 0..) |member, index| remaining[index] = member.hp;
            _ = try adapter.tickTransactional(&session, &combat, .{ .down = true }, &draws, &receipt);
            _ = try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt);
            for (0..100) |_| {
                if (combat.phase == .escaped) break;
                _ = try adapter.tickTransactional(&session, &combat, .{}, &draws, &receipt);
            }
            try std.testing.expect(combat.phase == .escaped);
            const cursor = draws.cursor;
            try std.testing.expect(try adapter.tickTransactional(&session, &combat, .{ .confirm = true }, &draws, &receipt) == .returned);
            try std.testing.expect(receipt == 1 and session.travel.mode == .world);
            for (members, remaining) |member, hp| try std.testing.expectEqual(hp, member.hp);
            try std.testing.expectEqualDeep(charges, members[0].rune_charges);
            try std.testing.expectEqual(cursor, draws.cursor);
        }
    }
}
