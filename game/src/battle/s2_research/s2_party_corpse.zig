//! C9DBC/BF590 dispatches resident EE6B8 on the actual KO'd human.
//! The caller still owns C97A4 movement, +106 and the round-row write.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const actors = @import("../battle_actor_host.zig");
const ko = @import("s2_knockout_playback.zig");
const vm = @import("../battle_actor_program.zig");

pub const source: u32 = 0x800ee6b8;

// Native words: 38,1,0,1; 12,3; 40,0,0,8; 38,0,0,1; 1,0.
// Opcode 40 clears bit 8 in the actor work flags (+0), NOT the drawable
// flag byte which the generic host's record_flags command normally means.
const code = [_]vm.Instruction{
    .{ .command = .{ .highlight = .{ .target = .self, .bits = 1, .set = true } } },
    .{ .command = .{ .animation = 3 } },
    .{ .command = .{ .record_flags = .{ .bits = 8, .set = false } } },
    .{ .command = .{ .highlight = .{ .target = .self, .bits = 1, .set = false } } },
    .halt,
};
const program = vm.Program{ .id = "s2.resident.party-corpse", .instructions = &code };

pub const Corpse = struct {
    anchor: ?*const Corpse = null,
    body: *actors.Actor = undefined,
    row: *ko.Row = undefined,
    active: *const forms.feedback.ActivePrograms = undefined,
    id: u8 = undefined,
    cursor: ?forms.feedback.Cursor = null,

    fn legit(row: *const ko.Row, id: u8, active: *const forms.feedback.ActivePrograms) bool {
        return id < 6 and row.flags & 1 != 0 and row.status == 0x00800000 and
            row.identity == .party and row.identity.party == active.cid;
    }

    pub fn start(p: *Corpse, body: *actors.Actor, row: *ko.Row, id: u8, active: *const forms.feedback.ActivePrograms) !void {
        if (p.anchor != null or !legit(row, id, active) or row.ko_ack or body.highlights != 0 or
            (body.machine != null and !body.machine.?.halted)) return error.UnboundS2PartyCorpse;
        const c = try forms.feedback.Cursor.start(try active.corpseSequence());
        p.* = .{ .anchor = p, .body = body, .row = row, .active = active, .id = id, .cursor = c };
        // BF590 applies these to the actual current self-owned body. It
        // never copies numerical HP/status or uses another actor's art.
        body.signals &= 0x0fff;
        body.owner = id;
        row.target_q12 = body.position_q12;
        row.flags |= 2;
        body.machine = vm.Machine.init(program, id);
        try body.machine.?.dispatch(.{ .context = p, .command = command, .ready = unexpectedWait });
        // The native opcode-1 halt clears the current object's +132 locals.
        row.scratch = @splat(0);
        row.program_id = 99;
        try p.verify(body, row, id, active);
    }

    pub fn verify(p: *const Corpse, body: *const actors.Actor, row: *const ko.Row, id: u8, active: *const forms.feedback.ActivePrograms) !void {
        if (p.anchor != p or p.body != body or p.row != row or p.id != id or p.active != active or !legit(row, id, active) or
            row.flags & 0x0b != 3 or row.program_id != 99 or body.highlights != 0 or body.owner != id) return error.StaleS2PartyCorpse;
        const machine = body.machine orelse return error.StaleS2PartyCorpse;
        const cur = p.cursor orelse return error.StaleS2PartyCorpse;
        if (!machine.halted or machine.resuming_command or machine.instructions.ptr != &code or machine.instructions.len != code.len or
            machine.pc != code.len - 1 or machine.actor != id or body.animation != cur.sequence.id or body.frame != cur.index or
            body.frame_remaining != cur.remaining or body.animating != cur.playing) return error.StaleS2PartyCorpse;
    }

    /// One existing, eligible graphics pass. The halted native VM does not
    /// execute or get reselected, and the one authored frame stays resident.
    pub fn tick(p: *Corpse, body: *actors.Actor, row: *const ko.Row, id: u8, active: *const forms.feedback.ActivePrograms) !void {
        try p.verify(body, row, id, active);
        p.cursor.?.tick();
        publish(body, p.cursor.?);
    }

    fn publish(body: *actors.Actor, c: forms.feedback.Cursor) void {
        body.animation = c.sequence.id;
        body.frame = c.index;
        body.frame_remaining = c.remaining;
        body.animating = c.playing;
    }

    fn command(ctx: *anyopaque, id: u16, op: vm.Command, resuming: bool) anyerror!bool {
        const p: *Corpse = @ptrCast(@alignCast(ctx));
        if (resuming or p.anchor != p or id != p.id) return error.StaleS2PartyCorpse;
        switch (op) {
            .highlight => |h| {
                if (h.target != .self or h.bits != 1) return error.StaleS2PartyCorpse;
                if (h.set) p.body.highlights |= h.bits else p.body.highlights &= ~h.bits;
            },
            .animation => |seq| {
                if (seq != p.cursor.?.sequence.id) return error.StaleS2PartyCorpse;
                publish(p.body, p.cursor.?);
            },
            .record_flags => |flags| {
                if (flags.set or flags.bits != 8) return error.StaleS2PartyCorpse;
                p.row.flags &= ~@as(u16, flags.bits);
            },
            else => return error.StaleS2PartyCorpse,
        }
        return true;
    }

    fn unexpectedWait(_: *anyopaque, _: u16, _: vm.Condition) anyerror!bool {
        return error.StaleS2PartyCorpse;
    }
};
