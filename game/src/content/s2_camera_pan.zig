//! Bounded US A1C source identity; describing an instruction never starts a
//! camera move. See 8009F974..8009FA44 for the three literal bytes and their
//! native constructor; the caller owns the per-fiber phase and the viewport.
const std = @import("std");
const isa = @import("s2_field_isa");
const eq = std.mem.eql;

pub const Motion = struct { dx_q16: i32, dy_q16: i32, updates: u16 };

pub const Site = struct {
    room_id: []const u8,
    event: u16,
    pc: u32,
    direction: u8,
    distance: u8,
    shift: u8,
    dx_q16: i32,
    dy_q16: i32,
    updates: u16,

    pub fn motion(s: Site) ?Motion {
        const native = normalize(&.{ s.direction, s.distance, s.shift }) orelse return null;
        if (native.dx_q16 != s.dx_q16 or native.dy_q16 != s.dy_q16 or native.updates != s.updates) return null;
        return native;
    }

    pub fn after(s: Site) usize {
        return @as(usize, s.pc) + 4;
    }
    fn same(s: Site, other: Site) bool {
        return eq(u8, s.room_id, other.room_id) and s.event == other.event and s.pc == other.pc and
            s.direction == other.direction and s.distance == other.distance and s.shift == other.shift and
            s.dx_q16 == other.dx_q16 and s.dy_q16 == other.dy_q16 and s.updates == other.updates;
    }
    pub fn matches(s: Site, script: []const u8, room: []const u8, event: u16, pc: usize) bool {
        if (!eq(u8, s.room_id, room) or s.event != event or s.pc != pc or script.len % 2 != 0 or
            pc > script.len / 2 or script.len / 2 - pc < 4) return false;
        var raw: [4]u8 = undefined;
        _ = std.fmt.hexToBytes(&raw, script[pc * 2 ..][0..8]) catch return false;
        return s.motion() != null and raw[0] == 0x1c and
            raw[1] == s.direction and raw[2] == s.distance and raw[3] == s.shift;
    }
};

/// Do not interpret undocumented directions, zero-count moves or the MIPS
/// variable-shift wraparound. All bounded original US rows are in this range.
pub fn qualified(args: []const u8) bool {
    return args.len == 3 and args[0] < 4 and args[1] != 0 and args[2] >= 1 and args[2] <= 7;
}
/// The native 8009F998..F9E0 quotient is in callback updates,
/// not wall time. Its 32-bit velocity is used in 16.16 accumulators (FA70).
fn normalize(args: []const u8) ?Motion {
    if (!qualified(args)) return null;
    const quantum: i32 = @as(i32, 4096) << @as(u5, @intCast(args[2]));
    const span = @as(u32, args[1]) << 19;
    const updates: u16 = @intCast(span / @as(u32, @intCast(quantum)));
    return switch (args[0]) {
        0 => .{ .dx_q16 = 0, .dy_q16 = quantum, .updates = updates },
        1 => .{ .dx_q16 = 0, .dy_q16 = -quantum, .updates = updates },
        2 => .{ .dx_q16 = -quantum, .dy_q16 = 0, .updates = updates },
        3 => .{ .dx_q16 = quantum, .dy_q16 = 0, .updates = updates },
        else => unreachable,
    };
}

pub fn lower(room: []const u8, event: u16, raw: []const u8, pc: usize, w: isa.width.Width, edge: isa.Edge) ?Site {
    if (edge != .ordinary or w != .exact or w.exact != 3 or pc >= raw.len or raw.len - pc < 4 or raw[pc] != 0x1c) return null;
    const args = raw[pc + 1 ..][0..3];
    const m = normalize(args) orelse return null;
    return .{
        .room_id = room,
        .event = event,
        .pc = @intCast(pc),
        .direction = args[0],
        .distance = args[1],
        .shift = args[2],
        .dx_q16 = m.dx_q16,
        .dy_q16 = m.dy_q16,
        .updates = m.updates,
    };
}
pub fn lookup(rows: []const Site, room: []const u8, event: u16, pc: usize) ?*const Site {
    for (rows) |*r| if (r.event == event and r.pc == pc and eq(u8, r.room_id, room)) return r;
    return null;
}

const Rebind = struct {
    rest: []const Site,
    room: []const u8,
    event: u16,
    raw: []const u8,

    pub fn site(s: *Rebind, pc: usize, w: isa.width.Width, edge: isa.Edge, _: ?usize) !void {
        const row = lower(s.room, s.event, s.raw, pc, w, edge) orelse return;
        if (s.rest.len == 0 or !row.same(s.rest[0])) return error.S2CameraPanMismatch;
        s.rest = s.rest[1..];
    }
};
fn possible(hex: []const u8) bool {
    // A prefilter only: native starts are supplied by the bounded walker,
    // not by searching raw bytes for an opcode.
    var i: usize = 0;
    while (i + 1 < hex.len) : (i += 2) {
        if (hex[i] == '1' and (hex[i + 1] == 'c' or hex[i + 1] == 'C')) return true;
    }
    return false;
}
/// In physical/emitted event order, prove complete one-to-one binding
/// against every scope-owned original script via the shared bounded walker.
pub fn verify(a: std.mem.Allocator, rooms: anytype, rows: []const Site) !void {
    var rest = rows;
    for (rooms) |r| for (r.events, 0..) |ev, idx| {
        const hex = ev.script_hex;
        if (!possible(hex)) continue;
        if (idx > std.math.maxInt(u16) or hex.len % 2 != 0) return error.S2CameraPanMismatch;
        var scratch = std.heap.ArenaAllocator.init(a);
        defer scratch.deinit();
        const tmp = scratch.allocator();
        const raw = std.fmt.hexToBytes(try tmp.alloc(u8, hex.len / 2), hex) catch return error.S2CameraPanMismatch;
        var sink = Rebind{ .rest = rest, .room = r.room_id, .event = @intCast(idx), .raw = raw };
        isa.actions(tmp, raw, &sink) catch |err| switch (err) {
            error.S2OpcodeAnalysisLimit => {}, // No starts are supplied on a held stream.
            else => return err,
        };
        rest = sink.rest;
    };
    if (rest.len != 0) return error.S2CameraPanMismatch;
}
test "A1C retains all operands and rejects invalid shape, roots and substitutions" {
    const t = std.testing;
    const raw = [_]u8{ 0x1c, 3, 8, 1 };
    const s = lower("room", 4, &raw, 0, .{ .exact = 3 }, .ordinary).?;
    try t.expectEqual(@as(usize, 4), s.after());
    try t.expectEqual(Motion{ .dx_q16 = 8192, .dy_q16 = 0, .updates = 512 }, s.motion().?);
    try t.expectEqual(Motion{ .dx_q16 = 0, .dy_q16 = -524288, .updates = 1 }, normalize(&.{ 1, 1, 7 }).?);
    var forged = s;
    forged.updates += 1;
    try t.expect(forged.motion() == null and !forged.matches("1c030801", "room", 4, 0));
    try t.expect(s.matches("1c030801fffe", "room", 4, 0));
    try t.expect(!s.matches("1c030802fffe", "room", 4, 0) and !s.matches("1c030801", "room", 3, 0));
    try t.expect(lower("room", 4, &raw, 0, .truncated, .ordinary) == null);
    for ([_][3]u8{ .{ 4, 8, 1 }, .{ 3, 0, 1 }, .{ 3, 8, 0 }, .{ 3, 8, 8 } }) |args| try t.expect(!qualified(&args));
}

test "A1C table rebind sees only exact original instruction starts" {
    const t = std.testing;
    const Event = struct { predicate_hex: []const u8 = "00ff", trigger_mask: u8 = 1, script_hex: []const u8 };
    const Room = struct { room_id: []const u8 = "r", region: u8 = 0, area: u8 = 0, scene_index: u8 = 0, events: []const Event };
    const r = [_]Room{.{ .events = &.{.{ .script_hex = "70041c0308011c030801fffe" }} }};
    const wanted = Site{ .room_id = "r", .event = 0, .pc = 6, .direction = 3, .distance = 8, .shift = 1, .dx_q16 = 8192, .dy_q16 = 0, .updates = 512 };
    try verify(t.allocator, r, &.{wanted});
    try t.expectError(error.S2CameraPanMismatch, verify(t.allocator, r, &.{}));
    var bogus = wanted;
    bogus.pc = 2; // matches bytes, but these operands belong to A70.
    try t.expect(bogus.matches(r[0].events[0].script_hex, "r", 0, 2));
    try t.expectError(error.S2CameraPanMismatch, verify(t.allocator, r, &.{ bogus, wanted }));
    var forged = wanted;
    forged.dy_q16 = 1;
    try t.expectError(error.S2CameraPanMismatch, verify(t.allocator, r, &.{forged}));
}
