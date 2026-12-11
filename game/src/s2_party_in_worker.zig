//! First-incoming PARTYIN presentation projection. Journey owns the verified
//! live call lease. This worker cannot accept input, mutate membership, or
//! claim native graphics or the worker's state-99 return.
const std = @import("std");
const field = @import("field");
const party_in = @import("s2_program_args").calls.party_in;
const names = @import("s2_actor_names");
const Window = @import("party_session").selector.Window;

pub const Phase = enum { state0, state1, state2, await_state2_presentation, await_status_panel };
pub const Lines = struct { name: names.Sample, role: [11]u8 };
pub const View = struct { rect: field.Rect, outline: ?field.Rect, phase: Phase, lines: ?Lines };

pub const Worker = struct {
    intent: party_in.Intent,
    window: Window,
    phase: Phase = .state0,
    lines: ?Lines = null,

    /// Use an already verified constructor intent. There is no public
    /// method directly opening a ready or confirmable notice.
    pub fn init(intent: party_in.Intent) !Worker {
        const w = intent.worker;
        if (!std.meta.eql(w, party_in.canonical.workers[w.bank]) or intent.cid == 0 or intent.cid >= 85)
            return error.UnboundS2PartyInNotice;
        return .{ .intent = intent, .window = try Window.init(rect(intent, true)) };
    }

    pub fn view(self: *const Worker) ?View {
        if (self.window.phase == .closed) return null;
        return .{ .rect = self.window.target, .outline = self.window.outline(), .phase = self.phase, .lines = self.lines };
    }

    pub fn blocked(self: *const Worker) ?anyerror {
        return switch (self.phase) {
            .await_state2_presentation => error.UnboundS2PartyInState2Presentation,
            .await_status_panel => error.UnboundS2PartyInStatusPanel,
            else => null,
        };
    }

    /// Run the selected callback and then the shared window update, as the
    /// same native worker tail does at 801611CC..11EC. A newly-open window
    /// at the end of a callback cannot authorize that callback's state 2.
    pub fn tick(self: *Worker) void {
        self.tickWithName(null);
    }
    pub fn tickWithName(self: *Worker, name: ?names.Sample) void {
        switch (self.phase) {
            .state0 => self.phase = .state1, // 8015EF8C: qualified accepted row count is one
            .state1 => {
                // State1 resizes the existing constructor's 17x3 window.
                self.window.target = rect(self.intent, false);
                self.window.openFor(self.intent.worker.window.open_updates); // 8015EFA4
                self.phase = .state2;
            },
            .state2 => if (self.window.phase == .open) {
                // 8015F034..F0EC reads the live name and prints the worker's
                // role on row 1. This is the notice, not a successful join.
                // The separate status panel, cue 1289 and face resolution
                // follow, in that order. None is satisfied by drawing text.
                if (name != null and name.?.text.len != 0) {
                    self.lines = .{ .name = name.?, .role = self.intent.worker.role_text };
                    self.phase = .await_status_panel;
                } else self.phase = .await_state2_presentation;
            },
            .await_state2_presentation, .await_status_panel => {},
        }
        self.window.tick();
    }
};

fn rect(intent: party_in.Intent, initial: bool) field.Rect {
    const w = intent.worker.window;
    const cols = if (initial) w.initial_cols else w.cols;
    return .{ .x = w.x, .y = w.y, .w = @as(i32, cols) * w.cell_w, .h = @as(i32, w.rows) * w.cell_h };
}

/// Native state3 only, not a live Worker operation. F1AC/F380 discards pad
/// edges on 1->0; F1C8 checks confirm first; F308 ignores first-row back.
fn state3First(remaining: *u8, pressed: u8, confirm_mask: u8) bool {
    if (remaining.* != 0) {
        remaining.* -= 1;
        return false;
    }
    return pressed & confirm_mask != 0;
}

fn fixture(bank: u1, cid: u8) party_in.Intent {
    return .{ .worker = party_in.canonical.workers[bank], .cid = cid };
}

test "PARTYIN real shared window opens after callback and holds before arming notice" {
    const t = std.testing;
    for ([_]u1{ 0, 1 }) |bank| {
        var w = try Worker.init(fixture(bank, 17));
        try t.expect(w.view() == null and w.phase == .state0);
        try t.expectEqual(field.Rect{ .x = -140, .y = -100, .w = 136, .h = 36 }, w.window.target);
        w.tick();
        try t.expect(w.phase == .state1 and w.view() == null);
        w.tick();
        try t.expect(w.phase == .state2);
        try t.expect(w.window.phase == .opening and w.window.remaining == 13 and w.view().?.outline != null);
        for (0..13) |_| {
            w.tick();
            try t.expect(w.phase == .state2 and w.blocked() == null and w.window.phase == .opening);
        }
        try t.expect(w.window.ready() and w.window.remaining == 0 and w.window.phase == .opening);
        w.tick();
        try t.expect(w.window.phase == .open and w.blocked() == null);
        w.tick();
        try t.expect(w.phase == .await_state2_presentation);
        try t.expectEqual(@as(?anyerror, error.UnboundS2PartyInState2Presentation), w.blocked());
        for (0..100) |_| w.tick();
        try t.expect(w.view().?.outline == null and w.phase == .await_state2_presentation);
        try t.expectEqual(field.Rect{ .x = -140, .y = -100, .w = 96, .h = 36 }, w.view().?.rect);
    }
}

test "isolated original state 3 waits 80 callbacks and ignores first-incoming cancel" {
    const t = std.testing;
    const source = fixture(1, 17).worker;
    var remaining = source.notice_ticks;
    for (1..81) |update| {
        try t.expect(!state3First(&remaining, 0x55, source.confirm_mask));
        try t.expectEqual(@as(u8, @intCast(80 - update)), remaining);
    }
    try t.expect(!state3First(&remaining, 0x11, source.confirm_mask));
    try t.expect(state3First(&remaining, 0x55, source.confirm_mask));
}

test "wrong worker and absent or out of range identity never opens a window" {
    const t = std.testing;
    try t.expectError(error.UnboundS2PartyInNotice, Worker.init(fixture(0, 0)));
    try t.expectError(error.UnboundS2PartyInNotice, Worker.init(fixture(0, 85)));
    var wrong = fixture(1, 17);
    wrong.worker.notice_ticks -= 1;
    try t.expectError(error.UnboundS2PartyInNotice, Worker.init(wrong));
}

test "PARTYIN state2 prints complete current name and authored role exactly once, never arms state3" {
    const t = std.testing;
    for ([_]u1{ 0, 1 }) |bank| {
        const name = names.Sample{ .text = names.Text.parse("Nanami").?, .origin = .cold_table };
        var w = try Worker.init(fixture(bank, 18));
        for (0..16) |_| {
            w.tickWithName(name);
            try t.expect(w.lines == null);
        }
        try t.expect(w.window.phase == .open);
        var empty = w;
        empty.tickWithName(.{ .text = .{}, .origin = .cold_table });
        try t.expect(empty.lines == null and empty.phase == .await_state2_presentation);
        w.tickWithName(name);
        const shown = w.view().?.lines.?;
        try t.expectEqualStrings("Nanami", shown.name.text.slice());
        try t.expectEqualStrings("joins party", &shown.role);
        for (0..83) |_| w.tickWithName(null);
        try t.expect(w.phase == .await_status_panel and std.meta.eql(shown, w.view().?.lines.?));
    }
}
