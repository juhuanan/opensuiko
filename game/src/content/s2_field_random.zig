//! Native S2 field draw boundaries. These projections consume no RNG and
//! do not schedule motion, change the VM, or establish a live field seed.
//! The caller must observe the active callback/actor in physical order and
//! borrow the one evolving BIOS stream when the original reaches a draw.
const std = @import("std");

/// SLUS_009.58 P19 (8009D578..A8). Check only *after* the original predicate
/// reader has admitted this instruction, including prior predicates and the
/// trigger mask. Even operand 0 or 1 consumes the call before failing.
pub fn predicate19(operand: u8, draw: u15) bool {
    return (@as(u32, draw) * operand) >> 15 != 0;
}

pub const Idle = enum { mode_one, mode_two };
pub const IdleGate = union(enum) { no_idle_draw, unbound, needs_one: Idle };

/// Observe a physical actor row after the phase-2 movement update. The
/// byte at actor+1 must be exactly 1 (not the export's bool visibility);
/// source actor+5 is only the *initial* live mode (+8).
pub const ActorObservation = struct {
    active: u8, // actor+1
    remaining: u16, // actor+38
    flags: u16, // actor+16
    activation_flags: u16, // actor+20
    motion_bits: u8, // actor+5
    drawable_flags: ?u16, // *(actor+64), no fabricated ready pointer
    idle_mode: ?u8, // actor+8; old exporters do not establish it
};

/// 80097880..80097AF4. A blocked actor doesn't advance the idle draw;
/// an occupied row with absent readiness cannot be called blocked.
pub fn idleGate(actor: ActorObservation) IdleGate {
    if (actor.active != 1 or actor.remaining != 0 or actor.flags & 0x40 != 0)
        return .no_idle_draw;
    if (actor.activation_flags & 1 == 0 or actor.motion_bits & 8 != 0)
        return .no_idle_draw;
    const drawable_flags = actor.drawable_flags orelse return .unbound;
    if (drawable_flags & 0x80 != 0 or actor.flags & 8 != 0)
        return .no_idle_draw;
    return switch (actor.idle_mode orelse return .unbound) {
        1 => .{ .needs_one = .mode_one },
        2 => .{ .needs_one = .mode_two },
        else => .no_idle_draw,
    };
}

pub const IdleChoice = union(enum) {
    unchanged,
    /// Invoke the existing movement owner; this result is not collision or a
    /// landed move, and an unchanged facing can still request the move.
    movement_callback: ?u2,
    /// Mode 1 buckets 10..14 write +38=47, zero both velocity components
    /// and clear bit 0 of +16. The callback does not move the actor.
    wait_47,
};

/// 800976B0/800977CC and their separate 15-entry dispatch tables. This
/// samples a draw the scheduler has already admitted, including no-op
/// outcomes. It must not replace the native movement/collision owner.
pub fn idleChoice(mode: Idle, facing: u2, movement_latched: bool, draw: u15) IdleChoice {
    const bucket = (@as(u32, draw) * 15) >> 15;
    if (bucket < 4) {
        const candidate: u2 = @intCast(bucket);
        // The facing comparisons in the table have different per-direction
        // addresses, but compare against the same raw direction written.
        if (candidate == facing or (mode == .mode_one and movement_latched))
            return .unchanged;
        return .{ .movement_callback = candidate };
    }
    if (mode == .mode_one and bucket >= 10) return .wait_47;
    return .{ .movement_callback = null };
}

pub const PresentationGate = union(enum) { no_pair, first_free_slot: u2 };

/// 800982F0's *later* read after its earlier presentation callbacks;
/// called after NPC motion on a normal phase-2 frame. A parent already
/// entering battle (phase 40) skips movement and NPC idle, NOT this pass.
/// Slots are field+68 + 12*i. A producer must own their current state,
/// not infer it from hero movement/position in the port.
pub fn presentationGate(scene_flags: u16, counter19: u8, slot_flags: [4]u8) PresentationGate {
    if (scene_flags & 0x4000 != 0 or counter19 == 0 or counter19 % 5 != 0)
        return .no_pair;
    for (slot_flags, 0..) |flag, i| {
        if (flag == 0) return .{ .first_free_slot = @intCast(i) };
    }
    return .no_pair;
}

/// 80098B10/80098B34 consume two draws in this order. This extracts only
/// the raw uint16 offsets *before* facing adjustments and graphics work.
pub fn presentationOffsets(base: [2]u16, first: u15, second: u15) [2]u16 {
    return .{ base[0] +% (first >> 13), base[1] -% (second >> 13) };
}

pub const Numbered53 = union(enum) {
    retry_same_instruction,
    unsupported_source,
    cleared_reservation: u8,
};

/// 8009F770..F7D0. Only a numbered mode-1 field bank is represented here;
/// F0, random admission and duels use other paths. The handler itself
/// consumes no draw: variant selection later uses the existing encounter
/// owner, which still draws when the cleared bank contains one variant.
pub fn numbered53(mode: u8, selector: u8, native_actor_gate_open: bool, checked_selector: ?u8) Numbered53 {
    if (!native_actor_gate_open) return .retry_same_instruction;
    if (mode != 1 or selector == 0 or selector == 0xF0 or checked_selector != selector)
        return .unsupported_source;
    return .{ .cleared_reservation = selector };
}

test "P19 decision cutpoints match inverse integer bound for every 15-bit sample" {
    for ([_]u8{ 0, 1, 2, 3, 25, 60, 240, 255 }) |operand| {
        var misses: u32 = 0;
        for (0..32768) |draw| {
            if (!predicate19(operand, @intCast(draw))) misses += 1;
        }
        const expected = if (operand <= 1) 32768 else (32767 / @as(u32, operand)) + 1;
        try std.testing.expectEqual(expected, misses);
    }
    try std.testing.expect(!predicate19(3, 10922));
    try std.testing.expect(predicate19(3, 10923));
}

test "an active actor proves idle draw only at its actual ready slot" {
    const initial: ActorObservation = .{
        .active = 1,
        .remaining = 0,
        .flags = 0,
        .activation_flags = 1,
        .motion_bits = 0,
        .drawable_flags = 0,
        .idle_mode = 2,
    };
    try std.testing.expectEqual(Idle.mode_two, idleGate(initial).needs_one);
    var a = initial;
    a.idle_mode = null;
    try std.testing.expectEqual(IdleGate.unbound, idleGate(a));
    a = initial;
    a.active = 2; // Nonzero visibility alone is not the native active byte.
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
    a = initial;
    a.remaining = 1;
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
    a = initial;
    a.flags = 0x40;
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
    a.flags = 8;
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
    a = initial;
    a.activation_flags = 0;
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
    a = initial;
    a.motion_bits = 8;
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
    a = initial;
    a.drawable_flags = null;
    try std.testing.expectEqual(IdleGate.unbound, idleGate(a));
    a.drawable_flags = 0x80;
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
    a = initial;
    a.idle_mode = 0;
    try std.testing.expectEqual(IdleGate.no_idle_draw, idleGate(a));
}

test "original idle cases preserve mode-one stop versus mode-two repeat" {
    for (0..15) |bucket| {
        // Independent inverse bound to pick the first sample in every cell.
        const draw: u15 = @intCast((bucket * 32768 + 14) / 15);
        const a = idleChoice(.mode_one, 3, false, draw);
        const b = idleChoice(.mode_two, 3, true, draw);
        if (bucket < 3) {
            try std.testing.expectEqual(@as(?u2, @intCast(bucket)), a.movement_callback);
            try std.testing.expectEqual(a, b);
            try std.testing.expectEqual(IdleChoice.unchanged, idleChoice(.mode_one, 3, true, draw));
        } else if (bucket == 3) {
            try std.testing.expectEqual(IdleChoice.unchanged, a);
            try std.testing.expectEqual(a, b);
        } else {
            try std.testing.expectEqual(@as(?u2, null), b.movement_callback);
            if (bucket >= 10) try std.testing.expectEqual(IdleChoice.wait_47, a) else try std.testing.expectEqual(a, b);
        }
    }
}

test "presentation pair selects first available slot only at its own countdown edge" {
    try std.testing.expectEqual(PresentationGate.no_pair, presentationGate(0x4000, 15, .{ 0, 0, 0, 0 }));
    try std.testing.expectEqual(PresentationGate.no_pair, presentationGate(0, 0, .{ 0, 0, 0, 0 }));
    try std.testing.expectEqual(PresentationGate.no_pair, presentationGate(0, 4, .{ 0, 0, 0, 0 }));
    try std.testing.expectEqual(PresentationGate.no_pair, presentationGate(0, 10, .{ 1, 2, 1, 3 }));
    try std.testing.expectEqual(@as(u2, 2), presentationGate(0, 5, .{ 1, 2, 0, 0 }).first_free_slot);
    try std.testing.expectEqual([2]u16{ 1, 65535 }, presentationOffsets(.{ 65534, 1 }, 32767, 16384));
}

test "real VA09 mode-one selector clears only after the original retry gate" {
    try std.testing.expectEqual(Numbered53.retry_same_instruction, numbered53(1, 2, false, 2));
    try std.testing.expectEqual(Numbered53.unsupported_source, numbered53(1, 2, true, null));
    try std.testing.expectEqual(Numbered53.unsupported_source, numbered53(1, 0xf0, true, 0xf0));
    try std.testing.expectEqual(Numbered53.unsupported_source, numbered53(2, 2, true, 2));
    try std.testing.expectEqual(@as(u8, 2), numbered53(1, 2, true, 2).cleared_reservation);
}
