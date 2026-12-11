//! Resident BC038 -> BC118 -> BB458, for an already disposed flags-zero
//! S2 loss. This is the portable main callback and outer fade register
//! path, not the original device, a completed GPU frame, or a field exit.
pub const material = @import("s2_resident_material.zig");
const std = @import("std");
pub const io = @import("s2_loss_requests.zig");
pub const party = @import("s2_loss_party.zig");
pub const lights = @import("s2_loss_lighting.zig");
pub const frames = @import("s2_loss_frame.zig");

const same = std.meta.eql;
const phase7: u32 = 0x800bc118;
pub const Layer = struct {
    frame: u32,
    slot: u16,
    blend: u8,
    rgb: [3]u8,
    edges: [4]i16 = .{ -160, -120, 160, 120 },
};

/// Only the S2 8F074 to-black operation. Its layer-0 subtractive primitive
/// is published BEFORE interpolation on each 8F11C posthook. Keep the
/// logical output available to the caller; don't invent a GPU scanout or
/// substitute S1's independent per-area 4-step fade.
pub const Fade = struct {
    anchor: ?*const Fade = null,
    binding: io.Binding = undefined,
    first: u32 = 0,
    level: u8 = 0,
    from: u8 = 0,
    to: u8 = 0xff,
    duration: u16 = 0,
    remaining: u16 = 0,
    submissions: u32 = 0,
    layer: ?Layer = null,

    fn start(f: *Fade, b: io.Binding, frame: u32, slot: u16, duration: u16) !void {
        if (f.anchor != null or b.generation == 0 or slot != 0 or duration == 0 or frame == 0) return error.UnboundS2LossFade;
        f.* = .{ .anchor = f, .binding = b, .first = frame, .duration = duration, .remaining = duration };
    }
    fn verify(f: *const Fade, b: io.Binding) !void {
        if (f.anchor != f or !same(f.binding, b) or f.duration == 0 or f.remaining > f.duration or f.from != 0 or f.to != 255 or
            f.remaining != f.duration -| f.submissions or
            (f.submissions == 0) != (f.layer == null)) return error.StaleS2LossFade;
        if (f.layer) |last| if (last.frame != @as(u64, f.first) + f.submissions - 1 or last.slot != 0 or last.blend != 2)
            return error.StaleS2LossFade;
        // Validate the *observed* current accumulator independently from the
        // mutating step. A changed remaining count/level must not skip a pass.
        const level: u8 = if (f.remaining == 0) f.to else if (f.submissions == 0) f.from else @intCast(@as(u32, f.to) * (f.submissions - 1) / f.duration);
        if (level != f.level) return error.StaleS2LossFade;
    }
    fn post(f: *Fade, b: io.Binding, frame: u32) !void {
        try f.verify(b);
        if (@as(u64, f.first) + f.submissions != frame) return error.StaleS2LossFade;
        f.layer = .{ .frame = frame, .slot = 0, .blend = 2, .rgb = @splat(f.level) };
        f.submissions += 1;
        if (f.remaining == 0) return; // still publishes full black
        f.level = @intCast((@as(u32, f.from) * f.remaining + @as(u32, f.to) * (f.duration - f.remaining)) / f.duration);
        f.remaining -= 1;
        if (f.remaining == 0) f.level = f.to;
    }
};

pub const Phase = enum { armed, callback, sound17, party_write, frame_capture };
pub const Handoff = struct {
    music: *io.Music,
    field: *io.Field,
    fade: Fade = .{},
    lighting: lights.Bank = .{},
    anchor: ?*const Handoff = null,
    binding: io.Binding = undefined,
    music_owner: *io.Music = undefined,
    field_owner: *io.Field = undefined,
    phase: Phase = .armed,
    callback: ?u32 = null,
    first: ?u32 = null,
    light_clear: ?u32 = null,
    cleared_rows: u8 = 0,
    returned_zero: ?u32 = null,
    release: ?io.ReleaseResult = null,
    display_rgb: ?[3]u8 = null, // BB4D0..DC, BEFORE BBB60; unrelated to fade level
    saved: ?party.Receipt = null,
    // The real two compact +9020 output bytes in this portable attempt.
    // Their clean prior is an explicit port initialization, not retail RAM.
    compact_ko: [2]u8 = .{ 0, 0 },

    pub fn forAttempt(q: anytype) !io.Binding {
        const n = if (q.continuation) |*v| v else return error.StaleS2LossVisit;
        if (q.anchor != q or q.generation == 0 or n.lease.generation != q.generation or n.lease.owner != @as(*const anyopaque, @ptrCast(q)) or
            n.saved.visit == 0 or n.saved.visit != n.lease.visit or n.round != 2 or q.source.round != 2) return error.StaleS2LossVisit;
        return .{ .owner = q, .visit = n.lease.visit, .generation = q.generation };
    }
    pub fn stamp(q: anytype) !party.Stamp {
        const b = try forAttempt(q);
        return .{ .owner = b.owner, .visit = b.visit, .generation = b.generation, .round = q.source.round };
    }
    fn origin(q: anytype) io.Pair {
        return .{ .region = q.source.b.area.region, .area = q.source.b.area.area };
    }
    pub fn arm(h: *Handoff, q: anytype) !void {
        const b = try forAttempt(q);
        if (h.anchor != null or h.phase != .armed or h.fade.anchor != null or q.loss == null or q.loss.?.handoff != null or
            q.n != 2 or q.m == 0 or q.source.flags != 0 or q.stage != .before_disposal or q.delay != 1)
            return error.StaleS2LossVisit;
        // Reject incomplete external state BEFORE disposal, sound or draw.
        _ = try h.music.plan10(b);
        _ = try h.field.planPreseek(b, origin(q), 0);
        try h.lighting.install(q);
        h.anchor = h;
        h.binding = b;
        h.music_owner = h.music;
        h.field_owner = h.field;
    }
    fn check(h: *const Handoff, q: anytype) !void {
        if (h.anchor != h or q.loss == null or q.loss.?.handoff != h or h.music != h.music_owner or h.field != h.field_owner or
            !same(try forAttempt(q), h.binding) or !same(h.binding, h.music.binding) or !same(h.binding, h.field.binding)) return error.StaleS2LossVisit;
        if (h.first != null and (h.field.anchor != h.field or h.music.anchor != h.music or h.field.observed == null or h.music.observed == null))
            return error.StaleS2LossVisit;
    }
    pub fn start(h: *Handoff, q: anytype, frame: u32) !void {
        try h.check(q);
        const req = q.loss.?.pending orelse return error.StaleS2LossVisit;
        if (h.phase != .armed or h.first != null or q.pass != .main or q.loss.?.freed != frame or req.next_callback != phase7 or
            req.phase7_countdown != 70 or req.fade_duration != 70 or req.fade_parameter != 0 or req.sound_command != 10 or req.field_transition_argument != 0)
            return error.UnboundS2LossFade;
        _ = try h.music.observe10(h.binding);
        try h.fade.start(h.binding, frame, req.fade_parameter, req.fade_duration);
        q.delay = req.phase7_countdown; // BC060: before executing 92C24
        _ = try h.field.preseek(h.binding, origin(q), req.field_transition_argument);
        h.first = frame;
        h.callback = req.next_callback;
        h.phase = .callback;
    }
    pub fn ready(h: *const Handoff, q: anytype, frame: u32) !void {
        try h.check(q);
        const start_frame = h.first orelse return error.StaleS2LossVisit;
        if (h.phase != .callback or h.callback != phase7 or q.stage != .loss_fading or frame != q.ordinal + 1 or
            q.ordinal < start_frame or q.ordinal - start_frame > 70 or q.delay != 70 - @as(i16, @intCast(q.ordinal - start_frame)) or
            h.fade.submissions != q.ordinal - start_frame + 1) return error.StaleS2LossPhase;
        try h.fade.verify(h.binding);
    }
    pub fn main(h: *Handoff, q: anytype, frame: u32) !void {
        try h.ready(q, frame);
        if (q.pass != .main) return error.StaleS2LossPhase;
        q.delay -= 1;
        if (q.delay == 1) {
            // BC180 clears the *lighting calculation byte* of the actual
            // occupied draw record. It does NOT hide or deactivate the actor.
            h.cleared_rows = try h.lighting.clear(q);
            h.light_clear = frame;
        }
        if (q.delay >= 0) return; // BC1C4: signed zero still returns -1
        h.callback = null;
        h.returned_zero = frame;
        h.phase = .sound17;
        q.stage = .loss_cleanup; // suspend inside BB458, BEFORE the tail
    }
    pub fn outerPost(h: *Handoff, q: anytype, frame: u32) !void {
        try h.check(q);
        if (q.ordinal != frame or q.stage != .loss_fading or q.pass != .after_sprites or h.phase != .callback)
            return error.StaleS2LossPhase;
        try h.lighting.capture(q);
        try h.fade.post(h.binding, frame);
    }
    /// Inspect the suspended transfer, without disposing anything, mutating
    /// audio/RNG or acknowledging any pixels. The native render posthook for
    /// this very callback has *not* happened yet.
    pub fn pendingFrame(h: *const Handoff, q: anytype, frame: u32) !frames.Request {
        try h.check(q);
        const saved = h.saved orelse return error.StaleS2LossPhase;
        if (h.phase != .frame_capture or q.stage != .loss_cleanup or h.returned_zero != frame or q.ordinal == std.math.maxInt(u32) or
            frame != q.ordinal + 1 or h.fade.layer == null or h.fade.layer.?.frame != q.ordinal or saved.frame != frame or
            !same(saved.stamp, try stamp(q)) or q.source.phase != .disposed or q.source.count != 0) return error.StaleS2LossPhase;
        return .{ .attempt = q, .handoff = h, .visit = h.binding.visit, .generation = h.binding.generation, .callback = frame, .previous_submission = q.ordinal };
    }
    /// Resume BB458 after its owned main actually returned zero. Missing
    /// audio or a stale party RAM borrow cannot release the subsequent
    /// physical handoff, and cannot repeat any already dispatched command.
    pub fn cleanup(h: *Handoff, q: anytype, frame: u32, ram: ?*party.Writeback) !void {
        try h.check(q);
        if (q.stage != .loss_cleanup or q.delay != -1 or h.returned_zero != frame or h.callback != null or q.ordinal + 1 != frame or
            q.pass != .main or h.fade.remaining != 0 or h.fade.layer == null or h.fade.layer.?.rgb[0] != 255 or h.light_clear == null)
            return error.StaleS2LossPhase;
        if (h.phase == .sound17) {
            h.release = try h.music.observe17(h.binding);
            h.display_rgb = @splat(8);
            h.phase = .party_write;
        }
        if (h.phase == .frame_capture) return error.UnboundS2LossFrameCapture;
        const w = ram orelse return error.UnboundS2LossPartyMemory;
        if (h.phase != .party_write or !same(h.release, h.music.observed_release) or h.release == null or
            w.anchor != w or w.ko_bytes != &h.compact_ko or q.n != w.party.len) return error.StaleS2LossPartyPermit;
        const st = try stamp(q);
        var working: [2]party.Knockout = undefined;
        for (q.source.people[0..q.n], q.view.rows[0..q.n], w.party, &working) |p, row, physical, *out| {
            if (row.identity != .party or row.identity.party != p.cid or p.cid != physical.cid or physical.max_hp != p.max_hp or
                p.defender.actor.status != row.status) return error.StaleS2LossPartyIdentity;
            out.* = .{ .cid = p.cid, .slot = physical.slot, .hp = p.hp, .status = p.defender.actor.status, .ko_ack = row.ko_ack };
        }
        h.saved = try w.write(.{ .stamp = st, .frame = frame, .callback = .bb4d8, .phase7_returned_zero = h.returned_zero == frame, .sound17_dispatched = h.release != null }, working);
        h.phase = .frame_capture;
        // 8EAE4 needs the actual double-buffer selector and completed 320x240
        // framebuffer pixels. The texture upload backing does not establish
        // either. Do not call BB588/BB5F0, restore HP to 1, or return mode 2.
    }
};

test "8F11C publishes before interpolation, including full black after all 70 real samples" {
    const owner: u8 = 0;
    const b = io.Binding{ .owner = &owner, .generation = 1, .visit = 9 };
    var f: Fade = .{};
    try f.start(b, 30, 0, 70);
    try std.testing.expectError(error.StaleS2LossFade, f.post(b, 31));
    for (0..71) |i| {
        try f.post(b, @intCast(30 + i));
        const expected: u8 = if (i == 0) 0 else if (i == 70) 255 else @intCast((i - 1) * 255 / 70);
        try std.testing.expectEqual([3]u8{ expected, expected, expected }, f.layer.?.rgb);
    }
    try std.testing.expect(f.level == 255 and f.remaining == 0 and f.submissions == 71);
    var cloned = f;
    try std.testing.expectError(error.StaleS2LossFade, cloned.post(b, 101));
    try std.testing.expectError(error.StaleS2LossFade, f.post(b, 100));
}
