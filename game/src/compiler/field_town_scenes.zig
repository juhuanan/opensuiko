//! Identify the qualified Kalekka and harbor scripts and their field staging.
const std = @import("std");
const region = @import("region.zig");
const text = @import("text.zig");

pub const Scene = enum {
    none,
    kalekka_return,
    kalekka_gate,
    kalekka_seeds,
    kalekka_scroll,
    kalekka_fade,
    kalekka_reply,
    harbor_workshop,
    harbor_exchange,
    harbor_trade,
    harbor_counter,
    kalekka_door,

    pub fn identify(raw: []const u8, has_motion: bool, inn_trade_actor: bool) Scene {
        if (std.mem.startsWith(u8, raw, &.{ 9, 0xCD, 0x20, 0x41, 0x35, 3, 3, 11, 59, 0xFD })) return .kalekka_door;
        if (!has_motion) return .none;
        if (std.mem.startsWith(u8, raw, &.{
            9, 0xCD, 1, 0x10, 41, 54, 0x11, 0x80, 0, 0x11, 0, 2, 0x30, 7, 3, 1, 41,
        })) return .kalekka_return;
        if (std.mem.startsWith(u8, raw, &.{ 9, 0xCD, 2, 0x11, 0x80, 0, 0x3B, 2, 8, 35, 0x36 })) return .kalekka_gate;
        if (std.mem.startsWith(u8, raw, &.{ 0x10, 84, 15, 0x11, 0x80, 1, 0x4D, 3, 2, 1, 0x4D, 2, 2, 0x41, 0x96, 0x49, 0xFD, 0xA1 })) return .kalekka_seeds;
        if (std.mem.startsWith(u8, raw, &.{ 0x41, 0x96, 0x49, 0xFD, 0xAD, 0, 0, 6, 0x0B, 0x10, 1 }) or
            (text.active_pal_translation == .german and
                std.mem.startsWith(u8, raw, &.{ 0x41, 0x96, 0x49, 0xFD, 0xAD, 0, 0, 10, 10, 10, 2 }))) return .kalekka_scroll;
        if (std.mem.startsWith(u8, raw, &.{ 0x24, 0x0A, 5, 0x4C, 2, 0, 0x25, 0x0A, 3, 0x32, 0x80, 1, 3, 5, 0x33, 0xFD })) return .kalekka_fade;
        if (std.mem.startsWith(u8, raw, &.{ 0, 0, 8, 10, 12, 1, 0x1C, 0, 3, 7, 2, 1, 0, 0x46, 0x10 })) return .kalekka_reply;
        if (std.mem.startsWith(u8, raw, &.{ 9, 0xC8, 2, 0x11, 0x80, 2, 0x32, 2, 4, 4, 0, 5, 5, 0x33, 0x0A, 5, 0x30, 0x0F, 0 })) return .harbor_workshop;
        if (std.mem.startsWith(u8, raw, &.{ 0x0B, 4, 0x12, 0, 86 })) return .harbor_exchange;
        if (raw.len >= 5 and std.mem.startsWith(u8, raw, &.{ 0x41, 0x96, 0x49, 0xFD }) and
            raw[4] >= 0x9D and (raw[4] <= 0x9F or
            (inn_trade_actor and raw[4] == 0xA0))) return .harbor_trade;
        if (std.mem.startsWith(u8, raw, &.{ 0x10, 39, 37, 0x11, 0x80, 1, 0x4D, 3, 11, 1, 0x4D, 2, 11 })) return .harbor_counter;
        return .none;
    }

    pub fn omits(self: Scene, row: region.EventRow, is_target: bool) bool {
        const args = row.operands;
        return switch (self) {
            .none, .kalekka_door => false,
            .kalekka_return => !is_target and switch (row.op) {
                0x11, 0x30...0x33 => true,
                7 => args[0] == 3 or args[0] == 4,
                else => false,
            },
            .kalekka_gate => !is_target and switch (row.op) {
                0x11, 0x32, 0x33, 0x36...0x38, 0x3B => true,
                else => false,
            },
            .kalekka_fade => (row.op == 0x4C and args[0] == 2) or row.op == 0x32 or row.op == 0x33,
            .kalekka_reply => row.op == 0,
            .kalekka_seeds, .kalekka_scroll => !is_target and switch (row.op) {
                0, 0x11, 0x3A, 0x4D => true,
                else => false,
            },
            .harbor_workshop => !is_target and switch (row.op) {
                0, 0x11, 0x0F, 0x30...0x33, 0x4D => true,
                else => false,
            },
            .harbor_exchange, .harbor_counter, .harbor_trade => switch (row.op) {
                0 => !is_target and (std.mem.eql(u8, args, &.{ 0, 10, 10, 12, 2 }) or
                    (self != .harbor_counter and std.mem.eql(u8, args, &.{ 0, 6, 11, 16, 1 }))),
                0x11 => !is_target and std.mem.eql(u8, args, &.{ 0x80, 1 }),
                0x3A => !is_target and args[0] == 4,
                0x4D => self == .harbor_counter and ((!is_target and args[1] == 11) or std.mem.eql(u8, args, &.{ 3, 11, 0 })),
                else => false,
            },
        };
    }
};

test "harbor counter retains a targeted stage write and omits its matching clear" {
    const raw = [_]u8{ 0x10, 39, 37, 0x11, 0x80, 1, 0x4D, 3, 11, 1, 0x4D, 2, 11 };
    const scene = Scene.identify(&raw, true, false);
    try std.testing.expectEqual(Scene.harbor_counter, scene);
    try std.testing.expectEqual(Scene.none, Scene.identify(&raw, false, false));
    var row = region.EventRow{ .pc = 6, .op = 0x4D, .operands = &.{ 3, 11, 1 }, .unknown_layout = false, .null_table = false };
    try std.testing.expect(scene.omits(row, false));
    try std.testing.expect(!scene.omits(row, true));
    row.operands = &.{ 3, 11, 0 };
    try std.testing.expect(scene.omits(row, true));
}

test "Kalekka scroll and harbor trades select distinct reward scripts" {
    const scroll = [_]u8{ 0x41, 0x96, 0x49, 0xFD, 0xAD, 0, 0, 6, 0x0B, 0x10, 1 };
    try std.testing.expectEqual(Scene.kalekka_scroll, Scene.identify(&scroll, true, false));
    try std.testing.expectEqual(Scene.none, Scene.identify(scroll[0..5], true, false));
    const trade = [_]u8{ 0x41, 0x96, 0x49, 0xFD, 0xA0 };
    try std.testing.expectEqual(Scene.none, Scene.identify(&trade, true, false));
    try std.testing.expectEqual(Scene.harbor_trade, Scene.identify(&trade, true, true));
}
