//! Original US A73 operand binding. A site does not own a live VARIA row or
//! permit a growth/RNG update. Dispatcher 800A22C4 passes (3, floor, CID, 0)
//! to 80073E24; 80073F68 compares the live unsigned VARIA level with the floor.
const std = @import("std");
const isa = @import("s2_field_isa");
const eq = std.mem.eql;

pub const Site = struct {
    room_id: []const u8,
    event: u16,
    pc: u32,
    cid: u8,
    level: u8,

    pub fn after(s: Site) usize {
        return @as(usize, s.pc) + 3;
    }

    fn same(s: Site, other: Site) bool {
        return eq(u8, s.room_id, other.room_id) and s.event == other.event and s.pc == other.pc and
            s.cid == other.cid and s.level == other.level;
    }

    pub fn matches(s: Site, entry_hex: []const u8, room: []const u8, event: u16, pc: usize) bool {
        if (!eq(u8, s.room_id, room) or s.event != event or s.pc != pc or
            entry_hex.len % 2 != 0 or pc > entry_hex.len / 2 or entry_hex.len / 2 - pc < 3)
            return false;
        var raw: [3]u8 = undefined;
        _ = std.fmt.hexToBytes(&raw, entry_hex[2 * pc ..][0..6]) catch return false;
        return qualified(&.{ s.cid, s.level }) and raw[0] == 0x73 and raw[1] == s.cid and raw[2] == s.level;
    }
};

/// US registered mutable CID range and levels reachable by 80075AC0
/// (clamps growth at 99). CID zero, raw sentinel rows and invalid levels
/// are not alternate forms of ordinary field progression.
pub fn qualified(args: []const u8) bool {
    return args.len == 2 and args[0] >= 1 and args[0] <= 83 and args[1] >= 1 and args[1] <= 99;
}

/// Actual mode-3 branch, conditional on a caller's proof of the live level.
/// null means the comparison is unbound, not a successful no-op. A false
/// result leaves EXP and RNG untouched; no permanent numeric write is needed.
pub fn needsGrowth(current: u8, s: Site) ?bool {
    if (current < 1 or current > 99 or !qualified(&.{ s.cid, s.level })) return null;
    return current < s.level;
}

pub fn lower(room: []const u8, event: u16, raw: []const u8, pc: usize, w: isa.width.Width, edge: isa.Edge) ?Site {
    if (edge != .ordinary or w != .exact or w.exact != 2 or pc >= raw.len or raw.len - pc < 3 or raw[pc] != 0x73)
        return null;
    const args = raw[pc + 1 ..][0..2];
    if (!qualified(args)) return null;
    return .{ .room_id = room, .event = event, .pc = std.math.cast(u32, pc) orelse return null, .cid = args[0], .level = args[1] };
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
        if (s.rest.len == 0 or !row.same(s.rest[0])) return error.S2LevelFloorMismatch;
        s.rest = s.rest[1..];
    }
};

fn possible(hex: []const u8) bool {
    // Prefilter only; a 73 operand or a byte beyond a held width is not a site.
    var i: usize = 0;
    while (i + 1 < hex.len) : (i += 2) {
        if (hex[i] == '7' and hex[i + 1] == '3') return true;
    }
    return false;
}

/// For a non-null table, prove completeness and order against every emitted
/// script in the scoped event packet. An old null claim is the caller's choice;
/// an explicit empty table is accepted only when no bound A73 exists.
pub fn verify(a: std.mem.Allocator, rooms: anytype, rows: []const Site) !void {
    var rest = rows;
    for (rooms) |r| for (r.events, 0..) |ev, idx| {
        if (!possible(ev.script_hex)) continue;
        if (idx > std.math.maxInt(u16) or ev.script_hex.len % 2 != 0) return error.S2LevelFloorMismatch;
        var scratch = std.heap.ArenaAllocator.init(a);
        defer scratch.deinit();
        const tmp = scratch.allocator();
        const raw = std.fmt.hexToBytes(try tmp.alloc(u8, ev.script_hex.len / 2), ev.script_hex) catch return error.S2LevelFloorMismatch;
        var sink = Rebind{ .rest = rest, .room = r.room_id, .event = @intCast(idx), .raw = raw };
        isa.actions(tmp, raw, &sink) catch |err| switch (err) {
            error.S2OpcodeAnalysisLimit => {}, // no starts published on this held stream
            else => return err,
        };
        rest = sink.rest;
    };
    if (rest.len != 0) return error.S2LevelFloorMismatch;
}

test "bounded A73 distinguishes level floors and never infers a current level" {
    const t = std.testing;
    const s = lower("vi12_room_1", 39, &.{ 0x73, 10, 34, 0x25, 4, 0xff, 0xfe, 0xff, 0xfe }, 0, .{ .exact = 2 }, .ordinary).?;
    try t.expectEqual(@as(usize, 3), s.after());
    try t.expect(s.matches("730a222504fffefffe", "vi12_room_1", 39, 0));
    try t.expectEqual(@as(?bool, true), needsGrowth(33, s));
    try t.expectEqual(@as(?bool, false), needsGrowth(34, s));
    try t.expectEqual(@as(?bool, false), needsGrowth(35, s));
    try t.expectEqual(@as(?bool, null), needsGrowth(0, s));
    try t.expectEqual(@as(?bool, null), needsGrowth(100, s));
    try t.expect(lower("r", 0, &.{ 0x73, 84, 6 }, 0, .{ .exact = 2 }, .ordinary) == null);
    try t.expect(lower("r", 0, &.{ 0x73, 1, 100 }, 0, .{ .exact = 2 }, .ordinary) == null);
}

test "level-floor rebinding rejects missing duplicate and operand-only starts" {
    const t = std.testing;
    // In the first instruction 73 is a literal wait, not an opcode.
    const Event = struct { script_hex: []const u8 };
    const Room = struct { room_id: []const u8, events: []const Event };
    const rooms = [_]Room{.{ .room_id = "r", .events = &.{.{ .script_hex = "4973735306fffe" }} }};
    const s = Site{ .room_id = "r", .event = 0, .pc = 2, .cid = 83, .level = 6 };
    try verify(t.allocator, &rooms, &.{s});
    try t.expect(lookup(&.{s}, "r", 0, 2) != null and lookup(&.{s}, "r", 0, 1) == null);
    try t.expectError(error.S2LevelFloorMismatch, verify(t.allocator, &rooms, &.{}));
    try t.expectError(error.S2LevelFloorMismatch, verify(t.allocator, &rooms, &.{ s, s }));
    var not_a_start = s;
    not_a_start.pc = 1;
    try t.expectError(error.S2LevelFloorMismatch, verify(t.allocator, &rooms, &.{not_a_start}));
    try verify(t.allocator, &[_]Room{.{ .room_id = "r", .events = &.{.{ .script_hex = "4973fffe" }} }}, &.{});
}
