//! One resident BBE08 owner for a finished numerical list. Shares the actor
//! VM, effect banks, camera and native Draws with each contact. This is NOT
//! a finished battle, command input, reward/defeat, or a field transition.
const std = @import("std");
const form = @import("s2_ordinary_formations");
const f = form.feedback;
const actions = form.actions;
const c = @import("s2_contact_actor.zig");
const ko = @import("s2_knockout_playback.zig");
const vm = @import("../battle_actor_program.zig");
const host = @import("../battle_actor_host.zig");
const succ = @import("s2_round_successor.zig");
pub const defeat = @import("s2_resident_defeat.zig");
pub const loss_phase = @import("s2_loss_phase.zig");
const corpse = @import("s2_party_corpse.zig");
const sheet = form.second_pilot.sheet;
pub const ContinueInput = succ.Control;
pub const MenuInput = succ.MenuInput;
pub const MenuPhase = @import("s2_second_menu.zig").Phase;
const Draws = @import("battle_rules").Draws;
const Cam = c.attachment.camera;
const ko_bit: u32 = 0x800000;
const same = std.meta.eql;

/// An observed current program, not a default at the end of every numeric
/// round. Each ordinal is an already elapsed update within THIS dispatch;
/// imports which would cross a restart (and its possible draw) are rejected.
pub const Prior = struct { program: u8, elapsed: u16 };
// A runtime view of a verified actor-local cycle. Active PLAY and area
// programs need different source lookups, but the actor VM is the same.
const Cycle = struct {
    id: u8,
    source: u32,
    count: ?u16,
    clip: f.Sequence,
    fn fromArea(p: f.IdleProgram) Cycle {
        return .{ .id = p.id, .source = p.source, .count = p.count, .clip = p.clip };
    }
};
const Idle = struct {
    normal: Cycle,
    alternate: ?Cycle,
    selector: u8,
    rate: u8,
    dead: ?corpse.Corpse = null,
    active_play: ?*const f.ActivePrograms = null,
    code: [4]vm.Instruction = undefined,
    cursor: f.Cursor = undefined,
    active: ?u8 = null, // zero-based issued node, NOT local enemy number
    fn plan(x: *const Idle, id: u8) !Cycle {
        if (id == 0) return x.normal;
        if (x.alternate) |p| if (p.id == id) return p;
        return error.UnboundS2ResidentIdle;
    }
    fn prepare(x: *Idle, p: Cycle) !void {
        x.cursor = try .start(p.clip);
        x.code[0] = .{ .command = .{ .animation = p.clip.id } };
        if (p.count) |v| {
            x.code[1] = .{ .delay = v };
            x.code[2] = .{ .wait = .animation_done };
            x.code[3] = .halt;
        } else {
            x.code[1] = .{ .wait = .animation_done };
            x.code[2] = .halt;
        }
    }
    fn present(x: *Idle, a: *host.Actor) void {
        a.animation = x.cursor.sequence.id;
        a.frame = x.cursor.index;
        a.frame_remaining = x.cursor.remaining;
        a.animating = x.cursor.playing;
    }
    fn start(x: *Idle, id: u8, p: Cycle, a: *host.Actor, r: *ko.Row) !void {
        try x.prepare(p);
        a.signals &= 0xfff;
        a.owner = id;
        r.program_id = p.id;
        r.flags |= 2;
        r.target_q12 = a.position_q12;
        a.machine = vm.Machine.init(.{ .id = "s2.resident.idle", .instructions = x.code[0..@as(usize, if (p.count != null) 4 else 3)] }, id);
        try a.machine.?.dispatch(x.callbacks());
        x.present(a);
    }
    fn callbacks(x: *Idle) vm.Host {
        return .{ .context = x, .command = command, .ready = ready };
    }
    fn command(ctx: *anyopaque, _: u16, op: vm.Command, resuming: bool) anyerror!bool {
        const x: *Idle = @ptrCast(@alignCast(ctx));
        if (resuming or op != .animation or x.cursor.sequence.id != op.animation) return error.UnboundS2ResidentIdle;
        return true;
    }
    fn ready(ctx: *anyopaque, _: u16, op: vm.Condition) anyerror!bool {
        const x: *Idle = @ptrCast(@alignCast(ctx));
        if (op != .animation_done) return error.UnboundS2ResidentIdle;
        return !x.cursor.playing;
    }
    fn verify(x: *Idle, id: u8, a: *const host.Actor, r: ko.Row) !void {
        const m = a.machine orelse return error.StaleS2ResidentList;
        if (r.flags & 3 != 3 or r.program_id == null or a.owner != id or m.actor != id or m.instructions.ptr != &x.code or
            a.animation != x.cursor.sequence.id or a.frame != x.cursor.index or a.frame_remaining != x.cursor.remaining or a.animating != x.cursor.playing) return error.StaleS2ResidentList;
        _ = try x.plan(r.program_id.?);
    }
};

pub const RecordTrace = struct {
    origin: actions.Ticket,
    issued: actions.Record, // immutable history; never the reusable node or live effect object
    popped: u32,
    started: ?u32 = null,
    pose: ?u32 = null,
    returned: ?u32 = null,
    recipient_done: ?u32 = null,
    issuer_done: ?u32 = null,
    released: ?u32 = null,
};
pub const Stage = enum { scan, pop, dispatch, clear, outer_wait, before_disposal, successor, second_page, defeat_requested, loss_fading, loss_cleanup, held };
pub const Loss = struct {
    material: *const sheet.RecordReady,
    prior: [30]?RecordTrace,
    prior_count: u8,
    first_page: sheet.RecordInstall,
    second_page: ?sheet.RecordInstall = null,
    admitted: u32,
    second_page_at: ?u32 = null,
    corpse_at: [6]?u32 = @splat(null),
    freed: ?u32 = null,
    freed_nodes: u8 = 0,
    freed_effects: u8 = 0,
    pending: ?defeat.FadeRequest = null,
    handoff: ?*loss_phase.Handoff = null,
};
const Controller = @This();
anchor: ?*const Controller = null,
view: *ko.View = undefined,
source: *actions.Actions = undefined,
generation: u64 = 0,
body: [*]host.Actor = undefined,
rows: [*]ko.Row = undefined,
runtime: *host.Runtime = undefined,
pool: *c.FixedPool = undefined,
effects: *c.primitives.Bank = undefined,
cam: *Cam.ActorController = undefined,
draws: *Draws = undefined,
expected_word: u32 = 0,
expected_draw: usize = 0,
ordinal: u32 = 0,
stage: Stage = .scan,
delay: i16 = 20,
count: u8 = 0,
n: u8 = 0,
m: u8 = 0,
next: u8 = 0,
current: ?u8 = null,
mixed: bool = false,
idle: [12]Idle = undefined,
contacts: [30]c.Contact = @splat(.{}),
traces: [30]?RecordTrace = @splat(null),
idle_draws: [12]usize = @splat(0),
actor_restarts: [12]usize = @splat(0),
shots: u32 = 0,
drained_at: ?u32 = null,
hold: ?anyerror = null,
continuation: ?succ.Next = null,
loss: ?Loss = null,
// Render formation +107 is independent of compacts' numerical formation slots.
// Our hosted first list did not move a party member; do not guess the rear
// promotion C97A4 would perform for a different originally occupied column.
display_slots: [6]u8 = @splat(0),
pad: ?u16 = null,
pass: enum { outside, main, resource, after_sprites } = .outside,

fn bindIdle(q: *const actions.Actions, id: u8) !Idle {
    if (id < q.n) {
        const cid = q.people[id].cid;
        for (q.b.active_programs) |*p| if (p.cid == cid) {
            try p.validate();
            const src = p.neutral_idle orelse return error.UnboundS2ResidentIdle;
            const tr = p.evade orelse return error.UnboundS2ResidentIdle;
            const clip = tr.find(0) orelse return error.UnboundS2ResidentIdle;
            if (clip.loops) return error.UnboundS2ResidentIdle;
            return .{ .normal = .{ .id = 0, .source = src, .count = null, .clip = clip }, .alternate = null, .selector = 0, .rate = 0, .active_play = p };
        };
        return error.UnboundS2ResidentIdle;
    }
    const ref = q.enemies[id - q.n].ref;
    if (!same(ref, try q.b.actorAt(ref.ordinal, ref.physical))) return error.StaleS2ResidentList;
    const v = try q.b.encounter.at(ref.ordinal);
    const profile = q.b.area.enemies[v.slots[ref.physical].?.profile];
    const p = profile.programs orelse return error.UnboundS2ResidentIdle;
    try p.checkOwner(ref.region, ref.area, ref.profile, profile.graphics_offset);
    const idle = p.idle orelse return error.UnboundS2ResidentIdle;
    return .{ .normal = .fromArea(idle.normal), .alternate = if (idle.alternate) |alt| .fromArea(alt) else null, .selector = idle.selector, .rate = idle.rate };
}

/// The current offscreen camera must already be at this formation's original
/// default shot. Reissuing a settled shot really invokes it with 30 updates;
/// no moving start or unproved tween/flags is approximated by a fixed view.
fn shotBlock(v: *ko.View, cam: *Cam.ActorController) !Cam.Block {
    const g = v.list.b.area.ground(v.list.b.encounter.*) orelse return error.UnboundS2Ground;
    const shot = g.default_shot orelse return error.UnboundS2DefaultShot;
    try shot.validate();
    const now = cam.sample();
    if (shot.flags != 4 or !same(cam.current, cam.target) or !std.meta.eql(cam.velocity, @as(@TypeOf(cam.velocity), @splat(@splat(0))))) return error.UnboundS2MovingCommandCamera;
    for (0..3) |i| if (now.angles[i] != shot.channels[i] or now.scale[i] != shot.channels[3 + i] or now.focus[i] != shot.channels[6 + i]) return error.UnboundS2MovingCommandCamera;
    return now;
}
fn requestShot(q: *Controller) !void {
    const block = try shotBlock(q.view, q.cam);
    try q.cam.requestBlock(block, 30);
    // D40E4 ORs the data's flags, then D4038 clears 0x80000.
    q.view.camera.?.flags = (q.view.camera.?.flags | 4) & ~@as(u32, 0x80000);
    q.shots += 1;
}
fn returnShot(ctx: *anyopaque, issuer: u8) anyerror!void {
    const q: *Controller = @ptrCast(@alignCast(ctx));
    if (q.anchor != q or q.source.playback_owner != @as(*const anyopaque, @ptrCast(q)) or q.view.camera.?.issuer != issuer or q.view.camera.?.flags & 0x40000 == 0) return error.StaleS2ResidentList;
    try q.requestShot();
    q.view.camera.?.flags |= 0x80000;
}

/// FST FB7C–FC40 selects the playback front & initial signed countdown 20.
/// The caller must explicitly provide every compact's current neutral
/// dispatch and checked backing. This does not start an encounter or a round.
pub fn bind(q: *Controller, v: *ko.View, pool: *c.FixedPool, rng: *Draws, cam: *Cam.ActorController, prior: []const Prior, at: u32) !void {
    const list = v.list;
    if (q.anchor != null or list.anchor != list or list.playback_owner != null or list.count == 0 or list.count > 30 or list.contact_nodes != 0 or list.observed_nodes != 0 or list.released_contacts != 0 or
        list.random_owner != @as(*const anyopaque, @ptrCast(rng)) or !rng.valid() or rng.bios_state == null or list.base.word != rng.bios_state.? or list.base.count != rng.cursor or
        (list.phase != .list_exhausted and list.phase != .no_living_enemies)) return error.StaleS2ResidentList;
    // FST 49290 preclassifies the WHOLE list before playback. Only these
    // original ordinary enemy sources imply family 1 for every node with
    // no prepass draw. Do not start earlier nodes using a stale cursor if
    // a later party/forced node still owns an unmodeled prepass.
    for (list.records(), 0..) |node, i| {
        if (node != .contact or node.contact.issuer < list.n or node.contact.issuer >= @as(usize, list.n) + list.m or
            node.contact.target >= list.n or node.contact.affected != node.contact.target or node.contact.kind == .counter) return error.UnboundS2ListPrepass;
        if (node.contact.origin.index != i or node.contact.origin.owner != list or node.contact.origin.generation != list.generation) return error.StaleS2ResidentList;
    }
    if (!same(v.selected, origin(list.records()[0]))) return error.StaleS2ResidentList;
    const len = @as(usize, list.n) + list.m;
    if (len == 0 or len > 12 or v.rows.len != len or v.runtime.actors.len != len or prior.len != len or v.particles != pool.cells or
        v.party_updates != true or v.enemy_updates != true or v.effect_updates != true or v.child_camera != cam or v.camera == null or v.return_camera != null or v.camera.?.flags != 0 or v.camera.?.issuer != -1 or
        v.effect_banks == null or !v.effect_banks.?.live(list)) return error.UnboundS2ResidentList;
    if (list.m == 0) return error.UnboundS2ResidentList;
    const hooks = (try list.b.encounter.at(list.enemies[0].ref.ordinal)).setup.playback_hooks orelse return error.UnboundS2ResidentList;
    if (hooks.entry != 0) return error.UnboundS2ResidentList;
    _ = try shotBlock(v, cam);
    var defs: [12]Idle = undefined;
    for (prior, v.rows, v.runtime.actors, 0..) |start, row, actor, i| {
        const id: u8 = @intCast(i);
        if ((i < list.n and (row.identity != .party or row.identity.party != list.people[i].cid)) or
            (i >= list.n and (row.identity != .enemy or !same(row.identity.enemy, list.enemies[i - list.n].ref))) or row.flags & ~@as(u16, 3) != 0 or row.flags & 1 == 0 or row.program_id != null or
            row.status & ~@as(u32, 0x08000000) != 0 or actor.highlights != 0 or actor.movement != null or actor.machine != null) return error.UnboundS2ResidentPrior;
        defs[i] = try bindIdle(list, id);
        // Check any explicitly observed prior against the real script+clip.
        const p = try defs[i].plan(start.program);
        var sample = actor;
        var rs = row;
        try defs[i].start(id, p, &sample, &rs);
        for (0..start.elapsed) |_| {
            try sample.machine.?.update(defs[i].callbacks());
            if (sample.machine.?.halted) return error.UnboundS2ResidentPrior;
            defs[i].cursor.tick();
        }
    }
    q.* = .{ .anchor = q, .view = v, .source = list, .generation = list.generation, .pool = pool, .runtime = v.runtime, .body = v.runtime.actors.ptr, .rows = v.rows.ptr, .effects = v.effect_banks.?, .draws = rng, .cam = cam, .expected_word = rng.bios_state.?, .expected_draw = rng.cursor, .ordinal = at, .count = list.count, .n = list.n, .m = list.m };
    for (list.people[0..list.n], 0..) |person, i| q.display_slots[i] = person.defender.actor.formation_slot;
    list.playback_owner = q;
    v.return_camera = .{ .owner = q, .apply = returnShot };
    v.may_advance_record = true;
    for (prior, 0..) |start, i| {
        q.idle[i] = defs[i];
        const x = &q.idle[i];
        const a = &v.runtime.actors[i];
        try x.start(@intCast(i), try x.plan(start.program), a, &v.rows[i]);
        for (0..start.elapsed) |_| {
            try a.machine.?.update(x.callbacks());
            x.cursor.tick();
        }
        x.present(a);
    }
}
fn check(q: *Controller) !void {
    const v = q.view;
    if (q.pass != .outside or q.anchor != q or v.list != q.source or q.source.anchor != q.source or q.source.playback_owner != @as(*const anyopaque, @ptrCast(q)) or q.source.generation != q.generation or q.source.count != (if (q.loss) |l| (if (l.freed != null) @as(u8, 0) else q.count) else if (q.continuation) |n| (if (n.numbers) |r| r.len else if (n.freed != null) @as(u8, 0) else q.count) else q.count) or
        q.source.n != q.n or q.source.m != q.m or v.runtime != q.runtime or v.runtime.actors.ptr != q.body or v.rows.ptr != q.rows or v.rows.len != @as(usize, q.n) + q.m or v.runtime.actors.len != v.rows.len or
        v.particles != q.pool.cells or v.effect_banks != q.effects or !q.effects.live(q.source) or v.child_camera != q.cam or v.camera == null or v.return_camera == null or v.return_camera.?.owner != @as(*anyopaque, @ptrCast(q)) or
        v.list.random_owner != @as(*const anyopaque, @ptrCast(q.draws)) or q.draws.bios_state != q.expected_word or q.draws.cursor != q.expected_draw or !q.draws.valid()) return error.StaleS2ResidentList;
    if (q.current) |i| if (!same(v.selected, q.traces[i].?.origin)) return error.StaleS2ResidentList;
    if (v.party_updates != true or v.enemy_updates != true or v.effect_updates != true) return error.UnboundS2ResidentPass;
    _ = try shotBlock(v, q.cam);
}
fn origin(node: actions.Node) actions.Ticket {
    return switch (node) {
        inline else => |r| r.origin,
    };
}
fn nodeIssuer(node: actions.Node) u8 {
    return switch (node) {
        inline else => |r| r.issuer,
    };
}
fn reselect(q: *Controller, id: u8, previous: u8, frame: u32) !void {
    const v = q.view;
    const x = &q.idle[id];
    const row = &v.rows[id];
    if (id < q.n and row.status == ko_bit) {
        const loss = if (q.loss) |*l| l else return error.UnboundS2RecipientKnockout;
        const ci = x.active orelse return error.UnboundS2RecipientKnockout;
        const ct = &q.contacts[ci];
        if (ct.corpse_source != corpse.source or ct.resource.record.target != id or ct.resource.record.after.hp != 0 or
            !ct.target_detached or ct.ticket.round != q.source.round or row.ko_ack or loss.corpse_at[id] != null or x.dead != null or x.active_play != ct.resource.active)
            return error.UnboundS2RecipientKnockout;
        const slot = q.display_slots[id];
        if (slot == 0 or slot > 6 or q.source.people[id].defender.actor.formation_slot != slot) return error.UnboundS2DisplayRealignment;
        if (slot <= 3) for (q.display_slots[0..q.n]) |other| if (other == slot + 3) return error.UnboundS2DisplayRealignment;
        x.dead = .{};
        try x.dead.?.start(&v.runtime.actors[id], row, id, ct.resource.active);
        // No occupied rear; original C97A4 requires no swap. Only now
        // does C9DE8 publish +106 and clear pending reposition bit 0x80.
        row.ko_ack = true;
        row.flags &= ~@as(u16, 0x80);
        x.active = null;
        loss.corpse_at[id] = frame;
        return;
    }
    if (row.status & ~@as(u32, 0x08000000) != 0 or row.flags & 0x80 != 0) return error.UnboundS2ResidentStatus;
    var pick: u8 = 0;
    // C9F88: the draw precedes the same-program check. It is still owed on
    // an alternate which cannot directly repeat.
    if (x.selector != 0) {
        const u = try q.draws.next();
        q.idle_draws[id] += 1;
        if ((@as(u32, u) * 101) >> 15 < x.rate and previous != x.selector & 15) pick = x.selector & 15;
    }
    try x.start(id, try x.plan(pick), &v.runtime.actors[id], row);
    q.actor_restarts[id] += 1;
    x.active = null;
}
fn gate(q: *Controller, frame: u32) !void {
    const rows = q.view.rows;
    const bodies = q.runtime.actors;
    switch (q.stage) {
        .outer_wait => {
            // BBE5C installed BEF0 with a fresh 30. BF68 returns immediately
            // while positive; only the 30th invocation enters node disposal.
            // Neither admitted disposition can arm BF18's victory preload.
            if (q.source.phase != .list_exhausted or q.delay <= 1 or try q.source.disposition() != (if (q.loss != null) actions.Actions.Exit.no_party_control else .next_commands))
                return error.UnboundS2ListDisposal;
            q.delay -= 1;
            if (q.delay == 1) q.stage = .before_disposal;
        },
        .before_disposal => try q.dispose(frame),
        .loss_fading => try q.loss.?.handoff.?.main(q, frame),
        .second_page => {
            const l = &q.loss.?;
            const n = &q.continuation.?;
            if (frame != l.admitted + 1 or l.second_page != null) return error.StaleS2RecordPages;
            l.second_page = try l.material.install(q, 77, &n.sheet_session, n.presentation.?.backing, n.resource.?, &n.read.?, n.lease);
            l.second_page_at = frame;
            q.stage = .scan; // SEC 3F460 finishes; subsequent BBE08 owns the list
        },
        .successor => if (q.continuation) |*n| try n.main(q, frame) else return error.UnboundS2SecondPilot,
        .scan => {
            q.delay -%= 1;
            if (q.delay > 0) return;
            if (q.next == q.count) {
                q.stage = .clear;
                q.delay = 30;
                return;
            }
            const who = nodeIssuer(q.source.records()[q.next]);
            if (who >= rows.len) return error.StaleS2ResidentList;
            if (bodies[who].highlights != 0) return; // BCDB0 uses the raw +4, including inactive rows
            const last_party = if (q.current) |j| nodeIssuer(q.source.records()[j]) < q.n else true;
            if ((who < q.n) != last_party) q.mixed = true;
            q.stage = .pop;
        },
        .pop => {
            const node = q.source.records()[q.next];
            const who = nodeIssuer(node);
            if (rows[who].flags & 1 != 0 and bodies[who].highlights != 0) {
                q.stage = .scan;
                return;
            }
            if (!q.view.may_advance_record and q.mixed) return;
            const t = origin(node);
            if (t.owner != q.source or t.index != q.next or t.generation != q.generation or q.traces[q.next] != null) return error.StaleS2ResidentList;
            q.view.selected = t;
            q.view.may_advance_record = false;
            q.mixed = false;
            q.current = q.next;
            q.next += 1;
            q.traces[t.index] = .{ .origin = t, .issued = node.contact, .popped = frame };
            q.stage = .dispatch;
        },
        .dispatch => {
            const i = q.current.?;
            const node = q.source.records()[i];
            if (node != .contact) return error.UnboundS2ResidentNode;
            const r = node.contact;
            if (r.issuer >= bodies.len or r.target >= bodies.len or r.origin.index != i) return error.StaleS2ResidentList;
            if (r.issuer < q.n or r.target >= q.n or r.affected != r.target or (r.kind != .miss and r.kind != .hit)) return error.UnboundS2ResidentNode;
            if (bodies[r.target].highlights != 0 or (rows[r.issuer].flags & 1 != 0 and bodies[r.issuer].highlights != 0)) return;
            if (q.idle[r.issuer].active != null or q.idle[r.target].active != null) return error.UnboundS2PriorActorProgram;
            try q.idle[r.issuer].verify(r.issuer, &bodies[r.issuer], rows[r.issuer]);
            try q.idle[r.target].verify(r.target, &bodies[r.target], rows[r.target]);
            // Our plain source move is original byte +36 == 1. The all-enemy
            // default hit/miss list uses FST camera family 1 -> shot zero, no
            // D4C2C draw. Other command classes and prepasses remain unbound.
            // BDE34 schedules the camera before the native P1 is installed.
            // Do not consume the shot if a missing clip rejects this attempt.
            const camera_before = q.cam.*;
            const prior = q.view.camera.?;
            const shots = q.shots;
            if (prior.flags & 0x80000 == 0) try q.requestShot();
            const accepted = q.contacts[i].beginOwned(q.view, q.pool, q, &q.idle[r.issuer].code, &q.idle[r.target].code) catch |err| {
                q.cam.* = camera_before;
                q.view.camera = prior;
                q.shots = shots;
                return err;
            };
            if (!accepted) {
                q.cam.* = camera_before;
                q.view.camera = prior;
                q.shots = shots;
                return;
            }
            if (q.loss != null and r.after.hp == 0) try q.contacts[i].bindKnockout(q, r.origin, corpse.source);
            q.traces[i].?.started = frame;
            q.idle[r.issuer].active = i;
            if (q.next == q.count) {
                q.view.camera.?.flags |= 0x40000;
                q.view.camera.?.issuer = r.issuer;
            }
            q.stage = .scan;
            q.delay = 20;
        },
        .clear => {
            q.delay -%= 1;
            if (q.delay > 0) return;
            for (rows, bodies, 0..) |row, a, i| {
                if (row.flags & 1 != 0 and a.highlights != 0) return;
                if (i >= q.n and row.status & ko_bit != 0) return error.UnboundS2KillAcknowledgment;
            }
            if (q.view.camera.?.flags & 0x80000 == 0) {
                try q.requestShot();
                q.view.camera.?.flags |= 0x80000;
            }
            q.drained_at = frame;
            q.stage = .outer_wait; // BC80C returns 1: BBE5C arms a DIFFERENT native countdown.
            q.delay = 30;
        },
        else => unreachable,
    }
}
/// Borrow actual current bag, duration/queue priors and opt in before the
/// first BBE08 poll. Missing material never authorizes the next program.
pub fn attachContinuation(q: *Controller, current: ContinueInput) !void {
    if (q.anchor != q or q.continuation != null or q.next != 0 or q.stage != .scan or q.delay != 20) return error.StaleS2SecondPilot;
    try q.check();
    q.continuation = try succ.Next.issue(q, current);
}

/// One explicit port input sample per original main callback. The default
/// commandless stepping API stays fail-closed on these post-ready states.
pub fn attachMenu(q: *Controller, in: MenuInput) !void {
    try q.check();
    const n = if (q.continuation) |*v| v else return error.UnboundS2SecondPilot;
    try n.attachMenu(q, in);
}
pub fn advanceMenu(q: *Controller, frame: u32, held: u16) !void {
    if (q.anchor != q or q.pass != .outside or q.pad != null or q.ordinal == std.math.maxInt(u32) or frame != q.ordinal + 1)
        return error.StaleS2ResidentFrame;
    try q.check();
    const n = if (q.continuation) |*v| v else return error.UnboundS2SecondPilot;
    if (q.stage != .successor or n.presentation == null) return error.UnboundS2SecondRoundPresentation;
    switch (n.phase) {
        .needs_menu_and_sheet, .menu_input, .prepare_commands, .issue_commands => {},
        .numerical_end => return q.continuation.?.numbers.?.hold orelse error.UnboundS2SecondListPlayback,
        else => return error.StaleS2SecondCommands,
    }
    q.pad = held;
    defer q.pad = null;
    try q.drive(frame);
}

/// The two resource calls are on separate SEC callbacks. Even a valid
/// read/lease and the original texture backing cannot issue the next
/// upload outside that callback or from a copy of this owner.
pub fn ownsSecondPage(q: *const Controller, slot: u8, s: *const sheet.Session) bool {
    const n = if (q.continuation) |*n| n else return false;
    if (q.anchor != q or q.source.playback_owner != @as(*const anyopaque, @ptrCast(q)) or q.pass != .main or &n.sheet_session != s or n.numbers == null)
        return false;
    return switch (slot) {
        76 => q.stage == .successor and q.loss == null and n.phase == .numerical_end and n.numbers.?.frame == q.ordinal + 1,
        77 => q.stage == .second_page and q.loss != null and q.loss.?.second_page == null and q.loss.?.admitted == q.ordinal,
        else => false,
    };
}

/// Resume the owned callback stopped INSIDE SEC 3F054; the actor/camera
/// pass before this callback already ran. All-enemy, plain physical,
/// flags-zero loss is presently the only newly admitted prepass class.
pub fn continueSecondList(q: *Controller, frame: u32, words: *const sheet.RecordReady) !void {
    if (q.anchor != q or q.stage != .successor or q.loss != null or q.ordinal == std.math.maxInt(u32) or frame != q.ordinal + 1)
        return error.StaleS2ResidentFrame;
    try q.check();
    const n = if (q.continuation) |*s| s else return error.UnboundS2SecondPilot;
    const num = n.numbers orelse return error.UnboundS2SecondListPlayback;
    if (n.phase != .numerical_end or n.round != 2 or frame != num.frame or q.source.round != n.round or num.hold != null or num.len == 0 or num.after != q.draws.cursor or
        q.source.base.count != num.after or q.source.base.word != q.draws.bios_state.? or
        q.source.phase != .list_exhausted or try q.source.disposition() != .no_party_control or !try n.ready(q) or n.nested != .inactive or n.status_phase != .released or
        q.source.flags != 0 or q.source.contact_nodes != 0 or q.source.released_contacts != 0 or q.source.observed_nodes != 0)
        return error.UnboundS2SecondListPlayback;
    const h = (try q.source.b.encounter.at(q.source.enemies[0].ref.ordinal)).setup.playback_hooks orelse return error.UnboundS2EndingHook;
    if (h.entry != 0 or h.ending != 0 or h.terminal == null or h.terminal.? != 0) return error.UnboundS2EndingHook;
    var victims: u6 = 0;
    for (q.source.records(), 0..) |node, i| {
        if (node != .contact) return error.UnboundS2ListPrepass;
        const r = node.contact;
        if (r.origin.index != i or r.origin.round != n.round or r.issuer < q.n or r.affected != r.target or
            (r.kind != .hit and r.kind != .miss) or r.defeat != null) return error.UnboundS2ListPrepass;
        const src = try q.source.incomingPrograms(r.origin);
        if (r.after.hp == 0) {
            if (r.kind != .hit or r.before.hp == 0 or r.after.status != ko_bit or q.view.rows[r.target].status & ko_bit != 0 or q.view.rows[r.target].ko_ack)
                return error.UnboundS2RecipientKnockout;
            const bit = @as(u6, 1) << @intCast(r.target);
            if (victims & bit != 0) return error.UnboundS2RecipientKnockout;
            victims |= bit;
            _ = try src.active.corpseSequence();
            const slot = q.display_slots[r.target];
            if (slot == 0 or slot > 6 or q.source.people[r.target].defender.actor.formation_slot != slot) return error.UnboundS2DisplayRealignment;
            if (slot <= 3) for (q.display_slots[0..q.n]) |other| if (other == slot + 3) return error.UnboundS2DisplayRealignment;
        }
    }
    if (@popCount(victims) != q.n) return error.UnboundS2RecipientKnockout;
    if (n.presentation == null or n.read == null or n.resource == null) return error.UnboundS2RecordPages;
    // Original 3F3C4 calls 763E0 for slot 76 after the no-control
    // decision. No reroll and no second charge for the current actor pass.
    q.pass = .main;
    defer q.pass = .outside;
    const first = words.install(q, 76, &n.sheet_session, n.presentation.?.backing, n.resource.?, &n.read.?, n.lease) catch |err| {
        if (n.sheet_session.released) |r| if (r.failed) {
            q.stage = .held;
            q.hold = err;
        };
        return err;
    };
    q.loss = .{ .material = words, .prior = q.traces, .prior_count = q.count, .admitted = frame, .first_page = first };
    q.traces = @splat(null);
    q.count = num.len;
    q.next = 0;
    q.current = null;
    q.mixed = false;
    q.delay = 20;
    q.drained_at = null;
    for (q.source.party_turns[0..q.n]) |*member| member.round_flags &= ~@as(u16, 0x30);
    q.view.selected = origin(q.source.records()[0]);
    q.view.may_advance_record = true;
    q.view.camera.?.issuer = -1;
    q.stage = .second_page;
    q.finishFrame(frame, false, false, false) catch |err| {
        q.stage = .held;
        q.hold = err;
        q.expected_draw = q.draws.cursor;
        q.expected_word = q.draws.bios_state.?;
        return err;
    };
}

fn canDispose(q: *Controller) !void {
    if (q.continuation == null or (if (q.loss) |l| l.freed != null else q.continuation.?.freed != null) or q.stage != .before_disposal or q.delay != 1 or
        q.drained_at == null or q.ordinal - q.drained_at.? != 29 or q.next != q.count or q.count == 0 or
        q.source.phase != .list_exhausted or try q.source.disposition() != (if (q.loss != null) actions.Actions.Exit.no_party_control else .next_commands)) return error.UnboundS2ListDisposal;
    const hooks = (try q.source.b.encounter.at(q.source.enemies[0].ref.ordinal)).setup.playback_hooks orelse return error.UnboundS2ListDisposal;
    if (hooks.ending != 0) return error.UnboundS2EndingHook;
    if (q.loss != null) {
        if (hooks.terminal == null or hooks.terminal.? != 0 or q.source.flags != 0) return error.UnboundS2EndingHook;
        for (q.source.people[0..q.n], q.view.rows[0..q.n], q.idle[0..q.n]) |p, row, i| {
            if (p.hp != 0 or p.defender.actor.status != ko_bit or row.status != ko_bit or !row.ko_ack or i.dead == null)
                return error.UnboundS2KillAcknowledgment;
        }
    }
    const observed: u30 = @truncate((@as(u32, 1) << @intCast(q.count)) - 1);
    if (q.source.contact_nodes != observed or q.source.released_contacts != observed or q.source.observed_nodes != 0) return error.StaleS2ResidentList;
    // Our supported actors have relinquished all node borrows. Keep a live
    // nonbusy return/alternate holder held instead of freeing its object.
    for (q.idle[0..q.view.rows.len]) |x| if (x.active != null) return error.UnboundS2NodeBorrow;
    for (q.source.records(), q.traces[0..q.count], q.contacts[0..q.count], 0..) |*node, t, *ct, i| {
        const tr = t orelse return error.StaleS2ResidentList;
        if (node.* != .contact or ct.anchor != ct or ct.phase != .released or ct.resource.record != &node.contact or
            ct.ticket.owner != q.source or ct.ticket.index != i or !same(ct.ticket, tr.origin) or
            !same(node.contact, tr.issued) or !same(node.contact.origin, tr.origin) or tr.released == null or tr.released.? > q.ordinal)
            return error.StaleS2ResidentList;
    }
}
fn dispose(q: *Controller, frame: u32) !void {
    try q.canDispose();
    const n = &q.continuation.?;
    // BBF70..BFD4, CE4B8/CE7AC: each of these admitted ordinary nodes
    // owns one allocated target-effect row. Retire its borrow then its node,
    // in list order. Port storage is bounded inline, not the PS1 heap.
    for (q.contacts[0..q.count]) |*ct| {
        ct.* = .{};
        if (q.loss) |*l| {
            l.freed_nodes += 1;
            l.freed_effects += 1;
        } else {
            n.freed_effects += 1;
            n.freed_nodes += 1;
        }
    }
    q.source.count = 0;
    q.source.phase = .disposed;
    q.source.contact_nodes = 0;
    q.source.released_contacts = 0;
    q.source.last_observation = null;
    q.current = null;
    if (q.loss) |*l| {
        // SEC cleared the overlay queue without arming 113 or 109. This
        // is the resident BC038 branch, not a field result. BABE8..BAC20
        // stored whether the actual selected flags have either affinity bit.
        const setup = (try q.source.b.encounter.at(q.source.enemies[0].ref.ordinal)).setup;
        const h = setup.playback_hooks.?;
        l.pending = try defeat.afterDisposed(.{ .round = q.source.round, .records = q.count, .freed_effects = l.freed_effects, .freed_nodes = l.freed_nodes, .list_head_clear = q.source.count == 0, .list_cursor_clear = q.current == null }, .{ .no_enemy_control = 0, .party_loss = @intFromBool(try q.source.disposition() == .no_party_control), .alternate_exit = 0 }, .{ .ending = h.ending, .outcome = h.terminal }, q.source.flags, @intFromBool(q.source.flags & 0x14000000 != 0));
        l.freed = frame;
        q.delay = 0;
        if (l.handoff) |operator| {
            try operator.start(q, frame);
            q.stage = .loss_fading;
        } else q.stage = .defeat_requested;
        return;
    }
    n.freed = frame;
    n.phase = .select;
    q.delay = 0;
    q.stage = .successor;
}

/// A deliberately separate entry from the established pre-disposal checkpoint.
/// Wrong frame, copied controller, missing/unreleased record or wrong ending
/// hook rejects before advancing any actor, graphics bank, HP or RNG.
pub fn continueRound(q: *Controller, frame: u32) !void {
    if (q.anchor != q or q.ordinal == std.math.maxInt(u32) or frame != q.ordinal + 1) return error.StaleS2ResidentFrame;
    try q.check();
    if (q.loss != null) return error.UnboundS2RoundDisposition;
    try q.canDispose();
    try q.drive(frame);
}

/// Retire the second list only after native BC80C clear and the separate
/// BBEF0 countdown. A KO receipt, or numerical HP alone, cannot enter here.
pub fn continueDefeat(q: *Controller, frame: u32) !void {
    if (q.anchor != q or q.ordinal == std.math.maxInt(u32) or frame != q.ordinal + 1) return error.StaleS2ResidentFrame;
    try q.check();
    if (q.loss == null) return error.UnboundS2RoundDisposition;
    try q.canDispose();
    try q.drive(frame);
}

/// Explicitly provision the actual external logical owners on the *same*
/// BC038 disposal, before ANY request or actor pass. Without the opt-in,
/// continueDefeat preserves its request-only fence.
pub fn continueDefeatWith(q: *Controller, frame: u32, handoff: *loss_phase.Handoff) !void {
    if (q.anchor != q or q.ordinal >= std.math.maxInt(u32) - 72 or frame != q.ordinal + 1) return error.StaleS2ResidentFrame;
    try q.check();
    if (q.loss == null) return error.UnboundS2RoundDisposition;
    try q.canDispose();
    try handoff.arm(q);
    q.loss.?.handoff = handoff;
    try q.drive(frame);
}

/// The same resident C5CC4 / C56C8 actor, idle RNG, and normal effect
/// updates own these frames. This is not a wall-clock decrement or a
/// shortcut into a result.
pub fn advanceDefeat(q: *Controller, frame: u32, handoff: *loss_phase.Handoff) !void {
    if (q.anchor != q or q.ordinal == std.math.maxInt(u32) or frame != q.ordinal + 1 or
        q.stage != .loss_fading or q.loss == null or q.loss.?.handoff != handoff) return error.StaleS2ResidentFrame;
    try q.check();
    try handoff.ready(q, frame);
    try q.drive(frame);
}
/// Only the current suspended post-BC118 main pass may release the audio
/// service or publish physical party HP. No second actor/outer draw here.
pub fn finishDefeatCallback(q: *Controller, frame: u32, handoff: *loss_phase.Handoff, memory: ?*loss_phase.party.Writeback) !void {
    if (q.anchor != q or q.ordinal == std.math.maxInt(u32) or frame != q.ordinal + 1 or q.stage != .loss_cleanup or
        q.loss == null or q.loss.?.handoff != handoff) return error.StaleS2ResidentFrame;
    try q.check();
    q.pass = .main;
    defer q.pass = .outside;
    try handoff.cleanup(q, frame, memory);
}

pub fn advance(q: *Controller, frame: u32) !void {
    if (q.anchor != q) return error.StaleS2ResidentList;
    try q.check();
    if (q.ordinal == std.math.maxInt(u32) or frame != q.ordinal + 1 or q.stage == .held or q.stage == .defeat_requested or q.stage == .loss_fading or q.stage == .loss_cleanup or q.stage == .before_disposal) return error.StaleS2ResidentFrame;
    if (q.stage == .successor) switch (q.continuation.?.phase) {
        .needs_menu_and_sheet, .menu_input, .prepare_commands, .issue_commands => return error.UnboundS2SecondRoundPresentation,
        .numerical_end => return q.continuation.?.numbers.?.hold orelse error.UnboundS2SecondListPlayback,
        else => {},
    };
    try q.drive(frame);
}
fn drive(q: *Controller, frame: u32) !void {
    defer q.pass = .outside;
    q.perform(frame) catch |err| {
        q.hold = err;
        q.stage = .held;
        q.expected_draw = q.draws.cursor;
        q.expected_word = q.draws.bios_state.?;
        return err;
    };
}
fn perform(q: *Controller, frame: u32) !void {
    const v = q.view;
    // C5CC4 advances the same camera BEFORE it projects the compact rows.
    q.cam.advance();
    // Exact C56C8 ordering: all BF728s first; only then run the ascending
    // C9CA8 party/enemy reselection. Never suppress a real idle draw just
    // because another issuer has a live +116 callback.
    for (v.rows, v.runtime.actors, 0..) |row, *a, k| {
        const id: u8 = @intCast(k);
        const x = &q.idle[k];
        if (x.active) |idx| {
            try q.contacts[idx].updateResidentActor(id);
        } else if (x.dead) |*dead| {
            if (!row.ko_ack) return error.UnboundS2KillAcknowledgment;
            try dead.verify(a, &v.rows[k], id, x.active_play.?); // raw opcode 1 stays installed, unlike idle-reselecting 0.
        } else {
            try x.verify(id, a, row);
            try a.machine.?.update(x.callbacks());
        }
    }
    for (v.rows, v.runtime.actors, 0..) |*row, *a, k| {
        const id: u8 = @intCast(k);
        const x = &q.idle[k];
        // Both native terminators zero eight scratch words (BF9F8/BFA40).
        if (a.machine.?.halted) row.scratch = @splat(0);
        if (x.active) |idx| {
            const ct = &q.contacts[idx];
            if (try ct.residentReadyIdle(id)) {
                const trace = &q.traces[idx].?;
                if (id == ct.resource.record.issuer) trace.issuer_done = frame else trace.recipient_done = frame;
                try q.reselect(id, row.program_id.?, frame);
            }
        } else if (x.dead == null and a.machine.?.halted) try q.reselect(id, row.program_id.?, frame);
    }
    for (q.contacts[0..q.count], 0..) |*ct, i| if (ct.anchor != null and ct.phase == .actor) {
        try ct.finishResidentActorPass();
        if (ct.phase == .pair_done) {
            _ = try ct.takePairRelease();
            q.traces[i].?.released = frame;
        }
    };
    // BBE08 executes one dispatcher then actor+116 in compact order.
    const in_outer_wait = q.stage == .outer_wait;
    const resident_poll = switch (q.stage) {
        .scan, .pop, .dispatch, .clear => true,
        else => false,
    };
    const bbd38 = q.stage == .successor and q.continuation.?.phase == .wait_pilot;
    q.pass = .main;
    try q.gate(frame);
    if (q.stage == .loss_cleanup) {
        // BC118 returned zero INSIDE BB458. The subsequent sound/party/
        // framebuffer operations precede C5504 and the next global posthook.
        q.expected_draw = q.draws.cursor;
        q.expected_word = q.draws.bios_state.?;
        return;
    }
    if (q.loss == null) if (q.continuation) |n| if (n.numbers) |r| if (r.frame == frame) {
        // Freeze WITHIN SEC 3F054, either at an unimplemented numeric
        // decision or before original outcome program and camera prepass.
        // Nothing after main (sprites, graphics, idle clock) ran twice or
        // was presumed to run. ordinal counts fully completed frames only.
        q.expected_draw = q.draws.cursor;
        q.expected_word = q.draws.bios_state.?;
        return;
    };
    try q.finishFrame(frame, in_outer_wait, resident_poll, bbd38);
}
fn finishFrame(q: *Controller, frame: u32, in_outer_wait: bool, resident_poll: bool, bbd38: bool) !void {
    const v = q.view;
    q.pass = .resource;
    // No-party SEC path does not queue another overlay at D4544. The
    // original idle/particle and +116 owners still run in their usual order.
    if (q.loss == null and (resident_poll or bbd38)) if (q.continuation) |*n| try n.poll(q, frame);

    for (0..v.rows.len) |who| {
        const id: u8 = @intCast(who);
        for (q.contacts[0..q.count], 0..) |*ct, index| {
            if (ct.anchor == null or ct.phase != .callback or ct.resource.record.issuer != id) continue;
            if (in_outer_wait) {
                try ct.residentOuterWait();
                continue;
            }
            const r = ct.resource.record;
            const trace = &q.traces[index].?;
            if (try ct.callbackPass()) |_| {
                if (q.idle[r.target].active != null or trace.pose != null) return error.StaleS2ResidentList;
                q.idle[r.target].active = @intCast(index);
                trace.pose = frame;
                if (ct.resource.reaction == .miss) try ct.resumeMiss() else {
                    if (ct.boundary == .recipient_number) try ct.resumeFirstNumber(q.draws);
                    if (ct.boundary != .recipient_child) return error.UnboundS2ResidentRecipient;
                    _ = try ct.resumeChildren(q.draws);
                    try ct.resumeHit(q.draws);
                }
            }
            if (ct.tail != null and ct.tail.?.return_at != null and trace.returned == null) trace.returned = frame;
        }
    }
    // All displayed sequences advance once. Pools are shared, including on
    // frames with zero or several active pairs (never one tick per contact).
    try q.effects.preflightGraphics(q.draws);
    for (v.runtime.actors, 0..) |*a, id| {
        const x = &q.idle[id];
        if (x.active) |idx| {
            try q.contacts[idx].tickResidentSprite(@intCast(id));
        } else if (x.dead) |*dead| {
            try dead.tick(a, &v.rows[id], @intCast(id), x.active_play.?);
        } else {
            x.cursor.tick();
            x.present(a);
        }
    }
    q.pass = .after_sprites;
    if (q.continuation) |*n| try n.afterSprites(q, frame);
    q.effects.numberTail();
    try q.pool.graphics();
    try q.effects.particleTail(q.draws);
    for (q.contacts[0..q.count]) |*ct| if (ct.anchor != null and ct.phase == .graphics) try ct.finishResidentGraphics();
    q.ordinal = frame;
    q.expected_draw = q.draws.cursor;
    q.expected_word = q.draws.bios_state.?;
    if (q.stage == .loss_fading) try q.loss.?.handoff.?.outerPost(q, frame);
}
