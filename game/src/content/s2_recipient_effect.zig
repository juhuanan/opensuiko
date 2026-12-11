//! Native ordinary target programs describe when a hit/KO becomes visible.
//! This metadata describes resource decisions, not rendered pixels or HP.
const std = @import("std");

pub const Mask = struct { set: bool, other: bool, bits: u16 };
pub const Small = struct { group: u8, selector_word: u16, resource: u16, offset: [2]i16, delay: u8 };
pub const Spray = struct { count: u8, profile: u8, shape: u8, magnitude: [2]i16, offset: [3]i16 };
pub const Plume = struct { count: u8, angles: u8, palette: u8, radius: i16, parameter: i16 };
pub const Op = union(enum) {
    halt: u1,
    retire_object,
    actor_flags: Mask,
    drawable_14: u16,
    drawable_16: u16,
    rgb: [3]u8,
    reset_rgb,
    material_23: u16,
    material_24: u16,
    visibility_25: u16,
    delay: u16,
    motion: struct { mode: u8, ticks: u16, parameters: [6]i16 },
    wait_motion,
    sequence: u8,
    wait_sequence,
    signal: Mask,
    busy: Mask,
    sound: u16,
    object_offset: [2]i16,
    tint: u16,
    reset_tint,
    queue_number: [2]u16,
    phase: u16,
    bind_number,
    wait_phase: u16,
    child: Small,
    spray: Spray,
    plume: Plume,
};
pub const Step = struct { word: u16, op: Op };
pub const Plan = struct {
    program: u32,
    steps: []const Step,
    pub fn validate(p: Plan, extent: usize) !void {
        if (p.program == 0 or p.program & 1 != 0 or p.steps.len == 0 or p.steps.len > 256) return error.InvalidS2RecipientPlan;
        var next_word: u16 = 0;
        for (p.steps, 0..) |s, i| {
            const words: u16 = switch (s.op) {
                .halt, .retire_object, .wait_motion, .wait_sequence, .reset_rgb, .reset_tint => 1,
                .delay, .sequence, .drawable_14, .drawable_16, .material_23, .material_24, .visibility_25, .tint, .phase, .wait_phase, .sound => 2,
                .object_offset, .queue_number, .bind_number => 3,
                .rgb, .signal, .busy, .actor_flags => 4,
                .plume => 6,
                .child => 7,
                .motion, .spray => 9,
            };
            if (s.word != next_word) return error.InvalidS2RecipientPlan;
            next_word += words;
            if ((i == 0 and s.word != 0) or (i > 0 and p.steps[i - 1].word >= s.word) or (s.op == .halt) != (i + 1 == p.steps.len) or @as(u64, p.program) + 2 * @as(u64, s.word) + 2 > extent) return error.InvalidS2RecipientPlan;
            switch (s.op) {
                .child => |v| if (v.group != 1 or v.selector_word > 32767 or (v.selector_word % 256) / 3 >= 6) return error.UnboundS2RecipientChild,
                .spray => |v| if (v.count == 0 or v.count > 64 or v.profile >= 5 or v.shape >= 5) return error.UnboundS2RecipientSpray,
                .plume => |v| if (v.count == 0 or v.count > 64 or v.angles >= 4 or v.palette >= 4) return error.UnboundS2RecipientPlume,
                .delay => |n| if (n == 0 or n >= 32768) return error.InvalidS2RecipientPlan,
                .motion => |m| if (m.mode != 1 and m.mode != 5 or m.ticks < 2 or m.ticks > 1000) return error.UnboundS2RecipientMotion,
                else => {},
            }
        }
    }
};
