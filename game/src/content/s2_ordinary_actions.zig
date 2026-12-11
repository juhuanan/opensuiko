//! Numerical owner for one prepared, ordinary S2 round. The original chooses
//! the next actor again after EACH action, writes working HP/status, then
//! queues the effect. Playback must not deal the damage again. No controller,
//! display, campaign HP, result, experience, drops, or save is advanced here.
const std = @import("std");
const form = @import("s2_ordinary_formations.zig");
pub const order = @import("s2_battle_order.zig");
const strike = form.strike;
const knocked_out = 0x00800000;

pub const Choice = union(enum) { attack: form.EnemyRef, defend };
/// The already confirmed ordinary command and current armed actor. Rates come
/// from the original actor's temperament and FST table, NOT their HP or level.
pub const Input = struct {
    member: form.PartyTarget,
    chosen: Choice,
    round_flags: u16,
    rates: ?struct { cid: u8, base: u8, scale: u8 },
};

/// The clean release does not yet bind every held/armor passive. Admit
/// independently checked neutral equipment (including empty/unequipped
/// slots); never treat any other item as having only its stat adjustment.
fn plainEquipment(a: strike.target.Actor, guard_nanami: bool) bool {
    for (a.armor) |id| switch (id) {
        0, 1, 13, 14 => {},
        3 => if (!guard_nanami) return false,
        else => return false,
    };
    for (a.accessories) |item| {
        if (item.item == 0 and item.item_type == 0) continue;
        if ((item.item == 46 or item.item == 50 or (guard_nanami and item.item == 45)) and item.item_type == 0x10) continue;
        // First aid and Jizo: the latter must still hold at the lethal
        // branch until its separate inventory/effect writer exists.
        if ((item.item == 1 or item.item == 6 or item.item == 30) and item.item_type > 0 and item.item_type <= 15) continue;
        return false;
    }
    return true;
}

pub const Vitals = struct { hp: u16, status: u32 };
pub const KO = struct { enemy: form.EnemyRef, killer: i8 };
pub const Record = struct {
    origin: Ticket, // binds any later playback observation to this exact action
    issuer: u8, // combined compact IDs, party first
    target: u8, // original command target
    affected: u8, // an immediate counter wounds the issuer
    kind: enum { hit, critical, miss, counter },
    amount: u16,
    before: Vitals,
    after: Vitals,
    draws: struct { from: usize, to: usize },
    defeat: ?KO = null, // in actual append order; no inferred credit for unhandled counters
};
/// FST emits command 9 on the KO'd issuer, NOT on the living observer.
/// A type-13 action contains effect-9 entries, each with amount zero. Their
/// current status is retained per target, in source relationship order.
pub const ObserverRecord = struct {
    origin: Ticket,
    cause: Ticket,
    issuer: u8,
    len: u8 = 0,
    effects: [6]Effect = @splat(.{}),
    pub const Effect = struct { compact: u8 = 0, cid: u8 = 0, before: u32 = 0, after: u32 = 0 };
    pub fn items(r: *const ObserverRecord) []const Effect {
        return r.effects[0..r.len];
    }
};
pub const Node = union(enum) { contact: Record, observers: ObserverRecord };

/// These independent FST reaction counters (row +11/+12) are cleared by
/// status 11, even if the corresponding ailment was already absent.
pub const Timers = struct { status12: u8 = 0, status13: u8 = 0 };
pub fn setFury(prior: u32, meter: *u8, timers: *Timers) u32 {
    meter.* = 100;
    timers.* = .{};
    return (prior | @as(u32, 0x00020000)) & ~@as(u32, 0x000c0000);
}
const Stream = struct {
    word: u32,
    count: usize,
    fn read(draws: anytype) !Stream {
        if (!draws.valid() or draws.bios_state == null) return error.UnboundS2NativeRandom;
        return .{ .word = draws.bios_state.?, .count = draws.cursor };
    }
};
pub const Ticket = struct { owner: *const Actions, generation: u64, round: u8 = 1, index: usize, base: Stream };
pub const Phase = enum { acting, list_exhausted, require_knockout_observer, checked_knockout, require_observer_effect, observer_recorded, no_living_enemies, disposed, awaiting_commands, second_prepared, held_second_issuer };

/// SLUS 800BDE94/800BDEEC: begin the issuer's P1. A hit's BE434 waits
/// for object+128 bit 2 then reads the ISSUER's P8, performed by the
/// recipient using its own sprite. A normal miss's BE900 waits for bit 1
/// then requests the RECIPIENT's P3; it does not copy +100/+108.
pub const Incoming = struct {
    record: *const Record,
    enemy: form.EnemyRef,
    attack: *const form.feedback.Track,
    active: *const form.feedback.ActivePrograms,
    reaction: union(enum) { hit: *const form.feedback.recipient.Plan, miss: *const form.feedback.Track },

    pub fn waitMask(m: Incoming) u16 {
        return if (m.reaction == .hit) 2 else 1;
    }

    /// Actual first authored pose, not evidence that the graphics object has
    /// selected it. Never skip a wait, movement, effect allocation or number
    /// to reach a later animation command. Only the bound active recipient
    /// has the authority to supply these frames.
    pub fn firstRecipientPose(m: Incoming) !form.feedback.Sequence {
        switch (m.reaction) {
            .hit => |p| for (p.steps) |s| switch (s.op) {
                .signal, .busy, .sound => continue,
                .sequence => |id| return if (m.active.hit_clip.id == id) m.active.hit_clip else error.UnboundS2RecipientPose,
                else => return error.UnboundS2RecipientPose,
            },
            .miss => |p| for (p.steps) |s| switch (s.cue) {
                .signal, .busy, .sound => continue,
                .sequence => |id| return p.find(id) orelse error.UnboundS2RecipientPose,
                else => return error.UnboundS2RecipientPose,
            },
        }
        return error.UnboundS2RecipientPose;
    }
};

pub const Actions = struct {
    anchor: ?*const Actions = null,
    random_owner: *const anyopaque = undefined,
    base: Stream = undefined,
    generation: u64 = 0,
    round: u8 = 1,
    b: form.Bound = undefined,
    flags: u32 = 0,
    context: order.Context = undefined,
    phase: Phase = .acting,
    n: u8 = 0,
    m: u8 = 0,
    people: [6]form.PartyTarget = undefined,
    enemies: [6]form.Opponent = undefined,
    choices: [6]?Choice = @splat(null),
    party_turns: [6]order.Party = undefined,
    enemy_turns: [6]order.Enemy = undefined,
    uses: [6]?u8 = @splat(null),
    luck: [6]?u16 = @splat(null),
    rates: [6]@FieldType(Input, "rates") = @splat(null),
    meters: [6]u8 = @splat(0),
    reaction_timers: [6]Timers = @splat(.{}), // C7C00/+04, before the first round
    stagger: [6]u8 = @splat(0),
    targets: strike.target.Round = .{},
    list: [30]Node = undefined, // 24 ordinary turns + at most one KO reaction per human (no revival)
    count: u8 = 0,
    // Exclusive owner of the native playback front. Restoring a scene or
    // copying this owner cannot reopen the issued numbers or replay a node.
    playback_owner: ?*const anyopaque = null,
    observed_nodes: u30 = 0, // type-13 taken once by its actual holder

    contact_nodes: u30 = 0, // actual P1 dispatch, separate from HP/KO and holder completion
    released_contacts: u30 = 0, // local issuer/P3 pair completed, NOT coordinator/list/field completion
    last_observation: ?struct { cause: *const Record, targets: form.KoRelations.Targets } = null,

    /// First-round FST entry only. C770C constructs clean reaction rows;
    /// 3F520/F5E0 prepare the confirmed commands and clear targeted counts.
    /// The live enemy slot-0 use bytes belong to FST move initialization.
    /// Do not synthesize these or copy fresh BOOT gear into a continuing save.
    pub fn start(self: *Actions, generation: u64, b: form.Bound, pick: anytype, party: []const Input, active: []const form.ActiveEnemy, context: order.Context, draws: anytype) !void {
        if (self.anchor != null or generation == 0) return error.StaleS2ActionFrame;
        const base = try Stream.read(draws);
        const v = try b.encounter.at(pick.ordinal);
        if (v.setup.turn_override != 0 or context.special_round or context.prioritize_party) return error.UnboundS2OrderOverride;
        if (party.len == 0 or party.len > 6 or active.len != v.setup.declared_enemies or active.len == 0 or active.len > 6) return error.InvalidS2TurnParty;
        var a = Actions{ .anchor = self, .random_owner = draws, .base = base, .generation = generation, .b = b, .flags = v.flags, .context = context, .n = @intCast(party.len), .m = @intCast(active.len) };
        for (active, 0..) |p, i| {
            const ref = try b.actorForPick(pick, p.ref.physical);
            if (ref.compact != i or !std.meta.eql(ref, p.ref)) return error.StaleS2EnemyActor;
            const src = b.area.enemies[v.slots[ref.physical].?.profile];
            if (p.hp != src.max_hp or p.hp > std.math.maxInt(i16) or p.status != 0 or p.effective_luck != src.stats[6]) return error.UnboundS2OrdinaryEnemyState;
            a.enemies[i] = .{ .ref = ref, .hp = p.hp, .position = ref.physical + 1, .status = 0, .times_targeted = 0, .effective = .{ .defense = src.stats[2], .evasion = src.stats[4], .speed = src.stats[5] } };
            a.enemy_turns[i] = .{ .turn = order.Turn.enemy(src.combat_flags, 0), .effective_speed = src.stats[5], .status = 0 };
            a.luck[i] = p.effective_luck;
            a.uses[i] = p.slot_zero_uses;
        }
        var ids: std.StaticBitSet(85) = .empty;
        var positions: std.StaticBitSet(7) = .empty;
        for (party, 0..) |input, i| {
            var m = input.member;
            try m.validate(&ids, &positions);
            const d = m.defender;
            // Nanami's actual class-1 neutral initial gear has no matching
            // passive on this branch. This does not bind her Attack/skills.
            const guard_nanami = m.cid == 18 and input.chosen == .defend;
            const o = d.offense orelse return error.MissingS2EffectiveStats;
            if (o.cid != m.cid or (m.cid != 1 and m.cid != 80 and !guard_nanami) or d.weapon_class != 1 or o.weapon_rune != 0 or d.defense == null or d.evasion == null or
                d.actor.status != 0 or m.hp != m.max_hp or d.counter_state != 0 or input.round_flags != 0 or !std.mem.allEqual(u8, &d.actor.runes, 0))
                return error.UnboundS2FirstRoundActor;
            if (!plainEquipment(d.actor, guard_nanami)) return error.UnboundS2RoundEquipment;
            if (input.rates) |r| if (r.cid != m.cid) return error.StaleS2CommandActor;
            switch (input.chosen) {
                .attack => |ref| {
                    if (ref.compact >= active.len or !std.meta.eql(ref, a.enemies[ref.compact].ref) or
                        (a.flags & 0x02000000 == 0 and ref.physical >= 3)) return error.UnboundS2CommandTarget;
                },
                .defend => m.defender.actor.status = 0x08000000, // native status 29
            }
            a.people[i] = m;
            a.choices[i] = input.chosen;
            a.rates[i] = input.rates;
            a.party_turns[i] = .{ .turn = .{ .limit = 1, .stopped = input.chosen == .defend }, .effective_speed = o.speed, .status = m.defender.actor.status, .round_flags = input.round_flags, .body_runes = d.actor.runes };
        }
        self.* = a;
    }

    pub fn ticket(self: *const Actions) !Ticket {
        if (self.anchor != self) return error.StaleS2ActionFrame;
        if (self.phase != .acting and self.phase != .checked_knockout and self.phase != .observer_recorded) return error.S2ActionListHeld;
        return .{ .owner = self, .generation = self.generation, .round = self.round, .index = self.count, .base = self.base };
    }

    pub fn records(self: *const Actions) []const Node {
        return self.list[0..self.count];
    }

    pub const Exit = enum {
        next_commands,
        no_enemy_control,
        no_party_control,
        /// FST FB40 / FB70. Selecting the source program is not the award,
        /// field callback or game-over disposition.
        pub fn queuedProgram(e: Exit) ?u8 {
            return switch (e) {
                .next_commands => 109,
                .no_enemy_control => 113,
                .no_party_control => null,
            };
        }
    };
    /// FST F784 / SEC 3EF3C use working status (+88), not displayed KO or
    /// even HP alone. Victory/defeat program *selection* is not a result.
    /// Only ordinary completed actions are represented here, never an escape.
    pub fn disposition(a: *const Actions) !Exit {
        if (a.anchor != a or a.n == 0 or a.n > 6 or a.m == 0 or a.m > 6) return error.UnboundS2RoundDisposition;
        switch (a.phase) {
            .list_exhausted, .no_living_enemies, .disposed, .awaiting_commands, .second_prepared => {},
            else => return error.UnboundS2RoundDisposition,
        }
        var foe_live = false;
        for (a.enemies[0..a.m]) |foe| {
            if ((foe.hp == 0) != (foe.status & knocked_out != 0)) return error.UnboundS2RoundDisposition;
            if (foe.status & 0x04a00000 == 0) foe_live = true;
        }
        if (!foe_live) return .no_enemy_control;
        for (a.people[0..a.n]) |m| {
            const bits = m.defender.actor.status;
            if ((m.hp == 0) != (bits & knocked_out != 0)) return error.UnboundS2RoundDisposition;
            if (bits & 0x04a04000 == 0) return .next_commands;
        }
        return .no_party_control;
    }

    /// SEC 4B514, on live, healthy, unsocketed, ordinary combatants. Refuse
    /// unowned ailments/gear/low-health paths rather than refilling the party
    /// or reusing first-round meter values. No random call on this branch.
    pub fn secondVitals(a: *Actions, resource: form.second_pilot.Resource, read: anytype, lease: form.second_pilot.Lease) !void {
        const pilot = resource.packet;
        if (lease.owner != a.playback_owner or lease.generation != a.generation or !resource.isCompletedFor(read, lease)) return error.StaleS2SecondPilot;
        if (a.anchor != a or a.phase != .awaiting_commands or a.count != 0 or a.b.continuation == null or
            pilot != &a.b.continuation.? or try a.disposition() != .next_commands) return error.UnboundS2SecondRoundStatus;
        var next = a.*;
        for (next.people[0..next.n], 0..) |*m, i| {
            const d = &m.defender;
            const offense = d.offense orelse return error.UnboundS2SecondRoundStatus;
            if ((m.cid != 1 and m.cid != 80) or offense.cid != m.cid or offense.weapon_rune != 0 or
                m.hp > m.max_hp or m.hp <= m.max_hp / 3 or d.actor.status & ~@as(u32, 0x18000000) != 0 or
                !std.mem.allEqual(u8, &d.actor.runes, 0) or !plainEquipment(d.actor, false) or
                next.party_turns[i].status != d.actor.status or next.party_turns[i].round_flags != 0)
                return error.UnboundS2SecondRoundStatus;
            const cl = try pilot.classFor(m.cid);
            const rates = next.rates[i] orelse return error.MissingS2HitMeterRates;
            if (rates.cid != m.cid or rates.base != cl.hit_base or rates.scale != cl.hit_scale) return error.UnboundS2SecondRoundStatus;
            const r = try cl.afterDecay(next.meters[i], d.actor.status & ~@as(u32, 0x18000000), false);
            next.meters[i] = r.value;
            d.actor.status = r.status;
            next.party_turns[i].status = r.status;
            if (d.counter_state > 0) d.counter_state -= 1;
        }
        for (next.enemies[0..next.m]) |e| {
            if (!std.meta.eql(try next.b.actorAt(e.ref.ordinal, e.ref.physical), e.ref)) return error.StaleS2EnemyActor;
            const v = try next.b.encounter.at(e.ref.ordinal);
            const src = next.b.area.enemies[v.slots[e.ref.physical].?.profile];
            if (e.status != 0 or e.hp > src.max_hp or e.hp <= src.max_hp / 3) return error.UnboundS2SecondRoundStatus;
        }
        next.phase = .second_prepared;
        a.* = next;
    }

    /// SEC C8D8 refreshes the CURRENT equipped party before installing CB30.
    pub fn refreshMenuCombatants(a: *Actions) !void {
        if (a.anchor != a or a.phase != .second_prepared or a.flags != 0 or a.round != 1) return error.StaleS2SecondCommands;
        var next = a.*;
        try next.refreshCombatants(next.context.party_defense_turns orelse return error.UnboundS2RoundDurations);
        a.* = next;
    }

    /// SEC 3E68C reads *this* returned command buffer. Defend sets 29 here,
    /// not when Fight/Defend is highlighted. The numeric phase follows on a
    /// distinct main callback, after its actual resident actor updates.
    pub fn prepareSubmitted(a: *Actions, q: anytype) !void {
        if (a.anchor != a or a.playback_owner != @as(*const anyopaque, @ptrCast(q)) or q.source != a or
            q.anchor != q or q.pass != .main or q.continuation == null or a.phase != .second_prepared or
            a.count != 0 or a.round != 1 or a.flags != 0) return error.StaleS2SecondCommands;
        const n = &q.continuation.?;
        if (n.phase != .prepare_commands or n.round != 2 or n.status_released == null or n.menu == null or
            n.menu.?.phase != .prepared or n.resource == null or n.read == null or !n.resource.?.isCompletedFor(&n.read.?, n.lease))
            return error.StaleS2SecondCommands;
        var next = a.*;
        for (next.people[0..next.n], next.party_turns[0..next.n], 0..) |*m, *t, i| {
            const d = &m.defender;
            const pending = n.pending[i] orelse return error.WrongS2CommandFrame;
            if (m.hp == 0 or d.actor.status != 0 or t.status != 0 or t.round_flags != 0 or m.cid != 1 and m.cid != 80 or
                !plainEquipment(d.actor, false) or !std.mem.allEqual(u8, &d.actor.runes, 0) or d.offense == null or
                d.offense.?.weapon_rune != 0 or next.choices[i] != null or n.menu.?.commands[i] != pending.command)
                return error.UnboundS2SecondRoundStatus;
            switch (pending.command) {
                0 => {
                    if (pending.target < next.n or pending.target >= next.n + next.m or n.menu.?.targets[i] != pending.target) return error.UnboundS2CommandTarget;
                    const enemy = next.enemies[pending.target - next.n];
                    if (enemy.hp == 0 or enemy.status != 0 or !std.meta.eql(try next.b.actorAt(enemy.ref.ordinal, enemy.ref.physical), enemy.ref) or
                        (d.weapon_class != 1 or enemy.position > 3)) return error.UnboundS2CommandTarget;
                    next.choices[i] = .{ .attack = enemy.ref };
                    t.turn = .{ .limit = 1 };
                },
                1 => {
                    // Defend does not consult (or write) a command target.
                    if (pending.target != 255 or n.menu.?.targets[i] != null) return error.UnboundS2CommandTarget;
                    next.choices[i] = .defend;
                    t.turn.used = 0;
                    t.turn.stopped = true;
                    d.actor.status |= 0x08000000;
                    t.status = d.actor.status;
                },
                else => return error.WrongS2CommandFrame,
            }
        }
        next.targets = .{};
        for (next.enemies[0..next.m], next.enemy_turns[0..next.m], 0..) |*e, *t, i| {
            if (e.hp == 0 or e.status != 0 or t.status != 0 or t.turn.limit == 0 or next.stagger[i] != 0) return error.UnboundS2SecondRoundStatus;
            e.times_targeted = 0;
            t.turn.used = 0;
            t.turn.stopped = false; // SEC 3EE64: keep +67 for the same original combatant.
        }
        try next.refreshCombatants(next.context.party_defense_turns orelse return error.UnboundS2RoundDurations);
        next.round = n.round;
        // Keep external stale tickets held across the callback boundary. A
        // subsequent native idle selection still owes its live cursor draws.
        a.* = next;
    }

    /// Enter the original synchronous SEC 3F054 numerical list. No render
    /// tick is placed between 3F27C and its jump back to the next selector.
    pub fn beginSubmittedList(a: *Actions, q: anytype) !void {
        if (a.anchor != a or q.anchor != q or q.source != a or a.playback_owner != @as(*const anyopaque, @ptrCast(q)) or
            q.pass != .main or q.continuation == null or q.continuation.?.phase != .issue_commands or
            q.continuation.?.turn_prepared == null or q.ordinal != q.continuation.?.turn_prepared.? or
            a.phase != .second_prepared or a.count != 0 or a.round != 2 or a.random_owner != @as(*const anyopaque, @ptrCast(q.draws))) return error.StaleS2SecondCommands;
        a.base = try Stream.read(q.draws);
        a.phase = .acting;
    }

    fn vitals(a: *const Actions, raw: u8) Vitals {
        return if (raw < a.n) .{ .hp = a.people[raw].hp, .status = a.people[raw].defender.actor.status } else .{ .hp = a.enemies[raw - a.n].hp, .status = a.enemies[raw - a.n].status };
    }

    /// FST 3FCE8 tests newly KO'd party members before ordinary initiative.
    /// No RNG, animation, extra HP write or turn charge in this probe. It may
    /// only acknowledge the original held action still at the end of THIS list.
    /// Take its emitted value/epoch; a pointer alone could alias reused storage.
    pub fn observeKnockout(self: *Actions, cause: Record, draws: anytype) !form.KoRelations.Targets {
        if (self.anchor != self or self.phase != .require_knockout_observer or self.count == 0 or
            cause.origin.owner != self or cause.origin.generation != self.generation or cause.origin.round != self.round or
            self.list[self.count - 1] != .contact or !std.meta.eql(cause, self.list[self.count - 1].contact) or self.random_owner != @as(*const anyopaque, @ptrCast(draws)) or
            !std.meta.eql(self.base, try Stream.read(draws))) return error.StaleS2Knockout;
        const victim = cause.affected;
        if (victim >= self.n or cause.defeat != null or cause.before.hp == 0 or cause.after.hp != 0 or
            cause.after.status != knocked_out or !std.meta.eql(self.vitals(victim), cause.after) or
            self.party_turns[victim].round_flags & 0x40 == 0) return error.StaleS2Knockout;
        const relations = self.b.ko_observers orelse return error.UnboundS2KoObservers;
        var party: [6]form.KoRelations.Member = undefined;
        for (self.people[0..self.n], party[0..self.n]) |p, *row| {
            row.* = .{ .cid = p.cid, .status = p.defender.actor.status };
        }
        const targets = try relations.afterKnockout(victim, party[0..self.n]);
        self.last_observation = .{ .cause = &self.list[self.count - 1].contact, .targets = targets };
        if (targets.len != 0) {
            // 4018C/403CC: actual preemption selects command 9 on the
            // VICTIM. Handler 3EAB8 owns a distinct type-13 multi-target
            // record. Do not substitute a normal attack by an observer.
            self.party_turns[victim].round_flags &= ~@as(u16, 0x40);
            self.phase = .require_observer_effect;
        } else self.phase = .checked_knockout;
        return targets;
    }

    /// FST 3EAB8 re-reads the relation in the chosen KO frame, then appends ONE
    /// type-13 list node. There is no ordinary turn spend, target/critical roll,
    /// damage or KO credit. Do not expose partially written multi-target rows.
    pub fn applyObserverEffect(self: *Actions, cause: Record, draws: anytype) !ObserverRecord {
        if (self.anchor != self or self.phase != .require_observer_effect or self.count == 0 or
            self.count == self.list.len or self.random_owner != @as(*const anyopaque, @ptrCast(draws)) or
            !std.meta.eql(self.base, try Stream.read(draws))) return error.StaleS2Knockout;
        const held = self.last_observation orelse return error.StaleS2Knockout;
        const last = &self.list[self.count - 1];
        if (last.* != .contact or held.cause != &last.contact or cause.origin.owner != self or cause.origin.generation != self.generation or cause.origin.round != self.round or
            !std.meta.eql(cause, last.contact) or held.targets.len == 0 or held.targets.victim != cause.affected or
            !std.meta.eql(self.vitals(cause.affected), cause.after)) return error.StaleS2Knockout;
        var people: [6]form.KoRelations.Member = undefined;
        for (self.people[0..self.n], people[0..self.n]) |p, *row| row.* = .{ .cid = p.cid, .status = p.defender.actor.status };
        const rel = self.b.ko_observers orelse return error.UnboundS2KoObservers;
        const now = try rel.afterKnockout(cause.affected, people[0..self.n]);
        if (!std.meta.eql(held.targets, now)) return error.StaleS2Knockout;
        var out = ObserverRecord{ .issuer = cause.affected, .cause = cause.origin, .origin = .{
            .owner = self,
            .generation = self.generation,
            .round = self.round,
            .index = self.count,
            .base = self.base,
        } };
        for (now.items()) |id| {
            const actor = &self.people[id].defender.actor;
            const before = actor.status;
            actor.status = setFury(before, &self.meters[id], &self.reaction_timers[id]);
            self.party_turns[id].status = actor.status;
            out.effects[out.len] = .{ .compact = id, .cid = self.people[id].cid, .before = before, .after = actor.status };
            out.len += 1;
        }
        self.list[self.count] = .{ .observers = out };
        self.count += 1;
        self.phase = .observer_recorded;
        self.realign();
        return out;
    }

    /// Borrow physical actor resources for an already-issued ordinary enemy
    /// hit or miss. This is NOT the list driver's selection/acknowledgment:
    /// an entry can be inspected while later numerical actions are pending.
    /// There is no clock, mutable actor row, RNG or HP write here.
    pub fn incomingPrograms(self: *const Actions, t: Ticket) !Incoming {
        if (self.anchor != self or t.owner != self or t.generation != self.generation or t.round != self.round or t.index >= self.count)
            return error.StaleS2ActionFrame;
        const node = &self.list[t.index];
        if (node.* != .contact) return error.UnboundS2ContactProgram;
        const r = &node.contact;
        if (!std.meta.eql(t, r.origin)) return error.StaleS2ActionFrame;
        if (r.issuer < self.n or r.issuer >= @as(u16, self.n) + self.m or r.target >= self.n or r.target != r.affected or
            (r.kind != .hit and r.kind != .miss)) return error.UnboundS2ContactProgram;
        const ref = self.enemies[r.issuer - self.n].ref;
        if (!std.meta.eql(ref, try self.b.actorAt(ref.ordinal, ref.physical))) return error.StaleS2EnemyActor;
        const v = try self.b.encounter.at(ref.ordinal);
        const p = &self.b.area.enemies[v.slots[ref.physical].?.profile];
        const enemy = if (p.programs) |*s| s else return error.UnboundS2IssuerProgram;
        try enemy.checkOwner(ref.region, ref.area, ref.profile, p.graphics_offset);
        const attack = for (enemy.acts) |*tr| {
            if (tr.id == 1) break tr;
        } else return error.UnboundS2IssuerProgram;
        const target_cid = self.people[r.target].cid;
        const active = for (self.b.active_programs) |*a| {
            if (a.cid == target_cid) break a;
        } else return error.UnboundS2ActiveActor;
        try active.validate();
        return .{ .record = r, .enemy = ref, .attack = attack, .active = active, .reaction = if (r.kind == .hit) .{ .hit = if (enemy.recipient_program) |*x| x else return error.UnboundS2RecipientProgram } else .{ .miss = if (active.evade) |*x| x else return error.UnboundS2RecipientProgram } };
    }

    pub fn ownsObserver(self: *const Actions, event: ObserverRecord) bool {
        const i = event.origin.index;
        return self.anchor == self and event.origin.owner == self and event.origin.generation == self.generation and event.origin.round == self.round and i > 0 and i < self.count and
            self.list[i] == .observers and std.meta.eql(event, self.list[i].observers) and self.list[i - 1] == .contact and
            std.meta.eql(event.cause, self.list[i - 1].contact.origin);
    }

    /// The only ordinary contact writer. The landed player resolver checks the
    /// actual stream pointer. Borrow it synchronously and restore even the
    /// initiative/target draws if a later HP/status/KO writer cannot finish.
    pub fn step(self: *Actions, t: Ticket, draws: anytype) !?Record {
        if (!std.meta.eql(try self.ticket(), t) or self.random_owner != @as(*const anyopaque, @ptrCast(draws)) or !std.meta.eql(self.base, try Stream.read(draws))) return error.StaleS2ActionFrame;
        const prior = draws.*;
        errdefer draws.* = prior;
        var a = self.*;
        if (a.phase == .checked_knockout) {
            // The keep-acting probe does not clear bit 0x40. Only an actual
            // selector invocation at 40178 does. If all turns are used, the
            // staged clear below is discarded rather than changing the row.
            const observed = a.last_observation orelse return error.StaleS2Knockout;
            if (observed.targets.len != 0 or observed.cause != &self.list[self.count - 1].contact) return error.StaleS2Knockout;
            a.party_turns[observed.cause.affected].round_flags &= ~@as(u16, 0x40);
            a.phase = .acting;
        }
        var consumed_without_contact = false;
        while (true) {
            // FCE8 does not invoke 400C8 on an already spent list. With a live
            // turn, selection refreshes EVERY actor before scoring any of them.
            if (try a.hasPendingTurn()) {
                if (a.context.party_defense_turns) |turns| {
                    try a.refreshCombatants(turns);
                } else for (a.people[0..a.n]) |person| {
                    if (person.defender.actor.status & 0x20000 != 0) return error.UnboundS2PostObserverStats;
                }
            }
            const action = try order.next(a.context, a.party_turns[0..a.n], a.enemy_turns[0..a.m], draws) orelse {
                if (consumed_without_contact) {
                    a.phase = .list_exhausted;
                    a.base = try Stream.read(draws);
                    self.* = a;
                } else self.phase = .list_exhausted;
                return null;
            };
            if (a.phase == .observer_recorded) a.phase = .acting;
            var r: Record = .{ .origin = t, .issuer = 0, .target = 0, .affected = 0, .kind = .miss, .amount = 0, .before = undefined, .after = undefined, .draws = .{ .from = self.base.count, .to = undefined } };
            switch (action.slot) {
                .party => |i| {
                    const choice = a.choices[i] orelse return error.WrongS2CommandFrame;
                    if (choice != .attack) return error.WrongS2CommandFrame;
                    const ref = choice.attack;
                    const f = form.ActionFrame{ .attempt = self, .random_owner = draws, .generation = a.generation, .issue = @as(u64, a.round - 1) * a.list.len + a.count + 1, .actor = .{ .compact = i, .cid = a.people[i].cid } };
                    var pending: ?form.AttackCommand = .{ .frame = f, .command = 0, .raw_target = a.n + ref.compact, .target = ref };
                    try a.party_turns[i].turn.begin();
                    const hit = try a.b.resolvePlayerAttack(&pending, f, a.people[0..a.n], a.enemies[0..a.m], draws);
                    const enemy = &a.enemies[ref.compact];
                    r.issuer = i;
                    r.target = a.n + ref.compact;
                    r.affected = r.target;
                    enemy.times_targeted = hit.targeted_after;
                    switch (hit.contact) {
                        .evaded => {},
                        .hit => |h| {
                            r.kind = if (h.critical) .critical else .hit;
                            r.amount = h.damage;
                            enemy.hp = h.remaining_hp;
                            enemy.status = h.status_after;
                            a.enemy_turns[ref.compact].status = enemy.status;
                            if (h.set_stagger_turns) |n| a.stagger[ref.compact] = n;
                            if (hit.defeat) |k| {
                                if (k.local_enemy_id != ref.local_id or k.killer != i or enemy.hp != 0) return error.StaleS2EnemyActor;
                                a.enemy_turns[ref.compact].turn.stopped = true;
                                r.defeat = .{ .enemy = ref, .killer = k.killer };
                            }
                        },
                        .enemy_counter => |d| {
                            r.kind = .counter;
                            r.affected = i;
                            r.amount = d;
                            try a.partyDamage(i, d, hit.counter_hp.?);
                        },
                    }
                },
                .enemy => |i| {
                    const e = &a.enemies[i];
                    try a.enemy_turns[i].turn.begin();
                    const hit = (try a.b.measureEnemyWithRetry(.{ .ref = e.ref, .hp = e.hp, .status = e.status, .effective_luck = a.luck[i], .slot_zero_uses = a.uses[i] }, a.people[0..a.n], &a.targets, draws)) orelse {
                        // CE800 spent this turn before selecting its move.
                        // SEC 3F27C/FST's corresponding main loop realign and
                        // choose again but add no contact node for this issuer.
                        consumed_without_contact = true;
                        a.realign();
                        continue;
                    };
                    r.issuer = a.n + i;
                    r.target = hit.target;
                    r.affected = r.target;
                    switch (hit.contact) {
                        .miss => {},
                        .hit => |h| {
                            r.kind = if (h.critical) .critical else .hit;
                            r.amount = h.damage;
                            try a.partyDamage(hit.target, h.damage, hit.hp_branch.?);
                        },
                        .counter_required => {
                            // Native frame owner remains this enemy. Do not guess
                            // counter damage/FF credit or commit a partial miss.
                            return error.UnboundS2PartyCounter;
                        },
                    }
                },
            }
            r.before = self.vitals(r.affected);
            r.after = a.vitals(r.affected);
            a.realign();
            a.base = try Stream.read(draws);
            r.draws.to = a.base.count;
            if (a.count == a.list.len) return error.InvalidS2TurnBudget;
            a.list[a.count] = .{ .contact = r };
            a.count += 1;
            self.* = a;
            return r;
        }
    }

    fn hasPendingTurn(a: *const Actions) !bool {
        for (a.party_turns[0..a.n]) |p| if (try p.turn.pending()) return true;
        for (a.enemy_turns[0..a.m]) |e| if (try e.turn.pending()) return true;
        return false;
    }

    fn refreshCombatants(a: *Actions, side_turns: i8) !void {
        for (a.people[0..a.n], a.party_turns[0..a.n]) |*person, *turn| {
            const w = try person.defender.refresh(person.cid, turn.round_flags, side_turns);
            turn.effective_speed = w[5];
        }
        // 40E68 simply copies each source enemy's own base row. Physical
        // positions may have been exchanged; source slots and records did not.
        for (a.enemies[0..a.m], a.enemy_turns[0..a.m], a.luck[0..a.m]) |*e, *turn, *luck| {
            const ref = e.ref;
            if (!std.meta.eql(try a.b.actorAt(ref.ordinal, ref.physical), ref)) return error.StaleS2EnemyActor;
            const v = try a.b.encounter.at(ref.ordinal);
            const w = a.b.area.enemies[v.slots[ref.physical].?.profile].stats;
            e.effective = .{ .defense = w[2], .evasion = w[4], .speed = w[5] };
            turn.effective_speed = w[5];
            luck.* = w[6];
        }
    }

    fn partyDamage(a: *Actions, i: u8, damage: u16, branch: strike.PartyHpBranch) !void {
        const m = &a.people[i];
        var status = m.defender.actor.status;
        switch (branch) {
            .held_revival => return error.UnboundS2HeldRevival,
            .knockout => {
                // FST 411B0/41298 sets 25 and stops the actor; it is NOT
                // an entry in the enemy KO array. The next selection must
                // first run the 3D3D4 party observer (FCE8).
                m.hp = 0;
                status = knocked_out;
                a.party_turns[i].turn.stopped = true;
                a.party_turns[i].round_flags |= 0x40;
                a.phase = .require_knockout_observer;
            },
            .surviving => |h| {
                if (status & ~@as(u32, 0x08020000) != 0 or !std.mem.allEqual(u8, &m.defender.actor.runes, 0)) return error.UnboundS2PartyAftermath;
                // Already Furious jumps over the meter writer (4CFEC..4D0C8).
                // No lost charges, second promotion, or invented rate lookup.
                if (status & 0x20000 == 0) {
                    const rates = a.rates[i] orelse return error.MissingS2HitMeterRates;
                    const meter = @as(u32, a.meters[i]) + rates.base + @as(u32, damage) * rates.scale / m.max_hp;
                    if (meter >= 100) return error.UnboundS2PartyAftermath;
                    a.meters[i] = @intCast(meter);
                }
                if (h.low_hp) status |= 0x01000000;
                m.hp = h.hp;
            },
        }
        m.defender.actor.status = status;
        a.party_turns[i].status = status;
    }

    /// FST 40EA4: only a dead occupied front swaps with a live rear in the
    /// same column. No compact IDs, source slots or action records move.
    fn realign(a: *Actions) void {
        if (a.flags & 0x02000000 == 0) for (a.enemies[0..a.m]) |*f| {
            if (f.hp != 0 or f.position > 3) continue;
            for (a.enemies[0..a.m]) |*rear| if (rear.hp != 0 and rear.position == f.position + 3) {
                std.mem.swap(u8, &rear.position, &f.position);
                break;
            };
        };
        for (a.people[0..a.n]) |*f| {
            if (f.hp != 0 or f.defender.actor.formation_slot > 3) continue;
            for (a.people[0..a.n]) |*rear| if (rear.hp != 0 and rear.defender.actor.formation_slot == f.defender.actor.formation_slot + 3) {
                std.mem.swap(u8, &rear.defender.actor.formation_slot, &f.defender.actor.formation_slot);
                break;
            };
        }
        for (a.enemies[0..a.m]) |e| if (e.hp != 0) return;
        // No further ordinary target. Original post-list result, pending
        // presentation/KO callbacks and settlement remain separate owners.
        a.phase = .no_living_enemies;
    }
};
