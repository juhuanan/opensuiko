//! Static framing shared by the battle and item compiler consumers.
//! Lengths are in halfwords, from kit/tools/actor_script.py (MAIN dispatch
//! table at 0x8016BABC). Neither a length nor an opcode implies admission.
const std = @import("std");
const reader = @import("ps1_reader.zig");

pub const op_len_hw = [_]?u8{
    0, 0, 1, 2, 2, 1, 2, 2, 2, 2, 2, // 0..10
    2, 2, 2, 2, 3, 3, 5, 5, 5, 6, // 11..20
    1, 2, 9, 7, 4, 3, 3, 3, 3, 2, // 21..30
    2, 4, 6, 2, 3, null, 2, 1, 1, // 31..39
    3, 4, null, 4, 3, // 40..44
};

pub const Op = struct { op: u16, args: []const i16 };

pub fn halfwords(op: u16, data: []const u8, cursor: usize) !usize {
    if (op <= 2) return 1;
    if (op == 36) return 2;
    if (op == 42) {
        const count = try reader.readI16(data, cursor + 2);
        if (count < 0) return error.NegativeInlineOperandCount;
        return 2 + @as(usize, @intCast(count));
    }
    if (op >= op_len_hw.len) return error.UnsupportedActorScript;
    return op_len_hw[op] orelse return error.UnsupportedActorScript;
}

pub fn freeOps(allocator: std.mem.Allocator, rows: anytype) void {
    for (rows) |row| allocator.free(row.args);
    allocator.free(rows);
}

/// Decode one contiguous stream. A tail dispatch ends this stream; the caller
/// resolves its destination in the relevant actor's script table.
pub fn decode(comptime Row: type, allocator: std.mem.Allocator, data: []const u8, start: usize) ![]Row {
    if (start >= data.len) return error.ActorScriptOutsideSource;
    var rows: std.ArrayList(Row) = .empty;
    errdefer {
        for (rows.items) |row| allocator.free(row.args);
        rows.deinit(allocator);
    }
    var cursor = start;
    for (0..512) |_| {
        const op = try reader.readU16(data, cursor);
        const length = try halfwords(op, data, cursor);
        if (length > (data.len - cursor) / 2) return error.SourceShort;
        try rows.ensureUnusedCapacity(allocator, 1);
        const args = try allocator.alloc(i16, length - 1);
        for (args, 0..) |*arg, index| arg.* = reader.i16Le(data, cursor + 2 * (index + 1));
        rows.appendAssumeCapacity(.{ .op = op, .args = args });
        if (op <= 2 or op == 36) return rows.toOwnedSlice(allocator);
        cursor += 2 * length;
    }
    return error.UnterminatedActorScript;
}
