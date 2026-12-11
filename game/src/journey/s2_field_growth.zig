//! A73 projects onto the existing Journey character owner. The one cold,
//! not-yet-formed VARIA record is not a party slot or reserve. No RNG is
//! minted here. Scratch publication is limited to the native base-stat branch.
const std = @import("std");
const battle = @import("battle");
const vm_type = @import("s2_event_runtime");
const roster = @import("journey_roster");
const source = @import("s2_start_party");
pub const Rules = @import("s2_level_growth").Rules;
const math = @import("s2_level_growth");

const cold_cid = 80;
const Slot = battle.Party.Slot;
const Site = vm_type.program.levels.Site;
const DrawReceipt = struct {
    vm: *const vm_type.State,
    stream: *const battle.systems.Draws,
    ordinal: usize,
    word: u32,
    fn matches(r: DrawReceipt, vm: *const vm_type.State, cursor: *const battle.systems.Draws) bool {
        return r.vm == vm and r.stream == cursor and r.ordinal == cursor.cursor and cursor.bios_state == @as(?u32, r.word);
    }
};

pub const Session = struct {
    initial: *const source.Packet,
    rules: *const Rules,
    valid: bool = true,
    unformed: ?battle.OwnedCharacter = null,
    unformed_written: bool = false,
    // A receipt, not another generator: subsequent grants cannot silently
    // replace/reset the borrowed cursor. Unknown intervening consumers hold.
    last_draw: ?DrawReceipt = null,

    /// Only the qualified normal cold Boot can lend this immutable packet.
    /// The per-use cold slot check, not this constructor, authorizes fallback
    /// to the initial unformed value. This is not a restore constructor.
    pub fn init(initial: *const source.Packet, rules: *const Rules) !Session {
        if (initial.level_growth == null or &initial.level_growth.? != rules) return error.InvalidS2LevelGrowthSource;
        try initial.verifySource();
        try rules.validate();
        return .{ .initial = initial, .rules = rules };
    }

    pub fn dirty(self: *const Session) bool {
        return self.unformed_written;
    }

    /// An unsupported writer destroys availability, but does not make a
    /// previously mutated, unserialized record safe to drop from a save.
    pub fn invalidate(self: *Session) void {
        self.valid = false; // preserve any already-written value, withhold use
    }

    fn coldProof(self: *const Session, combat: *const battle.State, vm: *const vm_type.State) bool {
        const native = vm.party_origin_slots orelse return false;
        const active = vm_type.activePartySlots(combat) orelse return false;
        return self.valid and vm.cold_unformed_varia and std.mem.eql(u8, &native, &self.initial.physical_slots) and
            std.mem.eql(u8, &native, &active);
    }

    /// Optional future same-CID presentation input. Callers still own
    /// issuance, visit, panel readiness, and every membership transaction.
    pub fn prejoin(self: *const Session, combat: *const battle.State, reserves: *const roster.Party, vm: *const vm_type.State, cid: u8) ?*const battle.OwnedCharacter {
        if (cid != cold_cid or !self.coldProof(combat, vm)) return null;
        if ((ownedSlot(combat, reserves, vm_type.profileId(cid).?) catch return null) != null)
            return null;
        return if (self.unformed) |*record| record else null;
    }

    pub fn apply(
        self: *Session,
        state: anytype,
        vm: *const vm_type.State,
        site: *const Site,
        draws: ?*battle.systems.Draws,
    ) !?vm_type.program.Bank {
        if (!self.valid or !state.data.isSuikoden2() or state.s2_vm == null or &state.s2_vm.? != vm or vm.executing_level != site) return error.UnboundS2LevelCustody;
        const combat = &state.combat;
        const reserves = &state.roster;
        const room = vm.current_room orelse return error.UnboundS2LevelSite;
        const sites = vm.packet.level_floors orelse return error.UnboundS2LevelSite;
        if (vm_type.program.levels.lookup(sites, room.room_id, site.event, site.pc) != site or
            site.event >= room.events.len or
            !site.matches(room.events[site.event].script_hex, room.room_id, site.event, site.pc))
            return error.UnboundS2LevelSite;
        const id = vm_type.profileId(site.cid) orelse return error.UnboundS2LevelActor;
        const cold = self.initial.actor(site.cid) orelse return error.UnboundS2LevelActor;
        if (cold.field_class != 1) return error.UnboundS2LevelActor;
        const slot = try ownedSlot(combat, reserves, id);
        var record = if (slot) |s| qualified: {
            if (site.cid == cold_cid and self.unformed_written) return error.AmbiguousS2LevelActor;
            break :qualified combat.reserveMember(s);
        } else unformed: {
            if (site.cid != cold_cid or !self.coldProof(combat, vm)) return error.UnboundS2LevelActor;
            break :unformed self.unformed orelse try coldRecord(combat, id, cold);
        };

        const member_rules = roster.validationRules(state);
        try member_rules.validateCharacter(record);
        const owned = &record.owned;
        const needs = vm_type.program.levels.needsGrowth(owned.level, site.*) orelse
            return error.InvalidS2LevelGrowthActor;
        if (!needs) return null;
        if (owned.member.status != .healthy or owned.member.hp == 0 or
            owned.member.balloons != 0 or owned.experience > std.math.maxInt(u16))
            return error.UnboundS2LevelActorStatus;
        const stream = draws orelse return error.UnboundS2FieldDraws;
        if (!stream.valid() or stream.bios_state == null) return error.UnboundS2FieldDraws;

        if (self.last_draw) |r| {
            if (!r.matches(vm, stream))
                return error.StaleS2FieldDraws;
        }

        var actor: math.Actor = .{
            .level = owned.level,
            .experience = @intCast(owned.experience),
            .hp = owned.member.hp,
            .max_hp = owned.member.max_hp,
            .stats = undefined,
            .current_mp = owned.member.rune_charges,
            .max_mp = owned.member.max_rune_charges,
        };
        const raw = owned.stats;
        for ([_]u16{ raw.attack, raw.magic, raw.skill, raw.defense, raw.magic_defense, raw.speed, raw.luck }, &actor.stats) |stat, *out|
            out.* = std.math.cast(u8, stat) orelse return error.InvalidS2LevelGrowthActor;
        var proposal = stream.*;
        if (!try self.rules.raise(site.cid, site.level, &actor, &proposal)) return null;

        owned.level = actor.level;
        owned.experience = actor.experience;
        owned.member.hp = actor.hp;
        owned.member.max_hp = actor.max_hp;
        owned.member.rune_charges = actor.current_mp;
        owned.member.max_rune_charges = actor.max_mp;
        owned.stats = stats(actor.stats);
        try member_rules.validateCharacter(record);

        // No fallible work after this point. Membership, formation, gear and
        // recruitment are unchanged. The proven ordinary native branch
        // then writes the seven zero-extended base stats to scratch.
        if (slot) |s| {
            combat.putRosterMember(s, record);
        } else {
            self.unformed = record;
            self.unformed_written = true;
        }
        stream.* = proposal;
        self.last_draw = .{ .vm = vm, .stream = stream, .ordinal = proposal.cursor, .word = proposal.bios_state.? };
        return scratch(site.cid, actor.stats);
    }
};

fn ownedSlot(combat: *const battle.State, reserves: *const roster.Party, id: []const u8) !?Slot {
    const party = &combat.progress.party;
    const backing = party.backing();
    var result: ?Slot = null;
    for (party.items(), 0..) |member, i| {
        if (!std.mem.eql(u8, id, member.id)) continue;
        if (result != null) return error.AmbiguousS2LevelActor;
        result = party.slot(i);
    }
    var seen: [battle.Party.roster_capacity]bool = @splat(false);
    var ended = false;
    for (reserves.reserves) |maybe| {
        const s = maybe orelse {
            ended = true;
            continue;
        };
        if (ended or s >= backing.len or s >= seen.len or seen[s] or party.indexOf(s) != null)
            return error.InvalidS2LevelRoster;
        seen[s] = true;
        if (!std.mem.eql(u8, id, backing[s].id)) continue;
        if (result != null) return error.AmbiguousS2LevelActor;
        result = s;
    }
    return result;
}

fn coldRecord(combat: *const battle.State, id: []const u8, actor: *const source.Actor) !battle.OwnedCharacter {
    if (actor.cid != cold_cid or actor.weapon_rune != 0 or !std.mem.allEqual(u8, &actor.body_runes, 0))
        return error.UnboundS2LevelActor;
    const profile = combat.content.partyProfile(id) orelse return error.UnboundS2LevelActor;
    // Only the numerical owner is projected. Raw armor/held IDs are not S1
    // inventory indices or a manufactured live equipment/derived-stat bank.
    return .{ .owned = .{
        .member = .{
            .id = profile.id,
            .name = profile.name,
            .hp = actor.current_hp,
            .max_hp = actor.max_hp,
            .status = .healthy,
            .rune_charges = widen(actor.current_mp),
            .max_rune_charges = widen(actor.max_mp),
        },
        .level = actor.level,
        .experience = actor.experience,
        .stats = stats(actor.stats),
        .weapon_level = actor.weapon_level,
        .loadout = .{},
        .rune = null,
    } };
}

fn widen(value: [4]u4) [4]u16 {
    return .{ value[0], value[1], value[2], value[3] };
}

fn stats(value: [7]u8) battle.Stats {
    return .{
        .attack = value[0],
        .magic = value[1],
        .skill = value[2],
        .defense = value[3],
        .magic_defense = value[4],
        .speed = value[5],
        .luck = value[6],
    };
}

// 80074120..74140 copies base +887A as zero-extended halfwords.
// The separate tag6/CID26..79 branch may transform PWR and TEC;
// none of the currently mapped profiles can take it.
fn scratch(cid: u8, raw: [7]u8) vm_type.program.Bank {
    var bank = vm_type.program.unknown;
    for (raw, 0..) |stat, i| {
        if (!math.ordinaryScratch(cid, null) and (i == 0 or i == 2)) continue;
        bank[2 * i] = stat;
        bank[2 * i + 1] = 0;
    }
    return bank;
}

test "ordinary field floor publishes seven exact native scratch halfwords" {
    const raw = [7]u8{ 11, 21, 31, 41, 51, 61, 255 };
    const expected: vm_type.program.Bank = .{ 11, 0, 21, 0, 31, 0, 41, 0, 51, 0, 61, 0, 255, 0 };
    for ([_]u8{ 1, 2, 3, 18, 80 }) |cid| try std.testing.expectEqual(expected, scratch(cid, raw));
    const special = scratch(26, raw);
    try std.testing.expect(special[0] == null and special[1] == null and special[4] == null and special[5] == null);
    try std.testing.expectEqual(@as(?u8, 21), special[2]);
}

test "diagnostic floor cannot switch, reset or borrow another host cursor" {
    const p = vm_type.Packet{ .schema = vm_type.schema_id, .rooms = &.{} };
    var v = vm_type.State.init(&p);
    var other = vm_type.State.init(&p);
    var d: battle.systems.Draws = .{ .bios_state = 0x12345678 };
    _ = try d.next();
    const last = DrawReceipt{ .vm = &v, .stream = &d, .ordinal = d.cursor, .word = d.bios_state.? };
    var copied = d;
    try std.testing.expect(last.matches(&v, &d) and !last.matches(&other, &d) and !last.matches(&v, &copied));
    _ = try d.next();
    try std.testing.expect(!last.matches(&v, &d));
    d.cursor = last.ordinal;
    try std.testing.expect(!last.matches(&v, &d));
}
