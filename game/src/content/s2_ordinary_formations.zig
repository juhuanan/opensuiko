//! Immutable S2 ordinary formation data for the existing battle package.
//! This type does not simulate, schedule, start, retry or settle a fight.
const std = @import("std");

pub const actor_material = @import("s2_battle_actor_material.zig");
pub const backdrop = @import("s2_battle_backdrop.zig");
pub const actions = @import("s2_ordinary_actions.zig");
pub const strike = @import("s2_battle_strike.zig");
pub const Targeting = strike.target.Policy;
pub const second_pilot = @import("s2_battle_continuation.zig");
pub const KoRelations = @import("s2_knockout_observers.zig").Relations;
pub const KoRelation = KoRelations.Pair;
pub const Kind = enum(u3) { item, armor, rune, farm, trade, key, dish };
pub const Guard = enum { ordinary, inventory_unique, farm_state, key_state };

pub const Drop = struct {
    item: u8,
    item_type: u8,
    weight: u8,

    pub fn category(d: Drop) u8 {
        return (d.item_type >> 4) & 7;
    }
};

pub fn eligibility(kind: Kind, index: u8) Guard {
    return switch (kind) {
        .item => if (index >= 56 and index <= 71) .inventory_unique else .ordinary,
        .farm => .farm_state,
        .key => if (index >= 43 and index <= 66) .inventory_unique else .key_state,
        else => .ordinary,
    };
}

pub fn validNormalRow(d: Drop) bool {
    if (d.weight == 0 or d.item == 0) return true;
    if (d.category() > @backingInt(Kind.dish)) return false;
    return eligibility(@fromBackingInt(@intCast(d.category())), d.item) == .ordinary;
}

pub const Preload = struct {
    local_id: u8,
    enemy_offset: usize,
    graphics_offset: usize,
    /// Actual source section+4/+5 even when not a playable enemy. C8090
    /// registers every preload in source order, not only occupied compacts.
    sheet: ?backdrop.layout.Sheet = null,
};
pub const Formation = struct {
    declared_enemies: u8,
    /// SLUS 800BADD0: layout+20 is consulted before *each* ordinary
    /// action (FST 8003FD14). null = old/unmeasured, zero = read and absent.
    turn_override: ?u32 = null,
    // BADA4: formation layout+8 chooses a custom pre-playback owner.
    // BADB8: layout+12 is a distinct ending hook; neither is layout+20.
    playback_hooks: ?struct { entry: u32, ending: u32, terminal: ?u32 = null } = null,
    /// +4..9 is the original, ordered resource list, not the combatants!
    /// An unused resource in this list is legal and must not become an enemy.
    preloads: [6]?Preload,

    pub fn validate(self: Formation, physical_ids: [6]u8) !void {
        if (self.declared_enemies == 0 or self.declared_enemies > 6) return error.InvalidS2SetupCount;
        var known: [128]bool = @splat(false);
        var ended = false;
        for (self.preloads) |p| if (p) |row| {
            if (ended or row.local_id == 0 or row.local_id >= 128 or known[row.local_id] or
                row.enemy_offset == 0 or row.graphics_offset == 0)
                return error.InvalidS2Preload;
            known[row.local_id] = true;
        } else {
            ended = true;
        };
        var count: u8 = 0;
        for (physical_ids) |id| {
            if (id == 0) continue;
            if (id >= 128 or !known[id]) return error.MissingS2Preload;
            count += 1;
        }
        if (count != self.declared_enemies) return error.InvalidS2SetupCount;
    }
};

pub const Basic = strike.Basic;
pub const Ground = @import("s2_battle_ground.zig").Ground;
pub const feedback = @import("s2_combat_feedback.zig");

pub const Enemy = struct {
    source_offset: u32,
    graphics_offset: u32,
    name: []const u8,
    level: u8,
    max_hp: u16,
    stats: [7]u16,
    combat_flags: u16,
    neutral_resistance: u8,
    standard_attack_resistance: u8,
    basic: Basic,
    programs: ?feedback.EnemyPrograms = null,
    base_potch: u16,
    potch_multiplier: u8,
    drops: [3]Drop,

    /// The sole admitted move is source slot zero with no custom action/AI
    /// and target policy 0/100. Never rewrite a different move to fit this type.
    pub fn fromSource(e: anytype) !Enemy {
        const basic = try Basic.fromProfile(e);
        const result = Enemy{
            .source_offset = std.math.cast(u32, e.offset) orelse return error.InvalidS2OrdinaryEnemy,
            .graphics_offset = std.math.cast(u32, e.sprite_offset) orelse return error.InvalidS2OrdinaryEnemy,
            .name = e.name,
            .level = e.level,
            .max_hp = e.max_hp,
            .stats = e.stats,
            .combat_flags = e.combat_flags,
            .neutral_resistance = e.neutral_resistance,
            .standard_attack_resistance = e.standard_attack_resistance,
            .basic = basic,
            .base_potch = e.defeat.base_potch,
            .potch_multiplier = e.defeat.potch_multiplier,
            .drops = e.defeat.drops,
        };
        try result.validate();
        return result;
    }

    fn validate(e: Enemy) !void {
        if (e.source_offset == 0 or e.graphics_offset == 0 or e.name.len > 128 or e.level == 0 or
            e.level > 99 or e.max_hp == 0 or (e.potch_multiplier != 1 and e.potch_multiplier != 10))
            return error.InvalidS2OrdinaryEnemy;
        for (e.drops) |d| if (!validNormalRow(d)) return error.UnboundS2OrdinaryDrop;
    }
};

pub const Slot = struct { local_id: u8, profile: u16, position: [3]i32 };
pub const Variant = struct {
    source_offset: u32,
    flags: u32,
    setup: Formation,
    slots: [6]?Slot,

    fn validate(v: Variant, enemies: []const Enemy) !void {
        if (v.source_offset == 0) return error.InvalidS2OrdinaryVariant;
        var ids: [6]u8 = @splat(0);
        for (v.slots, 0..) |maybe, i| if (maybe) |slot| {
            if (slot.local_id == 0 or slot.profile >= enemies.len) return error.InvalidS2OrdinarySlot;
            const preload = for (v.setup.preloads) |p| {
                if (p != null and p.?.local_id == slot.local_id) break p.?;
            } else return error.MissingS2Preload;
            const e = enemies[slot.profile];
            if (e.source_offset != preload.enemy_offset or e.graphics_offset != preload.graphics_offset)
                return error.S2SetupIdentityChanged;
            ids[i] = slot.local_id;
        };
        try v.setup.validate(ids);
    }
};

pub const Encounter = struct {
    selector: u8,
    source_offset: u32,
    backdrop: ?u32 = null,
    /// Complete banks retain the original representation. In a partial bank
    /// these are ONLY genuinely decoded rows; ordinals gives each original
    /// weighted slot, including blocked siblings and repeated physical rows.
    variants: []const Variant,
    ordinals: ?[]const Ordinal = null,
    pub const Reason = enum { invalid_native_reference, missing_formation_setup, unsupported_enemy_profile };
    pub const Ordinal = union(enum) { ready: u8, held: struct { source_offset: ?u32, reason: Reason } };

    pub fn weightCount(e: Encounter) usize {
        return if (e.ordinals) |rows| rows.len else e.variants.len;
    }
    /// Native counted-table draw: every original pointer counts, even
    /// repeated/unsupported pointers and the one-pointer case. Caller owns RNG.
    pub fn ordinalForDraw(e: Encounter, value: u15) !u8 {
        const n = e.weightCount();
        if (n == 0 or n > 255) return error.InvalidS2OrdinaryWeights;
        return @intCast(1 + ((@as(u32, value) * @as(u32, @intCast(n))) >> 15));
    }

    pub fn at(e: *const Encounter, ordinal: u8) !*const Variant {
        if (ordinal == 0 or ordinal > e.weightCount()) return error.StaleS2Formation;
        const at_: u8 = if (e.ordinals) |rows| switch (rows[ordinal - 1]) {
            .ready => |v| v,
            .held => return error.UnboundS2SelectedVariant,
        } else ordinal;
        if (at_ == 0 or at_ > e.variants.len) return error.InvalidS2OrdinaryEncounter;
        return &e.variants[at_ - 1];
    }
    fn validateWeights(e: Encounter) !void {
        const ord = e.ordinals orelse return;
        if (ord.len <= e.variants.len or ord.len > 255 or e.variants.len == 0) return error.InvalidS2OrdinaryWeights;
        var next: usize = 1;
        for (ord) |o| switch (o) {
            .ready => |i| {
                if (i != next or i > e.variants.len) return error.InvalidS2OrdinaryWeights;
                next += 1;
            },
            .held => |v| if (v.source_offset == 0) return error.InvalidS2OrdinaryWeights,
        };
        if (next != e.variants.len + 1) return error.InvalidS2OrdinaryWeights;
    }
};
pub const Area = struct {
    region: u8,
    area: u8,
    enemies: []const Enemy,
    encounters: []const Encounter,
    grounds: []const Ground = &.{},
    pub fn ground(self: Area, encounter: Encounter) ?*const Ground {
        const off = encounter.backdrop orelse return null;
        for (self.grounds) |*g| if (g.source == off) return g;
        return null;
    }
};
pub const Catalog = struct {
    pub const schema_id = "suikoden2-ordinary-formations/1";
    schema: []const u8,
    areas: []const Area,
    // Optional on older packages and unqualified releases. Missing is not an
    // empty table: selecting a normal encounter does not settle a party KO.
    ko_observers: ?KoRelations = null,
    active_programs: []const feedback.ActivePrograms = &.{},
    child_bank: ?feedback.child.Packet = null,
    continuation: ?second_pilot.Packet = null,

    pub fn validate(c: Catalog) !void {
        if (c.continuation) |*v| try v.validate();
        if (c.ko_observers) |v| try v.validate();
        if (c.child_bank) |v| try v.validate();
        if (c.active_programs.len > 83) return error.StaleS2ActorPrograms;
        for (c.active_programs, 0..) |m, i| {
            try m.validate();
            for (c.active_programs[0..i]) |old| if (old.cid == m.cid or old.lba == m.lba) return error.StaleS2ActorPrograms;
        }
        if (!std.mem.eql(u8, c.schema, schema_id) or c.areas.len > 256) return error.InvalidS2OrdinaryCatalog;
        for (c.areas, 0..) |a, i| {
            if (a.encounters.len == 0 or a.encounters.len > 255 or a.enemies.len == 0 or a.enemies.len > 1024)
                return error.InvalidS2OrdinaryCatalog;
            for (c.areas[0..i]) |p| if (p.region == a.region and p.area == a.area) return error.DuplicateS2OrdinaryArea;
            for (a.enemies, 0..) |p, n| {
                try p.validate();
                if (p.programs) |bank| try bank.checkOwner(a.region, a.area, p.source_offset, p.graphics_offset);
                for (a.enemies[0..n]) |prior| if (prior.source_offset == p.source_offset) return error.DuplicateS2EnemyProfile;
            }
            if (a.grounds.len > a.encounters.len) return error.InvalidS2Ground;
            for (a.grounds, 0..) |g, gi| {
                try g.validate();
                if (g.material) |mat| if (mat.region != a.region or mat.area != a.area) return error.StaleS2BackdropMaterial;
                for (a.grounds[0..gi]) |prior| if (prior.source == g.source) return error.InvalidS2Ground;
            }
            var seen: std.StaticBitSet(256) = .empty;
            for (a.encounters) |e| {
                if (e.backdrop != null and a.ground(e) == null) return error.InvalidS2Ground;
                if (e.source_offset == 0 or e.selector == 0 or e.selector == 0xf0 or seen.isSet(e.selector) or
                    e.variants.len == 0 or e.variants.len > 255) return error.InvalidS2OrdinaryEncounter;
                seen.set(e.selector);
                try e.validateWeights();
                for (e.variants) |v| try v.validate(a.enemies);
            }
        }
    }

    /// Ordinary launch never admits a selector with any missing weight.
    pub fn find(c: Catalog, region: u8, area: u8, selector: u8) ?Bound {
        const b = c.findDiagnostic(region, area, selector) orelse return null;
        return if (b.encounter.ordinals == null) b else null;
    }
    /// Explicit port/diagnostic callers may preserve the original lottery
    /// and stop at its selected unfinished ordinal. No rejection sampling.
    pub fn findDiagnostic(c: Catalog, region: u8, area: u8, selector: u8) ?Bound {
        for (c.areas) |*a| if (a.region == region and a.area == area) {
            for (a.encounters) |*e| if (e.selector == selector) return .{ .area = a, .encounter = e, .ko_observers = c.ko_observers, .active_programs = c.active_programs, .child_bank = c.child_bank, .continuation = c.continuation };
            return null;
        };
        return null;
    }
};

/// Compact ordering skips unoccupied physical slots; equal monsters do not
/// share an identity. This is the actor supplied by the real action queue,
/// not an invitation to generate/advance that queue.
pub const EnemyRef = struct {
    region: u8,
    area: u8,
    selector: u8,
    descriptor: u32,
    ordinal: u8,
    formation: u32,
    physical: u8,
    compact: u8,
    local_id: u8,
    profile: u32,
};
pub const ActiveEnemy = struct {
    ref: EnemyRef,
    hp: u16,
    status: u32,
    effective_luck: ?u16,
    slot_zero_uses: ?u8,
};
pub const PartyTarget = struct {
    cid: u8,
    level: ?u8 = null, // Current VARIA level, not weapon level or a default for command eligibility.
    hp: u16,
    max_hp: u16,
    defender: strike.Defender,
    pub fn validate(member: PartyTarget, ids: *std.StaticBitSet(85), positions: *std.StaticBitSet(7)) !void {
        const a = member.defender.actor;
        if (member.cid == 0 or member.cid >= 85 or ids.isSet(member.cid) or a.formation_slot == 0 or a.formation_slot > 6 or positions.isSet(a.formation_slot) or member.max_hp == 0 or member.max_hp > std.math.maxInt(i16) or member.hp > member.max_hp or (member.hp == 0) != (a.status & 0x00800000 != 0)) return error.InvalidS2TargetParty;
        ids.set(member.cid);
        positions.set(a.formation_slot);
    }
};
/// Source slot and current position are different: a surviving rear actor
/// can move forward without becoming the former front actor. Effective
/// values are required; a later buff cannot silently revert to profile stats.
pub const Opponent = struct {
    pub const Effective = struct { defense: u16, evasion: u16, speed: u16 };
    ref: EnemyRef,
    position: u8,
    hp: u16,
    status: u32,
    effective: ?Effective,
    times_targeted: u8,
};
pub const PartySlot = struct { compact: u8, cid: u8 };
/// One already-issued command slot from the real queue, NOT controller
/// admission, an initiative scheduler or a second set of combatants.
pub const ActionFrame = struct { attempt: *const anyopaque, random_owner: *const anyopaque, generation: u64, issue: u64, actor: PartySlot };
pub const AttackCommand = struct { frame: ActionFrame, command: i8, raw_target: u8, target: EnemyRef };
pub const AttackResult = struct {
    frame: ActionFrame,
    target: EnemyRef,
    draw_begin: usize,
    draw_end: usize,
    contact: strike.PlayerContact,
    /// Native target byte +2596 increments for hit, evade AND counter.
    targeted_after: u8,
    /// Non-null only when the enemy countered and hurt this command's
    /// *issuer*. A lethal return is not an enemy defeat or a victory.
    counter_hp: ?strike.PartyHpBranch = null,
    /// FST 8004121C..278 writes the enemy's original local ID and, for
    /// command 0, the compact party FRAME OWNER (not CID or physical slot).
    defeat: ?struct { local_enemy_id: u8, killer: i8 } = null,
};

pub const Measured = struct {
    issuer: EnemyRef,
    target: u8, // compact party index
    target_cid: u8,
    contact: strike.Contact,
    hp_branch: ?strike.PartyHpBranch,
};

pub const Bound = struct {
    area: *const Area,
    encounter: *const Encounter,
    ko_observers: ?KoRelations = null,

    active_programs: []const feedback.ActivePrograms = &.{},
    child_bank: ?feedback.child.Packet = null,
    continuation: ?second_pilot.Packet = null,

    pub fn actorAt(b: Bound, ordinal: u8, physical: u8) !EnemyRef {
        const v = try b.encounter.at(ordinal);
        if (physical >= v.slots.len) return error.UnknownS2PhysicalEnemy;
        const s = v.slots[physical] orelse return error.UnknownS2PhysicalEnemy;
        var compact: u8 = 0;
        for (v.slots[0..physical]) |slot| if (slot != null) {
            compact += 1;
        };
        return .{ .region = b.area.region, .area = b.area.area, .selector = b.encounter.selector, .descriptor = b.encounter.source_offset, .ordinal = ordinal, .formation = v.source_offset, .physical = physical, .compact = compact, .local_id = s.local_id, .profile = b.area.enemies[s.profile].source_offset };
    }

    /// Accepts the existing field PendingBattle.Pick (or an equivalent
    /// independently admitted encounter). A held ordinal or different
    /// descriptor/physical formation can never be rebound by slot number.
    pub fn actorForPick(b: Bound, pick: anytype, physical: u8) !EnemyRef {
        if (pick.descriptor != b.encounter.source_offset or pick.formation == null) return error.StaleS2Formation;
        const r = try b.actorAt(pick.ordinal, physical);
        if (pick.formation.? != r.formation) return error.StaleS2Formation;
        return r;
    }

    /// Resolve one already-scheduled ordinary Attack. The caller's actual
    /// pending slot is taken exactly once; unsupported state leaves that
    /// slot and the one shared cursor untouched. The returned HP/KO facts
    /// feed the round owner's writes. No HP, result, reward or field is
    /// changed here and no KO is reconstructed from an earlier zero HP.
    pub fn resolvePlayerAttack(b: Bound, pending: *?AttackCommand, frame: ActionFrame, party: []const PartyTarget, opponents: []const Opponent, draws: anytype) !AttackResult {
        const c = pending.* orelse return error.NoS2AttackCommand;
        const scheduled = frame.actor;
        if (frame.generation == 0 or frame.issue == 0 or c.frame.attempt != frame.attempt or c.frame.generation != frame.generation or c.frame.issue != frame.issue or
            c.frame.random_owner != frame.random_owner or frame.random_owner != @as(*const anyopaque, @ptrCast(draws))) return error.StaleS2ActionFrame;
        if (c.command != 0 or !std.meta.eql(c.frame.actor, scheduled) or party.len == 0 or party.len > 6 or
            scheduled.compact >= party.len or party[scheduled.compact].cid != scheduled.cid) return error.WrongS2CommandFrame;
        if (!draws.valid() or draws.bios_state == null) return error.UnboundS2NativeRandom;
        var ids: std.StaticBitSet(85) = .empty;
        var positions: std.StaticBitSet(7) = .empty;
        for (party) |m| try m.validate(&ids, &positions);
        const member = party[scheduled.compact];
        const offense = member.defender.offense orelse return error.MissingS2EffectiveStats;
        if (scheduled.cid != offense.cid or member.hp == 0) return error.StaleS2CommandActor;
        if (member.hp <= member.max_hp / 3 or member.defender.counter_state != 0) return error.UnboundS2PlayerEffects;
        const ref = c.target;
        const v = try b.encounter.at(ref.ordinal);
        if (v.setup.turn_override != 0 or opponents.len != v.setup.declared_enemies or opponents.len == 0 or opponents.len > 6) return error.UnboundS2OrdinaryEnemyState;
        if (ref.compact >= opponents.len or c.raw_target != party.len + ref.compact or !std.meta.eql(ref, opponents[ref.compact].ref)) return error.UnboundS2CommandTarget;
        var live: [6]strike.Foe = undefined;
        positions = .empty;
        for (opponents, live[0..opponents.len], 0..) |m, *foe, i| {
            if (m.ref.ordinal != ref.ordinal or m.ref.compact != i or !std.meta.eql(m.ref, try b.actorAt(ref.ordinal, m.ref.physical)))
                return error.StaleS2EnemyActor;
            if (m.position == 0 or m.position > 6 or positions.isSet(m.position)) return error.UnboundS2CommandTarget;
            positions.set(m.position);
            const e = b.area.enemies[v.slots[m.ref.physical].?.profile];
            if (m.hp > e.max_hp or e.max_hp > std.math.maxInt(i16) or
                (m.status != 0 and m.status != 0x200 and m.status != 0x00800000) or (m.hp == 0) != (m.status == 0x00800000)) return error.UnboundS2OrdinaryEnemyState;
            const effective = m.effective orelse return error.MissingS2EffectiveStats;
            if (effective.defense != e.stats[2] or effective.evasion != e.stats[4] or effective.speed != e.stats[5]) return error.UnboundS2OrdinaryEnemyState;
            foe.* = .{ .hp = m.hp, .status = m.status, .attack = e.stats[0], .defense = effective.defense, .evasion = effective.evasion, .speed = effective.speed, .flags = e.combat_flags, .neutral_resistance = e.neutral_resistance, .standard_attack_resistance = e.standard_attack_resistance };
        }
        // SLUS 800BB01C..44 can override reach for this physical variant;
        // FST 80037F38 otherwise limits class 1 to current front positions.
        if (v.flags & 0x02000000 == 0 and opponents[ref.compact].position > 3) return error.UnboundS2CommandReach;
        var next = draws.*;
        const contact = try strike.chosenPlayerAttack(member.defender, ref.compact, live[0..opponents.len], &next);
        var out = AttackResult{ .frame = frame, .target = ref, .draw_begin = draws.cursor, .draw_end = next.cursor, .contact = contact, .targeted_after = opponents[ref.compact].times_targeted +% 1 };
        switch (contact) {
            .hit => |h| if (h.remaining_hp == 0) {
                out.defeat = .{ .local_enemy_id = ref.local_id, .killer = @intCast(scheduled.compact) };
            },
            .enemy_counter => |d| out.counter_hp = try strike.partyHpBranch(.{ .hit = .{ .damage = d, .critical = false } }, member.hp, member.max_hp, member.defender.actor),
            .evaded => {},
        }
        draws.* = next;
        pending.* = null;
        return out;
    }

    /// Numerical subtransaction for *one scheduled, unmodified* enemy.
    /// The real frame owner supplies its live move-use byte, current humans and
    /// one borrowed BIOS stream. All operands must refer to the same original
    /// variant. A hold spends nothing. Successful measurement advances only
    /// the borrowed numerical cursor/target counters, never HP, KO, or rewards;
    /// a round owner can enclose these in its own atomic action transaction.
    pub fn measureEnemyAction(b: Bound, active: ActiveEnemy, party: []const PartyTarget, targets: *strike.target.Round, draws: anytype) !Measured {
        return (try b.measureEnemy(active, party, targets, draws, false)) orelse return error.UnboundS2NoTargetRetry;
    }

    /// FST 3C084/SEC 3B83C: reroll the live move on each failed command,
    /// then try slot zero directly. Null is a real consumed enemy turn
    /// without a contact node, never an unsupported profile or status.
    pub fn measureEnemyWithRetry(b: Bound, active: ActiveEnemy, party: []const PartyTarget, targets: *strike.target.Round, draws: anytype) !?Measured {
        return b.measureEnemy(active, party, targets, draws, true);
    }

    fn measureEnemy(b: Bound, active: ActiveEnemy, party: []const PartyTarget, targets: *strike.target.Round, draws: anytype, retry: bool) !?Measured {
        const ref = active.ref;
        if (!std.meta.eql(try b.actorAt(ref.ordinal, ref.physical), ref)) return error.StaleS2EnemyActor;
        const v = try b.encounter.at(ref.ordinal);
        const p = b.area.enemies[v.slots[ref.physical].?.profile];
        if (v.setup.turn_override != 0 or active.hp == 0 or active.hp > p.max_hp or active.status != 0 or active.effective_luck != p.stats[6]) return error.UnboundS2OrdinaryEnemyState;
        if (!draws.valid() or draws.bios_state == null) return error.UnboundS2NativeRandom;
        if (party.len == 0 or party.len > 6) return error.InvalidS2TargetParty;
        var ids: std.StaticBitSet(85) = .empty;
        var positions: std.StaticBitSet(7) = .empty;
        var actors: [6]strike.target.Actor = undefined;
        for (party, actors[0..party.len]) |member, *out| {
            try member.validate(&ids, &positions);
            out.* = member.defender.actor;
        }
        var proposed = draws.*;
        var counts = targets.*;
        const policy: strike.target.Policy = .{ .selector = 0, .rate = 100 };
        const flags = 0x0121; // Basic.fromProfile already bound this exact native row.
        const first = try p.basic.select(active.slot_zero_uses, &proposed);
        var chosen = try counts.choose(policy, flags, actors[0..party.len], &proposed);
        if (chosen == null and retry) {
            // SEC 3B898..3B8A0 / FST 3C0E0..3C0E8: ten weighted
            // attempts total, each using the same current actor and bagless
            // numerical state. A failed target never reduces the use byte.
            for (1..10) |_| {
                _ = try p.basic.select(active.slot_zero_uses, &proposed);
                chosen = try counts.choose(policy, flags, actors[0..party.len], &proposed);
                if (chosen != null) break;
            }
            // 3B8AC/3B8C0 (FST 3C0F4/3C108) recheck slot zero's
            // admissibility and uses. In this singleton lane the unchanged
            // row already passed those checks; dispatch without a new roll.
            if (chosen == null) chosen = try counts.choose(policy, flags, actors[0..party.len], &proposed);
        }
        const i = chosen orelse {
            if (retry) draws.* = proposed;
            return null;
        };
        const m = party[i];
        const hit = try strike.resolve(first, active.effective_luck, m.defender, &proposed);
        const hp = if (hit == .hit) try strike.partyHpBranch(hit, m.hp, m.max_hp, m.defender.actor) else null;
        draws.* = proposed;
        targets.* = counts;
        return Measured{ .issuer = ref, .target = i, .target_cid = m.cid, .contact = hit, .hp_branch = hp };
    }
};
