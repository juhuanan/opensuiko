//! Locate a unique instruction sequence which materializes a table pointer.
const std = @import("std");

pub const Reference = struct { offset: usize, address: u32 };

fn word(body: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, body[at..][0..4], .little);
}

/// Match exact consumer instructions around LUI reg,hi / ADDIU reg,reg,lo.
/// The linker chooses both immediates and the placement of the consumer.
pub fn findAddress(body: []const u8, comptime reg: u5, comptime before: []const u32, comptime after: []const u32) !Reference {
    if (before.len == 0 or after.len == 0) @compileError("address loads need surrounding consumer instructions");
    const length = (before.len + 2 + after.len) * 4;
    const lui = 0x3C00 | @as(u32, reg);
    const addiu = 0x2400 | (@as(u32, reg) << 5) | @as(u32, reg);
    var found: ?Reference = null;
    var at: usize = 0;
    candidates: while (at + length <= body.len) : (at += 4) {
        for (before, 0..) |expected, i| if (word(body, at + i * 4) != expected) continue :candidates;
        const pair = at + before.len * 4;
        const hi = word(body, pair);
        const lo = word(body, pair + 4);
        if (hi >> 16 != lui or lo >> 16 != addiu) continue;
        for (after, 0..) |expected, i| if (word(body, pair + 8 + i * 4) != expected) continue :candidates;
        if (found != null) return error.AmbiguousAddressReference;
        const signed_lo: i16 = @bitCast(@as(u16, @truncate(lo)));
        found = .{ .offset = at, .address = (hi << 16) +% @as(u32, @bitCast(@as(i32, signed_lo))) };
    }
    return found orelse error.AddressReferenceMissing;
}
