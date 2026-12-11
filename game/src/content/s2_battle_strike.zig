//! S2 ordinary enemy physical action. The numerical contact/HP branch is
//! separate from the real queue, actor playback, KO effects and settlement.
const std = @import("std");
pub const target = @import("s2_battle_target.zig");
const Actor = target.Actor;
pub const stats = @import("s2_ordinary_stats.zig");

pub const Basic = struct {
    power: u16,
    accuracy: u16,

    /// Ordinary command selection, not just row inspection. FST 8003A69C
    /// sets an unlimited move's live use byte to 0x80; 8003A798 filters
    /// by that actor's remaining uses. Even the sole 100%-weight candidate
    /// consumes one shared draw at 8003AAF0. Slot 0 cannot exhaust its
    /// use byte (8003A778). No-target retries and custom actions are not
    /// part of this successful, single-eligible-move path.
    pub fn selectSingleton(profile: anytype, live_slot_uses: ?u8, draws: anytype) !Basic {
        return (try fromProfile(profile)).select(live_slot_uses, draws);
    }

    /// The compiled ordinary bank has already passed fromProfile. Do not
    /// reconstruct an AI record (or erase the single candidate's draw).
    pub fn select(move: Basic, live_slot_uses: ?u8, draws: anytype) !Basic {
        if ((live_slot_uses orelse return error.UnboundS2MoveUses) != 0x80)
            return error.UnboundS2MoveUses;
        _ = try draws.next();
        return move;
    }

    /// Only the ordinary unhooked, neutral, counterable move in slot 0.
    /// An omitted status byte or different flags must never promote a move.
    pub fn fromProfile(profile: anytype) !Basic {
        if (profile.ai_override != null or profile.targeting.selector != 0 or profile.targeting.rate != 100)
            return error.UnboundS2PhysicalProfile;
        const m = profile.moves[0] orelse return error.UnboundS2PhysicalProfile;
        for (profile.moves[1..]) |other| if (other != null) return error.UnboundS2PhysicalProfile;
        if (m.operation != 1 or m.weight != 100 or m.use_limit != 0 or m.effect_flags != 0x10 or
            m.target_flags != 0x0121 or m.status_effect != 0 or m.status_chance != 0 or
            m.selection_hook != null or m.action_script != null) return error.UnboundS2PhysicalProfile;
        return .{ .power = m.power, .accuracy = m.accuracy };
    }
};

/// FST 80040920..80040A28 builds these effective words before the strike.
/// Null is not zero: the party's equipment/status-adjusted source values
/// are required and are not interchangeable with the generic character stats.
pub const Defender = struct {
    actor: Actor,
    defense: ?u16, // native combat actor +52
    evasion: ?u16, // native combat actor +56
    weapon_class: ?u2, // SLUS 800747BC; class 2 cannot counter
    counter_state: i8, // source round structure +2

    /// Present only for a current actor bound to its actual weapon.
    offense: ?Offense = null,
    /// Supplied only by the matching, source-armed current actor. PRE-buff
    /// words: never derive the next selection's input from its last output.
    basis: ?struct { cid: u8, words: stats.Words, worn: [6]u8 } = null,
    pub const Offense = struct { cid: u8, attack: u16, speed: u16, luck: u16, weapon_rune: u8 };

    /// Normalize a *current*, unsocketed human, not a copied BOOT default.
    /// The caller supplies original CID-specific weapon class and the current
    /// armor catalog/round byte. Defend changes the hit formula, not DEF.
    pub fn fromCurrent(actor: Actor, base: [7]u8, armor: []const stats.Armor, weapon_class: ?u2, weapon_rune: ?u8, counter: ?i8) !Defender {
        return fromAdjusted(actor, try stats.Adjusted.equipped(base, actor, armor), weapon_class, weapon_rune, counter);
    }

    pub fn armed(cid: u8, actor: Actor, base: [7]u8, armor: []const stats.Armor, weapon: stats.Weapon, level: u8, weapon_rune: ?u8, counter: ?i8) !Defender {
        const power = try weapon.at(cid, level);
        // Riou/Jowy attack or guard; Nanami's checked neutral current loadout
        // may guard/receive a KO reaction, not issue an unverified Attack.
        if (cid != 1 and cid != 80 and cid != 18) return error.UnboundS2CommandActor;
        const s = try stats.Adjusted.equipped(base, actor, armor);
        var out = try fromAdjusted(actor, s, weapon.class, weapon_rune, counter);
        const words = try s.combatWords(power);
        out.basis = .{ .cid = cid, .words = words, .worn = wornIds(actor) };
        out.offense = .{ .cid = cid, .attack = words[0], .speed = words[5], .luck = words[6], .weapon_rune = weapon_rune.? };
        return out;
    }

    // Provenance of the six armor contributions to +20. No item quantity
    // or second inventory: a reused projection from another loadout is stale.
    fn wornIds(a: Actor) [6]u8 {
        var ids = a.armor ++ [3]u8{ 0, 0, 0 };
        for (a.accessories, ids[3..]) |h, *id| if (h.item_type & 0x70 == 0x10) {
            id.* = h.item;
        };
        return ids;
    }

    /// FST 409C0..40DC8. Re-read the armed current actor basis for EVERY
    /// selection. Only normal first-round humans/gear, guard, low HP, KO and
    /// Fury are admitted here. Opaque statuses/round flags are not neutral.
    pub fn refresh(d: *Defender, cid: u8, flags: u16, side_defense_turns: i8) !stats.Words {
        const src = d.basis orelse return error.UnboundS2PostObserverStats;
        const o = if (d.offense) |*v| v else return error.UnboundS2PostObserverStats;
        if (cid != src.cid or cid != o.cid or !std.meta.eql(wornIds(d.actor), src.worn)) return error.StaleS2CommandActor;
        if ((cid != 1 and cid != 18 and cid != 80) or d.weapon_class != 1 or o.weapon_rune != 0 or
            !std.mem.allEqual(u8, &d.actor.runes, 0) or d.actor.status & ~@as(u32, 0x09820000) != 0 or
            flags & ~@as(u16, 0x40) != 0) return error.UnboundS2RoundModifiers;
        var words = src.words;
        // Original equipped getters clamp at 999; this also bounds all
        // intermediates below the final FST per-stat clamp of 10000.
        for (words) |n| if (n > 999) return error.UnboundS2RoundModifiers;
        if (side_defense_turns > 0) { // +2587, not the personal Guard command
            words[2] = @intCast(@as(u32, words[2]) * 130 / 100);
            words[3] = @intCast(@as(u32, words[3]) * 130 / 100);
        }
        if (d.actor.status & 0x20000 != 0) words[0] = words[0] * 3 / 2;
        o.attack = words[0];
        o.speed = words[5];
        o.luck = words[6];
        d.defense = words[2];
        d.evasion = words[4];
        return words;
    }

    fn fromAdjusted(actor: Actor, s: stats.Adjusted, weapon_class: ?u2, weapon_rune: ?u8, counter: ?i8) !Defender {
        if (actor.status & ~@as(u32, 0x08000000) != 0 or !std.mem.allEqual(u8, &actor.runes, 0) or
            (weapon_rune orelse return error.MissingS2WeaponRune) != 0) return error.UnboundS2DefenderEffects;
        const class = weapon_class orelse return error.MissingS2WeaponClass;
        const effective = try s.defenseEvasion();
        return .{ .actor = actor, .defense = effective.defense, .evasion = effective.evasion, .weapon_class = class, .counter_state = counter orelse return error.MissingS2CounterState };
    }
};

pub const Contact = union(enum) {
    miss,
    /// Native outcome 3 is a second attack, not a harmless dodge.
    counter_required,
    /// Neutral damage before the HP/status/revival/round-result writer.
    hit: struct { damage: u16, critical: bool },
};

fn roll(draws: anytype, n: u16) !u16 {
    return @intCast(@as(u32, try draws.next()) * n >> 15);
}

/// Stop short of applying HP. The caller must handle counter/after-effects
/// separately. Unsupported cover or missing inputs do not consume RNG.
pub fn resolve(move: Basic, attacker_luck: ?u16, d: Defender, draws: anytype) !Contact {
    var pending = draws.*;
    const result = try measure(move, attacker_luck, d, &pending);
    draws.* = pending;
    return result;
}

fn measure(move: Basic, attacker_luck: ?u16, d: Defender, draws: anytype) !Contact {
    const a = d.actor;
    if (a.status & 0x04a00000 != 0) return error.IneligibleS2PhysicalTarget;
    const guarding = a.status & 0x08000000 != 0;
    // FST 800394E8. Forced-hit status takes priority over the transient auto-miss.
    const hit = if (a.status & 0x2000 != 0) true else if (d.counter_state > 0) false else blk: {
        const evasion = d.evasion orelse return error.MissingS2EffectiveStats;
        const base: i32 = if (guarding) 60 else 80;
        const chance = std.math.clamp(base + move.accuracy - evasion, 20, 100);
        break :blk try roll(draws, 100) < chance;
    };
    if (!hit) {
        // FST 800396C0. Non-class-2 draws even at 0% or 100%.
        const class = d.weapon_class orelse return error.MissingS2WeaponClass;
        if (class == 2) return .miss;
        const chance: u32 = if (d.counter_state > 0) 100 else blk: {
            const evasion = d.evasion orelse return error.MissingS2EffectiveStats;
            var n: u32 = evasion -| move.accuracy;
            if (a.hasRune(67)) n = n * 3 / 2;
            if (guarding) n = n * 3 / 2;
            if (a.hasArmor(41)) n = n * 3 / 2;
            break :blk if (a.status & 0x200 != 0) 0 else @min(n, 80);
        };
        return if (try roll(draws, 100) < chance) .counter_required else .miss;
    }
    // FST 8003B224..8003B304: armor still rolls after a rune evasion.
    const rune_evades = a.hasRune(74) and try roll(draws, 100) < 30;
    const armor_evades = a.hasArmor(33) and try roll(draws, 100) < 50;
    if (rune_evades or armor_evades) return .miss;
    if (a.hasRune(71) or a.status & 0x01000000 != 0) return error.UnboundS2Cover;
    // FST 800398C8. Power is the move's, not the attacking actor's ATK.
    const defense = d.defense orelse return error.MissingS2EffectiveStats;
    const luck = attacker_luck orelse return error.MissingS2EffectiveStats;
    // Source arithmetic narrows at each damage stage; hold out-of-domain
    // operands instead of silently interpreting signed overflows as healing.
    var amount = try varied(move.power, defense, draws);
    if (a.hasRune(82)) amount = amount * 3 / 2;
    if (amount > std.math.maxInt(i16)) return error.S2PhysicalRange;
    if (guarding) amount /= 2;
    // FST 80039614 is called *after* damage variation (8003B430..8003B44C).
    const crit_rate = std.math.clamp((@as(u32, move.accuracy) + luck / 2) / 16, 3, 25);
    const critical = try roll(draws, 100) < crit_rate;
    if (critical) amount *= 2;
    if (amount > std.math.maxInt(i16)) return error.S2PhysicalRange;
    // FST 800414E4: a protected target takes zero, after the contact draws.
    if (a.status & 0x80 != 0) amount = 0;
    return .{ .hit = .{ .damage = @intCast(amount), .critical = critical } };
}

/// Both enemy physical and party counter routines use these same two
/// variance ranges (FST 800399F4 and 8003C7DC).
fn varied(attack: u16, defense: u16, draws: anytype) !u32 {
    const diff: i32 = @as(i32, attack) - defense;
    if (diff < std.math.minInt(i16) or diff > std.math.maxInt(i16)) return error.S2PhysicalRange;
    const base: u32 = @intCast(@max(diff, 0));
    const n = base + 1 + try roll(draws, if (base < 6) 3 else 9);
    if (n > std.math.maxInt(i16)) return error.S2PhysicalRange;
    return n;
}

/// The HP writer's branch, not permission to skip its later status/meter
/// effects. A surviving party member still runs FST 8004CF9C (even on zero
/// damage). Lethal branches set HP to zero; held revival does not restore HP
/// at this point. No shared inventory or S1 KO handler is called here.
pub const PartyHpBranch = union(enum) {
    surviving: struct { hp: u16, low_hp: bool },
    knockout, // status 25 replaces old status, round flags gain 0x40
    held_revival: struct { slot: u2, remaining: u4 }, // status 25, then 27
};

pub fn partyHpBranch(contact: Contact, current_hp: u16, max_hp: u16, actor: Actor) !PartyHpBranch {
    if (current_hp == 0 or current_hp > max_hp or max_hp > std.math.maxInt(i16)) return error.InvalidS2PhysicalHp;
    const damage = switch (contact) {
        .hit => |h| h.damage,
        else => return error.NotS2Hit,
    };
    if (damage > std.math.maxInt(i16)) return error.S2PhysicalRange;
    if (damage < current_hp) {
        const hp = current_hp - damage;
        return .{ .surviving = .{ .hp = hp, .low_hp = hp <= max_hp / 3 } };
    }
    // FST 800410D8 scans all three slots and keeps the LAST matching pair.
    // SLUS 800715E8 consumes one charge; if it was the last, clears the slot.
    var found: ?u2 = null;
    for (actor.accessories, 0..) |g, k| if (g.item == 30 and g.item_type & 0xf0 == 0) {
        found = @intCast(k);
    };
    const slot = found orelse return .knockout;
    const qty: u4 = @truncate(actor.accessories[slot].item_type);
    if (qty == 0) return error.InvalidS2HeldRevivalQuantity;
    return .{ .held_revival = .{ .slot = slot, .remaining = qty - 1 } };
}

/// Read-only combat inputs for a currently unmodified enemy; a staggered
/// target can be attacked but cannot counter. The caller binds all live
/// rows (also the chain candidate), not just the one under the cursor.
pub const Foe = struct {
    hp: u16,
    status: u32,
    attack: u16,
    defense: u16,
    evasion: u16,
    speed: u16,
    flags: u16,
    neutral_resistance: u8,
    standard_attack_resistance: u8,
};
pub const PlayerContact = union(enum) {
    evaded,
    enemy_counter: u16,
    hit: struct { damage: u16, critical: bool, remaining_hp: u16, status_after: u32, set_stagger_turns: ?u8 },
};

/// FST 8003D57C: original command 0 against an already selected, reachable
/// compact opponent. The caller owns the command slot and HP/status writers.
pub fn chosenPlayerAttack(p: Defender, target_index: usize, foes: []const Foe, draws: anytype) !PlayerContact {
    if (foes.len == 0 or foes.len > 6 or target_index >= foes.len) return error.RequiresS2Retarget;
    const o = p.offense orelse return error.MissingS2EffectiveStats;
    if ((o.cid != 1 and o.cid != 80) or p.actor.status != 0 or p.weapon_class != 1 or o.weapon_rune != 0 or !std.mem.allEqual(u8, &p.actor.runes, 0))
        return error.UnboundS2PlayerEffects;
    const evasion = p.evasion orelse return error.MissingS2EffectiveStats;
    const defense = p.defense orelse return error.MissingS2EffectiveStats;
    const f = foes[target_index];
    if (f.hp == 0 or f.status & 0x04a00000 != 0) return error.RequiresS2Retarget;
    if (f.flags != 0x30 or f.neutral_resistance != 0 or f.standard_attack_resistance != 0 or f.status & ~@as(u32, 0x200) != 0)
        return error.UnboundS2EnemyIntake;
    var chance: i32 = 80 + @as(i32, evasion) - f.evasion;
    if (p.actor.hasArmor(24)) chance += 10;
    for (p.actor.armor) |id| if (id == 77) {
        chance += 15;
    };
    for (p.actor.accessories) |gear| if (gear.item == 77 and gear.item_type & 0x70 == 0x10) {
        chance += 15;
    };

    var stream = draws.*;
    const hit = try roll(&stream, 100) < std.math.clamp(chance, 35, 99);
    if (!hit) {
        // 8003C448 checks class/flags/status without a draw. The response
        // 80039B4C uses the enemy's BASE physical attack, not its move power.
        const outcome: PlayerContact = if (f.status & 0x200 != 0) .evaded else .{ .enemy_counter = @intCast(try varied(f.attack, defense, &stream)) };
        draws.* = stream;
        return outcome;
    }
    // 80041D74 scans from the selected opponent, wrapping once. 8003C628
    // considers only the first other eligible row for this first-chain test.
    for (1..foes.len) |step| {
        const next = foes[(target_index + step) % foes.len];
        if (next.status & 0x04a00000 != 0) continue;
        if (next.hp == 0) return error.InconsistentS2PhysicalTarget;
        if (next.flags & 0x180 == 0 and @divTrunc(@as(i32, o.speed) - next.speed, 4) >= 3)
            return error.UnboundS2PlayerChain;
        break;
    }
    // 8003CABC: variation BEFORE the critical check. A player's critical
    // triples damage; a surviving normal enemy gets status 7 and timer 1.
    var damage = try varied(o.attack, f.defense, &stream);
    const critical = try roll(&stream, 100) < std.math.clamp((@as(u32, evasion) + o.luck / 2) / 16, 3, 25);
    if (critical) damage *= 3;
    if (damage > std.math.maxInt(i16)) return error.S2PhysicalRange;
    const d: u16 = @intCast(damage);
    const remaining = f.hp -| d;
    draws.* = stream;
    return .{ .hit = .{ .damage = d, .critical = critical, .remaining_hp = remaining, .status_after = if (remaining == 0) 0x00800000 else if (critical) f.status | 0x200 else f.status, .set_stagger_turns = if (critical and remaining != 0) 1 else null } };
}

const Tape = struct {
    values: []const u15,
    pos: usize = 0,
    pub fn next(t: *@This()) !u15 {
        if (t.pos == t.values.len) return error.NoDraw;
        defer t.pos += 1;
        return t.values[t.pos];
    }
};

fn defender() Defender {
    return .{ .actor = .{ .formation_slot = 1, .status = 0, .runes = @splat(0), .armor = @splat(0), .accessories = @splat(.{ .item = 0, .item_type = 0 }) }, .defense = 10, .evasion = 18, .weapon_class = 1, .counter_state = 0 };
}

test "physical damage uses move power, native base 5/6 variance split, then critical roll" {
    const m = Basic{ .power = 15, .accuracy = 18 };
    var d = defender();
    var t = Tape{ .values = &.{ 26214, 32767, 984 } }; // 79<80; +3; 3 !< 3
    try std.testing.expectEqualDeep(Contact{ .hit = .{ .damage = 8, .critical = false } }, try resolve(m, 18, d, &t));
    try std.testing.expectEqual(@as(usize, 3), t.pos);
    d.defense = 9;
    t = .{ .values = &.{ 0, 32767, 983 } }; // +9 before 2% critical
    try std.testing.expectEqualDeep(Contact{ .hit = .{ .damage = 30, .critical = true } }, try resolve(m, 18, d, &t));
    try std.testing.expectEqual(@as(usize, 3), t.pos);
    d.actor.status = 0x08000000;
    d.actor.runes[0] = 82;
    d.defense = 200; // floors physical base to zero before variance
    t = .{ .values = &.{ 0, 32767, 0 } };
    // (3 * 3/2 = 4; guard = 2) then double; no minimum-1 post-guard rule.
    try std.testing.expectEqualDeep(Contact{ .hit = .{ .damage = 4, .critical = true } }, try resolve(m, 18, d, &t));
    d.actor.status |= 0x80;
    t = .{ .values = &.{ 0, 32767, 0 } };
    try std.testing.expectEqualDeep(Contact{ .hit = .{ .damage = 0, .critical = true } }, try resolve(m, 18, d, &t));
    try std.testing.expectEqual(@as(usize, 3), t.pos);
}

test "miss is distinct from a counter; native class, zero rate and transient draws" {
    const m = Basic{ .power = 15, .accuracy = 18 };
    var d = defender();
    var t = Tape{ .values = &.{ 26215, 0 } }; // 80 !< 80; zero counter still rolls
    try std.testing.expectEqual(Contact.miss, try resolve(m, null, d, &t));
    try std.testing.expectEqual(@as(usize, 2), t.pos);
    d.weapon_class = 2;
    t = .{ .values = &.{32767} };
    try std.testing.expectEqual(Contact.miss, try resolve(m, null, d, &t));
    try std.testing.expectEqual(@as(usize, 1), t.pos);
    d.weapon_class = null;
    t = .{ .values = &.{32767} };
    try std.testing.expectError(error.MissingS2WeaponClass, resolve(m, null, d, &t));
    try std.testing.expectEqual(@as(usize, 0), t.pos);
    d.weapon_class = 1;
    d.evasion = 23;
    d.actor.runes[0] = 67;
    d.actor.status = 0x08000000;
    d.actor.accessories[2] = .{ .item = 41, .item_type = 0x90 };
    // 5 -> 7 -> 10 -> 15 (three distinct truncations). Counter does not yet
    // deal damage: it needs the party actor's native attack and gear.
    t = .{ .values = &.{ 32767, 4915 } }; // 14 < 15
    try std.testing.expectEqual(Contact.counter_required, try resolve(m, null, d, &t));
    t = .{ .values = &.{ 32767, 4916 } }; // 15 !< 15
    try std.testing.expectEqual(Contact.miss, try resolve(m, null, d, &t));
    d.actor.status |= 0x200;
    t = .{ .values = &.{ 32767, 0 } };
    try std.testing.expectEqual(Contact.miss, try resolve(m, null, d, &t));
    d.counter_state = 1;
    d.evasion = null;
    t = .{ .values = &.{32767} }; // auto-miss, 100% counter *still* draws
    try std.testing.expectEqual(Contact.counter_required, try resolve(m, null, d, &t));
    try std.testing.expectEqual(@as(usize, 1), t.pos);
    d.actor.status = 0x2000;
    t = .{ .values = &.{ 0, 32767 } }; // forced contact outranks auto-miss
    try std.testing.expectEqualDeep(Contact{ .hit = .{ .damage = 6, .critical = false } }, try resolve(m, 18, d, &t));
    try std.testing.expectEqual(@as(usize, 2), t.pos);
}

test "rune and armor evasion both roll; cover and missing native inputs fail without side effects" {
    const m = Basic{ .power = 28, .accuracy = 5 };
    var d = defender();
    d.actor.runes[2] = 74;
    d.actor.armor[0] = 33;
    var t = Tape{ .values = &.{ 0, 0, 32767 } };
    try std.testing.expectEqual(Contact.miss, try resolve(m, null, d, &t));
    try std.testing.expectEqual(@as(usize, 3), t.pos);
    t = .{ .values = &.{ 0, 32767, 16383 } };
    try std.testing.expectEqual(Contact.miss, try resolve(m, null, d, &t));
    d.actor.runes[2] = 74 | 0x80;
    d.actor.armor[0] = 0;
    d.actor.status = 0x01000000;
    t = .{ .values = &.{0} };
    try std.testing.expectError(error.UnboundS2Cover, resolve(m, 16, d, &t));
    try std.testing.expectEqual(@as(usize, 0), t.pos);
    d.actor.status = 0;
    d.actor.runes[1] = 71;
    try std.testing.expectError(error.UnboundS2Cover, resolve(m, 16, d, &t));
    d.actor.runes[1] = 0;
    d.defense = null;
    try std.testing.expectError(error.MissingS2EffectiveStats, resolve(m, 16, d, &t));
    d.defense = 0;
    try std.testing.expectError(error.MissingS2EffectiveStats, resolve(m, null, d, &t));
    d.actor.status = 0x04000000;
    try std.testing.expectError(error.IneligibleS2PhysicalTarget, resolve(m, null, d, &t));
    try std.testing.expectEqual(@as(usize, 0), t.pos);
    d.actor.status = 0;
    t = .{ .values = &.{ 0, 0 } };
    try std.testing.expectError(error.NoDraw, resolve(m, 16, d, &t));
    try std.testing.expectEqual(@as(usize, 0), t.pos);
}

test "HP branches preserve the one-third threshold, lethal equality and last eligible held Jizo" {
    var a = defender().actor;
    var contact = Contact{ .hit = .{ .damage = 15, .critical = false } };
    try std.testing.expectEqualDeep(PartyHpBranch{ .surviving = .{ .hp = 9, .low_hp = false } }, try partyHpBranch(contact, 24, 24, a));
    contact.hit.damage = 16;
    try std.testing.expectEqualDeep(PartyHpBranch{ .surviving = .{ .hp = 8, .low_hp = true } }, try partyHpBranch(contact, 24, 24, a));
    contact.hit.damage = 24;
    try std.testing.expectEqual(PartyHpBranch.knockout, try partyHpBranch(contact, 24, 24, a));
    a.accessories = .{ .{ .item = 30, .item_type = 1 }, .{ .item = 30, .item_type = 3 }, .{ .item = 30, .item_type = 0x12 } };
    try std.testing.expectEqualDeep(PartyHpBranch{ .held_revival = .{ .slot = 1, .remaining = 2 } }, try partyHpBranch(contact, 24, 24, a));
    a.accessories[2].item_type = 1;
    try std.testing.expectEqualDeep(PartyHpBranch{ .held_revival = .{ .slot = 2, .remaining = 0 } }, try partyHpBranch(contact, 24, 24, a));
    a.accessories[2].item_type = 0;
    try std.testing.expectError(error.InvalidS2HeldRevivalQuantity, partyHpBranch(contact, 24, 24, a));
    try std.testing.expectError(error.NotS2Hit, partyHpBranch(.counter_required, 24, 24, a));
}

test "a single neutral ordinary move is not inferred from missing slots or custom metadata" {
    const Row = struct {
        operation: u8 = 1,
        weight: u8 = 100,
        use_limit: u8 = 0,
        power: u16 = 21,
        accuracy: u16 = 5,
        effect_flags: u16 = 0x10,
        target_flags: u16 = 0x121,
        status_effect: u8 = 0,
        status_chance: u8 = 0,
        selection_hook: ?u32 = null,
        action_script: ?u32 = null,
    };
    const row = Row{};
    const Profile = struct { ai_override: ?u32 = null, targeting: target.Policy = .{ .selector = 0, .rate = 100 }, moves: [4]?Row = @splat(null) };
    var p: Profile = .{};
    try std.testing.expectError(error.UnboundS2PhysicalProfile, Basic.fromProfile(p));
    p.moves[0] = row;
    try std.testing.expectEqual(Basic{ .power = 21, .accuracy = 5 }, try Basic.fromProfile(p));
    var tape: Tape = .{ .values = &.{ 0, 32767 } };
    for ([_]?u8{ null, 0, 1, 127 }) |n|
        try std.testing.expectError(error.UnboundS2MoveUses, Basic.selectSingleton(p, n, &tape));
    try std.testing.expectEqual(@as(usize, 0), tape.pos);
    for (0..2) |_| try std.testing.expectEqual(try Basic.fromProfile(p), try Basic.selectSingleton(p, 0x80, &tape));
    try std.testing.expectEqual(@as(usize, 2), tape.pos);
    try std.testing.expectError(error.NoDraw, Basic.selectSingleton(p, 0x80, &tape));
    p.moves[0].?.status_effect = 2;
    try std.testing.expectError(error.UnboundS2PhysicalProfile, Basic.fromProfile(p));
    p.moves[0] = row;
    p.moves[0].?.action_script = 4;
    try std.testing.expectError(error.UnboundS2PhysicalProfile, Basic.fromProfile(p));
    p.moves[0] = row;
    p.moves[3] = row;
    try std.testing.expectError(error.UnboundS2PhysicalProfile, Basic.fromProfile(p));
    p.moves[3] = null;
    p.ai_override = 4;
    try std.testing.expectError(error.UnboundS2PhysicalProfile, Basic.fromProfile(p));
}

test "armed projection uses that actor's current weapon level, not the other character or a cold attack" {
    var a = defender().actor;
    var w = stats.Weapon{ .cid = 1, .class = 1, .power = @splat(5) };
    w.power[1] = 14;
    const arm = [_]stats.Armor{ @splat(0), .{ 2, -3, 0, 2, 0, 4, 0, 0 } };
    a.armor[0] = 1;
    const base = [7]u8{ 10, 9, 8, 90, 14, 13, 11 };
    const one = try Defender.armed(1, a, base, &arm, w, 1, 0, 0);
    const two = try Defender.armed(1, a, base, &arm, w, 2, 0, 0);
    try std.testing.expectEqual(@as(u16, 12), one.offense.?.attack);
    try std.testing.expectEqual(@as(u16, 21), two.offense.?.attack);
    try std.testing.expectEqual(@as(?u16, 12), two.defense);
    try std.testing.expectEqual(@as(?u16, 18), two.evasion);
    try std.testing.expectError(error.StaleS2CommandActor, Defender.armed(80, a, base, &arm, w, 1, 0, 0));
    try std.testing.expectError(error.UnboundS2CommandWeapon, Defender.armed(1, a, base, &arm, w, 0, 0, 0));
    try std.testing.expectError(error.UnboundS2DefenderEffects, Defender.armed(1, a, base, &arm, w, 1, 94, 0));
    try std.testing.expectError(error.MissingS2StartingArmor, Defender.armed(1, a, base, arm[0..1], w, 1, 0, 0));
}

test "effective refresh starts at current equipped words, never the previous Fury or side-defense output" {
    var a = defender().actor;
    a.armor[0] = 1;
    const arm = [_]stats.Armor{ @splat(0), .{ 2, -3, 0, 2, 0, 4, 0, 0 } };
    var w = stats.Weapon{ .cid = 18, .class = 1, .power = @splat(5) };
    w.power[1] = 14;
    const current: [7]u8 = .{ 10, 9, 8, 19, 14, 13, 11 };
    var d = try Defender.armed(18, a, current, &arm, w, 2, 0, 0);
    try std.testing.expectEqual(stats.Words{ 21, 9, 12, 19, 18, 13, 11 }, d.basis.?.words);
    d.actor.status = 0x08020000;
    for (0..2) |_| try std.testing.expectEqual(stats.Words{ 31, 9, 15, 24, 18, 13, 11 }, try d.refresh(18, 0, 1));
    var changed = try Defender.armed(18, a, current, &arm, w, 1, 0, 0);
    changed.actor.status = 0x08020000;
    try std.testing.expectEqual(stats.Words{ 18, 9, 12, 19, 18, 13, 11 }, try changed.refresh(18, 0, 0)); // 12 * 1.5, not 21
    d.actor.status = 0x08000000;
    try std.testing.expectEqual(d.basis.?.words, try d.refresh(18, 0, 0));
    const initial = d;
    try std.testing.expectError(error.StaleS2CommandActor, d.refresh(80, 0, 0));
    try std.testing.expectError(error.UnboundS2RoundModifiers, d.refresh(18, 0x400, 0));
    try std.testing.expectEqualDeep(initial, d);
    d.actor.armor[0] = 0;
    try std.testing.expectError(error.StaleS2CommandActor, d.refresh(18, 0, 0));
}
