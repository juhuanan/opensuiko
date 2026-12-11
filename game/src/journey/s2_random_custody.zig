//! Custody of the one resident S2 rand word. The shared title does not
//! supply the original callbacks: a shipped package can identify the program
//! but neither it nor a wall clock is a runtime seed. No PS1 save format or
//! ordinary world/actor dispatch is inferred here.
const std = @import("std");
const Draws = @import("battle").systems.Draws;
const origin = @import("s2_start_party").random;
pub const Clock = origin.Clock;
pub const Source = origin.Source;

fn native(s: *const Draws) bool {
    return s.valid() and s.bios_state != null and s.prng == null and s.values.len == 0;
}
const Position = struct {
    ordinal: usize,
    word: u32,
    fn read(d: *const Draws) !Position {
        if (!native(d)) return error.UnboundS2FieldDraws;
        return .{ .ordinal = d.cursor, .word = d.bios_state.? };
    }
    fn at(p: Position, d: *const Draws) bool {
        return native(d) and p.ordinal == d.cursor and p.word == d.bios_state.?;
    }
};

pub const Status = enum { no_source, awaiting_named_return, missing_title_return, needs_mode8, needs_field_callbacks, no_origin_after_restore };
/// Observation from the owner of a returned named BOOT98 dispatch. A
/// successful resource read or a menu's "New Game" is not its return.
/// Offscreen evidence can exercise this boundary; it cannot grant live
/// field readiness, regardless of where the four numbers came from.
pub const Returned98 = struct {
    epoch: u64,
    boot_dispatch: u64,
    resident_stream: *const Draws, // same owner as all pre-setter draws
    manager_before: u32,
    manager_after: u32,
    case_before: u32,
    mode: u8,
    result: u8,
    mode_1118: u32,
    before_post: Clock,
    after_post: Clock,
};
pub const Mode8 = struct {
    epoch: u64,
    prior_boot_dispatch: u64,
    mode: u8,
    previous_result: u8,
    current: Clock,
};
pub const Ticket = struct {
    custody: *const Custody,
    title: *const anyopaque,
    stream: *Draws,
    source: *const Source,
    epoch: u64,
    boot_dispatch: u64,
    mark: Position,
    clock: Clock,
    revision: u64,
};
/// This is a receipt at the setter, BEFORE any field callback. There is
/// deliberately no conversion to the diagnostic or current A73 cursor.
pub const Entry = struct { request: Ticket, seed: u32 };

const Anchor = struct { custody: *const Custody, vm: *const anyopaque, stream: *Draws, end: Position };
pub const Loan = struct {
    custody: *const Custody,
    vm: *const anyopaque,
    visit: u64,
    revision: u64,
    stream: *Draws,
    base: Position,
    proposed: Draws,
    pub fn next(self: *Loan) !u15 {
        return self.proposed.next();
    }
};

pub const Custody = struct {
    status: Status = .no_source,
    source: ?*const Source = null,
    revision: u64 = 0,
    pending: ?Ticket = null,
    entry: ?Entry = null,
    last: ?Anchor = null,
    tail: ?FieldTail.State = null,

    pub fn fieldWithoutTitle(s: ?*const Source) !Custody {
        if (s) |src| {
            try src.validate();
            return .{ .source = src, .status = .missing_title_return };
        }
        return .{};
    }
    /// Distinct pre-field endpoint; a late title callback cannot seed an
    /// already running field session or a restored save. No current launcher
    /// claims this path observes the native post hook.
    pub fn beforeNamedReturn(s: *const Source) !Custody {
        try s.validate();
        return .{ .source = s, .status = .awaiting_named_return };
    }
    pub fn unsaved(self: *const Custody) bool {
        return self.last != null or self.tail != null or self.pending != null or self.entry != null;
    }
    /// There is no saved card word/phase or port wire for it. Reject old
    /// proposals and keep it absent on restore; do not replay title.
    pub fn onRestore(self: *Custody) void {
        self.* = .{ .source = self.source, .status = .no_origin_after_restore, .revision = self.revision +| 1 };
    }
    /// Called only AT the returned BOOT98/post boundary by the same
    /// producer that observed manager release. No such producer in App today.
    pub fn after98(self: *Custody, title: anytype, stream: *Draws) !Ticket {
        const src = self.source orelse return error.MissingS2RandomSource;
        if (self.status != .awaiting_named_return or self.last != null or self.tail != null or self.revision == std.math.maxInt(u64))
            return error.StaleS2TitleReturn;
        const raw: Returned98 = (try title.peekNamedReturn()) orelse return error.MissingS2TitleReturn;
        if (raw.resident_stream != stream or raw.epoch == 0 or raw.boot_dispatch == 0 or raw.manager_before == 0 or raw.manager_after != 0 or
            raw.case_before != 98 or raw.mode != 8 or raw.result != src.named_result or
            !std.meta.eql(try raw.before_post.afterPost(raw.mode_1118), raw.after_post)) return error.InvalidS2TitleReturn;
        const ticket: Ticket = .{ .custody = self, .title = title, .source = src, .stream = stream, .epoch = raw.epoch, .boot_dispatch = raw.boot_dispatch, .revision = self.revision, .mark = try Position.read(stream), .clock = raw.after_post };
        self.pending = ticket;
        self.status = .needs_mode8;
        return ticket;
    }
    /// Top of the NEXT mode8 iteration, before field init. The setter
    /// overwrites the existing word regardless of title draws/resets.
    /// The lifetime diagnostic ordinal does NOT advance or reset.
    pub fn atMode8(self: *Custody, title: anytype, t: Ticket, stream: *Draws) !Entry {
        if (self.status != .needs_mode8 or self.pending == null or t.custody != self or t.title != @as(*const anyopaque, title) or
            t.stream != stream or !std.meta.eql(t, self.pending.?) or !t.mark.at(stream)) return error.StaleS2TitleReturn;
        const raw: Mode8 = (try title.peekMode8()) orelse return error.MissingS2Mode8;
        if (raw.epoch != t.epoch or raw.prior_boot_dispatch != t.boot_dispatch or raw.mode != 8 or raw.previous_result != t.source.named_result or
            !std.meta.eql(raw.current, t.clock)) return error.StaleS2TitleReturn;
        const reached: Entry = .{ .request = t, .seed = try t.source.wordAtSetter(raw.current) };
        // The issuing title owner, not an echoed ticket, spends its one
        // actual return. Only infallible publication follows success.
        try title.consumeMode8(raw);
        stream.bios_state = reached.seed;
        self.pending = null;
        self.entry = reached;
        self.status = .needs_field_callbacks;
        self.revision += 1;
        return reached;
    }

    /// Diagnostic consumers of the normal VM share this compare-and-commit.
    /// No proposal is persisted; copied/stale/competing ordinals cannot
    /// change HP, stats, or the selected encounter on an unsuccessful commit.
    pub fn diagnostic(self: *const Custody, vm: *const anyopaque, visit: u64, stream: *Draws) !Loan {
        if (self.status == .awaiting_named_return or self.pending != null or self.entry != null) return error.UnobservedS2FieldCallbacks;
        const mark = try Position.read(stream);
        if (self.revision == std.math.maxInt(u64)) return error.StaleS2FieldDraws;
        if (self.last) |r| if (r.custody != self or r.vm != vm or r.stream != stream or !r.end.at(stream)) return error.StaleS2FieldDraws;
        return .{ .custody = self, .vm = vm, .visit = visit, .revision = self.revision, .stream = stream, .base = mark, .proposed = stream.* };
    }
    pub fn commit(self: *Custody, vm: *const anyopaque, visit: u64, p: *const Loan) !void {
        if (self.pending != null or self.entry != null or p.custody != self or p.vm != vm or p.visit != visit or p.revision != self.revision or
            self.revision == std.math.maxInt(u64) or !p.base.at(p.stream)) return error.StaleS2FieldDraws;
        if (self.last) |r| if (r.custody != self or r.vm != vm or r.stream != p.stream or !r.end.at(p.stream)) return error.StaleS2FieldDraws;
        const end = try Position.read(&p.proposed);
        if (end.ordinal <= p.base.ordinal or end.word != Draws.biosAfter(p.base.word, end.ordinal - p.base.ordinal)) return error.StaleS2FieldDraws;
        p.stream.* = p.proposed;
        self.last = .{ .custody = self, .vm = vm, .stream = p.stream, .end = end };
        self.revision += 1;
    }
};

pub const frames = @import("s2_field_frame_random");
const Vm = @import("s2_event_runtime");
/// Post-pump observation bound to the actual emitted scene and physical
/// visit. It does not run the trigger pump, motion, audio, or graphics.
/// Initial mode/visibility can locate a source actor but never substitute
/// for its *current* native callback observation.
pub const FieldTail = struct {
    owner: *Custody,
    vm: *const Vm.State,
    room: *const Vm.RoomEvents,
    visit: u64,
    issuer: *const anyopaque,
    ordinal: u64,
    const State = struct { ticket: FieldTail, observed: Observed, frame: frames.Frame };
    /// The producer observes one post-admission tail, not an elapsed frame:
    /// normal App has no such original owner. No observation = no slot.
    pub const Observed = struct { visit: u64, ordinal: u64, phase: u8, events_after_pump: u16, parent_phase: u8 };
    pub fn open(c: *Custody, vm: *const Vm.State, issuer: anytype, stream: *Draws) !FieldTail {
        if (c.source == null) return error.MissingS2RandomSource;
        if (c.status != .missing_title_return or c.entry != null or c.pending != null) return error.UnobservedS2FieldCallbacks;
        const room = vm.current_room orelse return error.UnboundS2FieldRandomRoom;
        const r = room.random_source orelse return error.UnboundS2FieldRandomRoom;
        if (vm.packet.findRoom(room.room_id) != room or room.region >= 11 or room.scene_index != r.scene_index or room.encounter_gate != r.encounter_min)
            return error.UnboundS2FieldRandomRoom;
        const observed: Observed = (try issuer.peekPostAdmission(vm)) orelse return error.MissingS2FieldObservation;
        if (observed.visit != vm.room_visit or observed.ordinal == 0) return error.StaleS2FieldObservation;
        if (c.tail) |previous| {
            if (previous.ticket.owner != c or previous.ticket.vm != vm or previous.ticket.issuer != @as(*const anyopaque, issuer) or
                previous.ticket.ordinal == std.math.maxInt(u64) or observed.ordinal != previous.ticket.ordinal + 1 or
                (previous.frame.stage != .finished and previous.frame.stage != .suppressed)) return error.StaleS2FieldObservation;
        }
        const t: FieldTail = .{ .owner = c, .vm = vm, .room = room, .visit = vm.room_visit, .issuer = issuer, .ordinal = observed.ordinal };
        const frame = try frames.Frame.open(observed.phase, observed.events_after_pump, observed.parent_phase, r.actor_count);
        // Even an inactive first slot belongs to this stream. Do not allow
        // an observer to switch words before the first eligible draw.
        const loan = try c.diagnostic(vm, vm.room_visit, stream);
        c.last = .{ .custody = c, .vm = vm, .stream = stream, .end = loan.base };
        c.tail = .{ .ticket = t, .observed = observed, .frame = frame };
        return t;
    }
    fn current(t: FieldTail, c: *Custody, vm: *const Vm.State, issuer: anytype) !*State {
        const owned = if (c.tail) |*v| v else return error.StaleS2FieldObservation;
        if (c != t.owner or vm != t.vm or t.visit != vm.room_visit or t.room != vm.current_room or !std.meta.eql(owned.ticket, t) or
            c.status != .missing_title_return or t.issuer != @as(*const anyopaque, issuer)) return error.StaleS2FieldObservation;
        const now: Observed = (try issuer.peekPostAdmission(vm)) orelse return error.MissingS2FieldObservation;
        if (!std.meta.eql(now, owned.observed)) return error.StaleS2FieldObservation;
        return owned;
    }
    pub fn idle(t: FieldTail, c: *Custody, vm: *const Vm.State, slot: u16, issuer: anytype, stream: *Draws) !?frames.IdleChoice {
        const live = try t.current(c, vm, issuer);
        if (live.frame.stage != .idle or live.frame.next_slot != slot) return error.UnexpectedS2IdleSlot;
        const obs: ?frames.IdleObservation = try issuer.peekIdle(vm, t.ordinal, slot);
        var txn = try c.diagnostic(vm, vm.room_visit, stream);
        var frame = live.frame;
        const result = try frame.idleSlot(slot, obs, &txn.proposed);
        if (txn.proposed.cursor != txn.base.ordinal) try c.commit(vm, vm.room_visit, &txn);
        live.frame = frame;
        return result;
    }
    pub fn presentation(t: FieldTail, c: *Custody, vm: *const Vm.State, issuer: anytype, stream: *Draws) !?frames.Pair {
        const live = try t.current(c, vm, issuer);
        if (live.frame.stage != .presentation) return error.UnexpectedS2FieldPresentation;
        const obs: frames.PresentationObservation = (try issuer.peekPresentation(vm, t.ordinal)) orelse return error.UnboundS2FieldPresentation;
        const source = t.room.random_source orelse return error.UnboundS2FieldRandomRoom;
        if (obs.scene_flags != source.flags) return error.UnboundS2FieldRandomRoom;
        var txn = try c.diagnostic(vm, vm.room_visit, stream);
        var frame = live.frame;
        const result = try frame.paintPair(obs, &txn.proposed);
        if (txn.proposed.cursor != txn.base.ordinal) try c.commit(vm, vm.room_visit, &txn);
        live.frame = frame;
        return result;
    }
};

test "two diagnostic consumers share one word; competing loans, value copies and restored visits cannot reuse samples" {
    const t = std.testing;
    var c: Custody = .{};
    var v: u8 = 1;
    var wrong: u8 = 1;
    var stream: Draws = .{ .bios_state = 0x12345678 };
    var first = try c.diagnostic(&v, 17, &stream);
    var stale = try c.diagnostic(&v, 17, &stream);
    try t.expectEqual(@as(u15, 2929), try first.next());
    _ = try stale.next();
    _ = try stale.next();
    try c.commit(&v, 17, &first);
    try t.expectError(error.StaleS2FieldDraws, c.commit(&v, 17, &stale));
    var shadow = c;
    try t.expectError(error.StaleS2FieldDraws, shadow.diagnostic(&v, 17, &stream));
    var copied = stream;
    try t.expectError(error.StaleS2FieldDraws, c.diagnostic(&v, 17, &copied));
    try t.expectError(error.StaleS2FieldDraws, c.diagnostic(&wrong, 17, &stream));
    var second = try c.diagnostic(&v, 18, &stream);
    try t.expectEqual(@as(u15, 28487), try second.next());
    try t.expectError(error.StaleS2FieldDraws, c.commit(&v, 17, &second));
    var altered = second;
    altered.proposed.bios_state.? ^= 1;
    try t.expectError(error.StaleS2FieldDraws, c.commit(&v, 18, &altered));
    try t.expectEqual(@as(usize, 1), stream.cursor);
    try c.commit(&v, 18, &second);
    try t.expect(c.unsaved() and stream.cursor == 2 and stream.bios_state == 0x6f47bdb6);
    var prior = try c.diagnostic(&v, 18, &stream);
    _ = try prior.next();
    c.onRestore();
    try t.expectEqual(Status.no_origin_after_restore, c.status);
    try t.expectError(error.StaleS2FieldDraws, c.commit(&v, 18, &prior));
    try t.expect(!c.unsaved() and stream.cursor == 2);
}
