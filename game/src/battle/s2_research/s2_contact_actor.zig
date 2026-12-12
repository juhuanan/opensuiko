//! An issued ordinary contact, including an independently eligible miss return. Uses the
//! shared actor Machine and live compact rows, not the numeric combatants as
//! display proxies. The encompassing resident frame/record coordinator is
//! still required: this owner never advances an unrelated actor or field.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const f = forms.feedback;
const ko = @import("s2_knockout_playback.zig");
const vm = @import("../battle_actor_program.zig");
pub const primitives = @import("s2_recipient_primitives.zig");
pub const attachment = @import("s2_child_attachment.zig");
const Draws = @import("battle_rules").Draws;
const actors = @import("../battle_actor_host.zig");

pub const FixedRequest = struct { script: u8, delay: u8, position: [3]i16, slot: ?u8 };
/// 24 real port cells shared with the status observer's original pool view.
/// Fixed op47 and the six checked group-1 op32 scripts share these cells.
/// Foreign busy cells are never aged.
/// These scripts have delays 3 and 24, then clear live bits 1 and 2; D2FA0
/// retires the drawable on the NEXT pass. No particle pixels or RNG implied.
pub const FixedPool = struct {
    const Life = struct { handle: u32 = 0, delay: u8, remaining: u8 = 27, child: ?ChildDrawable = null };
    pub const ChildDrawable = struct {
        visual: *const f.child.Visual,
        position: [3]i16,
        offset: [2]i8,
        scale_q12: u16,
        angle_q12: u32,
        script: u8,
    };
    cells: *[24]ko.Particle,
    managed: [24]?Life = @splat(null),
    next_handle: u32 = 1,
    passes: usize = 0,
    fn allocate(self: *FixedPool, script: u8, delay: u8, pos: [3]i16) !FixedRequest {
        return .{ .script = script, .delay = delay, .position = pos, .slot = try self.claim(.{ .delay = delay }) };
    }
    fn claim(self: *FixedPool, life: Life) !?u8 {
        for (self.cells, 0..) |*c, i| {
            if (c.flags & 2 != 0 or c.handle != 0) continue;
            if (self.managed[i] != null) return error.StaleS2FixedChild;
            // Opaque port handle, from the first actual free cell.
            var id = self.next_handle;
            while (true) : (id +%= 1) {
                if (id == 0) continue;
                for (self.cells) |other| {
                    if (other.handle == id) break;
                } else break;
            }
            self.next_handle = id +% 1;
            c.* = .{ .flags = if (life.child != null) 39 else 3, .handle = id };
            self.managed[i] = life;
            self.managed[i].?.handle = id;
            return @intCast(i);
        }
        return null;
    }
    fn check(self: *const FixedPool) !void {
        for (self.managed, self.cells) |m, c| if (m) |l| {
            if (c.handle != l.handle or (c.flags & 2 != 0) != (l.remaining != 0)) return error.StaleS2FixedChild;
        };
    }
    /// One admitted resident graphics pass, independent of the pair's P8
    /// program. No result, field, or other particle bank is advanced here.
    pub fn graphics(self: *FixedPool) !void {
        try self.check();
        self.passes += 1;
        for (&self.managed, self.cells) |*cell, *c| if (cell.*) |*l| {
            if (l.delay > 0) {
                l.delay -= 1;
            } else if (l.remaining > 0) {
                l.remaining -= 1;
                if (l.remaining == 0) c.flags &= ~@as(u16, if (l.child != null) 0x23 else 3);
            } else {
                c.handle = 0;
                cell.* = null;
            }
        };
    }
};
fn who(other: bool) vm.Target {
    return if (other) .owner else .self;
}
fn instruction(c: f.Cue) vm.Instruction {
    return switch (c) {
        .sequence => |x| .{ .command = .{ .animation = x } },
        .wait_sequence => .{ .wait = .animation_done },
        .delay => |n| .{ .delay = n },
        .motion => |m| .{ .command = .{ .motion = .{ .anchor = switch (m.mode) {
            5 => .self,
            6 => .owner,
            else => .home,
        }, .updates = m.ticks, .offset = m.offset, .velocity_q12 = .{ @as(i32, m.velocity[0]) << 11, @as(i32, m.velocity[1]) << 11, @as(i32, m.velocity[2]) << 11 } } } },
        .wait_motion => .{ .wait = .movement_done },
        .signal => |m| .{ .command = if (m.set) .{ .signal_set = .{ .target = who(m.other), .bits = m.bits } } else .{ .signal_clear = .{ .target = who(m.other), .bits = m.bits } } },
        .wait_signal => |m| .{ .wait = if (m.set) .{ .signal_set = .{ .target = who(m.other), .bits = m.bits } } else .{ .signal_clear = .{ .target = who(m.other), .bits = m.bits } } },
        .busy => |m| .{ .command = .{ .highlight = .{ .target = who(m.other), .bits = @intCast(m.bits), .set = m.set } } },
        .particle => .{ .command = .{ .effect = .{ .id = "s2-fixed-child", .binding = .self } } },
        .sound => |id| .{ .command = .{ .sound = id } },
        .handoff => |v| .{ .command = .{ .hold_coordinator_dispatch = !v } },
        .halt => .halt,
    };
}
pub const Boundary = enum { recipient_motion, recipient_number, recipient_child };
pub const Receipt = struct { ticket: forms.actions.Ticket, source: u32, sequence: u8, piece: u8, remaining: u8, callback: usize, visual_status: u32, visual_amount: u16, next: Boundary };
/// Pair-local release, before C9CA8 selects the next enemy idle (possibly a
/// real shared draw). It never releases the list, a later actor, or a field.
pub const MissRelease = PairRelease; // compatibility for the original miss-only caller
pub const PairRelease = struct { ticket: forms.actions.Ticket, return_source: u32, neutral_source: ?u32, corpse_source: ?u32 = null, return_at: usize, target_halted_at: usize, issuer_halted_at: usize, coordinator_written: bool };
pub const ChildRequest = struct {
    ticket: forms.actions.Ticket,
    source_pc: u32,
    sprite_extent_lba: u32,
    sequence: u8,
    piece: u8,
    child: f.recipient.Small,
    pool: *const FixedPool,
};
pub const ChildBirth = struct { source_pc: u32, slot: ?u8, handle: ?u32, visual: *const f.child.Visual, script: u8, position: [3]i16, angle_q12: ?u32, delay: u8 };
pub const ChildBurst = struct {
    ticket: forms.actions.Ticket,
    pass: usize,
    actor_lba: u32,
    attachment: f.child.Anchor,
    depth: u16,
    before: usize,
    after: usize,
    count: u8 = 0,
    rows: [16]ChildBirth = undefined,
    next_pc: u32 = 0,
    pub fn births(b: *const ChildBurst) []const ChildBirth {
        return b.rows[0..b.count];
    }
};
const EffectContext = struct { bank: *primitives.Bank, rules: *const f.child.Resident, rng: *Draws };
const BirthContext = struct { bank: *const f.child.Packet, rng: *Draws, last: usize, position: [3]i16 };
const MissTail = struct {
    back: *const f.Track,
    return_at: ?usize = null,
    target_halt: ?usize = null,
    issuer_halt: ?usize = null,
    coordinator_written: bool = false,
    cleared_party: bool = false,
    cleared_enemy: bool = false,
};
const idle_code = [_]vm.Instruction{ .{ .command = .{ .animation = 0 } }, .{ .wait = .animation_done }, .halt };
const Phase = enum { empty, actor, callback, graphics, first_pose, child_boundary, pair_done, released, held };
pub const Contact = struct {
    anchor: ?*const Contact = null,
    v: *ko.View = undefined,
    rt: *actors.Runtime = undefined,
    driver: ?*const anyopaque = null,
    // Only a scheduler-bound idle may be interrupted by BF6C0/BF590.
    peer_idle: ?[*]const vm.Instruction = null,
    issuer_detached: bool = false,
    target_detached: bool = false,
    body: [*]actors.Actor = undefined,
    rows: [*]ko.Row = undefined,
    ticket: forms.actions.Ticket = undefined,
    resource: forms.actions.Incoming = undefined,
    pool: *FixedPool = undefined,
    cells: *[24]ko.Particle = undefined,
    ground: ?*const forms.Ground = null,
    lift: u8 = 0,
    phase: Phase = .empty,
    code: [128]vm.Instruction = undefined,
    recipient_code: [128]vm.Instruction = undefined,
    recipient_len: usize = 0,
    corpse_source: ?u32 = null,
    early_number_done: bool = false,
    early_number: ?EffectContext = null,
    depth: ?attachment.Sample = null,
    burst: ?ChildBurst = null,
    births: ?BirthContext = null,
    burst_word: ?u32 = null,
    burst_fixed_pass: usize = 0,
    effects: ?EffectContext = null,
    boundary: Boundary = .recipient_motion,
    issuer_latch: ?usize = null, // issuing P1 instruction, not a second signal word
    clip: ?f.Cursor = null,
    recipient_clip: ?f.Cursor = null,
    receipt: ?Receipt = null,
    tail: ?MissTail = null,
    issued_signals: u16 = 0,
    fixed: [4]FixedRequest = undefined,
    fixed_count: u8 = 0,
    cues: [16]u16 = undefined,
    cue_count: u8 = 0,
    callback: usize = 0,
    fn actor(p: *Contact) *actors.Actor {
        return &p.rt.actors[p.resource.record.issuer];
    }
    fn recipient(p: *Contact) *actors.Actor {
        return &p.rt.actors[p.resource.record.target];
    }
    fn subject(p: *Contact, id: u16, t: vm.Target) *actors.Actor {
        return if ((id == p.resource.record.issuer) == (t == .self)) p.actor() else p.recipient();
    }
    fn rowCheck(q: *const forms.actions.Actions, v: *ko.View) !void {
        if (v.runtime.actors.len != v.rows.len or v.rows.len != @as(usize, q.n) + q.m) return error.StaleS2ContactHost;
        for (v.rows, 0..) |r, i| {
            if (i < q.n) {
                if (r.identity != .party or r.identity.party != q.people[i].cid) return error.StaleS2ContactHost;
            } else if (r.identity != .enemy or !std.meta.eql(r.identity.enemy, q.enemies[i - q.n].ref)) return error.StaleS2ContactHost;
        }
    }
    fn check(p: *Contact) !void {
        if (p.anchor != p or p.v.list != p.ticket.owner or p.v.list.generation != p.ticket.generation or (p.driver != p.v.list.playback_owner or (p.driver == null and p.tail == null and !std.meta.eql(p.v.selected, p.ticket))) or p.v.runtime != p.rt or p.v.rows.ptr != p.rows or p.rt.actors.ptr != p.body or p.v.particles != p.cells or p.pool.cells != p.cells) return error.StaleS2ContactHost;
        try rowCheck(p.v.list, p.v);
        const a = p.actor();
        if (!p.issuer_detached and (a.machine == null or a.machine.?.instructions.ptr != &p.code or a.owner != p.resource.record.target or p.v.rows[p.resource.record.issuer].program_id != @as(u8, if (p.tail != null and p.tail.?.return_at != null) 99 else 1))) return error.StaleS2ContactHost;
        if (p.effects) |x| {
            const bank = if (p.v.list.b.child_bank) |*b| b else return error.StaleS2EffectOwner;
            const rules = if (bank.resident) |*resident| resident else return error.StaleS2EffectOwner;
            if (p.v.effect_banks != x.bank or !x.bank.live(p.v.list) or p.v.resident_fx != x.rules or rules != x.rules or p.v.registered_children != bank or !x.rng.valid() or x.rng.bios_state == null or p.v.list.random_owner != @as(*const anyopaque, @ptrCast(x.rng))) return error.StaleS2EffectOwner;
        }
        if (p.tail) |t| if (!p.target_detached) {
            if ((p.v.rows[p.resource.record.issuer].flags & 3) != 3 or (p.v.rows[p.resource.record.target].flags & 3) != 3) return error.StaleS2ContactHost;
            const a2 = p.recipient();
            const idle = t.target_halt != null;
            const owned: [*]const vm.Instruction = if (idle) &idle_code else &p.recipient_code;
            if (a2.machine == null or a2.machine.?.instructions.ptr != owned or p.v.rows[p.resource.record.target].program_id != @as(u8, if (idle) 0 else if (p.resource.reaction == .hit) 99 else 3) or
                a2.owner != @as(u16, if (idle) p.resource.record.target else p.resource.record.issuer)) return error.StaleS2ContactHost;
            _ = try p.v.currentIssuer();
        };
        try p.pool.check();
    }
    /// The caller owns BC440/BC528 selection. Do not present a provisional
    /// contact from a held/incomplete numerical list. An old package without
    /// the native surface is still loadable but cannot admit this movement.
    pub fn begin(p: *Contact, v: *ko.View, pool: *FixedPool) !bool {
        return p.beginOwned(v, pool, null, null, null);
    }
    pub fn beginOwned(p: *Contact, v: *ko.View, pool: *FixedPool, owner: ?*const anyopaque, issuer_idle: ?[*]const vm.Instruction, target_idle: ?[*]const vm.Instruction) !bool {
        const q = v.list;
        const t = v.selected;
        if (p.anchor != null or t.owner != q or t.index >= 30 or q.contact_nodes & (@as(u30, 1) << @intCast(t.index)) != 0) return error.StaleS2ContactHost;
        const m = try q.incomingPrograms(t);
        if (q.playback_owner != owner or (owner == null and (issuer_idle != null or target_idle != null))) return error.StaleS2PlaybackCoordinator;
        if (t.index != 0 and owner == null) return error.UnboundS2EarlierPlayback; // no earlier record released by this prefix
        if (q.phase != .list_exhausted and q.phase != .no_living_enemies) return error.S2ActionListHeld;
        try rowCheck(q, v);
        try pool.check();
        if (v.particles != pool.cells) return error.StaleS2ContactHost;
        const i = m.record.issuer;
        const j = m.record.target;
        const a = &v.runtime.actors[i];
        const target = &v.runtime.actors[j];
        if ((v.rows[i].flags & 1) == 0 or a.highlights != 0 or target.highlights != 0) return false;
        if (a.movement != null or (a.machine != null and !a.machine.?.halted and a.machine.?.instructions.ptr != issuer_idle) or (target.machine != null and !target.machine.?.halted and target.machine.?.instructions.ptr != target_idle)) return error.UnboundS2PriorActorProgram;
        const e = q.b.area.enemies[(try q.b.encounter.at(m.enemy.ordinal)).slots[m.enemy.physical].?.profile].programs.?;
        const lift = e.lift orelse return error.UnboundS2Ground;
        const g = q.b.area.ground(q.b.encounter.*);
        if (q.flags & 0x02000000 == 0 and g == null) return error.UnboundS2Ground;
        // Reject unsupported paths before taking an actor, not after mutating
        // it. Scope: first ordinary P1 with at most two fixed palette effects.
        // The initial synchronous dispatch may take ownership only when its
        // first yield is completely bound BEFORE any mutation of a live row.
        const opening = m.attack.steps;
        if (opening.len < 4 or opening[0].cue != .busy or !std.meta.eql(opening[0].cue.busy, f.Mask{ .set = true, .other = false, .bits = 1 }) or opening[1].cue != .busy or !std.meta.eql(opening[1].cue.busy, f.Mask{ .set = true, .other = true, .bits = 8 }) or opening[2].cue != .sequence or (opening[3].cue != .wait_sequence and opening[3].cue != .delay)) return error.UnboundS2ContactInstruction;
        var ns: usize = 0;
        var np: usize = 0;
        for (m.attack.steps) |s| switch (s.cue) {
            .sound => ns += 1,
            .particle => np += 1,
            .handoff => return error.UnboundS2ContactInstruction,
            .motion => |x| if (x.mode != 6 or x.velocity[2] == 99) {
                return error.UnboundS2ContactInstruction;
            },
            else => {},
        };
        if (np > 2 or ns > 15) return error.UnboundS2ContactInstruction;
        if (m.reaction == .hit and ((v.rows[j].status ^ m.record.after.status) & ~@as(u32, 0x08800000)) != 0) return error.UnboundS2ContactDisplay;
        // Ensure actually performed recipient prefix has the source-specific
        // boundary below. The rest remains the owner of the existing P3/P8.
        _ = try m.firstRecipientPose();
        var rec_code: [128]vm.Instruction = undefined;
        var rec_len: usize = 0;
        var boundary: Boundary = .recipient_motion;
        if (m.reaction == .hit) {
            var selected = false;
            var external = false;
            const plan = m.reaction.hit;
            for (plan.steps) |s| {
                if (rec_len == rec_code.len) return error.UnboundS2ContactInstruction;
                rec_code[rec_len] = switch (s.op) {
                    .sequence => |id| blk: {
                        if (selected or id != m.active.hit_clip.id) return error.UnboundS2ContactInstruction;
                        selected = true;
                        break :blk instruction(.{ .sequence = id });
                    },
                    .signal => |mask| if (!selected) instruction(.{ .signal = .{ .set = mask.set, .other = mask.other, .bits = mask.bits } }) else return error.UnboundS2ContactInstruction,
                    .busy => |mask| if (!selected and mask.bits <= 255) instruction(.{ .busy = .{ .set = mask.set, .other = mask.other, .bits = mask.bits } }) else return error.UnboundS2ContactInstruction,
                    .sound => |n| blk: {
                        ns += 1;
                        if (selected or ns > 16) return error.UnboundS2ContactInstruction;
                        break :blk instruction(.{ .sound = n });
                    },
                    .queue_number, .child => blk: {
                        if (!selected) return error.UnboundS2ContactInstruction;
                        external = true;
                        boundary = if (s.op == .child) .recipient_child else .recipient_number;
                        break :blk .{ .command = .{ .effect = .{ .id = "s2-unbound-recipient-effect", .binding = .self } } };
                    },
                    else => return error.UnboundS2ContactInstruction,
                };
                rec_len += 1;
                if (external) {
                    const number_then_children = boundary == .recipient_number and rec_len < plan.steps.len and plan.steps[rec_len].op == .child;
                    if (boundary == .recipient_child or number_then_children) {
                        // The ORIGINAL consecutive op32s share one dispatch. Keep the
                        // next actual PC as an explicit hold, never as a fake halt.
                        while (rec_len < plan.steps.len and plan.steps[rec_len].op == .child) {
                            if (rec_len >= rec_code.len - 1) return error.UnboundS2ContactInstruction;
                            rec_code[rec_len] = rec_code[rec_len - 1];
                            rec_len += 1;
                        }
                        if (rec_len >= plan.steps.len or rec_len >= rec_code.len) return error.UnboundS2ContactInstruction;
                        rec_code[rec_len] = .{ .command = .{ .effect = .{ .id = "s2-pending-recipient-continuation", .binding = .self } } };
                        rec_len += 1;
                    }
                    break;
                }
            }
            if (!external) return error.UnboundS2ContactInstruction;
        } else {
            const tr = m.reaction.miss;
            if (tr.steps.len < 3 or tr.steps[0].cue != .sequence or tr.steps[1].cue != .motion or tr.steps[1].cue.motion.mode != 5 or tr.steps[1].cue.motion.velocity[2] == 99 or tr.steps[2].cue != .wait_motion) return error.UnboundS2ContactInstruction;
            for (tr.steps, 0..) |st, k| rec_code[k] = instruction(st.cue);
            rec_len = tr.steps.len;
        }
        p.* = .{ .driver = owner, .peer_idle = target_idle, .anchor = p, .v = v, .rt = v.runtime, .body = v.runtime.actors.ptr, .rows = v.rows.ptr, .ticket = t, .resource = m, .pool = pool, .cells = pool.cells, .ground = g, .lift = lift, .phase = .callback };
        @memcpy(p.recipient_code[0..rec_len], rec_code[0..rec_len]);
        p.recipient_len = rec_len;
        p.boundary = boundary;
        for (m.attack.steps, 0..) |s, k| p.code[k] = instruction(s.cue);
        // BDE54 clears low nine, BF590 clears high four; it also snapshots
        // the OTHER actor's current XYZ. Mode6 uses this, not a later target.
        a.signals &= 0x0e00;
        a.owner = j;
        v.rows[i].target_q12 = target.position_q12;
        v.rows[i].flags |= 2;
        v.rows[i].program_id = 1;
        a.machine = vm.Machine.init(.{ .id = "s2.ordinary.issuer", .instructions = p.code[0..m.attack.steps.len] }, i);
        try a.machine.?.dispatch(p.host());
        q.contact_nodes |= @as(u30, 1) << @intCast(t.index);
        return true;
    }
    /// C9DBC selects the resident corpse holder, but only the real list
    /// owner can dispatch it, once this exact recipient's P8 has halted.
    pub fn bindKnockout(p: *Contact, owner: *const anyopaque, ticket: forms.actions.Ticket, corpse_source: u32) !void {
        try p.check();
        const r = p.resource.record;
        if (p.driver != owner or p.corpse_source != null or p.receipt != null or p.tail != null or
            !std.meta.eql(p.ticket, ticket) or corpse_source != 0x800ee6b8 or p.resource.reaction != .hit or
            r.after.hp != 0 or r.after.status != 0x00800000) return error.UnboundS2RecipientKnockout;
        _ = try p.resource.active.corpseSequence();
        p.corpse_source = corpse_source;
    }

    fn idleEligible(p: *const Contact, id: u8, status: u32) bool {
        return if (id == p.resource.record.target and p.corpse_source != null)
            status == 0x00800000
        else
            status & ~@as(u32, 0x08000000) == 0;
    }

    /// Continue the already performed P3, not another impact or a fresh pose.
    /// Older packets with no proven neutral PLAY selector hold here. The
    /// resident coordinator and other compact actors are NOT advanced by us.
    pub fn resumeMiss(p: *Contact) !void {
        try p.check();
        if (p.phase != .first_pose or p.resource.reaction != .miss or p.tail != null) return error.S2ContactNotContinuable;
        _ = try p.v.currentIssuer();
        if (p.v.camera == null) return error.UnboundS2ReturnCamera;
        if (p.v.party_updates != true) return error.UnboundS2PartyPlaybackPass;
        const m = p.resource;
        if (m.active.neutral_idle == null or m.reaction.miss.find(0) == null or
            p.v.rows[m.record.target].status & ~@as(u32, 0x08000000) != 0) return error.UnboundS2RecipientIdle;
        const current = try p.v.list.incomingPrograms(p.ticket);
        if (current.active != m.active or current.attack != m.attack or current.reaction != .miss or current.reaction.miss != m.reaction.miss) return error.StaleS2ContactHost;
        const back = try p.returnProgram();
        if (m.reaction.miss.steps[m.reaction.miss.steps.len - 1].cue.halt != 0) return error.UnboundS2ReturnProgram;
        for (m.reaction.miss.steps) |st| switch (st.cue) {
            .motion => |x| if ((x.mode != 5 and x.mode != 7) or x.velocity[2] == 99) return error.UnboundS2ReturnProgram,
            .wait_signal => |mask| if (!mask.other or !mask.set or (mask.bits != 2 and mask.bits != 4)) return error.UnboundS2ReturnProgram,
            .busy, .signal, .sequence, .delay, .wait_sequence, .wait_motion, .halt => {},
            else => return error.UnboundS2ReturnProgram,
        };
        const a = p.recipient();
        if (a.machine == null or a.machine.?.instructions.ptr != &p.recipient_code or a.owner != m.record.issuer or p.v.rows[m.record.target].program_id != 3) return error.StaleS2ContactHost;
        p.tail = .{ .back = back };
        p.phase = .graphics;
    }
    fn returnProgram(p: *Contact) !*const f.Track {
        const m = p.resource;
        const pick = try p.v.list.b.encounter.at(m.enemy.ordinal);
        const bank = &p.v.list.b.area.enemies[pick.slots[m.enemy.physical].?.profile].programs.?;
        const back = for (bank.acts) |*tr| {
            if (tr.id == 5) break tr;
        } else return error.UnboundS2ReturnProgram;
        var fx: usize = 0;
        var sound: usize = 0;
        // All callbacks below are source dispatch; reject unknown continuations
        // before mutating even the ordinary target's live row.
        for ([2]*const f.Track{ m.attack, back }) |track| for (track.steps) |step| switch (step.cue) {
            .particle => fx += 1,
            .sound => sound += 1,
            .motion => |x| if (x.velocity[2] == 99 or x.mode != if (track == back) @as(u8, 7) else 6) return error.UnboundS2ReturnProgram,
            .handoff => if (track != back) return error.UnboundS2ReturnProgram,
            else => {},
        };
        if (fx > p.fixed.len or sound > p.cues.len or m.attack.steps[m.attack.steps.len - 1].cue.halt != 1 or back.steps[back.steps.len - 1].cue.halt != 0) return error.UnboundS2ReturnProgram;
        return back;
    }
    fn issuerTrack(p: *const Contact) *const f.Track {
        if (p.tail) |t| if (t.return_at != null) return t.back;
        return p.resource.attack;
    }
    // BF274, after the ordinary received miss started the target's P3.
    fn returnCallback(p: *Contact) !void {
        const t = &p.tail.?;
        if (t.return_at != null) return;
        const a = p.actor();
        const r = p.resource.record;
        if (a.signals & 0x81 == 0x81) return error.UnboundS2EvadeOverride;
        if (a.signals & 4 == 0) return;
        if (p.issued_signals & 4 == 0) return error.UnownedS2ContactSignal;
        if (p.v.rows[r.issuer].status & 0x800000 != 0) return error.UnboundS2KnockedOutIssuer;
        const camera = p.v.camera orelse return error.UnboundS2ReturnCamera;
        const reset_camera = camera.flags & 0x40000 != 0 and camera.issuer == r.issuer;
        if (reset_camera and (p.driver == null or p.v.return_camera == null or p.driver != p.v.return_camera.?.owner)) return error.UnboundS2ReturnCamera;
        errdefer p.phase = .held;
        // BF31C..354 dispatches the issuer's physical directory[5] directly,
        // keeping the prior peer; the raw current-program ID is therefore 99.
        for (t.back.steps, 0..) |st, k| p.code[k] = instruction(st.cue);
        t.return_at = p.callback;
        a.signals &= 0x0fff;
        const row = &p.v.rows[r.issuer];
        row.target_q12 = p.recipient().position_q12;
        row.flags |= 2;
        row.program_id = 99;
        a.machine = vm.Machine.init(.{ .id = "s2.ordinary.return", .instructions = p.code[0..t.back.steps.len] }, r.issuer);
        try a.machine.?.dispatch(p.host());
        if (reset_camera) try p.v.return_camera.?.apply(p.v.return_camera.?.owner, r.issuer);
    }
    /// The hit receiver is already stopped at the original opcode, not a
    /// second command which a caller may append or execute out of order.
    /// C1160/C11B4 need the BF group-1 resource (+3508) and this PLAY
    /// piece's anchor BEFORE D2ED4 tries the shared 24-slot pool. Neither
    /// missing prerequisite becomes a fake success on a full pool.
    pub fn pendingRecipientChild(p: *Contact) !?ChildRequest {
        try p.check();
        if (p.phase != .first_pose or p.resource.reaction != .hit or p.boundary != .recipient_child) return null;
        const r = p.resource.record;
        const a = p.recipient();
        if (a.machine == null or a.machine.?.instructions.ptr != &p.recipient_code or
            a.owner != r.issuer or p.v.rows[r.target].program_id != 99 or !a.machine.?.resuming_command or a.machine.?.pc >= p.recipient_len) return error.StaleS2ContactHost;
        const s = p.resource.reaction.hit.steps[a.machine.?.pc];
        const c = p.recipient_clip orelse return error.StaleS2ContactHost;
        if (s.op != .child or c.sequence.id != a.animation or c.index != a.frame or c.remaining != a.frame_remaining) return error.StaleS2ContactHost;
        return .{ .ticket = p.ticket, .source_pc = p.resource.reaction.hit.program + 2 * @as(u32, s.word), .sprite_extent_lba = p.resource.active.lba, .sequence = c.sequence.id, .piece = c.frame().piece, .child = s.op.child, .pool = p.pool };
    }
    fn effectContext(p: *Contact, rng: *Draws) !EffectContext {
        const q = p.v.list;
        if (q.random_owner != @as(*const anyopaque, @ptrCast(rng)) or !rng.valid() or rng.bios_state == null) return error.StaleS2ChildDraws;
        const child_bank = if (q.b.child_bank) |*bank| bank else return error.UnboundS2ChildBank;
        if (p.v.registered_children != child_bank) return error.UnboundS2ChildBank;
        const rules = if (child_bank.resident) |*v| v else return error.UnboundS2ResidentEffects;
        const bank = p.v.effect_banks orelse return error.UnboundS2ResidentEffects;
        if (!bank.live(q) or p.v.resident_fx != rules or p.v.effect_updates != true) return error.UnboundS2ResidentEffects;
        return .{ .bank = bank, .rules = rules, .rng = rng };
    }

    /// VC02's number is the first parked effect, before the op32s. A
    /// full bank leaves the VM parked on this original op33 without
    /// allocating children, moving actors, or advancing the RNG.
    pub fn resumeFirstNumber(p: *Contact, rng: *Draws) !void {
        try p.check();
        if (p.driver == null or p.phase != .first_pose or p.resource.reaction != .hit or p.boundary != .recipient_number or
            p.early_number_done or p.early_number != null or p.effects != null or p.tail != null) return error.S2ContactNotContinuable;
        const current = try p.v.list.incomingPrograms(p.ticket);
        if (current.active != p.resource.active or current.reaction != .hit or current.reaction.hit != p.resource.reaction.hit) return error.StaleS2ContactHost;
        const r = current.record;
        const a = p.recipient();
        const m = a.machine orelse return error.StaleS2ContactHost;
        const steps = current.reaction.hit.steps;
        if (m.instructions.ptr != &p.recipient_code or !m.resuming_command or a.owner != r.issuer or
            p.v.rows[r.target].program_id != 99 or m.pc + 1 >= p.recipient_len or
            steps[m.pc].op != .queue_number or steps[m.pc + 1].op != .child) return error.S2ContactNotContinuable;
        const args = steps[m.pc].op.queue_number;
        if (args[0] != 0 or args[1] != 0) return error.UnboundS2DisplayStyle;
        const x = try p.effectContext(rng);
        p.early_number = x;
        defer p.early_number = null;
        try a.machine.?.dispatch(p.host());
        if (a.machine.?.pc == m.pc and a.machine.?.resuming_command) return error.S2FirstNumberBankFull;
        if (a.machine.?.pc != m.pc + 1 or !a.machine.?.resuming_command) {
            p.phase = .held;
            return error.StaleS2ContactHost;
        }
        p.early_number_done = true;
        p.boundary = .recipient_child;
    }

    /// Resume ONLY the blocked group-1 run in its existing BF590 machine.
    /// BC528's external choices and the live BF registration are not inferred
    /// from a package. No second damage, award, record release, or field tick.
    pub fn resumeChildren(p: *Contact, rng: *Draws) !*const ChildBurst {
        const req = (try p.pendingRecipientChild()) orelse return error.S2ContactNotContinuable;
        const q = p.v.list;
        const current = try q.incomingPrograms(req.ticket);
        if (current.active != p.resource.active or current.reaction != .hit or current.reaction.hit != p.resource.reaction.hit) return error.StaleS2ContactHost;
        const bank = if (q.b.child_bank) |*b| b else return error.UnboundS2ChildBank;
        if (p.v.registered_children != bank) return error.UnboundS2ChildBank;
        const sample = p.depth orelse return error.UnboundS2ChildTransform;
        const camera = p.v.child_camera orelse return error.UnboundS2ChildTransform;
        const row = p.v.rows[p.resource.record.target];
        const input = row.depth_inputs orelse return error.UnboundS2ChildTransform;
        if (!sample.live(camera, p.recipient().position_q12, input, p.callback)) return error.StaleS2ChildTransform;
        const anchor = try current.active.hitAnchor(req.piece);
        if (row.scratch[0] == 98 or row.scratch[0] == 99) return error.UnboundS2ChildStyle;
        if (q.random_owner != @as(*const anyopaque, @ptrCast(rng)) or !rng.valid() or rng.bios_state == null) return error.StaleS2ChildDraws;
        const steps = current.reaction.hit.steps;
        const first = p.recipient().machine.?.pc;
        var last = first;
        var needed: usize = 0;
        var free: usize = 0;
        for (p.pool.cells) |cell| if (cell.flags & 2 == 0 and cell.handle == 0) {
            free += 1;
        };
        while (last < steps.len and steps[last].op == .child) : (last += 1) {
            if (last - first >= 16) return error.UnboundS2ChildRun;
            const op = steps[last].op.child;
            if (op.group != 1 or op.selector_word >= 32768 or op.selector_word % 256 / 3 >= 6) return error.UnboundS2ChildBank;
            _ = try bank.visual(op.resource);
            if (last - first < free and bank.scripts[op.selector_word % 256 / 3].random_angle) needed += 1;
        }
        if (last == first or last + 1 != p.recipient_len) return error.StaleS2ContactHost;
        if (needed > std.math.maxInt(usize) - rng.cursor) return error.RandomInputExhausted;
        const pos = sample.locate(anchor.xy);
        // Preparation rejects above remain retryable. Once the resident
        // machine starts dispatch, an unexpected failure cannot replay it.
        errdefer p.phase = .held;
        p.burst = .{ .ticket = req.ticket, .pass = p.callback, .actor_lba = req.sprite_extent_lba, .attachment = anchor, .depth = sample.depth, .before = rng.cursor, .after = rng.cursor };
        p.births = .{ .bank = bank, .rng = rng, .last = last, .position = pos };
        defer p.births = null;
        try p.recipient().machine.?.dispatch(p.host());
        const machine = p.recipient().machine.?;
        if (machine.pc != last or !machine.resuming_command or p.burst.?.count != last - first) return error.StaleS2ContactHost;
        p.burst.?.after = rng.cursor;
        p.burst_word = rng.bios_state;
        p.burst_fixed_pass = p.pool.passes;
        p.burst.?.next_pc = current.reaction.hit.program + 2 * @as(u32, steps[last].word);
        p.phase = .child_boundary;
        return &p.burst.?;
    }
    fn childCommand(p: *Contact) !bool {
        const bound = p.births orelse return false;
        const m = p.recipient().machine.?;
        if (m.pc == bound.last) return false;
        const step = p.resource.reaction.hit.steps[m.pc];
        const op = step.op.child;
        const id: u8 = @intCast(op.selector_word % 256 / 3);
        const script = bound.bank.scripts[id];
        const visual = try bound.bank.visual(op.resource);
        const slot = try p.pool.claim(.{ .delay = op.delay, .remaining = script.active_ticks, .child = .{ .visual = visual, .script = id, .position = bound.position, .offset = .{ @truncate(op.offset[0]), @truncate(op.offset[1]) }, .scale_q12 = switch (op.selector_word % 256 % 3) {
            1 => 2730,
            2 => 6144,
            else => 4096,
        }, .angle_q12 = 0 } });
        var angle: ?u32 = null;
        if (slot) |i| {
            // C122C branches on failure BEFORE C1360; the selector alone
            // cannot spend a draw. No inherited 98/99 palette/angle guess.
            angle = if (script.random_angle) ((@as(u32, try bound.rng.next()) * 4097) >> 15) << 12 else 0;
            p.pool.managed[i].?.child.?.angle_q12 = angle.?;
        }
        const b = &p.burst.?;
        b.rows[b.count] = .{ .source_pc = p.resource.reaction.hit.program + 2 * @as(u32, step.word), .slot = slot, .handle = if (slot) |i| p.cells[i].handle else null, .visual = visual, .script = id, .position = bound.position, .angle_q12 = angle, .delay = op.delay };
        b.count += 1;
        return true;
    }
    /// Continue the very same resident dispatch, without inserting a graphics
    /// pass between op32, op46/48 and the original number attempt.
    pub fn resumeHit(p: *Contact, rng: *Draws) !void {
        try p.check();
        if (p.phase != .child_boundary or p.effects != null or p.tail != null or p.resource.reaction != .hit) return error.S2ContactNotContinuable;
        const q = p.v.list;
        const m = try q.incomingPrograms(p.ticket);
        if (m.active != p.resource.active or m.reaction != .hit or m.reaction.hit != p.resource.reaction.hit or (p.driver == null and !std.meta.eql(p.v.selected, p.ticket))) return error.StaleS2ContactHost;
        if (q.random_owner != @as(*const anyopaque, @ptrCast(rng)) or rng.cursor != p.burst.?.after or rng.bios_state == null or rng.bios_state != p.burst_word or !rng.valid() or p.pool.passes != p.burst_fixed_pass) return error.StaleS2ChildDraws;
        const effects = try p.effectContext(rng);
        if (p.v.camera == null or p.v.party_updates != true or (p.corpse_source == null and m.active.neutral_idle == null) or
            m.active.evade == null or m.active.evade.?.find(0) == null or
            !p.idleEligible(m.record.target, p.v.rows[m.record.target].status)) return error.UnboundS2RecipientIdle;
        _ = try p.v.currentIssuer();
        const back = try p.returnProgram();
        const a = p.recipient();
        if (a.machine == null or a.machine.?.instructions.ptr != &p.recipient_code or a.owner != m.record.issuer or !a.machine.?.resuming_command or p.v.rows[m.record.target].program_id != 99) return error.StaleS2ContactHost;
        const plan = m.reaction.hit;
        const first = a.machine.?.pc;
        if (first + 1 != p.recipient_len or plan.steps.len > p.recipient_code.len or plan.program + 2 * @as(u32, plan.steps[first].word) != p.burst.?.next_pc) return error.StaleS2ContactHost;
        const initial = plan.steps[first].op;
        if (initial != .spray and initial != .plume) return error.UnboundS2RecipientTail;
        var compiled: [128]vm.Instruction = undefined;
        const marker = vm.Instruction{ .command = .{ .effect = .{ .id = "s2.recipient.op", .binding = .self } } };
        // Only an ordinary contiguous birth/number prefix while seq1 is
        // published, followed by the actual bound movement/fade/idle tail.
        var later = false;
        var numbered = p.early_number_done;
        var number_in_tail = false;
        var sound: usize = 0;
        for (plan.steps[first..], first..) |st, k| {
            compiled[k] = switch (st.op) {
                .spray => |x| blk: {
                    if (later or number_in_tail or x.magnitude[0] <= 0) return error.UnboundS2RecipientTail;
                    break :blk marker;
                },
                .plume => |x| blk: {
                    if (later or number_in_tail or x.parameter <= 0 or x.parameter > 255) return error.UnboundS2RecipientTail;
                    break :blk marker;
                },
                .queue_number => |args| blk: {
                    if (later or numbered or args[0] != 0 or args[1] != 0 or a.signals & 0x800 != 0 or m.record.amount & 0x8000 != 0) return error.UnboundS2RecipientTail;
                    numbered = true;
                    number_in_tail = true;
                    break :blk marker;
                },
                .motion => |x| blk: {
                    later = true;
                    if (!numbered or x.mode != 5 or x.ticks < 2 or x.parameters[5] == 99) return error.UnboundS2RecipientTail;
                    break :blk instruction(.{ .motion = .{ .mode = x.mode, .ticks = x.ticks, .offset = x.parameters[0..3].*, .velocity = x.parameters[3..6].* } });
                },
                .delay => |n| instruction(.{ .delay = n }),
                .wait_motion => instruction(.wait_motion),
                .tint, .reset_tint, .object_offset => marker,
                .sequence => |id| blk: {
                    if (id != 0) return error.UnboundS2RecipientTail;
                    break :blk instruction(.{ .sequence = id });
                },
                .signal => |x| instruction(.{ .signal = .{ .bits = x.bits, .set = x.set, .other = x.other } }),
                .busy => |x| blk: {
                    if (x.bits > 255) return error.UnboundS2RecipientTail;
                    break :blk instruction(.{ .busy = .{ .bits = x.bits, .set = x.set, .other = x.other } });
                },
                .sound => |x| blk: {
                    sound += 1;
                    break :blk instruction(.{ .sound = x });
                },
                .halt => |h| if (h == 0 and numbered and later) .halt else return error.UnboundS2RecipientTail,
                else => return error.UnboundS2RecipientTail,
            };
        }
        if (sound != 0) return error.UnboundS2RecipientTail;
        _ = try p.hitAnchor();
        errdefer p.phase = .held;
        @memcpy(p.recipient_code[first..plan.steps.len], compiled[first..plan.steps.len]);
        p.effects = effects;
        p.tail = .{ .back = back };
        p.recipient_len = plan.steps.len;
        a.machine.?.instructions = p.recipient_code[0..p.recipient_len];
        try a.machine.?.dispatch(p.host());
        p.phase = .graphics;
    }
    fn hitAnchor(p: *Contact) ![3]i16 {
        const sample = p.depth orelse return error.UnboundS2ChildTransform;
        const row = p.v.rows[p.resource.record.target];
        const a = p.recipient();
        const clip = p.recipient_clip orelse return error.StaleS2ChildTransform;
        if (a.animation != p.resource.active.hit_clip.id or clip.sequence.id != a.animation or clip.index != a.frame or clip.remaining != a.frame_remaining or !sample.live(p.v.child_camera orelse return error.UnboundS2ChildTransform, a.position_q12, row.depth_inputs orelse return error.UnboundS2ChildTransform, p.callback)) return error.StaleS2ChildTransform;
        return sample.locate((try p.resource.active.hitAnchor(clip.frame().piece)).xy);
    }
    fn queueNumber(p: *Contact, x: EffectContext, pc: u32) !bool {
        const a = p.recipient();
        const row = &p.v.rows[p.resource.record.target];
        if (row.amount != p.receipt.?.visual_amount or a.signals & 0x800 != 0) return error.UnboundS2DisplayStyle;
        return x.bank.number(x.rules, pc, row.amount, try p.hitAnchor(), p.depth.?.pose.scale[0]);
    }
    fn earlyNumberCommand(p: *Contact, x: EffectContext) !bool {
        const plan = p.resource.reaction.hit;
        const st = plan.steps[p.recipient().machine.?.pc];
        if (st.op != .queue_number) return false;
        return p.queueNumber(x, plan.program + 2 * @as(u32, st.word));
    }
    fn primitiveCommand(p: *Contact) !bool {
        const x = p.effects.?;
        const row = &p.v.rows[p.resource.record.target];
        const plan = p.resource.reaction.hit;
        const st = plan.steps[p.recipient().machine.?.pc];
        const pc = plan.program + 2 * @as(u32, st.word);
        switch (st.op) {
            .spray => |op| try x.bank.spray(x.rules, pc, op, try p.hitAnchor(), x.rng),
            .plume => |op| try x.bank.plume(x.rules, pc, op, try p.hitAnchor(), x.rng),
            .queue_number => return p.queueNumber(x, pc),
            .tint => |v| row.tint = v,
            .reset_tint => row.tint = null,
            .object_offset => |xy_off| row.object_offset = xy_off,
            else => return error.UnboundS2RecipientTail,
        }
        return true;
    }
    pub fn takeMissRelease(p: *Contact) !?MissRelease {
        try p.check();
        if (p.resource.reaction != .miss) {
            return null;
        }
        return p.takePairRelease();
    }
    pub fn takePairRelease(p: *Contact) !?PairRelease {
        try p.check();
        if (p.phase == .released) return error.StaleS2ContactHost;
        if (p.phase != .pair_done) return null;
        const t = p.tail.?;
        if (p.driver != null) {
            if (!p.issuer_detached or !p.target_detached) return error.StaleS2ContactHost;
        } else if (p.actor().machine == null or !p.actor().machine.?.halted or p.actor().machine.?.pc != t.back.steps.len - 1 or p.actor().movement != null) return error.StaleS2ContactHost;
        const mask = @as(u30, 1) << @intCast(p.ticket.index);
        if (p.v.list.released_contacts & mask != 0) return error.StaleS2ContactHost;
        p.v.list.released_contacts |= mask;
        p.phase = .released;
        return .{ .ticket = p.ticket, .return_source = t.back.source, .neutral_source = if (p.corpse_source == null) p.resource.active.neutral_idle.? else null, .corpse_source = p.corpse_source, .return_at = t.return_at.?, .target_halted_at = t.target_halt.?, .issuer_halted_at = t.issuer_halt.?, .coordinator_written = t.coordinator_written };
    }
    fn host(p: *Contact) vm.Host {
        return .{ .context = p, .command = command, .ready = ready };
    }
    fn select(a: *actors.Actor, out: *?f.Cursor, c: f.Sequence) !void {
        out.* = try .start(c);
        publish(a, out.*.?);
    }
    fn publish(a: *actors.Actor, c: f.Cursor) void {
        a.animation = c.sequence.id;
        a.frame = c.index;
        a.frame_remaining = c.remaining;
        a.animating = c.playing;
    }
    fn xy(z: i32) i32 {
        return @divTrunc(z, 4096);
    }
    fn terrain(p: *Contact, x: i32, y: i32) !i32 {
        return if (p.v.list.flags & 0x02000000 != 0) 0 else (p.ground orelse return error.UnboundS2Ground).at(x, y);
    }
    fn motion(p: *Contact, id: u16, m: vm.Motion) !void {
        const a = p.subject(id, .self);
        var dest = switch (m.anchor) {
            .self => a.position_q12,
            .owner => p.v.rows[id].target_q12,
            .home => a.home_q12,
            else => return error.UnboundS2ContactInstruction,
        };
        for (&dest, m.offset) |*d, o| d.* +%= @as(i32, o) << 12;
        if (p.v.list.flags & 0x02000000 == 0) dest[2] = (try p.terrain(xy(dest[0]), xy(dest[1])) +% m.offset[2]) << 12;
        var vel = m.velocity_q12;
        // C01BC..02C0: the Y velocity is derived from integer X/Y deltas
        // only when vx!=0, vy==0, dx!=0 and the actor isn't stationary in X.
        const dx = xy(dest[0]) - (a.position_q12[0] >> 12);
        const dy = xy(dest[1]) - (a.position_q12[1] >> 12);
        if (vel[0] != 0 and vel[1] == 0 and dest[0] != a.position_q12[0] and dx != 0) {
            const numerator = vel[0] *% dy;
            if (numerator == std.math.minInt(i32) and dx == -1) return error.UnboundS2ActionMotion;
            const v = @divTrunc(numerator, dx);
            const mag = if (v < 0) -%v else v;
            vel[1] = if (dest[1] > a.position_q12[1]) mag else -%mag;
        }
        const n: i32 = m.updates;
        const denom = @divExact(n * (n - 1), 2);
        for (0..3) |k| a.acceleration_q12[k] = @divTrunc(dest[k] -% a.position_q12[k] -% vel[k] *% n, denom);
        a.velocity_q12 = vel;
        a.movement = .{ .destination = dest, .remaining = m.updates };
        if (vel[2] > 0) a.signals |= 0x200;
    }
    fn ready(ctx: *anyopaque, id: u16, c: vm.Condition) anyerror!bool {
        const p: *Contact = @ptrCast(@alignCast(ctx));
        if (id == p.resource.record.target and c == .signal_set and c.signal_set.target == .owner and p.tail != null and
            p.actor().signals & c.signal_set.bits != 0 and p.issued_signals & c.signal_set.bits == 0) return error.UnownedS2ContactSignal;
        return switch (c) {
            .animation_done => if (if (id == p.resource.record.issuer) p.clip else p.recipient_clip) |clip| !clip.playing else error.UnboundS2ContactInstruction,
            .movement_done => p.subject(id, .self).movement == null,
            .signal_set => |v| p.subject(id, v.target).signals & v.bits != 0,
            .signal_clear => |v| p.subject(id, v.target).signals & v.bits == 0,
            else => error.UnboundS2ContactInstruction,
        };
    }
    fn command(ctx: *anyopaque, id: u16, c: vm.Command, resuming: bool) anyerror!bool {
        const p: *Contact = @ptrCast(@alignCast(ctx));
        const issuer = id == p.resource.record.issuer;
        const a = p.subject(id, .self);
        // Only the original parked recipient command can be resumed.
        if (!issuer and c == .effect) {
            if (p.early_number) |x| return p.earlyNumberCommand(x);
            return if (p.effects != null) p.primitiveCommand() else p.childCommand();
        }
        if (resuming) return error.StaleS2ContactHost;
        switch (c) {
            .animation => |seq| {
                const clip = if (issuer) p.issuerTrack().find(@intCast(seq)) else if (p.resource.reaction == .miss) p.resource.reaction.miss.find(@intCast(seq)) else if (seq == p.resource.active.hit_clip.id) p.resource.active.hit_clip else if (p.effects != null and seq == 0) p.resource.active.evade.?.find(0) else null;
                try select(a, if (issuer) &p.clip else &p.recipient_clip, clip orelse return error.UnboundS2ContactInstruction);
            },
            .motion => |m| try p.motion(id, m),
            .signal_set, .signal_clear => |mask| {
                const sub = p.subject(id, mask.target);
                if (c == .signal_set) sub.signals |= mask.bits else sub.signals &= ~mask.bits;
                if (issuer and mask.target == .self) {
                    if (c == .signal_set) p.issued_signals |= mask.bits else p.issued_signals &= ~mask.bits;
                }
                if (issuer and mask.target == .self and mask.bits & p.resource.waitMask() != 0) p.issuer_latch = if (c == .signal_set) a.machine.?.pc else null;
            },
            .highlight => |m| {
                const s = p.subject(id, m.target);
                if (m.set) s.highlights |= m.bits else s.highlights &= ~m.bits;
                if (p.tail) |*t| {
                    if (!m.set and m.target == .self) {
                        if (issuer and t.return_at != null and m.bits & 1 != 0) t.cleared_enemy = true;
                        if (!issuer and m.bits & 8 != 0) t.cleared_party = true;
                    }
                }
            },
            .hold_coordinator_dispatch => |hold| {
                const t = &p.tail.?;
                if (id == try p.v.currentIssuer()) {
                    p.v.may_advance_record = !hold;
                    t.coordinator_written = true;
                }
            },
            .sound => |cue| {
                p.cues[p.cue_count] = cue;
                p.cue_count += 1;
            }, // actual request, no sound playback claim
            .effect => {
                if (p.v.list.flags & 0x02000000 == 0) {
                    const x = p.issuerTrack().steps[a.machine.?.pc].cue.particle;
                    const sx: i16 = @truncate((a.position_q12[0] >> 12) + x.offset[0]);
                    const sy: i16 = @truncate((a.position_q12[1] >> 12) + x.offset[1]);
                    p.fixed[p.fixed_count] = try p.pool.allocate(x.script, x.delay, .{ sx, sy, @truncate(try p.terrain(sx, sy)) });
                    p.fixed_count += 1;
                }
            },
            else => return error.UnboundS2ContactInstruction,
        }
        return true;
    }
    /// BF728 is an actual VM/physics pass. The ORIGINAL animation object
    /// advances separately, after the result callback, not at the top here.
    pub fn actorPass(p: *Contact) !void {
        try p.check();
        if (p.driver != null or p.phase != .actor) return error.S2ActorCallbackOrder;
        // A missing later surface sample is not another tick: never re-run
        // a partially performed actor instruction or position update.
        if (p.tail != null) {
            if (p.v.party_updates != true) return error.UnboundS2PartyPlaybackPass;
            if ((p.actor().signals ^ p.issued_signals) & 6 != 0) return error.UnownedS2ContactSignal;
        }
        errdefer p.phase = .held;
        if (p.tail != null) {
            // Actual ascending BF728 order; D0300 initializes the party's
            // visual-row lift (+5) to zero, unlike the enemy's sourced lift.
            try p.advanceActor(p.recipient(), 0);
        }
        try p.advanceActor(p.actor(), p.lift);
        if (p.tail != null) {
            const b = p.recipient();
            if (b.machine.?.halted) {
                const t = &p.tail.?;
                if (b.machine.?.pc != b.machine.?.instructions.len - 1 or !t.cleared_party or b.movement != null or p.v.rows[p.resource.record.target].status & ~@as(u32, 0x08000000) != 0) return error.UnboundS2RecipientIdle;
                if (t.target_halt == null) t.target_halt = p.callback + 1;
                // C9CA8/CA00C: ordinary no-selector party P0 is reselected on
                // the same resident pass, not an inferred freeze or RNG skip.
                const j = p.resource.record.target;
                const row = &p.v.rows[j];
                row.scratch = @splat(0);
                row.program_id = 0;
                row.flags |= 2;
                row.target_q12 = b.position_q12;
                b.signals &= 0x0fff;
                b.owner = j;
                b.machine = vm.Machine.init(.{ .id = "s2.ordinary.neutral", .instructions = &idle_code }, j);
                try b.machine.?.dispatch(p.host());
            }
        }
        // CFDA0 writes actor.drawable+18 before BE434 can replace its pose.
        // No camera/known drawable prior means the later op32 must hold.
        try p.captureDepth();
        p.callback += 1;
        if (p.tail) |*t| {
            if (p.actor().machine.?.halted) {
                if (p.actor().machine.?.pc != p.actor().machine.?.instructions.len - 1) return error.StaleS2ContactHost;
                p.v.rows[p.resource.record.issuer].scratch = @splat(0);
                if (t.return_at != null) {
                    if (t.target_halt == null or !t.cleared_enemy or p.actor().movement != null) return error.UnboundS2OverlappingProgram;
                    t.issuer_halt = p.callback;
                    // Immediate C9CA8 after this halt may use the shared RNG.
                    // Leave it to the real caller; never run an extra frame.
                    p.phase = .pair_done;
                    return;
                }
            }
        }
        p.phase = .callback;
    }
    fn captureDepth(p: *Contact) !void {
        if (!p.target_detached and ((p.tail == null and (p.boundary == .recipient_child or p.boundary == .recipient_number)) or
            (p.effects != null and p.recipient().machine.?.resuming_command)))
        {
            p.depth = null;
            // C573C..5798: a later P8 install also sets bit 2. It cannot
            // retroactively manufacture a depth for a prior ineligible row.
            const target_row = p.v.rows[p.resource.record.target];
            if (p.v.party_updates == true and target_row.flags & 2 != 0) if (p.v.child_camera) |cam| if (target_row.depth_inputs) |input| {
                p.depth = try attachment.Sample.capture(cam, p.recipient().position_q12, input, p.callback + 1);
            };
        }
    }
    // The shared list driver calls these per compact row, never once per
    // pair: a later action can run while an earlier issuer is still in P5.
    pub fn updateResidentActor(p: *Contact, id: u8) !void {
        try p.check();
        if (p.driver == null or p.phase != .actor) return error.S2ActorCallbackOrder;
        const issuer = id == p.resource.record.issuer;
        if (issuer and p.issuer_detached or !issuer and (id != p.resource.record.target or p.tail == null or p.target_detached)) return error.StaleS2ContactHost;
        if (!p.issuer_detached and (p.actor().signals ^ p.issued_signals) & 6 != 0) return error.UnownedS2ContactSignal;
        try p.advanceActor(if (issuer) p.actor() else p.recipient(), if (issuer) p.lift else 0);
    }
    pub fn residentReadyIdle(p: *Contact, id: u8) !bool {
        if (p.driver == null or p.phase != .actor) return error.S2ActorCallbackOrder;
        const issuer = id == p.resource.record.issuer;
        if (!issuer and id != p.resource.record.target) return error.StaleS2ContactHost;
        const a = if (issuer) p.actor() else p.recipient();
        if (a.machine == null or !a.machine.?.halted) return false;
        if (issuer and (p.tail == null or p.tail.?.return_at == null)) return false; // P1 halt1 waits for +116.
        const t = &p.tail.?;
        if (a.movement != null or a.machine.?.pc + 1 != a.machine.?.instructions.len or
            (if (issuer) !t.cleared_enemy or p.issuer_detached else !t.cleared_party or p.target_detached) or
            !p.idleEligible(id, p.v.rows[id].status)) return error.UnboundS2RecipientIdle;
        if (issuer) {
            p.issuer_detached = true;
            t.issuer_halt = p.callback + 1;
        } else {
            p.target_detached = true;
            t.target_halt = p.callback + 1;
        }
        return true;
    }
    pub fn finishResidentActorPass(p: *Contact) !void {
        try p.check();
        if (p.driver == null or p.phase != .actor) return error.S2ActorCallbackOrder;
        try p.captureDepth();
        p.callback += 1;
        p.phase = if (p.target_detached and p.issuer_detached) .pair_done else .callback;
    }
    // BBEF0 does not call the BBE08 per-actor +116 loop. A source-owned P5
    // can nevertheless still be in BF728 when the native busy scan clears.
    pub fn residentOuterWait(p: *Contact) !void {
        try p.check();
        if (p.driver == null or p.phase != .callback or p.tail == null or p.tail.?.return_at == null) return error.UnboundS2PostListCallback;
        p.phase = .graphics;
    }
    pub fn tickResidentSprite(p: *Contact, id: u8) !void {
        if (p.driver == null or p.phase != .graphics) return error.S2ActorCallbackOrder;
        const issuer = id == p.resource.record.issuer;
        if (issuer and p.issuer_detached or !issuer and (id != p.resource.record.target or p.target_detached)) return error.StaleS2ContactHost;
        const cur = if (issuer) &p.clip else &p.recipient_clip;
        if (cur.*) |*c| {
            c.tick();
            publish(if (issuer) p.actor() else p.recipient(), c.*);
        }
    }
    pub fn finishResidentGraphics(p: *Contact) !void {
        if (p.driver == null or p.phase != .graphics) return error.S2ActorCallbackOrder;
        p.phase = .actor;
    }
    fn advanceActor(p: *Contact, a: *actors.Actor, lift: u8) !void {
        const use_floor = p.v.list.flags & 0x02000000 == 0;
        if (use_floor) {
            a.home_q12[2] = (try p.terrain(a.home_q12[0] >> 12, a.home_q12[1] >> 12) +% lift) << 12;
            if (lift != 0) a.signals |= 0x200;
        }
        try a.machine.?.update(p.host());
        if (a.integrateMotionQ12() and lift == 0) a.signals &= ~@as(u16, 0x200);
        if (use_floor and a.signals & 0x400 == 0) {
            const h = try p.terrain(a.position_q12[0] >> 12, a.position_q12[1] >> 12);
            if (a.signals & 0x200 == 0 or a.position_q12[2] >> 12 < h) a.position_q12[2] = h << 12;
        }
    }
    pub fn graphicsTail(p: *Contact) !void {
        try p.check();
        if (p.driver != null or p.phase != .graphics) return error.S2ActorCallbackOrder;
        if (p.effects) |x| {
            if (p.v.effect_updates != true) return error.UnboundS2ResidentEffects;
            try x.bank.preflightGraphics(x.rng);
        }
        errdefer p.phase = .held;
        if (p.clip) |*c| {
            c.tick();
            publish(p.actor(), c.*);
        }
        if (p.tail != null) {
            if (p.recipient_clip) |*c| {
                c.tick();
                publish(p.recipient(), c.*);
            }
        }
        // C54A0/4A8/4B0/4B8: numbers, common-24, strips, then plumes.
        if (p.effects) |x| x.bank.numberTail();
        try p.pool.graphics();
        if (p.effects) |x| try x.bank.particleTail(x.rng);
        p.phase = .actor;
    }
    /// BE434/BE900. This cutpoint is after the real recipient's first
    /// sequence write, P3's motion/wait or P8's first unbound effect. Neither
    /// recipient execution nor the issuer's BF274 may be considered ended.
    pub fn callbackPass(p: *Contact) !?Receipt {
        try p.check();
        if (p.phase != .callback) return error.S2ActorCallbackOrder;
        const m = p.resource;
        if (p.tail != null) {
            try p.returnCallback();
            p.phase = .graphics;
            return null;
        }
        const issue = p.actor();
        if (issue.signals & m.waitMask() == 0) {
            p.phase = .graphics;
            return null;
        }
        if (p.issuer_latch == null) return error.UnownedS2ContactSignal;
        const r = m.record;
        const body = p.recipient();
        const displayed = &p.v.rows[r.target];
        if (body.movement != null or (body.machine != null and !body.machine.?.halted and body.machine.?.instructions.ptr != p.peer_idle)) return error.UnboundS2PriorActorProgram;
        errdefer p.phase = .held;
        const src: u32 = if (m.reaction == .hit) m.reaction.hit.program else m.reaction.miss.source;
        if (m.reaction == .hit) {
            issue.signals |= 0x10;
            issue.signals &= ~@as(u16, 1);
            displayed.status = r.after.status;
            displayed.amount = r.amount;
        }
        body.signals &= 0x0fff;
        body.owner = r.issuer;
        displayed.target_q12 = issue.position_q12;
        displayed.flags |= 2;
        displayed.program_id = if (m.reaction == .hit) 99 else 3;
        body.machine = vm.Machine.init(.{ .id = "s2.ordinary.recipient", .instructions = p.recipient_code[0..p.recipient_len] }, r.target);
        try body.machine.?.dispatch(p.host());
        p.receipt = .{ .ticket = r.origin, .source = src, .sequence = @intCast(body.animation), .piece = p.recipient_clip.?.frame().piece, .remaining = p.recipient_clip.?.remaining, .callback = p.callback, .visual_status = displayed.status, .visual_amount = displayed.amount, .next = p.boundary };
        p.phase = .first_pose;
        return p.receipt;
    }
};
