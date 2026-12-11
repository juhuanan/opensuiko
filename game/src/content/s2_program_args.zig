//! A70 and A86 both stage counted source literals at field-global +12CA.
//! This is *shared scratch*, not an owned argument object or a module call.
//! 80074140..74364 can overwrite seven halfwords; field settings start at
//! +12D8. Preserve per-byte knowledge only within that first 14-byte prefix.
const std = @import("std");
const isa = @import("s2_field_isa");
pub const party_faces = @import("s2_party_faces.zig");
pub const calls = @import("s2_program_calls.zig");
pub const pan = @import("s2_camera_pan.zig");
pub const random_room = @import("s2_field_random_room.zig");
pub const actor_paths = @import("s2_actor_paths.zig");
pub const effect_art = @import("s2_actor_effect_art.zig");
pub const effects = @import("s2_actor_effects.zig");
pub const levels = @import("s2_level_sites.zig");
pub const capacity = 14;
pub const Bank = [capacity]?u8;
pub const unknown: Bank = @splat(null);
pub const Encoding = enum {
    bytes,
    halfwords,
    fn opcode(e: Encoding) u8 {
        return if (e == .bytes) 0x70 else 0x86;
    }
    fn stride(e: Encoding) usize {
        return if (e == .bytes) 1 else 2;
    }
};
const eq = std.mem.eql;
pub const Write = struct {
    room_id: []const u8,
    event: u16,
    pc: u32,
    encoding: Encoding,
    /// The source byte literals, without count. Halfword destinations receive
    /// zero-extended values; a one-byte "00" payload is not a missing write.
    values_hex: []const u8,

    pub fn same(w: Write, x: Write) bool {
        return w.event == x.event and w.pc == x.pc and w.encoding == x.encoding and eq(u8, w.room_id, x.room_id) and eq(u8, w.values_hex, x.values_hex);
    }
    pub fn after(w: Write) usize {
        return @as(usize, w.pc) + 2 + w.values_hex.len / 2;
    }

    /// Check entire field instruction + source/PC identity *before* mutation.
    /// The count is in source bytes, not destination bytes.
    pub fn apply(w: Write, bank: *Bank, script: []const u8, room: []const u8, event: u16, pc: usize) !void {
        if (!eq(u8, w.room_id, room) or event != w.event or pc != w.pc or w.values_hex.len % 2 != 0 or script.len % 2 != 0) return error.S2ProgramWriteMismatch;
        const n = w.values_hex.len / 2;
        const stride = w.encoding.stride();
        if (n > capacity / stride or pc >= script.len / 2 or script.len / 2 - pc < 2 + n) return error.S2ProgramWriteMismatch;
        const at = script[pc * 2 ..];
        if ((try hexByte(at[0..2])) != w.encoding.opcode() or (try hexByte(at[2..4])) != n or !eq(u8, at[4..][0 .. n * 2], w.values_hex)) return error.S2ProgramWriteMismatch;
        var next = bank.*;
        for (0..n) |i| {
            next[i * stride] = try hexByte(w.values_hex[2 * i ..][0..2]);
            if (stride == 2) next[i * stride + 1] = 0;
        }
        bank.* = next;
    }
};
fn hexByte(chars: []const u8) !u8 {
    const a = std.fmt.charToDigit(chars[0], 16) catch return error.S2ProgramWriteMismatch;
    const b = std.fmt.charToDigit(chars[1], 16) catch return error.S2ProgramWriteMismatch;
    return (a << 4) | b;
}
pub fn encoding(op: u8) ?Encoding {
    return switch (op) {
        0x70 => .bytes,
        0x86 => .halfwords,
        else => null,
    };
}
pub fn supported(op: u8, n: usize) bool {
    return if (encoding(op)) |e| n <= capacity / e.stride() else false;
}

/// Only the shared bounded walker can call this on a certified instruction.
/// The normalized literals borrow the emitted script, not the disc buffer.
pub fn lower(room: []const u8, event: u16, hex: []const u8, raw: []const u8, pc: usize, w: isa.width.Width, edge: isa.Edge) ?Write {
    if (edge != .ordinary or w != .exact or raw.len != hex.len / 2 or pc >= raw.len or raw.len - pc < 2) return null;
    const e = encoding(raw[pc]) orelse return null;
    const n: usize = raw[pc + 1];
    if (n > capacity / e.stride() or w.exact != 1 + n or n > raw.len - pc - 2) return null;
    return .{ .room_id = room, .event = event, .pc = @intCast(pc), .encoding = e, .values_hex = hex[2 * (pc + 2) ..][0 .. 2 * n] };
}

pub fn lookup(rows: []const Write, room: []const u8, event: u16, pc: usize) ?*const Write {
    for (rows) |*r| if (r.event == event and r.pc == pc and eq(u8, r.room_id, room)) return r;
    return null;
}

const Rebind = struct {
    rows: []const Write,
    call_rows: ?[]const calls.Call,
    room: []const u8,
    event: u16,
    hex: []const u8,
    raw: []const u8,
    pub fn site(s: *Rebind, pc: usize, w: isa.width.Width, edge: isa.Edge, _: ?usize) !void {
        if (s.call_rows) |rest| if (calls.lower(s.room, s.event, s.raw, pc, w, edge)) |c| {
            if (rest.len == 0 or !c.same(rest[0])) return error.S2ProgramCallMismatch;
            s.call_rows = rest[1..];
        };
        const row = lower(s.room, s.event, s.hex, s.raw, pc, w, edge) orelse return;
        if (s.rows.len == 0 or !row.same(s.rows[0])) return error.S2ProgramWriteMismatch;
        s.rows = s.rows[1..];
    }
};
fn possible(hex: []const u8, want_calls: bool) bool {
    // This test only drops impossible streams. It never mints an instruction;
    // bytes in data and after unknown or truncated widths cannot pass the walk.
    var i: usize = 0;
    while (i + 1 < hex.len) : (i += 2) {
        if ((want_calls and hex[i] == '4' and hex[i + 1] == '6') or (hex[i] == '7' and hex[i + 1] == '0') or (hex[i] == '8' and hex[i + 1] == '6')) return true;
    }
    return false;
}
/// Rebind the sparse table exactly (no omissions/duplicates/inventions), in
/// physical event order. An older packet may claim writes without calls;
/// use one walk for both when a new packet supplies the call table.
pub fn verify(a: std.mem.Allocator, rooms: anytype, rows: []const Write) !void {
    return verifySites(a, rooms, rows, null);
}
pub fn verifySites(a: std.mem.Allocator, rooms: anytype, rows: []const Write, call_rows: ?[]const calls.Call) !void {
    var rest = rows;
    var remaining_calls = call_rows;
    for (rooms) |r| for (r.events, 0..) |ev, idx| {
        const hex = ev.script_hex;
        if (!possible(hex, call_rows != null)) continue;
        if (idx > std.math.maxInt(u16) or hex.len % 2 != 0) return error.S2ProgramWriteMismatch;
        var scratch = std.heap.ArenaAllocator.init(a);
        defer scratch.deinit();
        const tmp = scratch.allocator();
        const raw = std.fmt.hexToBytes(try tmp.alloc(u8, hex.len / 2), hex) catch return error.S2ProgramWriteMismatch;
        var sink = Rebind{ .rows = rest, .call_rows = remaining_calls, .room = r.room_id, .event = @intCast(idx), .hex = hex, .raw = raw };
        isa.actions(tmp, raw, &sink) catch |err| switch (err) {
            error.S2OpcodeAnalysisLimit => {}, // no rows are delivered on this bounded hold
            else => return err,
        };
        rest = sink.rows;
        remaining_calls = sink.call_rows;
    };
    if (rest.len != 0) return error.S2ProgramWriteMismatch;
    if (remaining_calls) |left| if (left.len != 0) return error.S2ProgramCallMismatch;
}
test "counted writes keep a byte suffix, write true halfwords and reject all invalid bytes atomically" {
    const t = std.testing;
    var b = unknown;
    const a = Write{ .room_id = "s", .event = 31, .pc = 0, .encoding = .bytes, .values_hex = "0170feff" };
    try a.apply(&b, "70040170feff", "s", 31, 0);
    try t.expectEqual([4]?u8{ 1, 0x70, 0xfe, 0xff }, b[0..4].*);
    const half = Write{ .room_id = "s", .event = 11, .pc = 1, .encoding = .halfwords, .values_hex = "00" };
    try half.apply(&b, "2e860100", "s", 11, 1);
    try t.expectEqual([5]?u8{ 0, 0, 0xfe, 0xff, null }, b[0..5].*);
    const z = Write{ .room_id = "s", .event = 11, .pc = 0, .encoding = .bytes, .values_hex = "" };
    const prior = b;
    try z.apply(&b, "7000", "s", 11, 0);
    try t.expectEqual(prior, b);
    try t.expectError(error.S2ProgramWriteMismatch, half.apply(&b, "2e8601ff", "s", 11, 1));
    try t.expectError(error.S2ProgramWriteMismatch, a.apply(&b, "70040170fe", "s", 31, 0));
    try t.expectError(error.S2ProgramWriteMismatch, a.apply(&b, "70040170feff", "other", 31, 0));
    const invalid = Write{ .room_id = "s", .event = 31, .pc = 0, .encoding = .bytes, .values_hex = "01zz" };
    try t.expectError(error.S2ProgramWriteMismatch, invalid.apply(&b, "700201zz", "s", 31, 0));
    const spill = Write{ .room_id = "s", .event = 31, .pc = 0, .encoding = .halfwords, .values_hex = "0000000000000000" };
    try t.expectError(error.S2ProgramWriteMismatch, spill.apply(&b, "86080000000000000000", "s", 31, 0));
    try t.expectEqual(prior, b);
    try t.expect(supported(0x70, 14) and !supported(0x70, 15));
}
test "strict rebind does not lower operands, following data past an unknown width or a counted overwrite of field settings" {
    const t = std.testing;
    const E = struct { script_hex: []const u8 };
    const R = struct { room_id: []const u8, events: []const E };
    const rooms = &[_]R{.{
        .room_id = "s",
        .events = &.{
            .{ .script_hex = "700201867000fffe" }, // literal 86, then a real zero-count write
            .{ .script_hex = "06860100fffe" }, // native null handler at 06, not a site
            .{ .script_hex = "86080000000000000000460000fffe" }, // width known, overwrite outside owned prefix
        },
    }};
    const rows = [_]Write{ .{ .room_id = "s", .event = 0, .pc = 0, .encoding = .bytes, .values_hex = "0186" }, .{ .room_id = "s", .event = 0, .pc = 4, .encoding = .bytes, .values_hex = "" } };
    try verify(t.allocator, rooms, &rows);
    try t.expectError(error.S2ProgramWriteMismatch, verify(t.allocator, rooms, rows[0..1]));
    const bad = rows ++ [_]Write{.{ .room_id = "s", .event = 1, .pc = 1, .encoding = .halfwords, .values_hex = "00" }};
    try t.expectError(error.S2ProgramWriteMismatch, verify(t.allocator, rooms, &bad));
}
