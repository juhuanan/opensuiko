//! The ordinary enemy P1 and its first recipient-pose boundary. Uses the
//! shared actor Machine and live compact rows, not the numeric combatants as
//! display proxies. The encompassing resident frame/record coordinator is
//! still required: this owner never advances an unrelated actor or field.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const f = forms.feedback;
const ko = @import("s2_knockout_playback.zig");
const vm = @import("battle_actor_program.zig");
const actors = @import("battle_actor_host.zig");

pub const FixedRequest = struct { script: u8, delay: u8, position: [3]i16, slot: ?u8 };
/// 24 real port cells shared with the status observer's original pool view.
/// Only fixed scripts 0/1 are owned here; foreign busy cells are never aged.
/// These scripts have delays 3 and 24, then clear live bits 1 and 2; D2FA0
/// retires the drawable on the NEXT pass. No particle pixels or RNG implied.
pub const FixedPool = struct {
    const Life = struct { handle: u32, delay: u8, remaining: u8 = 27 };
    cells: *[24]ko.Particle,
    managed: [24]?Life = @splat(null),
    next_handle: u32 = 1,
    fn allocate(self: *FixedPool, script: u8, delay: u8, pos: [3]i16) !FixedRequest {
        var r = FixedRequest{ .script = script, .delay = delay, .position = pos, .slot = null };
        for (self.cells, 0..) |*c, i| {
            if (c.flags & 2 != 0 or c.handle != 0) continue;
            if (self.managed[i] != null) return error.StaleS2FixedChild;
            // Opaque PORT handle; selection, unlike a PS1 memory address, is
            // the first native slot whose active bit and drawable are clear.
            var id = self.next_handle;
            while (true) : (id +%= 1) {
                if (id == 0) continue;
                for (self.cells) |s| {
                    if (s.handle == id) break;
                } else break;
            }
            self.next_handle = id +% 1;
            c.* = .{ .flags = 3, .handle = id };
            self.managed[i] = .{ .handle = id, .delay = delay };
            r.slot = @intCast(i);
            break;
        }
        return r;
    }
    fn check(self: *const FixedPool) !void {
        for (self.managed, self.cells) |m, c| if (m) |l| {
            if (c.handle != l.handle or (c.flags & 2 != 0) != (l.remaining != 0)) return error.StaleS2FixedChild;
        };
    }
    fn graphics(self: *FixedPool) void {
        for (&self.managed, self.cells) |*cell, *c| if (cell.*) |*l| {
            if (l.delay > 0) {
                l.delay -= 1;
            } else if (l.remaining > 0) {
                l.remaining -= 1;
                if (l.remaining == 0) c.flags &= ~@as(u16, 3);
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
const Phase = enum { empty, actor, callback, graphics, first_pose, held };
pub const Contact = struct {
    anchor: ?*const Contact = null,
    v: *ko.View = undefined,
    rt: *actors.Runtime = undefined,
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
    boundary: Boundary = .recipient_motion,
    issuer_latch: ?usize = null, // issuing P1 instruction, not a second signal word
    clip: ?f.Cursor = null,
    recipient_clip: ?f.Cursor = null,
    receipt: ?Receipt = null,
    fixed: [2]FixedRequest = undefined,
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
        if (p.anchor != p or p.v.list != p.ticket.owner or p.v.list.generation != p.ticket.generation or !std.meta.eql(p.v.selected, p.ticket) or p.v.runtime != p.rt or p.v.rows.ptr != p.rows or p.rt.actors.ptr != p.body or p.v.particles != p.cells or p.pool.cells != p.cells) return error.StaleS2ContactHost;
        try rowCheck(p.v.list, p.v);
        const a = p.actor();
        if (a.machine == null or a.machine.?.instructions.ptr != &p.code or a.owner != p.resource.record.target or p.v.rows[p.resource.record.issuer].program_id != 1) return error.StaleS2ContactHost;
        try p.pool.check();
    }
    /// The caller owns BC440/BC528 selection. Do not present a provisional
    /// contact from a held/incomplete numerical list. An old package without
    /// the native surface is still loadable but cannot admit this movement.
    pub fn begin(p: *Contact, v: *ko.View, pool: *FixedPool) !bool {
        const q = v.list;
        const t = v.selected;
        if (p.anchor != null or t.owner != q or t.index >= 30 or q.contact_nodes & (@as(u30, 1) << @intCast(t.index)) != 0) return error.StaleS2ContactHost;
        const m = try q.incomingPrograms(t);
        if (t.index != 0) return error.UnboundS2EarlierPlayback; // no earlier record released by this prefix
        if (q.phase != .list_exhausted and q.phase != .no_living_enemies) return error.S2ActionListHeld;
        try rowCheck(q, v);
        try pool.check();
        if (v.particles != pool.cells) return error.StaleS2ContactHost;
        const i = m.record.issuer;
        const j = m.record.target;
        const a = &v.runtime.actors[i];
        const target = &v.runtime.actors[j];
        if ((v.rows[i].flags & 1) == 0 or a.highlights != 0 or target.highlights != 0) return false;
        if (a.movement != null or (a.machine != null and !a.machine.?.halted) or (target.machine != null and !target.machine.?.halted)) return error.UnboundS2PriorActorProgram;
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
                if (external) break;
            }
            if (!external) return error.UnboundS2ContactInstruction;
        } else {
            const tr = m.reaction.miss;
            if (tr.steps.len < 3 or tr.steps[0].cue != .sequence or tr.steps[1].cue != .motion or tr.steps[1].cue.motion.mode != 5 or tr.steps[1].cue.motion.velocity[2] == 99 or tr.steps[2].cue != .wait_motion) return error.UnboundS2ContactInstruction;
            for (tr.steps, 0..) |st, k| rec_code[k] = instruction(st.cue);
            rec_len = tr.steps.len;
        }
        p.* = .{ .anchor = p, .v = v, .rt = v.runtime, .body = v.runtime.actors.ptr, .rows = v.rows.ptr, .ticket = t, .resource = m, .pool = pool, .cells = pool.cells, .ground = g, .lift = lift, .phase = .callback };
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
        if (resuming) return error.StaleS2ContactHost;
        switch (c) {
            .animation => |seq| {
                const clip = if (issuer) p.resource.attack.find(@intCast(seq)) else if (p.resource.reaction == .miss) p.resource.reaction.miss.find(@intCast(seq)) else if (seq == p.resource.active.hit_clip.id) p.resource.active.hit_clip else null;
                try select(a, if (issuer) &p.clip else &p.recipient_clip, clip orelse return error.UnboundS2ContactInstruction);
            },
            .motion => |m| try p.motion(id, m),
            .signal_set, .signal_clear => |mask| {
                const sub = p.subject(id, mask.target);
                if (c == .signal_set) sub.signals |= mask.bits else sub.signals &= ~mask.bits;
                if (issuer and mask.target == .self and mask.bits & p.resource.waitMask() != 0) p.issuer_latch = if (c == .signal_set) a.machine.?.pc else null;
            },
            .highlight => |m| {
                const s = p.subject(id, m.target);
                if (m.set) s.highlights |= m.bits else s.highlights &= ~m.bits;
            },
            .sound => |cue| {
                p.cues[p.cue_count] = cue;
                p.cue_count += 1;
            }, // actual request, no sound playback claim
            .effect => {
                // P8 selected the real pose; the very next shared operation
                // requires an actual effect owner. Park this port program at
                // its original op32/op33 without inventing an allocation.
                if (!issuer) return false;
                if (p.v.list.flags & 0x02000000 == 0) {
                    const x = p.resource.attack.steps[a.machine.?.pc].cue.particle;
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
        if (p.phase != .actor) return error.S2ActorCallbackOrder;
        // A missing later surface sample is not another tick: never re-run
        // a partially performed actor instruction or position update.
        errdefer p.phase = .held;
        const a = p.actor();
        const use_floor = p.v.list.flags & 0x02000000 == 0;
        if (use_floor) {
            a.home_q12[2] = (try p.terrain(a.home_q12[0] >> 12, a.home_q12[1] >> 12) +% p.lift) << 12;
            if (p.lift != 0) a.signals |= 0x200;
        }
        try a.machine.?.update(p.host());
        if (a.integrateMotionQ12() and p.lift == 0) a.signals &= ~@as(u16, 0x200);
        if (use_floor and a.signals & 0x400 == 0) {
            const h = try p.terrain(a.position_q12[0] >> 12, a.position_q12[1] >> 12);
            if (a.signals & 0x200 == 0 or a.position_q12[2] >> 12 < h) a.position_q12[2] = h << 12;
        }
        p.phase = .callback;
        p.callback += 1;
    }
    pub fn graphicsTail(p: *Contact) !void {
        try p.check();
        if (p.phase != .graphics) return error.S2ActorCallbackOrder;
        if (p.clip) |*c| {
            c.tick();
            publish(p.actor(), c.*);
        }
        p.pool.graphics();
        p.phase = .actor;
    }
    /// BE434/BE900. This cutpoint is after the real recipient's first
    /// sequence write, P3's motion/wait or P8's first unbound effect. Neither
    /// recipient execution nor the issuer's BF274 may be considered ended.
    pub fn callbackPass(p: *Contact) !?Receipt {
        try p.check();
        if (p.phase != .callback) return error.S2ActorCallbackOrder;
        const m = p.resource;
        const issue = p.actor();
        if (issue.signals & m.waitMask() == 0) {
            p.phase = .graphics;
            return null;
        }
        if (p.issuer_latch == null) return error.UnownedS2ContactSignal;
        const r = m.record;
        const body = p.recipient();
        const displayed = &p.v.rows[r.target];
        if (body.movement != null or (body.machine != null and !body.machine.?.halted)) return error.UnboundS2PriorActorProgram;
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
