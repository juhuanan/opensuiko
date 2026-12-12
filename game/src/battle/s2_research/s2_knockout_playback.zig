//! Resident S2 type-13 playback only. Caller must supply the original list
//! driver's SELECTED node (BC440) and the live compact rows. This is not a
//! shortcut for presenting earlier contact records or acknowledging a battle.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const actions = forms.actions;
const actor_host = @import("../battle_actor_host.zig");
const attachment = @import("s2_child_attachment.zig");
const vm = @import("../battle_actor_program.zig");

pub const Row = struct {
    identity: union(enum) { party: u8, enemy: forms.EnemyRef },
    flags: u16, // actor work+0; bit 0 is active, bit 1 permits a resident program
    tint: ?u16 = null, // combatant +120/+122 logical style; not a pixel result
    object_offset: [2]i16 = .{ 0, 0 },
    depth_inputs: ?attachment.DepthInputs = null, // current render object signed bias and fixed depth, never assumed zero
    program_id: ?u8 = null, // work+33; resident, not a PLAY directory ID
    target_q12: [3]i32 = .{ 0, 0, 0 }, // copied from target's current position on dispatch
    status: u32, // displayed +100, not the already updated numerical +88
    ko_ack: bool = false, // C9DE8: presentation KO admitted after resident motion handling
    amount: u16, // displayed +108; effect 9 does not write this field
    scratch: [8]u16, // resident actor program local +132
};

pub const Particle = struct { flags: u16, handle: u32 };
pub const View = struct {
    list: *actions.Actions,
    selected: actions.Ticket,
    runtime: *actor_host.Runtime,
    rows: []Row,
    particles: ?*const [24]Particle,
    may_advance_record: bool = false, // coordinator+8560; separate from holder halt
    camera: ?struct { flags: u32, issuer: i32 } = null, // current +436 and +10108, not a visual completion
    child_camera: ?*const attachment.camera.ActorController = null,
    registered_children: ?*const forms.feedback.child.Packet = null, // FST table[12] bound on this view, not merely a packaged resource
    resident_fx: ?*const forms.feedback.child.Resident = null, // actual resident common sprite owner, separately from BF+3508
    effect_banks: ?*@import("s2_recipient_primitives.zig").Bank = null,
    effect_updates: ?bool = null, // enabled C54B8 / number tail, not presumed from actor progress
    enemy_updates: ?bool = null, // +8613
    party_updates: ?bool = null, // +8612 admits C9CA8 for eligible party rows

    return_camera: ?struct { owner: *anyopaque, apply: *const fn (*anyopaque, u8) anyerror!void } = null,

    // The selected list ticket is the native current issuer (+802). It may
    // already have moved on when an earlier actor reaches its program 36.
    pub fn currentIssuer(v: *const View) !u8 {
        const q = v.list;
        const t = v.selected;
        if (q.anchor != q or t.owner != q or t.generation != q.generation or t.index >= q.count) return error.StaleS2PlaybackCoordinator;
        return switch (q.records()[t.index]) {
            .contact => |r| if (std.meta.eql(r.origin, t)) r.issuer else error.StaleS2PlaybackCoordinator,
            .observers => |r| if (std.meta.eql(r.origin, t)) r.issuer else error.StaleS2PlaybackCoordinator,
        };
    }
};

// The resident 800EE7C0 subprogram modifies the native busy flags, not an
// animation, attack, or number. Yield and resume with the existing actor VM.
const instructions = [_]vm.Instruction{
    .{ .command = .{ .highlight = .{ .target = .self, .bits = 1, .set = true } } },
    .{ .delay = 1 },
    .{ .command = .{ .highlight = .{ .target = .self, .bits = 1, .set = false } } },
    .{ .command = .{ .highlight = .{ .target = .self, .bits = 8, .set = false } } },
    .{ .halt = {} },
};
const program = vm.Program{ .id = "s2.resident.status-holder", .instructions = &instructions };

pub const Playback = struct {
    anchor: ?*const Playback = null,
    scene: ?*View = null,
    runtime: ?*actor_host.Runtime = null,
    actor_rows: [*]actor_host.Actor = undefined,
    display_rows: [*]Row = undefined,
    node: actions.ObserverRecord = undefined,
    pending: u6 = 0,

    /// BC760 -> BDB98 waits for every ACTIVE compact actor's busy byte.
    /// CE72C copies the status (not HP or last damage); BF590 installs the
    /// self-owned program on each source-ordered observer. Validate all
    /// recipients/effects before changing any of the shared actor state.
    pub fn begin(self: *Playback, v: *View, event: actions.ObserverRecord) !bool {
        const q = v.list;
        if (self.anchor != null or !q.ownsObserver(event) or !std.meta.eql(v.selected, event.origin) or
            q.observed_nodes & (@as(u30, 1) << @intCast(event.origin.index)) != 0)
            return error.StaleS2ObserverPlayback;
        if (q.phase != .list_exhausted and q.phase != .no_living_enemies) return error.S2ActionListHeld;
        if (v.rows.len != @as(usize, q.n) + q.m or v.runtime.actors.len != v.rows.len) return error.UnboundS2CompactActors;
        for (v.rows, v.runtime.actors, 0..) |r, a, i| {
            if (i < q.n) {
                if (r.identity != .party or r.identity.party != q.people[i].cid) return error.StaleS2ObserverPlayback;
            } else if (r.identity != .enemy or !std.meta.eql(r.identity.enemy, q.enemies[i - q.n].ref)) return error.StaleS2ObserverPlayback;
            if (r.flags & 1 != 0 and a.highlights != 0) return false;
        }
        var recipients: u6 = 0;
        for (event.items()) |e| {
            if (e.compact >= q.n or v.rows[e.compact].identity.party != e.cid or v.rows[e.compact].flags & 1 == 0 or
                recipients & (@as(u6, 1) << @intCast(e.compact)) != 0)
                return error.StaleS2ObserverPlayback;
            // CE500 -> C4B64 displays a newly acquired status-11 icon (sprite
            // 43, delay 32). D2E7C's 24-slot search requires BOTH fields. A
            // full pool discards the icon without preventing status/holder.
            // A free slot requires the real sprite/anchor writer, not a nop.
            // +100 can lag numerical +88 (e.g. the harmless Defend bit).
            // Fail closed on a different unbound display transition rather
            // than starting an unmodeled secondary icon or status sound.
            const old_display = v.rows[e.compact].status;
            if ((old_display ^ e.before) & ~@as(u32, 0x080e0000) != 0) return error.UnboundS2ObserverDisplayTransition;
            if (old_display & 0x20000 == 0) {
                const pool = v.particles orelse return error.UnboundS2ObserverIcon;
                for (pool) |p| if (p.flags & 2 == 0 and p.handle == 0) return error.UnboundS2ObserverIcon;
            }
            recipients |= @as(u6, 1) << @intCast(e.compact);
        }
        if (recipients == 0) return error.StaleS2ObserverPlayback;
        v.may_advance_record = true;
        for (event.items()) |e| {
            v.rows[e.compact].flags |= 2;
            v.rows[e.compact].program_id = 99;
            v.rows[e.compact].target_q12 = v.runtime.actors[e.compact].position_q12;
            v.rows[e.compact].status = e.after;
            try v.runtime.dispatchSelfControl(e.compact, program, &v.rows[e.compact].scratch);
        }
        q.observed_nodes |= @as(u30, 1) << @intCast(event.origin.index);
        self.* = .{ .anchor = self, .scene = v, .runtime = v.runtime, .actor_rows = v.runtime.actors.ptr, .display_rows = v.rows.ptr, .node = event, .pending = recipients };
        return true;
    }

    /// Observe an actual host step; polling never executes the script.
    /// The queue may select another node after BDB98: the installed actor
    /// machine and generation, not whatever is now at the head, own its end.
    pub fn observeHalt(self: *Playback, v: *View, compact: u8) !bool {
        if (self.anchor != self or self.scene != v or self.runtime != v.runtime or v.rows.ptr != self.display_rows or
            v.runtime.actors.ptr != self.actor_rows or !v.list.ownsObserver(self.node) or
            v.rows.len != @as(usize, v.list.n) + v.list.m or v.runtime.actors.len != v.rows.len or compact >= v.list.n or
            self.pending & (@as(u6, 1) << @intCast(compact)) == 0)
            return error.StaleS2ObserverPlayback;
        const a = &v.runtime.actors[compact];
        const machine = if (a.machine) |*m| m else return error.StaleS2ObserverPlayback;
        if (a.owner != compact or v.rows[compact].flags & 3 != 3 or v.rows[compact].program_id != 99 or v.rows[compact].identity != .party or
            v.rows[compact].identity.party != v.list.people[compact].cid or machine.instructions.ptr != &instructions or
            machine.instructions.len != instructions.len or machine.actor != compact)
            return error.StaleS2ObserverPlayback;
        if (!machine.halted) {
            if (a.control_scratch != &v.rows[compact].scratch or machine.pc != 2 or machine.remaining != 1)
                return error.StaleS2ObserverPlayback;
            return false;
        }
        if (machine.pc != instructions.len - 1 or machine.remaining != 0 or a.control_scratch != null or
            a.highlights & 9 != 0 or !std.mem.allEqual(u16, &v.rows[compact].scratch, 0))
            return error.StaleS2ObserverPlayback;
        self.pending &= ~(@as(u6, 1) << @intCast(compact));
        return true;
    }

    pub fn complete(self: *const Playback) bool {
        return self.anchor == self and self.pending == 0;
    }
};
