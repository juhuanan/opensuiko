//! Journey roster operations for active characters and reserves.
const std = @import("std");
const character = @import("character");
const game_state = @import("field").game_state;
const party_session = @import("party_session");

pub const Reserves = character.Reserves;
pub const ReserveExtras = character.ReserveExtras;
pub const ReserveRecords = [character.reserve_capacity]?character.OwnedCharacter;
pub const SharedItems = character.SharedItems;

pub const Party = struct {
    reserves: [character.reserve_capacity]?game_state.Party.Slot = @splat(null),

    pub fn reserveCount(self: *const Party) usize {
        return std.mem.indexOfScalar(?game_state.Party.Slot, &self.reserves, null) orelse self.reserves.len;
    }
};

pub const Roster = struct {
    active: []const character.OwnedMember,
    extras: *const [6]character.CharacterExtra,
    formation: [6]u8,
    reserves: *const ReserveRecords,
    storage: game_state.storage.Storage,
    money: u32,
    story: game_state.Story,

    pub fn validate(self: Roster, rules: character.Rules) !void {
        const count = self.active.len;
        if (count == 0 or count > 6) return error.InvalidParty;
        if (self.money > game_state.max_money) return error.InvalidMoney;
        if (self.story.scenario) |story| {
            if (!story.hasWindowStyle(story.window_appearance.style) or !story.hasSoundTheme(story.sound_theme)) return error.InvalidStoryPreferences;
        }
        var members: [6]character.Member = undefined;
        for (self.active, self.extras[0..count], 0..) |owned, extra, i| {
            if (!extra.matches(owned.member.id)) return error.InvalidExtras;
            members[i] = owned.member;
        }
        for (self.extras[count..]) |extra| if (!extra.matches("")) return error.InvalidExtras;
        const active = members[0..count];
        try (game_state.Progress{ .money = self.money, .party = .init(active), .story = self.story, .storage = self.storage }).validate();

        var seen: [6]bool = @splat(false);
        for (self.formation, 0..) |member, slot| {
            if (member >= seen.len or seen[member] or (slot < count and member >= count)) return error.InvalidFormation;
            seen[member] = true;
        }
        for (self.active) |owned| try rules.validate(owned);

        var has_maas = false;
        for (active) |member| has_maas = has_maas or std.mem.eql(u8, member.id, "maas");
        var ended = false;
        for (self.reserves, 0..) |entry, i| {
            if (entry) |record| {
                const owned = record.owned;
                if (ended) return error.InvalidReserves;
                try rules.validate(owned);
                const id = owned.member.id;
                for (active) |member| if (std.mem.eql(u8, member.id, id)) return error.DuplicateMember;
                for (self.reserves[0..i]) |other| if (std.mem.eql(u8, other.?.owned.member.id, id)) return error.DuplicateMember;
                has_maas = has_maas or std.mem.eql(u8, id, "maas");
            } else ended = true;
        }
        if (self.story.maas_recruited and !self.story.maas_recruitment_blocked and !has_maas) return error.MissingRecruitedMember;
        for (self.reserves) |entry| {
            const record = entry orelse break;
            if (!record.extra.matches(record.owned.member.id)) return error.InvalidExtras;
        }
    }
};

fn validateChange(state: anytype) !void {
    if (state.menu.phase != .closed or state.field_state.action_pending) return error.GameBusy;
    try state.requireIdleField();
    _ = try state.bindSharedItems(state.shared_items);
    const combat = &state.combat;
    const count = combat.partyCount();
    var owned: [6]character.OwnedMember = undefined;
    if (count == 0 or count > owned.len) return error.InvalidParty;
    for (owned[0..count], 0..) |*member, i| member.* = combat.ownedMember(i);
    const active = combat.activeCharacters();
    var reserves: ReserveRecords = @splat(null);
    for (state.roster.reserves, &reserves) |slot, *record| {
        if (slot) |id| record.* = combat.reserveMember(id);
    }
    try (Roster{
        .active = owned[0..count],
        .extras = &active.extras,
        .formation = active.formation,
        .reserves = &reserves,
        .storage = combat.progress.storage,
        .money = combat.progress.money,
        .story = combat.progress.story,
    }).validate(combat.content.characterRules());
}

/// Install a validated save in new runtime slots, rebinding package identities.
pub fn restoreParty(state: anytype, active: []const character.OwnedMember, extras: [6]character.CharacterExtra, formation: [6]u8, reserves: *const ReserveRecords) !void {
    const backing = state.combat.progress.party.backing();
    if (backing.len != character.max_owned) return error.InvalidParty;
    const combat = &state.combat;
    combat.progress.party = .selectInitial(backing, active.len);
    for (active, extras[0..active.len], 0..) |member, extra, i| {
        combat.putRosterMember(@intCast(i), .{ .owned = member, .extra = extra });
    }
    combat.setFormation(formation);
    state.roster = .{};
    for (reserves, &state.roster.reserves, active.len..) |entry, *slot, i| {
        const record = entry orelse break;
        slot.* = @intCast(i);
        combat.putRosterMember(slot.*.?, record);
    }
    state.syncProgressToField();
}

pub fn recruitFlags(story: anytype) [108]u8 {
    var flags = story.recruit_flags;
    // The duel result is persisted even in saves that leave Pahn marked recruited.
    if (story.scenario[34] & 2 != 0) flags[6] = (flags[6] & ~@as(u8, 1)) | 0x42;
    return flags;
}

pub fn recordPahnDuel(story: anytype, outcome: u8) void {
    story.scenario[34] |= outcome;
    if (outcome == 2) story.recruit_flags = recruitFlags(story.*);
}

pub fn retainReserve(state: anytype, owned: character.OwnedMember) !void {
    try validateChange(state);
    try state.combat.validateOwnedMember(owned);
    for (state.combat.progress.party.items()) |member| if (std.mem.eql(u8, member.id, owned.member.id)) return error.DuplicateMember;
    const count = state.roster.reserveCount();
    for (state.roster.reserves[0..count]) |slot| {
        if (std.mem.eql(u8, state.combat.progress.party.backing()[slot.?].id, owned.member.id)) return error.DuplicateMember;
    }
    if (count == state.roster.reserves.len) return error.RosterFull;
    const slot: game_state.Party.Slot = @intCast(state.combat.partyCount() + count);
    state.combat.putRosterMember(slot, .{ .owned = owned });
    state.roster.reserves[count] = slot;
}

pub fn swapReserve(state: anytype, member_id: []const u8, reserve_id: []const u8) !void {
    try validateChange(state);
    const combat = &state.combat;
    const party = &combat.progress.party;
    const active_index = for (party.items(), 0..) |member, index| {
        if (std.mem.eql(u8, member.id, member_id)) break index;
    } else return error.InvalidMember;
    const reserve = for (&state.roster.reserves) |*entry| {
        const slot = entry.* orelse return error.UnknownReserve;
        if (std.mem.eql(u8, party.backing()[slot].id, reserve_id)) break entry;
    } else return error.UnknownReserve;
    const incoming = reserve.*.?;
    const outgoing = party.slot(active_index);
    party.select(active_index, incoming);
    combat.formation.replace(outgoing, incoming);
    reserve.* = outgoing;
    state.syncProgressToField();
}

pub fn useWeaponPiece(state: anytype, owner: usize, slot: usize, target: usize, replace: bool) !void {
    if (owner >= state.combat.partyCount() or target >= state.combat.partyCount()) return error.InvalidMember;
    const rules = state.combat.content.characterRules();
    if (rules.tables == null) return error.SystemsUnavailable;
    var source = state.combat.ownedMember(owner);
    const recipient = state.combat.ownedMember(target);
    try rules.validate(source);
    const source_extra = state.combat.characterAt(owner).extra;
    if (source_extra.member_id.len != 0) try source_extra.validate(source);
    if (owner != target) try rules.validate(recipient);
    var extra = state.combat.characterAt(target).extra;
    if (extra.member_id.len == 0) extra = .{ .member_id = recipient.member.id };
    try extra.validate(recipient);
    try rules.attachWeaponPiece(&source, slot, &extra, replace);
    state.combat.progress.party.at(owner).inventory = source.member.inventory;
    state.combat.characterMut(target).extra = extra;
    state.syncProgressToField();
}

pub const Growth = struct {
    record: character.OwnedCharacter,
    slot: game_state.Party.Slot,
    added_reserve: ?usize,
    random: std.Random.DefaultPrng,
};

pub fn prepareGrowth(state: anytype, id: []const u8, advances: u8) !Growth {
    if (advances == 0 or advances > 99 or state.combat.content.systems == null or state.combat.replay_draws != null) return error.InvalidCharacterGrowth;
    const combat = &state.combat;
    const party = combat.progress.party;
    const reserve_count = state.roster.reserveCount();
    const slot = for (party.backing()[0 .. party.len + reserve_count], 0..) |member, index| {
        if (std.mem.eql(u8, member.id, id)) break @as(game_state.Party.Slot, @intCast(index));
    } else null;
    var record = if (slot) |owned| combat.reserveMember(owned) else blk: {
        if (reserve_count == state.roster.reserves.len) return error.RosterFull;
        const catalog = state.party_catalog orelse return error.MissingPartyCatalogue;
        break :blk try party_session.catalogue.materializeBound(combat.content.characterRules(), catalog, id, state.party_bindings);
    };
    const rules = combat.content.characterRules();
    try rules.validate(record.owned);
    const level = record.owned.level;
    var random = combat.random;
    for (0..@min(advances, 99 - level)) |_| {
        var rolls: [7]u15 = undefined;
        for (&rolls) |*roll| roll.* = random.random().int(u15);
        rules.levelUp(&record.owned, rolls);
    }
    rules.refillMagic(&record.owned);
    std.debug.assert(record.owned.level == @min(@as(u16, 99), @as(u16, level) + advances));
    try rules.validate(record.owned);
    return .{
        .record = record,
        .slot = slot orelse @intCast(party.len + reserve_count),
        .added_reserve = if (slot == null) reserve_count else null,
        .random = random,
    };
}

pub fn commitGrowth(state: anytype, growth: Growth) void {
    state.combat.putRosterMember(growth.slot, growth.record);
    if (growth.added_reserve) |index| state.roster.reserves[index] = growth.slot;
    state.combat.random = growth.random;
    state.syncProgressToField();
}

pub const PartyJoin = struct {
    slot: game_state.Party.Slot,
    origin: union(enum) { reserve: usize, recruit: character.OwnedCharacter },
};

pub fn preparePartyJoin(state: anytype, catalog: party_session.catalogue.Catalogue, bindings: ?party_session.catalogue.OwnershipBindings, id: []const u8) !PartyJoin {
    const party = state.combat.progress.party;
    if (party.len >= character.max_active) return error.PartyFull;
    for (party.items()) |member| if (std.mem.eql(u8, member.id, id)) return error.DuplicateMember;
    const reserves = state.roster.reserveCount();
    for (state.roster.reserves[0..reserves], 0..) |entry, index| {
        const slot = entry.?;
        if (std.mem.eql(u8, party.backing()[slot].id, id)) return .{ .slot = slot, .origin = .{ .reserve = index } };
    }
    return .{
        .slot = @intCast(party.len + reserves),
        .origin = .{ .recruit = try party_session.catalogue.materializeBound(state.combat.content.characterRules(), catalog, id, bindings) },
    };
}

pub fn commitPartyJoin(state: anytype, join: PartyJoin) void {
    const combat = &state.combat;
    const party = &combat.progress.party;
    switch (join.origin) {
        .recruit => |record| combat.putRosterMember(join.slot, record),
        .reserve => |index| {
            const count = state.roster.reserveCount();
            const slots = &state.roster.reserves;
            std.mem.copyForwards(?game_state.Party.Slot, slots[index .. count - 1], slots[index + 1 .. count]);
            slots[count - 1] = null;
        },
    }
    combat.formation.append(party.len, join.slot);
    party.select(party.len, join.slot);
    state.syncProgressToField();
    state.updateOpeningPartyMilestone();
}

pub const PartyLeave = struct { member: usize, reserve: usize };

pub const PartyDismiss = struct { keep: usize, count: u3 = 0, leaves: [5]PartyLeave = undefined };

pub fn validationRules(state: anytype) character.Rules {
    var rules = state.combat.content.characterRules();
    if (state.data.isSuikoden2()) rules.magic_capacity_source = .s2_actor;
    return rules;
}

pub fn preparePartyDismiss(state: anytype) !PartyDismiss {
    const members = state.combat.progress.party.items();
    if (members.len == 0 or members.len > 6) return error.InvalidParty;
    const keep = for (members, 0..) |member, index| {
        if (std.mem.eql(u8, member.id, "hero")) break index;
    } else members.len - 1;
    var plan: PartyDismiss = .{ .keep = keep };
    var next_reserve: usize = 0;
    for (members, 0..) |_, index| {
        try validationRules(state).validate(state.combat.ownedMember(index));
        if (index == keep) continue;
        const reserve = for (state.roster.reserves[next_reserve..], next_reserve..) |entry, slot| {
            if (entry == null) break slot;
        } else return error.RosterFull;
        plan.leaves[plan.count] = .{ .member = index - plan.count, .reserve = reserve };
        plan.count += 1;
        next_reserve = reserve + 1;
    }
    std.debug.assert(@as(usize, plan.count) + 1 == members.len);
    return plan;
}

pub fn commitPartyDismiss(state: anytype, plan: PartyDismiss) void {
    const kept = state.combat.progress.party.at(plan.keep).id;
    for (plan.leaves[0..plan.count]) |leave| commitPartyLeave(state, leave);
    std.debug.assert(state.combat.partyCount() == 1);
    std.debug.assert(std.mem.eql(u8, state.combat.progress.party.at(0).id, kept));
}

pub fn preparePartyLeave(state: anytype, id: []const u8) !PartyLeave {
    const party = state.combat.progress.party.items();
    if (party.len <= 1) return error.LastPartyMember;
    const member = for (party, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.id, id)) break index;
    } else return error.InvalidMember;
    const reserve = for (state.roster.reserves, 0..) |entry, index| {
        if (entry == null) break index;
    } else return error.RosterFull;
    return .{ .member = member, .reserve = reserve };
}

pub fn commitPartyLeave(state: anytype, leave: PartyLeave) void {
    const combat = &state.combat;
    const party = &combat.progress.party;
    const slot = party.slot(leave.member);
    state.roster.reserves[leave.reserve] = slot;
    combat.formation.remove(party.len, slot);
    party.remove(leave.member);
    state.syncProgressToField();
}

pub fn joinPartyMember(state: anytype, catalog: party_session.catalogue.Catalogue, bindings: ?party_session.catalogue.OwnershipBindings, id: []const u8) !void {
    commitPartyJoin(state, try preparePartyJoin(state, catalog, bindings, id));
}

pub fn joinOnRoomEntry(state: anytype, catalog: party_session.catalogue.Catalogue, bindings: ?party_session.catalogue.OwnershipBindings, room_id: []const u8) !void {
    if (state.route.stage == .world or state.packagedOpeningRoute() != null) return;
    if (std.mem.eql(u8, room_id, "va1_room_1")) {
        if (state.room_battles) |rooms| if (rooms.ownsPartyJoin("cleo")) return;
        for (state.combat.progress.party.items()) |member| if (std.mem.eql(u8, member.id, "cleo")) return;
        try joinPartyMember(state, catalog, bindings, "cleo");
    }
    if (std.mem.eql(u8, room_id, "va1_room_2")) {
        if (state.room_battles) |rooms| if (rooms.ownsPartyJoin("ted")) return;
        for (state.combat.progress.party.items()) |member| if (std.mem.eql(u8, member.id, "ted")) return;
        try joinPartyMember(state, catalog, bindings, "ted");
    }
}
