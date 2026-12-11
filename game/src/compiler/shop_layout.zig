//! Linked MAIN.EXE locations used by the PS1 shop/items exporter. The
//! reference addresses are NA 1.1 symbols. Pointers read from the selected
//! executable already refer to that release.
const std = @import("std");
const ps1 = @import("ps1_release.zig");

pub const Layout = enum {
    north_america_1_1,
    north_america_1_0,
    europe,
    japan_1_1,
    japan_original,

    pub fn isJapanese(self: Layout) bool {
        return self == .japan_1_1 or self == .japan_original;
    }

    pub fn forRelease(id: ps1.Id) !Layout {
        return switch (id) {
            .north_america_1_1, .asia => .north_america_1_1,
            .north_america_1_0 => .north_america_1_0,
            .europe => .europe,
            .japan_1_1 => .japan_1_1,
            .japan_original => .japan_original,
        };
    }

    pub fn address(self: Layout, comptime na11: u32) u32 {
        if (self.isJapanese()) {
            const jp11 = comptime switch (na11) {
                0x800CA38C, 0x800CA408 => na11 + 0x361C,
                0x800CBBE8 => 0x800CF69C,
                0x800CC164 => 0x800CFD5C,
                0x800D0B74...0x800D0CD8 => na11 + 0x4354,
                0x800D1244, 0x800D1268, 0x800D1424 => na11 + 0x4364,
                0x800D1BE4 => 0x800D5FA8,
                0x800D32B0 => 0x800D792C,
                0x800D3BC4 => 0x800D82CC,
                0x800D4014 => 0x800D8754,
                0x800D5548 => 0x800D9D70,
                0x800DBBF4, 0x800DBC58 => na11 + 0x5458,
                0x800E0778...0x800E358C => na11 + 0x5850,
                0x800E3820 => 0x800E9064,
                0x800F0708...0x800F5270 => na11 + 0x5ED0,
                0x801397D0 => 0x8013F66C,
                0x80150810, 0x801508EC => na11 + 0x294C,
                0x80167658, 0x80167928 => na11 + 0x25F8,
                0x801686CC => 0x8016AD40,
                0x8016A0E0 => 0x8016C1BC,
                0x8016AB28 => 0x8016CA74,
                0x8016B080 => 0x8016CF98,
                0x8016BB88, 0x8016BB8C => na11 + 0x1F74,
                0x8016BC68, 0x8016BC70, 0x8016BC7C => na11 + 0x11C0,
                0x8016C2F0...0x8016C400 => na11 + 0x1F14,
                0x801765BC => 0x80177D84,
                else => @compileError("unmapped Japan 1.1 shop reference " ++ std.fmt.comptimePrint("0x{X}", .{na11})),
            };
            if (self == .japan_original) {
                return comptime switch (na11) {
                    0x800D0B74 => 0x800D4904,
                    0x800D0C08...0x800D0CD8 => na11 + 0x3D94,
                    0x800F0708 => 0x800F5DDC,
                    0x800F07AC => 0x800F5E84,
                    0x800F0850 => 0x800F5F2C,
                    0x800F0920 => 0x800F6000,
                    0x800F09F0 => 0x800F60D4,
                    0x800F3280 => 0x800F8858,
                    0x80167658...0x8016C400 => jp11 + 0x34FC,
                    0x801765BC => 0x80177D84 + 0x35BC,
                    0x800DBBF4 => 0x800E0A1C,
                    0x800DBC58 => 0x800E0A7C,
                    else => jp11,
                };
            }
            return jp11;
        }
        // Ranges cover the referenced members of each measured block. The two
        // NA 1.0 trigonometry entry points are linked independently.
        const sites = comptime switch (na11) {
            0x800CA38C, 0x800CA408 => .{ na11 + 0x1E4, na11 + 0x68 },
            0x800CBBE8...0x800DBC5C => .{ na11 + 0x1CC, na11 + 0x68 },
            0x800E0778...0x800E3820 => .{ na11 + 0x1C8, na11 + 0x68 },
            0x800F0708...0x800F5270 => .{ na11 + 0x1B0, na11 + 0x68 },
            0x801397D0 => .{ 0x80139224, 0x80139804 },
            0x80150810 => .{ 0x80154C20, 0x80150844 },
            0x801508EC => .{ 0x80154D28, 0x80150920 },
            0x80167658...0x8016C400 => .{ na11 + 0x45A4, na11 + 0x34 },
            0x801765BC => .{ 0x8017AC3C, 0x801765F0 },
            else => @compileError("unmapped PS1 shop reference " ++ std.fmt.comptimePrint("0x{X}", .{na11})),
        };
        return switch (self) {
            .north_america_1_1 => na11,
            .north_america_1_0 => sites[0],
            .europe => sites[1],
            .japan_1_1, .japan_original => unreachable,
        };
    }

    pub fn cite(self: Layout, allocator: std.mem.Allocator, comptime format: []const u8, comptime references: []const u32) ![]const u8 {
        const types: [references.len]type = @splat(u32);
        var args: @Tuple(&types) = undefined;
        inline for (references, 0..) |ref, i| args[i] = self.address(ref);
        return std.fmt.allocPrint(allocator, format, args);
    }
};

/// Check the complete linked word, including the operand of an instruction
/// that refers to a relocated symbol.
pub const WordPin = struct {
    addr: u32,
    word: u32,
    operand: union(enum) { literal, jump, pointer, low16: u32 } = .literal,

    pub fn expected(comptime pin: WordPin, layout: Layout) u32 {
        return switch (pin.operand) {
            .literal => pin.word,
            .pointer => layout.address(pin.word),
            .jump => blk: {
                const target = ((pin.addr + 4) & 0xF0000000) | ((pin.word & 0x03FFFFFF) << 2);
                break :blk (pin.word & 0xFC000000) | ((layout.address(target) >> 2) & 0x03FFFFFF);
            },
            .low16 => |target| blk: {
                if (pin.word & 0xFFFF != target & 0xFFFF) @compileError("shop instruction operand disagrees with its target");
                break :blk (pin.word & 0xFFFF0000) | (layout.address(target) & 0xFFFF);
            },
        };
    }
};
