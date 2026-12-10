const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const support = @import("journey_fixtures.zig");
const Fixtures = support.Fixtures;
const confirm = support.confirm;

test "Maas join growth matches original event consumer including raw STR and level cap" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    const state = try fixtures.session(&members);
    const before = try journey.Snapshot.capture(state);
    const Vector = struct {
        level: u8,
        draws: []const u15,
        expected: struct { level: u8, experience: u32, hp: u16, max_hp: u16, stats: [6]u16, charges: [4]u16 },
    };
    const vectors = try @import("zon_load").parseFromSlice([]const Vector, allocator, @embedFile("fixtures/synthetic/maas_recruitment.zon"), .{});
    defer vectors.deinit();
    for (vectors.value) |vector| {
        var definition = state.data.recruitment.?;
        definition.seed.level = vector.level;
        const joined = try journey.recruitment.prepare(definition, state.combat.content.characterRules(), vector.draws);
        const weapon = state.combat.content.partyProfile("maas").?.weapon.?;
        try equal(vector.expected.level, joined.level);
        try equal(vector.expected.experience, joined.experience);
        try equal(vector.expected.hp, joined.member.hp);
        try equal(vector.expected.max_hp, joined.member.max_hp);
        try equal(vector.expected.stats, [_]u16{ joined.stats.attack - weapon.powers[weapon.initial_level - 1], joined.stats.skill, joined.stats.defense, joined.stats.speed, joined.stats.magic, joined.stats.luck });
        try equal(vector.expected.charges, joined.member.rune_charges);
        try std.testing.expectEqualDeep(definition.seed.member.inventory, joined.member.inventory);
        try std.testing.expectEqualDeep(definition.seed.loadout, joined.loadout);
        try equal(@as(?usize, null), joined.rune);
        var bad = definition;
        bad.seed.level = 100;
        try std.testing.expectError(error.InvalidMember, journey.recruitment.prepare(bad, state.combat.content.characterRules(), vector.draws));
    }
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
}

test "Maas recruitment gates and commits membership ownership and RNG atomically across saves" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const original = try journey.Snapshot.capture(state);
    try expect(!state.canRecruitMaas());
    try std.testing.expectError(error.RecruitmentUnavailable, state.recruitMaas());
    try std.testing.expectEqualDeep(original, try journey.Snapshot.capture(state));
    state.combat.progress.story.recruitment_tier = 1;
    state.combat.progress.story.maas_recruitment_blocked = true;
    try expect(!state.canRecruitMaas());
    try std.testing.expectError(error.RecruitmentUnavailable, state.recruitMaas());
    state.combat.progress.story.maas_recruitment_blocked = false;
    const before = try journey.Snapshot.capture(state);
    state.menu.phase = .root;
    try std.testing.expectError(error.GameBusy, state.recruitMaas());
    state.menu.phase = .closed;
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
    try expect(state.canRecruitMaas());
    var expected_random = state.combat.random;
    var draws: [119]u15 = undefined;
    for (&draws) |*draw| draw.* = expected_random.random().int(u15);
    const expected = try journey.recruitment.prepare(state.data.recruitment.?, state.combat.content.characterRules(), &draws);
    try state.recruitMaas();
    try std.testing.expectEqualDeep(expected, state.combat.reserveMember(state.roster.reserves[0].?).owned);
    try std.testing.expectEqualDeep(expected_random, state.combat.random);
    try expect(state.combat.progress.story.maas_recruited);
    try expect(!state.canRecruitMaas());
    for (0..6) |i| try std.testing.expectEqualDeep(before.party[i], members[i]);
    const joined = try journey.Snapshot.capture(state);
    try std.testing.expectError(error.RecruitmentUnavailable, state.recruitMaas());
    try std.testing.expectEqualDeep(joined, try journey.Snapshot.capture(state));
    var invalid = joined;
    invalid.reserves = @splat(null);
    try std.testing.expectError(error.MissingRecruitedMember, invalid.apply(&state));
    try std.testing.expectEqualDeep(joined, try journey.Snapshot.capture(state));
    const bytes = try journey.encodeSnapshot(allocator, &joined);
    defer allocator.free(bytes);
    const saved = try journey.decodeSnapshot(allocator, bytes, state);
    defer saved.deinit();
    try original.apply(&state);
    try saved.value.apply(&state);
    try std.testing.expectEqualDeep(joined, try journey.Snapshot.capture(state));
    try std.testing.expectError(error.RecruitmentUnavailable, state.recruitMaas());
}

test "Maas source-gated conversation supports decline service cancel and one persistent join" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const room = state.package.roomIndex("vb6_blacksmith").?;
    state.field_state.room = room;
    state.field_state.x = 184;
    state.field_state.y = 112;
    state.field_state.destination = .{ .x = 184, .y = 112 };
    state.field_state.facing = .up;
    // This is an explicit source checkpoint, not a new-game unlock.
    state.combat.progress.story.recruitment_tier = 1;
    state.combat.progress.story.castle_name = .{ 'T', 'o', 'r', 'a', 'n', 0, 0, 0 };
    const before = try journey.Snapshot.capture(state);
    confirm(&state);
    try std.testing.expectEqualStrings("maas", state.package.rooms[room].npcs[state.field_state.dialogue.?.source.npc].id);
    for (0..4) |_| confirm(&state);
    try equal(.recruitment_choices, state.field_state.dialogue.?.phase);
    _ = state.tick(.{ .field = .{ .menu_direction = .down } }, .{});
    confirm(&state);
    try equal(.recruitment_declined, state.field_state.dialogue.?.phase);
    confirm(&state);
    try equal(.service, state.field_state.dialogue.?.phase);
    _ = state.tick(.{}, .{});
    try equal(.blacksmith, state.menu.phase);
    _ = state.tick(.{ .field = .{ .cancel = true } }, .{});
    try expect(!state.combat.progress.story.maas_recruited);
    try std.testing.expectEqualDeep(before.random, state.combat.random);
    try before.apply(&state);
    confirm(&state);
    for (0..4) |_| confirm(&state);
    confirm(&state);
    try equal(.recruitment_accepted, state.field_state.dialogue.?.phase);
    try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(state));
    _ = state.tick(.{ .field = .{ .cancel = true } }, .{});
    try expect(state.roster.reserves[0] == null);
    try std.testing.expectEqualDeep(before.random, state.combat.random);
    confirm(&state);
    for (0..4) |_| confirm(&state);
    confirm(&state);
    confirm(&state);
    try equal(.recruitment_joined, state.field_state.dialogue.?.phase);
    try expect(state.roster.reserves[0] == null);
    confirm(&state);
    try expect(state.field_state.dialogue == null);
    try equal(.closed, state.menu.phase);
    try expect(state.combat.progress.story.maas_recruited);
    try equal(@as(u8, 18), state.combat.reserveMember(state.roster.reserves[0].?).owned.level);
    try equal(@as(i32, 184), state.field_state.x);
    try equal(@as(i32, 112), state.field_state.y);
    try expect(!state.package.rooms[room].npcs[0].visible(state.combat.progress.story));
    const saved = try journey.Snapshot.capture(state);
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    try journey.save(std.testing.io, allocator, directory.dir, state);
    try before.apply(&state);
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
    try expect(!state.package.rooms[room].npcs[0].visible(state.combat.progress.story));
    confirm(&state);
    try std.testing.expectEqualStrings("forest_blacksmith", state.package.rooms[room].npcs[state.field_state.dialogue.?.source.npc].id);
    try std.testing.expectEqualDeep(saved.random, state.combat.random);
}

test "party metadata and save validation follow identity across all catalogue permutations" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const saved = try journey.Snapshot.capture(state);
    var profiles: [7]battle.Profile = undefined;
    const original = fixtures.content.value.party;
    state.combat.content.party = &profiles;
    var stats: [6]battle.Stats = undefined;
    // Establish expectations before changing the catalogue order.
    state.combat.content.party = original;
    for (&stats, 0..) |*value, i| value.* = state.combat.stats(i);
    state.combat.content.party = &profiles;
    for (0..5040) |permutation| {
        var remaining = [_]usize{ 0, 1, 2, 3, 4, 5, 6 };
        var count: usize = 7;
        var code = permutation;
        for (&profiles) |*profile| {
            const at = code % count;
            code /= count;
            profile.* = original[remaining[at]];
            std.mem.copyForwards(usize, remaining[at .. count - 1], remaining[at + 1 .. count]);
            count -= 1;
        }
        for (0..6) |i| {
            try std.testing.expectEqualDeep(original[i], state.combat.partyProfile(i));
            try std.testing.expectEqualDeep(stats[i], state.combat.stats(i));
            try std.testing.expectEqualDeep(original[i].sprite, battle.layout.actorLayout(state.combat, i).sprite);
            try std.testing.expectEqualDeep(original[i].motion, state.combat.actionMotion(i));
            try equal(original[i].weapon_range.?, state.combat.weaponRange(i));
        }
        try equal(@as(?usize, 2), state.combat.unitePartner(1));
        try equal(@as(?usize, 5), state.combat.unitePartner(4));
        try saved.validate(state);
    }
    try expect(state.combat.content.partyProfile("unknown") == null);
    var restarted_members: [battle.Party.capacity]battle.Member = undefined;
    const restarted = try battle.State.init(state.combat.content, state.combat.rules, &restarted_members, battle.trial_seed);
    for (restarted.progress.party.items(), 0..) |member, i| try std.testing.expectEqualStrings(original[i].id, member.id);
    var bad = state.combat.content;
    bad.initial_party = null;
    try std.testing.expectError(error.InvalidBattleContent, bad.validate());
    bad.initial_party = &.{ "hero", "hero", "pahn", "viktor", "yam_koo", "tai_ho" };
    try std.testing.expectError(error.DuplicateFighter, bad.validate());
    bad.initial_party = &.{ "hero", "unknown", "pahn", "viktor", "yam_koo", "tai_ho" };
    try std.testing.expectError(error.UnknownPartyMember, bad.validate());
}

test "Pahn starts his duel with his reserve HP and equipment stats" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    defer state.deinitActiveModes();

    const maas = state.combat.content.partyProfile("maas").?;
    var reserve = state.combat.ownedMember(0);
    reserve.member.id = maas.id;
    reserve.member.name = maas.name;
    try state.retainReserve(reserve);

    const pahn = for (state.combat.progress.party.items(), 0..) |member, index| {
        if (std.mem.eql(u8, member.id, "pahn")) break index;
    } else return error.MissingTestMember;
    const before = state.combat.stats(pahn);
    members[pahn].hp = 29;
    state.combat.characterMut(pahn).weapon_level = 8;
    state.combat.characterMut(pahn).extra = .{ .member_id = "pahn", .weapon_element = .wind, .weapon_fragments = .{ 0, 0, 3, 0, 0 } };
    const expected = state.combat.stats(pahn);
    try expect(expected.attack > before.attack);
    try equal(before.defense + 9, expected.defense);
    const expected_hp = members[pahn].max_hp;
    try state.swapReserve("pahn", "maas");

    try state.startDuelById(allocator, "pahn_teo");
    const fighter = state.active_duel.?.state.fighters[0];
    try equal(@as(i32, 29), fighter.hp);
    try equal(@as(i32, expected_hp), fighter.maximum_hp);
    try equal(@as(i32, expected.attack), fighter.attack);
    try equal(@as(i32, expected.defense), fighter.defense);
    try std.testing.expectEqualStrings("maas", state.combat.progress.party.at(pahn).id);
    try std.testing.expectEqualStrings("pahn", members[pahn].id);
}

test "reserve swaps preserve every owned field, formation and inactive progression" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try equal(@as(usize, 7), state.combat.content.party.len);
    try equal(@as(usize, 6), state.combat.partyCount());
    for (state.roster.reserves) |entry| try expect(entry == null);
    const profile = state.combat.content.partyProfile("maas").?;
    var owned = state.combat.ownedMember(0);
    owned.member.id = profile.id;
    owned.member.name = profile.name;
    owned.member.hp = 55;
    owned.member.max_hp = 333;
    owned.member.status = .poisoned;
    owned.member.balloons = 2;
    owned.level = 13;
    owned.experience = 777;
    owned.weapon_level = 9;
    owned.stats.skill = 81;
    owned.member.inventory.slots[0].?.uses = 3;
    owned.member.inventory.slots[3] = .{ .id = .octopus_urn, .uses = 0, .identified = false };
    owned.member.rune_charges[0] -= 1;
    try state.retainReserve(owned);
    try state.combat.swapFormation(0, 4);
    const baseline = try journey.Snapshot.capture(state);
    const physical_members = members[0..7].*;
    const character_data = state.combat.characters;
    const maas_slot = state.roster.reserves[0].?;
    for (0..6) |i| {
        const before = state.combat.ownedMember(i);
        const outgoing = state.combat.progress.party.slot(i);
        const formation_position = state.combat.formationSlot(i);
        const id = members[i].id;
        try state.swapReserve(id, "maas");
        try equal(maas_slot, state.combat.progress.party.slot(i));
        try equal(maas_slot, state.field_state.progress.party.slot(i));
        try equal(outgoing, state.roster.reserves[0].?);
        try equal(maas_slot, state.combat.formation.positions[formation_position].member);
        try std.testing.expectEqualDeep(physical_members, members[0..7].*);
        try std.testing.expectEqualDeep(character_data, state.combat.characters);
        try std.testing.expectEqualDeep(owned, state.combat.ownedMember(i));
        try std.testing.expectEqualDeep(before, state.combat.reserveMember(state.roster.reserves[0].?).owned);
        try std.testing.expectEqualDeep(baseline.formation, state.combat.formationOrder());
        try std.testing.expectEqualStrings("Maas", state.field_state.progress.party.at(i).name);
        try (try journey.Snapshot.capture(state)).validate(state);
        try state.swapReserve("maas", id);
        try std.testing.expectEqualDeep(baseline, try journey.Snapshot.capture(state));
    }
    try state.beginEncounter(0);
    state.combat.phase = .victory;
    state.combat.enemy_hp = @splat(0);
    state.combat.tick(.{ .confirm = true });
    try std.testing.expectEqualDeep(owned, state.combat.reserveMember(state.roster.reserves[0].?).owned);
}

test "reserve failures and malformed snapshots are atomic and empty reserves round-trip" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const old = try journey.Snapshot.capture(state);
    var owned = state.combat.ownedMember(0);
    const profile = state.combat.content.partyProfile("maas").?;
    owned.member.id = profile.id;
    owned.member.name = profile.name;
    try state.retainReserve(owned);
    const before = try journey.Snapshot.capture(state);
    try std.testing.expectError(error.DuplicateMember, state.retainReserve(owned));
    try std.testing.expectError(error.UnknownReserve, state.swapReserve("hero", "unknown"));
    try std.testing.expectError(error.InvalidMember, state.swapReserve("unknown", "maas"));
    state.menu.phase = .strength;
    try std.testing.expectError(error.GameBusy, state.swapReserve("hero", "maas"));
    state.menu.phase = .closed;
    state.field_state.remaining = 1;
    try std.testing.expectError(error.GameBusy, state.swapReserve("hero", "maas"));
    state.field_state.remaining = 0;
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
    var bad = before;
    bad.reserves = null;
    try std.testing.expectError(error.MissingReserves, bad.apply(&state));
    bad = before;
    bad.reserves.?[0].?.member.id = "unknown";
    try std.testing.expectError(error.InvalidMember, bad.apply(&state));
    bad = before;
    bad.reserves.?[0] = state.combat.ownedMember(0);
    try std.testing.expectError(error.DuplicateMember, bad.apply(&state));
    bad = before;
    bad.reserves.?[1] = owned;
    try std.testing.expectError(error.DuplicateMember, bad.apply(&state));
    bad = before;
    bad.reserves.?[0] = null;
    bad.reserves.?[1] = owned;
    try std.testing.expectError(error.InvalidReserves, bad.apply(&state));
    bad = before;
    bad.reserves.?[0].?.weapon_level = 0;
    try std.testing.expectError(error.InvalidWeapon, bad.apply(&state));
    bad = before;
    bad.reserves.?[0].?.rune = 999;
    try std.testing.expectError(error.InvalidRune, bad.apply(&state));
    bad = before;
    bad.reserves.?[0].?.loadout.body = 999;
    try std.testing.expectError(error.InvalidEquipment, bad.apply(&state));
    bad = before;
    bad.reserves.?[0].?.member.inventory.slots[2] = null;
    try std.testing.expectError(error.InvalidEquipment, bad.apply(&state));
    bad = before;
    bad.reserves.?[0].?.member.max_rune_charges[0] += 1;
    try std.testing.expectError(error.InvalidMagicCapacity, bad.apply(&state));
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
    try old.apply(&state);
    for (state.roster.reserves) |entry| try expect(entry == null);
}

test "reserve save storage rebinds both sides after parsed memory is released" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var owned = state.combat.ownedMember(0);
    const profile = state.combat.content.partyProfile("maas").?;
    owned.member.id = profile.id;
    owned.member.name = profile.name;
    try state.retainReserve(owned);
    try state.swapReserve("hero", "maas");
    const expected = try journey.Snapshot.capture(state);
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    try journey.save(std.testing.io, allocator, directory.dir, state);
    try state.swapReserve("maas", "hero");
    const profiles = try allocator.dupe(battle.Profile, state.combat.content.party);
    defer allocator.free(profiles);
    std.mem.reverse(battle.Profile, profiles);
    state.combat.content.party = profiles;
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try std.testing.expectEqualDeep(expected, try journey.Snapshot.capture(state));
    for (state.roster.reserves) |entry| if (entry) |slot| {
        const record = state.combat.reserveMember(slot);
        const owner = state.combat.content.partyProfile(record.owned.member.id).?;
        try equal(owner.id.ptr, record.owned.member.id.ptr);
        try equal(owner.name.ptr, record.owned.member.name.ptr);
    };
    try state.swapReserve("maas", "hero");
    try std.testing.expectEqualDeep(owned, state.combat.reserveMember(state.roster.reserves[0].?).owned);
}

test "reserve operations validate gameplay ownership independently of save metadata" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var owned = state.combat.ownedMember(0);
    const profile = state.combat.content.partyProfile("maas").?;
    owned.member.id = profile.id;
    owned.member.name = profile.name;

    const label = state.save_name;
    state.save_name = .{};
    const unsavable = try journey.Snapshot.capture(state);
    try std.testing.expectError(error.InvalidSaveName, unsavable.validate(state));
    try state.retainReserve(owned);
    try state.swapReserve("hero", "maas");
    try std.testing.expectEqualDeep(owned, state.combat.ownedMember(0));

    state.save_name = label;
    state.combat.characters[state.roster.reserves[0].?].extra = .{ .member_id = "maas" };
    const invalid = try journey.Snapshot.capture(state);
    try std.testing.expectError(error.InvalidExtras, invalid.validate(state));
    try std.testing.expectError(error.InvalidExtras, state.swapReserve("maas", "hero"));
    try std.testing.expectError(error.InvalidExtras, state.retainReserve(owned));
    try std.testing.expectEqualDeep(invalid, try journey.Snapshot.capture(state));
}

test "auxiliary party preserves holes and duplicates across rooms and saves" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    try equal(@as(?[6]u8, @as([6]u8, @splat(255))), state.field_state.auxiliary_party);
    var list: [6]u8 = .{ 2, 255, 2, 35, 255, 255 };
    field.editAuxiliaryParty(&list, true, 1);
    field.editAuxiliaryParty(&list, false, 2);
    try equal([6]u8{ 255, 1, 2, 35, 255, 255 }, list);
    state.field_state.auxiliary_party = list;
    state.field_state.enterRoom(state.field_state.room, .{ .x = state.field_state.x, .y = state.field_state.y });
    const saved = try journey.Snapshot.capture(state);
    const bytes = try journey.encodeSnapshot(allocator, &saved);
    defer allocator.free(bytes);
    const parsed = try journey.decodeSnapshot(allocator, bytes, state);
    defer parsed.deinit();
    state.field_state.auxiliary_party = null;
    try parsed.value.apply(&state);
    try equal(@as(?[6]u8, list), state.field_state.auxiliary_party);
    var legacy = saved;
    legacy.schema = "suikoden-journey-save/31";
    try std.testing.expectError(error.UnsupportedSaveVersion, legacy.validate(state));
    legacy = saved;
    legacy.auxiliary_party = null;
    try legacy.apply(&state);
    try expect(state.field_state.auxiliary_party == null);
}
