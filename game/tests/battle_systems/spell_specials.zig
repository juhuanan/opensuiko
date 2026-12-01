const std = @import("std");
const h = @import("helpers.zig");
const allocator = h.allocator;
const hostFixture = h.hostFixture;
const Fixture = h.Fixture;
const battle = h.battle;
const rules = h.rules;
const stateBytes = h.stateBytes;

test "generated Charm Arrow keeps erosion draws KO gaps protection damage224 and release225" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
        profile.affinities = .{};
    };
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
        combat.encounter = i;
        combat.startEncounter();
        break;
    };
    combat.enemy_hp[0] = 0;
    combat.protection[combat.partyCount() + 2] = 2;
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_8")) break i;
    } else unreachable;
    combat.characterMut(0).rune = systems.runeIndex("resurrection").?;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
    var stop_draws: usize = 0;
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
        try std.testing.expectEqual(@as(u16, if (age < 224) 5000 else 4468), combat.enemy_hp[1]);
        try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
        try std.testing.expectEqual(@as(u8, if (age < 224) 9 else 8), combat.progress.party.at(0).rune_charges[3]);
        try std.testing.expect(combat.spellReaction(combat.partyCount()) == null);
        const reaction = combat.spellReaction(combat.partyCount() + 1);
        if (age < 176 or age >= 176 + packet.value.spells[7].program.?.reaction.?.offsets.len) try std.testing.expect(reaction == null) else try std.testing.expect(reaction != null);
        if (age == 160 or age == 222) {
            const short_values: [65536]u15 = @splat(0);
            const available: usize = if (age == 160) 1 else 3;
            var short_draws = rules.Draws{ .values = short_values[0 .. draws.cursor + available], .cursor = draws.cursor };
            const before = try stateBytes(combat);
            defer allocator.free(before);
            try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
            const after = try stateBytes(combat);
            defer allocator.free(after);
            try std.testing.expectEqualSlices(u8, before, after);
            try std.testing.expectEqual(draws.cursor, short_draws.cursor);
        }
        if (age == 224) stop_draws = draws.cursor;
        if (age >= 225) try std.testing.expectEqual(stop_draws, draws.cursor);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 225), combat.action_ticks);
}

test "generated Voice of Earth keeps grounded motion protection airborne immunity damage320 and release322" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    for ([_]bool{ false, true }) |airborne| {
        var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
        defer fixture.deinit();
        for (fixture.profiles.?) |*profile| if (std.mem.eql(u8, profile.id, "bonbon")) {
            profile.affinities = .{};
            profile.airborne = airborne;
        };
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
            combat.encounter = i;
            combat.startEncounter();
            break;
        };
        combat.enemy_hp[0] = 0;
        const living = combat.partyCount() + 1;
        const protected = living + 1;
        combat.protection[protected] = 2;
        combat.asleep[living] = 1;
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = for (systems.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, "spell_22")) break i;
        } else unreachable;
        combat.characterMut(0).rune = systems.runeIndex("earth").?;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        const casts: usize = if (airborne) 1 else 2;
        for (0..casts) |cast_index| {
            combat.actions = @splat(.defend);
            combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
            combat.acted = @splat(true);
            combat.acted[0] = false;
            combat.phase = .resolving;
            var draws = rules.Draws{ .bios_state = 17 };
            combat.replay_draws = &draws;
            combat.nextAction();
            combat.replay_draws = null;
            try std.testing.expect(combat.active.?.scene != null);
            while (combat.active != null) {
                const age = combat.effectTicks();
                try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
                try std.testing.expectEqual(@as(u16, @intCast(if (airborne) 5000 else 5000 - 332 * (cast_index + @intFromBool(age >= 320)))), combat.enemy_hp[1]);
                try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
                try std.testing.expectEqual(@as(u8, @intCast(9 - cast_index - @intFromBool(age >= 320))), combat.progress.party.at(0).rune_charges[1]);
                try std.testing.expectEqual(age >= 129 and age < 320, combat.hasBackgroundWarp());
                try std.testing.expect(combat.spellReaction(protected) == null);
                if (airborne) {
                    try std.testing.expectEqual(@as(i32, 4096), combat.actor_sizes[living]);
                    try std.testing.expect(combat.spellReaction(living) == null);
                    try std.testing.expectEqual(@as(u8, 1), combat.asleep[living]);
                } else {
                    const delta = packet.value.spells[21].program.?.actor_motion.?.size_delta[age];
                    try std.testing.expectEqual(@as(i32, @intCast(4096 + 85 * cast_index)) + delta, combat.actor_sizes[living]);
                    if (age == 176) try std.testing.expectEqualDeep(battle.Position{ .x = -120, .y = 0, .z = 0 }, battle.layout.worldPosition(&combat, living));
                    if (age == 304) try std.testing.expectEqualDeep(battle.layout.homePosition(&combat, living), battle.layout.worldPosition(&combat, living));
                    try std.testing.expectEqual(age >= 273 and age < 305, combat.spellReaction(living) != null);
                }
                try combat.tickReplay(.{}, &draws);
            }
            try std.testing.expectEqual(@as(u16, 322), combat.action_ticks);
            try std.testing.expectEqual(@as(usize, 1), draws.cursor);
            try std.testing.expectEqual(@as(i32, if (airborne) 4096 else @intCast(4096 + 85 * (cast_index + 1))), combat.actor_sizes[living]);
            try std.testing.expectEqualDeep(battle.Position{ .x = 0, .y = 0, .z = 0 }, combat.actor_world_offsets[living]);
        }
        if (airborne) continue;

        combat.enemy_hp[1] = 1;
        combat.enemy_hp[2] = 0;
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        var draws = rules.Draws{ .bios_state = 17 };
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        for (0..500) |_| {
            if (combat.phase == .victory) break;
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(.victory, combat.phase);
        try std.testing.expect(combat.action_ticks > 322);
    }
}

test "generated Deadly Fingertips keeps retargeting immunity result306 charge and cleanup367" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    const Case = struct { immune: bool, protected: bool };
    for ([_]Case{ .{ .immune = false, .protected = false }, .{ .immune = true, .protected = false }, .{ .immune = false, .protected = true } }) |case| {
        var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
        defer fixture.deinit();
        for (fixture.profiles.?) |*profile| profile.death_immune = case.immune;
        var members: [6]battle.Member = undefined;
        var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
        combat.integration = .{ .host = host };
        for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
            combat.encounter = i;
            combat.startEncounter();
            break;
        };
        combat.enemy_hp[0] = 0;
        const target = combat.partyCount() + 1;
        if (case.protected) combat.protection[target] = 2;
        try combat.attachSpellScenes(&packet.value);
        const systems = combat.content.systems.?;
        const spell = for (systems.spells, 0..) |entry, i| {
            if (std.mem.eql(u8, entry.id, "spell_25")) break i;
        } else unreachable;
        // Test attachment does not open the campaign's Soul Eater story gate.
        const runes = try allocator.alloc(rules.Rune, systems.runes.len + 1);
        defer allocator.free(runes);
        @memcpy(runes[0..systems.runes.len], systems.runes);
        runes[systems.runes.len] = .{ .id = "soul_eater", .name = "Soul Eater", .spell_names = .{ systems.spells[spell].name, "-", "-", "-" }, .spells = .{ spell, null, null, null } };
        var view = systems;
        view.runes = runes;
        combat.content.systems = view;
        combat.characterMut(0).rune = systems.runes.len;
        combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
        combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
        combat.actions = @splat(.defend);
        combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
        combat.acted = @splat(true);
        combat.acted[0] = false;
        combat.phase = .resolving;
        var draws = rules.Draws{ .bios_state = 17 };
        combat.replay_draws = &draws;
        combat.nextAction();
        combat.replay_draws = null;
        try std.testing.expectEqual(target, combat.active.?.target);
        try std.testing.expect(combat.active.?.scene != null);
        try std.testing.expectEqual(@as(usize, 1), draws.cursor);
        var stopped: usize = 0;
        while (combat.active != null) {
            const age = combat.effectTicks();
            try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
            try std.testing.expectEqual(@as(u16, if (age < 306 or case.immune) 5000 else 0), combat.enemy_hp[1]);
            try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[2]);
            try std.testing.expectEqual(@as(u8, if (age < 306) 9 else 8), combat.progress.party.at(0).rune_charges[0]);
            try std.testing.expectEqual(age >= 97 and age < 306, combat.hasBackgroundWarp());
            if (age >= 306 and !case.immune) {
                try std.testing.expect(combat.active.?.instant_knockouts & (@as(u16, 1) << @intCast(target)) != 0);
                try std.testing.expect(!combat.spellReaction(target).?.visible);
                try std.testing.expectEqual(@as(u16, 367), combat.actionDuration());
            }
            if (age < 306) try std.testing.expectEqual(age >= 246 and age < 278, combat.spellReaction(target) != null);
            if (age == 96) {
                const short_values: [8192]u15 = @splat(0);
                var short_draws = rules.Draws{ .values = short_values[0 .. draws.cursor + 3], .cursor = draws.cursor };
                const before = try stateBytes(combat);
                defer allocator.free(before);
                try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short_draws));
                const after = try stateBytes(combat);
                defer allocator.free(after);
                try std.testing.expectEqualSlices(u8, before, after);
                try std.testing.expectEqual(draws.cursor, short_draws.cursor);
            }
            if (age == 305) stopped = draws.cursor;
            if (age >= 306) try std.testing.expectEqual(stopped, draws.cursor);
            try combat.tickReplay(.{}, &draws);
        }
        try std.testing.expectEqual(@as(u16, 367), combat.action_ticks);
        try std.testing.expect(draws.cursor > 1);
        try std.testing.expectEqual(@as(usize, 0), (draws.cursor - 1) % 5);
    }
}

test "Scolding replacement uses the normal owner and commits only at source impact" {
    const host = try hostFixture();
    defer host.deinit();
    var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = 5000 });
    defer fixture.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const packet = try battle.spell_scene.load(allocator, bytes);
    defer packet.deinit();
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
    combat.integration = .{ .host = host };
    try combat.attachSpellScenes(&packet.value);
    const systems = combat.content.systems.?;
    const spell = for (systems.spells, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.id, "spell_5")) break i;
    } else unreachable;
    // Test-only attachment exercises the source effect without changing the playable rune table.
    const runes = [_]rules.Rune{.{ .id = "fire", .name = "Fire", .spell_names = .{ "Scolding", "-", "-", "-" }, .spells = .{ spell, null, null, null } }};
    var view = systems;
    view.runes = &runes;
    combat.content.systems = view;
    combat.characterMut(0).rune = 0;
    combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
    combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
    combat.actions = @splat(.defend);
    combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.phase = .resolving;
    var draws = rules.Draws{ .bios_state = 17 };
    combat.replay_draws = &draws;
    combat.nextAction();
    combat.replay_draws = null;
    try std.testing.expect(combat.active.?.scene != null);
    try std.testing.expect(combat.active.?.scene.?.target_height > 0);
    while (combat.active != null) {
        const age = combat.effectTicks();
        try std.testing.expectEqual(@as(u8, if (age < 256) 9 else 8), combat.progress.party.at(0).rune_charges[0]);
        if (age < 256) try std.testing.expectEqual(@as(u16, 5000), combat.enemy_hp[0]) else try std.testing.expect(combat.enemy_hp[0] < 5000);
        try combat.tickReplay(.{}, &draws);
    }
    try std.testing.expectEqual(@as(u16, 257), combat.action_ticks);
}

test "approved Soul casts use the canonical library and preserve outcomes charges and rollback" {
    const host = try hostFixture();
    defer host.deinit();
    const bytes = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, "game/tests/fixtures/spell_scene_library.json", allocator, .limited(battle.spell_scene.max_file_size));
    defer allocator.free(bytes);
    const library = try battle.spell_scene.load(allocator, bytes);
    defer library.deinit();
    const packet = &library.value;
    for ([_][]const u8{ "spell_26", "spell_27" }) |id| {
        try std.testing.expect(packet.indexOf(id) != null);
        const hell = std.mem.eql(u8, id, "spell_27");
        const impact: u16 = if (hell) 436 else 310;
        const owner: u16 = if (hell) 497 else 311;
        const tier: usize = if (hell) 2 else 1;
        for ([_]u16{ 5000, 100 }) |hp| for ([_]bool{ false, true }) |immune| {
            var fixture = try Fixture.open(.{ .id = "bonbon", .max_hp = hp });
            defer fixture.deinit();
            for (fixture.profiles.?) |*profile| {
                profile.affinities = .{};
                profile.death_immune = immune;
            }
            var members: [6]battle.Member = undefined;
            var combat = try battle.State.init(fixture.view, fixture.items.value, &members, 17);
            combat.integration = .{ .host = host };
            for (combat.content.encounters, 0..) |encounter, i| if (encounter.enemies.len == 3 and std.mem.eql(u8, encounter.enemies[0], "bonbon")) {
                combat.encounter = i;
                combat.startEncounter();
                break;
            };
            combat.enemy_hp[0] = 0;
            const living = combat.partyCount() + 1;
            const protected = living + 1;
            combat.protection[protected] = 2;
            try combat.attachSpellScenes(packet);
            const systems = combat.content.systems.?;
            const spell = for (systems.spells, 0..) |entry, i| {
                if (std.mem.eql(u8, entry.id, id)) break i;
            } else unreachable;
            // Test-only rune attachment preserves the campaign Soul Eater story gate.
            const runes = try allocator.alloc(rules.Rune, systems.runes.len + 1);
            defer allocator.free(runes);
            @memcpy(runes[0..systems.runes.len], systems.runes);
            runes[systems.runes.len] = .{ .id = "soul_eater", .name = "Soul Eater", .spell_names = .{ "-", "-", "-", "-" }, .spells = @splat(null) };
            runes[systems.runes.len].spells[tier] = spell;
            runes[systems.runes.len].spell_names[tier] = systems.spells[spell].name;
            var view = systems;
            view.runes = runes;
            combat.content.systems = view;
            combat.characterMut(0).rune = systems.runes.len;
            combat.progress.party.at(0).rune_charges = .{ 9, 9, 9, 9 };
            combat.progress.party.at(0).max_rune_charges = .{ 9, 9, 9, 9 };
            combat.actions = @splat(.defend);
            combat.actions[0] = .{ .spell = .{ .index = spell, .target = 0 } };
            combat.acted = @splat(true);
            combat.acted[0] = false;
            combat.phase = .resolving;
            var draws = rules.Draws{ .bios_state = 17 };
            combat.replay_draws = &draws;
            combat.nextAction();
            combat.replay_draws = null;
            try std.testing.expect(combat.active.?.scene != null);
            try std.testing.expectEqual(@as(usize, 1), draws.cursor);
            while (combat.active != null) {
                const age = combat.effectTicks();
                const ko = if (hell) !immune else hp < 332;
                try std.testing.expectEqual(@as(u16, 0), combat.enemy_hp[0]);
                try std.testing.expectEqual(if (age < impact) hp else if (hell) (if (immune) hp else 0) else hp -| 332, combat.enemy_hp[1]);
                try std.testing.expectEqual(if (hell and !immune and age >= impact) @as(u16, 0) else hp, combat.enemy_hp[2]);
                for (0..4) |slot| try std.testing.expectEqual(@as(u8, if (slot == tier and age >= impact) 8 else 9), combat.progress.party.at(0).rune_charges[slot]);
                const capture: ?u16 = if (age < 97) null else if (!hell) (if (age < 250) 382 else null) else if (age < 317) 381 else if (age < 436) 8 else null;
                try std.testing.expectEqual(capture, combat.backgroundCaptureMinimum());
                if (age >= impact) {
                    try std.testing.expectEqual(hell and ko, combat.active.?.instant_knockouts & (@as(u16, 1) << @intCast(living)) != 0);
                    try std.testing.expectEqual(@as(u16, if (!hell and ko) 404 else owner), combat.actionDuration());
                    if (hell and ko) try std.testing.expect(!combat.spellReaction(living).?.visible);
                    if (!hell and ko and age == impact) try std.testing.expect(combat.spellReaction(living).?.visible);
                }
                if (age == 96) {
                    const short_values: [8192]u15 = @splat(0);
                    var short = rules.Draws{ .values = short_values[0 .. draws.cursor + 3], .cursor = draws.cursor };
                    const before = try stateBytes(combat);
                    defer allocator.free(before);
                    try std.testing.expectError(error.RandomInputExhausted, combat.tickReplay(.{}, &short));
                    const after = try stateBytes(combat);
                    defer allocator.free(after);
                    try std.testing.expectEqualSlices(u8, before, after);
                    try std.testing.expectEqual(draws.cursor, short.cursor);
                }
                try combat.tickReplay(.{}, &draws);
            }
            try std.testing.expectEqual(@as(u16, if (!hell and hp < 332) 404 else owner), combat.action_ticks);
        };
    }
}
