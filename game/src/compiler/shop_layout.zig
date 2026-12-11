//! Linked MAIN.EXE locations used by the PS1 shop/items exporter. The
//! reference addresses are NA 1.1 symbols. Pointers read from the selected
//! executable already refer to that release.
const std = @import("std");
const ps1 = @import("ps1_release.zig");

pub const Layout = enum {
    north_america_1_1,
    north_america_1_0,
    europe,

    pub fn forRelease(id: ps1.Id) !Layout {
        return switch (id) {
            .north_america_1_1 => .north_america_1_1,
            .north_america_1_0 => .north_america_1_0,
            .europe => .europe,
            .japan_1_1 => error.UnsupportedJapaneseShopRules,
            .asia, .japan_original => error.UnqualifiedPs1Layout,
        };
    }

    pub fn address(self: Layout, comptime na11: u32) u32 {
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
