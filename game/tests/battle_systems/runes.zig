//! Focused rune-technique test cases.
//!
//! The exported rune catalogue and decision vectors are independent witnesses
//! for the Zig rules.

const std = @import("std");
const techniques_mod = @import("battle_systems").techniques;
const runes_data = @import("battle_systems_data").runes;
const physical = techniques_mod.physical;
const passive = techniques_mod.passive;
const carry = techniques_mod.carry;

test "source bytes and catalogue mapping are exact" {
    try std.testing.expectEqual(@as(usize, 6), physical.technique_count);
    for ([_]physical.Technique{ .boar, .shrike, .falcon, .hate, .trick, .clone }, 8..) |technique, byte|
        try std.testing.expectEqual(technique, physical.techniqueForRune(@intCast(byte)).?);
    for ([_]u8{ 0, 1, 2, 7, 14, 31, 32, 33, 34 }) |byte|
        try std.testing.expect(physical.techniqueForRune(byte) == null);
    try std.testing.expectEqual(@as(?u8, 0), physical.catalogueIndex(2));
    try std.testing.expectEqual(@as(?u8, 6), physical.catalogueIndex(8));
    try std.testing.expectEqual(@as(?u8, 30), physical.catalogueIndex(31));
    try std.testing.expectEqual(@as(?u8, 19), physical.catalogueIndex(21));
    try std.testing.expectEqual(@as(?u8, 21), physical.catalogueIndex(22));
    try std.testing.expectEqual(@as(?u8, 20), physical.catalogueIndex(33));
    try std.testing.expectEqual(@as(?u8, null), physical.catalogueIndex(1));
    try std.testing.expectEqual(@as(?u8, null), physical.catalogueIndex(32));
    try std.testing.expectEqual(@as(?u8, 2), physical.runeByteFromCatalogue(0));
    try std.testing.expectEqual(@as(?u8, 33), physical.runeByteFromCatalogue(20));
    try std.testing.expectEqual(@as(?u8, 31), physical.runeByteFromCatalogue(30));
    try std.testing.expectEqual(@as(?u8, null), physical.runeByteFromCatalogue(31));
}

test "physical numerators match the source ori words" {
    const expected = [_]struct { technique: physical.Technique, numerator: u16, site: u32, status: physical.Status }{
        .{ .technique = .boar, .numerator = 20, .site = 0x800F8B2C, .status = .shared },
        .{ .technique = .shrike, .numerator = 20, .site = 0x800F9024, .status = .physical_rune },
        .{ .technique = .falcon, .numerator = 30, .site = 0x800F8CB4, .status = .physical_rune },
        .{ .technique = .hate, .numerator = 30, .site = 0x800F8F70, .status = .unsupported },
        .{ .technique = .trick, .numerator = 15, .site = 0x800F90D4, .status = .physical_rune },
        .{ .technique = .clone, .numerator = 20, .site = 0x800F8BEC, .status = .shared },
    };
    for (expected) |row| {
        const metadata = physical.info(row.technique);
        try std.testing.expectEqual(row.numerator, metadata.numerator);
        try std.testing.expectEqual(@as(u16, 10), metadata.denominator);
        try std.testing.expectEqual(row.site, metadata.multiplier_site);
        try std.testing.expectEqual(row.status, metadata.status);
    }
    try std.testing.expect(physical.info(.hate).auxiliary_stage);
    try std.testing.expect(physical.info(.boar).recovery_proven);
    try std.testing.expect(physical.info(.clone).recovery_proven);
    inline for ([_]physical.Technique{ .shrike, .falcon, .trick }) |technique| {
        try std.testing.expect(!physical.info(technique).recovery_proven);
        try std.testing.expect(physical.info(technique).recovery == null);
    }
}

test "physical plan: supported techniques, cost, recovery and typed refusals" {
    // Retain the retired original-execution gate's Boar/Clone and exact-target cases.
    const rows = [_]struct { byte: u8, numerator: u16 }{
        .{ .byte = 8, .numerator = 20 },
        .{ .byte = 13, .numerator = 20 },
        .{ .byte = 9, .numerator = 20 },
        .{ .byte = 10, .numerator = 30 },
        .{ .byte = 12, .numerator = 15 },
    };
    for (rows) |row| for ([_]usize{ 3, 4 }) |target| {
        const outcome = try physical.plan(.{ .rune_byte = row.byte, .actor_can_act = true, .target = target, .target_live = true });
        switch (outcome) {
            .strike => |strike| {
                try std.testing.expectEqual(row.byte, strike.rune_byte);
                try std.testing.expectEqual(row.numerator, strike.numerator);
                try std.testing.expectEqual(@as(u16, 0), strike.charge_cost);
                try std.testing.expectEqual(target, strike.target);
                try std.testing.expectEqual(physical.Presentation.ordinary_attack, strike.presentation);
                try std.testing.expect(strike.latch.armed);
            },
            .unsupported => return error.TestUnexpectedResult,
        }
    };
    // Hate is an auxiliary family, never a plain strike.
    switch (try physical.plan(.{ .rune_byte = 11, .actor_can_act = true, .target = 1, .target_live = true })) {
        .strike => return error.TestUnexpectedResult,
        .unsupported => |reason| try std.testing.expectEqual(physical.Unsupported.auxiliary_actor_creation, reason),
    }
    // Reserved identities never substitute.
    for ([_]u8{ 1, 32, 33 }) |byte| {
        switch (try physical.plan(.{ .rune_byte = byte, .actor_can_act = true, .target = 1, .target_live = true })) {
            .strike => return error.TestUnexpectedResult,
            .unsupported => |reason| try std.testing.expectEqual(physical.Unsupported.reserved_rune_identity, reason),
        }
    }
    try std.testing.expectError(error.NotPhysicalRune, physical.plan(.{ .rune_byte = 2, .actor_can_act = true, .target = 1, .target_live = true }));
    try std.testing.expectError(error.ActorCannotAct, physical.plan(.{ .rune_byte = 9, .actor_can_act = false, .target = 1, .target_live = true }));
    try std.testing.expectError(error.MissingTarget, physical.plan(.{ .rune_byte = 9, .actor_can_act = true, .target = null, .target_live = true }));
    try std.testing.expectError(error.InvalidTarget, physical.plan(.{ .rune_byte = 9, .actor_can_act = true, .target = 1, .target_live = false }));
}

test "one-shot impact latch" {
    var latch = physical.Latch{};
    try std.testing.expect(!latch.consume());
    latch.arm();
    try std.testing.expect(latch.consume());
    try std.testing.expect(!latch.consume());
}

test "counter decision follows the source helper order" {
    const Case = struct {
        actor: u32 = 8,
        counterable: ?bool = true,
        marked: ?bool = true,
        slot_47: bool = false,
        rune: u8 = 0,
        roll: u1 = 0,
        expected: passive.Decision,
    };
    for ([_]Case{
        .{ .actor = 7, .expected = .{ .refused = .actor_in_party_range } },
        .{ .actor = 6, .expected = .{ .refused = .actor_in_party_range } },
        .{ .counterable = null, .expected = .{ .refused = .attacker_capability_unavailable } },
        .{ .marked = null, .expected = .{ .refused = .target_persistent_flag_unavailable } },
        .{ .counterable = false, .expected = .{ .refused = .attacker_not_counterable } },
        .{ .marked = false, .expected = .{ .refused = .target_not_marked } },
        .{ .slot_47 = true, .expected = .{ .granted = .slot_47 } },
        .{ .rune = 16, .expected = .{ .granted = .counter_rune } },
        .{ .rune = 17, .expected = .{ .refused = .random_low_bit } },
        .{ .rune = 17, .roll = 1, .expected = .{ .granted = .random_low_bit } },
        .{ .counterable = null, .slot_47 = true, .rune = 16, .roll = 1, .expected = .{ .refused = .attacker_capability_unavailable } },
    }) |case| {
        errdefer std.debug.print("counter case {any}\n", .{case});
        try std.testing.expectEqualDeep(case.expected, passive.decide(.{
            .actor_index = case.actor,
            .counter_actor_floor = 7,
            .attacker_capability = case.counterable,
            .target_persistent_flag = case.marked,
            .target_slot_47 = case.slot_47,
            .target_rune = case.rune,
            .roll_low_bit = case.roll,
        }));
    }
}

test "loadout carry preserves lock, fragments and spent charges" {
    const fragments = carry.Fragments{ .active_type = 3, .counts = .{ 0, 0, 4, 0, 0 } };
    const field_loadout = carry.Loadout{
        .member = 42,
        .weapon_level = 7,
        .rune = .{ .byte = 8, .charges = .{ 1, 0, 2, 0 }, .locked = true },
        .fragments = fragments,
    };
    var battle_loadout = field_loadout;
    // A transition must not refill: the live slot already carries the same
    // spent counters and the carry returns them verbatim.
    battle_loadout.rune.charges = .{ 1, 0, 2, 0 };
    const carried = try carry.carry(field_loadout, battle_loadout);
    try std.testing.expectEqual(field_loadout.rune.byte, carried.rune.byte);
    try std.testing.expectEqual(field_loadout.rune.charges, carried.rune.charges);
    try std.testing.expectEqual(field_loadout.rune.locked, carried.rune.locked);
    try std.testing.expect(std.meta.eql(fragments, carried.fragments));
    // The inn is the only full refill.
    try std.testing.expectEqual([4]u16{ 3, 3, 3, 3 }, carry.innRecover(carried.rune, .{ 3, 3, 3, 3 }).charges);
    try std.testing.expectEqual(field_loadout.rune.charges, carried.rune.charges);

    // Substitution, lock flip, fragment drift and member drift are refused.
    var changed = battle_loadout;
    changed.rune.byte = 9;
    try std.testing.expectError(error.RuneChanged, carry.carry(field_loadout, changed));
    var unlock = battle_loadout;
    unlock.rune.locked = false;
    try std.testing.expectError(error.LockedRuneChanged, carry.carry(field_loadout, unlock));
    var fragment_drift = battle_loadout;
    fragment_drift.fragments.counts[2] = 5;
    try std.testing.expectError(error.FragmentChanged, carry.carry(field_loadout, fragment_drift));
    var other_member = battle_loadout;
    other_member.member = 43;
    try std.testing.expectError(error.MemberChanged, carry.carry(field_loadout, other_member));
    var other_weapon = battle_loadout;
    other_weapon.weapon_level = 8;
    try std.testing.expectError(error.LoadoutChanged, carry.carry(field_loadout, other_weapon));
    var unknown = battle_loadout;
    unknown.rune.byte = 34;
    try std.testing.expectError(error.UnknownRuneByte, carry.carry(unknown, unknown));
}

test "charge restore rejects overflow instead of clamping" {
    const persistent = carry.RuneSlot{ .byte = 8, .charges = .{ 4, 0, 0, 0 }, .locked = true };
    const live = carry.RuneSlot{ .byte = 8, .charges = .{ 1, 0, 0, 0 }, .locked = true };
    const restored = try carry.restoreCharges(persistent, live, .{ 4, 0, 0, 0 });
    try std.testing.expectEqual([4]u16{ 4, 0, 0, 0 }, restored.charges);
    try std.testing.expectError(error.ChargesExceeded, carry.restoreCharges(persistent, live, .{ 3, 0, 0, 0 }));
    const wrong_rune = carry.RuneSlot{ .byte = 9, .charges = .{ 0, 0, 0, 0 } };
    try std.testing.expectError(error.RuneChanged, carry.restoreCharges(persistent, wrong_rune, .{ 4, 0, 0, 0 }));
    var unlocked_live = live;
    unlocked_live.locked = false;
    try std.testing.expectError(error.LockedRuneChanged, carry.restoreCharges(persistent, unlocked_live, .{ 4, 0, 0, 0 }));
}

test "locked rune service and fragment commit boundaries" {
    const locked = carry.Loadout{
        .member = 5,
        .rune = .{ .byte = 8, .charges = .{ 2, 0, 0, 0 }, .locked = true },
    };
    try std.testing.expectError(error.LockedRuneChanged, carry.attach(locked, 9, .{ 3, 0, 0, 0 }));
    try std.testing.expectError(error.LockedRuneChanged, carry.attach(locked, 8, .{ 3, 0, 0, 0 }));
    try std.testing.expectError(error.LockedRuneChanged, carry.detach(locked));
    const empty = carry.Loadout{ .member = 5 };
    const attached = try carry.attach(empty, 8, .{ 3, 0, 0, 0 });
    try std.testing.expectEqual([4]u16{ 3, 0, 0, 0 }, attached.rune.charges);
    try std.testing.expect(!attached.rune.locked);
    const unlocked = carry.Loadout{ .member = 5 };
    try std.testing.expectError(error.UnknownRuneByte, carry.attach(unlocked, 34, .{ 1, 0, 0, 0 }));
    const replaceable = carry.Loadout{ .member = 5, .rune = .{ .byte = 8, .charges = .{ 2, 0, 0, 0 } } };
    const detached = try carry.detach(try carry.attach(replaceable, 9, .{ 1, 0, 0, 0 }));
    try std.testing.expectEqual(carry.no_rune, detached.rune.byte);

    const committed = try carry.commitFragment(.{ .active_type = 1, .counts = .{ 9, 9, 9, 9, 9 } }, 3, 4);
    try std.testing.expectEqual(@as(u8, 3), committed.active_type);
    try std.testing.expectEqual([5]u8{ 0, 0, 4, 0, 0 }, committed.counts);
    try std.testing.expectError(error.InvalidFragmentType, carry.commitFragment(.{}, 0, 1));
    try std.testing.expectError(error.InvalidFragmentType, carry.commitFragment(.{}, 6, 1));
}

test "exported rune catalogue agrees with the Zig tables" {
    const Catalogue = struct {
        schema: []const u8,
        coverage: struct { total: u8, physical_rune: u8, shared: u8, unsupported: u8 },
        runes: [33]struct { byte: u8, name: []const u8, status: []const u8 },
        techniques: [6]struct { technique_id: u8, rune_byte: u8, multiplier_numerator: u16, callback: u32, status: []const u8, charge_cost: u8 },
    };
    const parsed = try @import("zon_load").parseFromSlice(Catalogue, std.testing.allocator, runes_data.runes_zon, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const catalogue = parsed.value;
    try std.testing.expectEqualStrings("suikoden-battle-runes/1", catalogue.schema);
    try std.testing.expectEqualDeep(@TypeOf(catalogue.coverage){ .total = 33, .physical_rune = 4, .shared = 23, .unsupported = 6 }, catalogue.coverage);
    for (catalogue.runes) |rune| {
        if (physical.techniqueForRune(rune.byte)) |technique| {
            const info = physical.info(technique);
            try std.testing.expectEqual(rune.byte, info.rune_byte);
            try std.testing.expectEqual(info.numerator, catalogue.techniques[rune.byte - 8].multiplier_numerator);
        }
        const expected: physical.Status = switch (rune.byte) {
            9, 10, 12, 16 => .physical_rune,
            11, 21, 24, 1, 32, 33 => .unsupported,
            else => .shared,
        };
        try std.testing.expectEqualStrings(@tagName(expected), rune.status);
        try std.testing.expect(rune.name.len > 0);
    }
    for (catalogue.techniques) |entry| {
        const info = physical.info(@fromBackingInt(entry.technique_id));
        try std.testing.expectEqual(info.rune_byte, entry.rune_byte);
        try std.testing.expectEqual(info.numerator, entry.multiplier_numerator);
        try std.testing.expectEqual(info.callback, entry.callback);
        try std.testing.expectEqualStrings(@tagName(info.status), entry.status);
        try std.testing.expectEqual(0, entry.charge_cost);
    }
}

const Vectors = struct {
    physical: [15]struct { numerator: u16, damage: u32, expected: u32 },
    counter: [80]struct { actor_counterable: bool, target_flag: bool, slot_47: bool, rune_byte: u8, roll: u1, expected: bool },

    fn load() !@import("zon_load").Parsed(Vectors) {
        return @import("zon_load").parseFromSlice(Vectors, std.testing.allocator, runes_data.vectors_zon, .{ .ignore_unknown_fields = true });
    }
};

test "damage applies numerator then truncating division by ten" {
    const vectors = try Vectors.load();
    defer vectors.deinit();
    for (vectors.value.physical) |row| {
        errdefer std.debug.print("damage vector {any}\n", .{row});
        try std.testing.expectEqual(row.expected, physical.damage(row.numerator, row.damage));
    }
    // The 9,999-damage boundary is above the exported vector range.
    try std.testing.expectEqual(19998, physical.damage(20, 9999));
}

test "exported counter vectors agree with the grant decision" {
    const vectors = try Vectors.load();
    defer vectors.deinit();
    for (vectors.value.counter) |row| {
        errdefer std.debug.print("counter vector {any}\n", .{row});
        const decision = passive.decide(.{
            .actor_index = 8,
            .counter_actor_floor = 7,
            .attacker_capability = row.actor_counterable,
            .target_persistent_flag = row.target_flag,
            .target_slot_47 = row.slot_47,
            .target_rune = row.rune_byte,
            .roll_low_bit = row.roll,
        });
        try std.testing.expectEqual(row.expected, decision == .granted);
    }
}
