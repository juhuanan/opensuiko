//! Scoped post-admission S2 field draw owner. This orders only the native
//! idle pass and the presentation-pair callsites. The host observes each
//! callback in place and may run other verified consumers between operations
//! on the same stream. This object cannot schedule a tick or seed the stream.
const std = @import("std");
const random = @import("s2_field_random.zig");
const Draws = @import("battle_rules").Draws;

pub const IdleChoice = random.IdleChoice;
pub const Stage = enum { suppressed, idle, presentation, finished };

pub const IdleObservation = struct {
    actor: random.ActorObservation,
    facing: ?u2,
};

pub const DrawSlot = struct { live_flag: u8, drawable_ready: bool };

pub const PresentationObservation = struct {
    scene_flags: u16,
    counter19_before_arm: ?u8,
    field_movement_flags: ?u16,
    hero_velocity: ?[2]i32,
    /// Exact field+68 + 12*n occupancy after prior presentation work.
    /// A free flag is not proof that its destination drawable (+76) is bound.
    slots: ?[4]DrawSlot,
    hero_coordinates: ?[2]u16,
};

pub const Pair = struct { slot: u2, raw_coordinates: [2]u16 };

pub const Frame = struct {
    stage: Stage,
    next_slot: u16 = 1,
    stop_slot: u16,

    /// Original phase 2: after trigger pump and arrival/encounter probing.
    /// 80093778: parent phase 40 bypasses actor work only, not presentation.
    pub fn open(field_phase: u8, events_after_pump: u16, parent_phase_after_admission: u8, field_actor_count: u8) !Frame {
        if (field_actor_count > 248) return error.InvalidS2FieldActorCount;
        return .{
            .stage = if (field_phase != 2 or events_after_pump & 4 != 0)
                .suppressed
            else if (parent_phase_after_admission == 40)
                .presentation
            else
                .idle,
            .stop_slot = @as(u16, field_actor_count) + 8,
        };
    }

    /// Slot 1 begins the native scan; original physical party slots 1..7
    /// precede area rows 8 onward. Unknown active/drawable state needs a host
    /// observation rather than an assumed inactive row. A random draw with
    /// unchanged facing still consumes the original call.
    pub fn idleSlot(self: *Frame, slot: u16, obs: ?IdleObservation, draws: *Draws) !?random.IdleChoice {
        if (self.stage != .idle or slot != self.next_slot) return error.UnexpectedS2IdleSlot;
        const current = obs orelse return error.UnboundS2IdleActor;
        const decision: ?random.IdleChoice = switch (random.idleGate(current.actor)) {
            .no_idle_draw => null,
            .unbound => return error.UnboundS2IdleActor,
            .needs_one => |mode| choice: {
                const facing = current.facing orelse return error.UnboundS2IdleActor;
                var tape = try checkedStream(draws);
                const result = random.idleChoice(mode, facing, current.actor.flags & 1 != 0, try tape.next());
                draws.* = tape;
                break :choice result;
            },
        };
        self.next_slot += 1;
        if (self.next_slot == self.stop_slot) self.stage = .presentation;
        return decision;
    }

    /// 80098A10..98C04. Observe after earlier presentation work, not from
    /// room age. Production owners must perform the presentation writes
    /// separately; this hands back raw offsets before facing adjustments.
    pub fn paintPair(self: *Frame, obs: ?PresentationObservation, draws: *Draws) !?Pair {
        if (self.stage != .presentation) return error.UnexpectedS2FieldPresentation;
        const current = obs orelse return error.UnboundS2FieldPresentation;
        if (current.scene_flags & 0x4000 != 0) {
            self.stage = .finished;
            return null;
        }
        var counter = current.counter19_before_arm orelse return error.UnboundS2FieldPresentation;
        if (counter == 0) {
            const flags = current.field_movement_flags orelse return error.UnboundS2FieldPresentation;
            if (flags & 0x82 != 0) {
                const velocity = current.hero_velocity orelse return error.UnboundS2FieldPresentation;
                if (velocity[0] != 0 or velocity[1] != 0) counter = 15;
            }
        }
        if (counter == 0 or counter % 5 != 0) {
            self.stage = .finished;
            return null;
        }
        const slots = current.slots orelse return error.UnboundS2FieldPresentation;
        var occupied: [4]u8 = undefined;
        for (slots, &occupied) |read, *out| out.* = read.live_flag;
        const result: ?Pair = switch (random.presentationGate(current.scene_flags, counter, occupied)) {
            .no_pair => null,
            .first_free_slot => |slot| allocation: {
                if (!slots[slot].drawable_ready) return error.UnboundS2FieldPresentation;
                const coordinates = current.hero_coordinates orelse return error.UnboundS2FieldPresentation;
                var tape = try checkedStream(draws);
                const horizontal = try tape.next();
                const vertical = try tape.next();
                draws.* = tape;
                break :allocation .{ .slot = slot, .raw_coordinates = random.presentationOffsets(coordinates, horizontal, vertical) };
            },
        };
        self.stage = .finished;
        return result;
    }
};

fn checkedStream(draws: *const Draws) !Draws {
    if (draws.bios_state == null or !draws.valid()) return error.UnboundS2FieldDraws;
    return draws.*;
}

const absent_actor: IdleObservation = .{
    .actor = .{
        .active = 0,
        .remaining = 0,
        .flags = 0,
        .activation_flags = 0,
        .motion_bits = 0,
        .drawable_flags = null,
        .idle_mode = null,
    },
    .facing = null,
};

const ready_actor: IdleObservation = .{
    .actor = .{
        .active = 1,
        .remaining = 0,
        .flags = 0,
        .activation_flags = 3,
        .motion_bits = 0,
        .drawable_flags = 0,
        .idle_mode = 1,
    },
    .facing = 0,
};

const free_slots: [4]DrawSlot = .{
    .{ .live_flag = 1, .drawable_ready = true },
    .{ .live_flag = 0, .drawable_ready = true },
    .{ .live_flag = 0, .drawable_ready = true },
    .{ .live_flag = 0, .drawable_ready = true },
};

test "original tent slot 12 does not draw on show flags alone; ordered readiness later borrows one" {
    // VA01/1 event 2 actually shows physical slot 12. This is a controlled
    // callback observation, not a claim the original always reaches it
    // with zero countdown or this drawable/PRNG sample.
    var frame = try Frame.open(2, 0, 2, 32);
    var draws: Draws = .{ .bios_state = 0x12345678 };
    for (1..12) |slot| try std.testing.expect(try frame.idleSlot(@intCast(slot), absent_actor, &draws) == null);
    var shown = ready_actor;
    shown.facing = 3;
    shown.actor.drawable_flags = null;
    try std.testing.expectError(error.UnboundS2IdleActor, frame.idleSlot(12, shown, &draws));
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    try std.testing.expectEqual(@as(u16, 12), frame.next_slot);
    try std.testing.expectError(error.UnexpectedS2IdleSlot, frame.idleSlot(13, shown, &draws));
    shown.actor.drawable_flags = 0;
    const choice = (try frame.idleSlot(12, shown, &draws)).?;
    try std.testing.expectEqual(@as(?u2, 1), choice.movement_callback);
    for (13..40) |slot| try std.testing.expect(try frame.idleSlot(@intCast(slot), absent_actor, &draws) == null);
    try std.testing.expect(try frame.paintPair(.{
        .scene_flags = 0xc000, // actual VA01/1 source; excludes the pair even if drawfields are absent
        .counter19_before_arm = null,
        .field_movement_flags = null,
        .hero_velocity = null,
        .slots = null,
        .hero_coordinates = null,
    }, &draws) == null);
    try std.testing.expectEqual(Stage.finished, frame.stage);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
    try std.testing.expectEqual(@as(?u32, 0x0b719151), draws.bios_state);
}

test "VA09 phase 40 bypasses idle but still reaches the paired draw with a writable original slot" {
    var frame = try Frame.open(2, 0, 40, 14); // actual VA09/0 actor count and numbered 53 phase
    var draws: Draws = .{ .bios_state = 0x12345678 };
    try std.testing.expectError(error.UnexpectedS2IdleSlot, frame.idleSlot(1, ready_actor, &draws));
    var current: PresentationObservation = .{
        .scene_flags = 0,
        .counter19_before_arm = 0,
        .field_movement_flags = 0x80,
        .hero_velocity = .{ 0, -1 },
        .slots = free_slots,
        .hero_coordinates = .{ 56, 64 },
    };
    current.slots.?[1].drawable_ready = false;
    try std.testing.expectError(error.UnboundS2FieldPresentation, frame.paintPair(current, &draws));
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);
    current.slots.?[1].drawable_ready = true;
    draws.cursor = std.math.maxInt(usize) - 1;
    try std.testing.expectError(error.RandomInputExhausted, frame.paintPair(current, &draws));
    try std.testing.expectEqual(@as(?u32, 0x12345678), draws.bios_state);
    draws.cursor = 0;
    try std.testing.expectEqualDeep(Pair{ .slot = 1, .raw_coordinates = .{ 56, 61 } }, (try frame.paintPair(current, &draws)).?);
    try std.testing.expectEqual(@as(?u32, 0x6f47bdb6), draws.bios_state);
    try std.testing.expectEqual(@as(usize, 2), draws.cursor);
    try std.testing.expectError(error.UnexpectedS2FieldPresentation, frame.paintPair(current, &draws));
}

test "one VA01 camp frame borrows the same stream for its physical idle slot then both offsets" {
    // Original VA01/0 event 5 or 6 activates physical type-1 slot 13.
    // The caller here explicitly supplies a controlled later ready observation.
    var frame = try Frame.open(2, 0, 2, 52);
    var draws: Draws = .{ .bios_state = 0x12345678 };
    for (1..13) |slot| _ = try frame.idleSlot(@intCast(slot), absent_actor, &draws);
    const decision = (try frame.idleSlot(13, ready_actor, &draws)).?;
    try std.testing.expectEqual(@as(?u2, 1), decision.movement_callback);
    for (14..60) |slot| _ = try frame.idleSlot(@intCast(slot), absent_actor, &draws);
    const pair = (try frame.paintPair(.{
        .scene_flags = 0,
        .counter19_before_arm = 10,
        .field_movement_flags = null,
        .hero_velocity = null,
        .slots = free_slots,
        .hero_coordinates = .{ 56, 64 },
    }, &draws)).?;
    try std.testing.expectEqualDeep(Pair{ .slot = 1, .raw_coordinates = .{ 59, 63 } }, pair);
    try std.testing.expectEqual(@as(?u32, 0x2e1d6ab7), draws.bios_state);
    try std.testing.expectEqual(@as(usize, 3), draws.cursor);
}

test "real mode-two source starts dormant; only a qualified live slot tick draws" {
    // VD05/0 physical slot 12 has original mode two, initially active 0.
    // A synthetic later active observation must not be treated as a cold input.
    var frame = try Frame.open(2, 0, 2, 44);
    var draws: Draws = .{ .bios_state = 0x0b719151 };
    for (1..12) |slot| _ = try frame.idleSlot(@intCast(slot), absent_actor, &draws);
    var native = ready_actor;
    native.actor.idle_mode = 2;
    native.actor.active = 0;
    var cold = frame;
    try std.testing.expect(try cold.idleSlot(12, native, &draws) == null);
    try std.testing.expectEqual(@as(usize, 0), draws.cursor);

    native.actor.active = 1;
    const later = (try frame.idleSlot(12, native, &draws)).?;
    // Bucket 13 waits in mode one but still requests same-facing movement
    // in the original mode-two dispatch table.
    try std.testing.expectEqual(@as(?u2, null), later.movement_callback);
    try std.testing.expectEqual(@as(usize, 1), draws.cursor);
    const paused = try Frame.open(2, 4, 40, 44);
    try std.testing.expectEqual(Stage.suppressed, paused.stage);
}
