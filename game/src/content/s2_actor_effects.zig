//! Source-bound US A48 instructions. This table describes constructors
//! and live-handle close requests, not obtained graphics, timers or callbacks.
const std = @import("std");
const isa = @import("s2_field_isa");
const eq = std.mem.eql;

pub const Family = enum {
    close_live,
    attach_direct,
    attach_scaled,
    attach_pulsed,
    attach_timed,
    unsupported_mode,
    unsupported_effect,
};

pub const Site = struct {
    room_id: []const u8,
    event: u16,
    pc: u32,
    mode: u8,
    slot: u8,
    effect: ?u8 = null,
    family: Family,

    pub fn after(s: Site) usize {
        return @as(usize, s.pc) + (if (s.mode == 1) @as(usize, 4) else 3);
    }
    pub fn same(s: Site, other: Site) bool {
        return eq(u8, s.room_id, other.room_id) and s.event == other.event and s.pc == other.pc and
            s.mode == other.mode and s.slot == other.slot and s.effect == other.effect and s.family == other.family;
    }
    pub fn matches(s: Site, script: []const u8, room: []const u8, event: u16, pc: usize) bool {
        if (!eq(u8, s.room_id, room) or s.event != event or s.pc != pc or script.len % 2 != 0 or
            pc >= script.len / 2 or s.after() > script.len / 2) return false;
        var raw: [4]u8 = undefined;
        const n = s.after() - pc;
        _ = std.fmt.hexToBytes(raw[0..n], script[pc * 2 ..][0 .. n * 2]) catch return false;
        if (raw[0] != 0x48) return false;
        const actual = decode(room, event, s.pc, raw[1..n]) orelse return false;
        return s.same(actual);
    }
};

/// 800A9320 compares mode == 1 before consuming an effect literal. Other
/// modes run the current-handle path natively; only authored 0 is admitted.
/// 8006BCE0 dispatches the installed effect; 8006BD10 dispatches a close using
/// the *live handle's* effect, which is not encoded at a close site.
pub fn familyFor(mode: u8, effect: ?u8) ?Family {
    if (mode != 1) {
        if (effect != null) return null;
        return if (mode == 0) .close_live else .unsupported_mode;
    }
    return switch (effect orelse return null) {
        0...2, 6...11 => .attach_direct,
        3 => .attach_scaled,
        4 => .attach_pulsed,
        5 => .attach_timed,
        else => .unsupported_effect,
    };
}
/// Presets whose source constructor and live close both use the direct path.
pub fn directLifecycle(effect: u8) bool {
    return switch (effect) {
        0, 1, 6...11 => true,
        else => false, // preset 2 constructs directly but shrinks on close
    };
}
pub fn decode(room: []const u8, event: u16, pc: u32, args: []const u8) ?Site {
    if (args.len < 2) return null;
    const mode = args[0];
    const n: usize = if (mode == 1) 3 else 2;
    if (args.len != n) return null;
    const effect: ?u8 = if (mode == 1) args[2] else null;
    return .{ .room_id = room, .event = event, .pc = pc, .mode = mode, .slot = args[1], .effect = effect, .family = familyFor(mode, effect) orelse return null };
}

pub fn lower(room: []const u8, event: u16, raw: []const u8, pc: usize, w: isa.width.Width, edge: isa.Edge) ?Site {
    if (edge != .ordinary or w != .exact or pc >= raw.len or w.exact >= raw.len - pc or raw[pc] != 0x48) return null;
    return decode(room, event, @intCast(pc), raw[pc + 1 ..][0..w.exact]);
}
pub fn lookup(rows: []const Site, room: []const u8, event: u16, pc: usize) ?*const Site {
    for (rows) |*s| if (s.event == event and s.pc == pc and eq(u8, s.room_id, room)) return s;
    return null;
}

const Rebind = struct {
    room: []const u8,
    event: u16,
    raw: []const u8,
    rest: []const Site,

    pub fn site(s: *Rebind, pc: usize, w: isa.width.Width, edge: isa.Edge, _: ?usize) !void {
        const bounded = lower(s.room, s.event, s.raw, pc, w, edge) orelse return;
        if (s.rest.len == 0 or !bounded.same(s.rest[0])) return error.S2ActorEffectMismatch;
        s.rest = s.rest[1..];
    }
};
fn possible(hex: []const u8) bool {
    var i: usize = 0;
    while (i + 1 < hex.len) : (i += 2) {
        if (hex[i] == '4' and hex[i + 1] == '8') return true;
    }
    return false;
}
/// Check every qualified source site and consume the supplied table exactly
/// once, in owning room/event/PC order. An old package has no such claim.
pub fn verify(a: std.mem.Allocator, rooms: anytype, rows: []const Site) !void {
    var rest = rows;
    for (rooms) |room| for (room.events, 0..) |ev, event| {
        const hex = ev.script_hex;
        if (!possible(hex)) continue; // a prefilter, never creates a site
        if (hex.len % 2 != 0 or event > std.math.maxInt(u16)) return error.S2ActorEffectMismatch;
        var mem = std.heap.ArenaAllocator.init(a);
        defer mem.deinit();
        const tmp = mem.allocator();
        const raw = std.fmt.hexToBytes(try tmp.alloc(u8, hex.len / 2), hex) catch return error.S2ActorEffectMismatch;
        var sink = Rebind{ .room = room.room_id, .event = @intCast(event), .raw = raw, .rest = rest };
        isa.actions(tmp, raw, &sink) catch |err| switch (err) {
            error.S2OpcodeAnalysisLimit => {},
            else => return err,
        };
        rest = sink.rest;
    };
    if (rest.len != 0) return error.S2ActorEffectMismatch;
}

test "A48 follows exact native mode branch, not truthiness or guessed live handle ID" {
    const t = std.testing;
    const a = decode("r", 1, 0, &.{ 1, 9, 6 }).?;
    const b = decode("r", 1, @intCast(a.after()), &.{ 0, 9 }).?;
    try t.expect(a.family == .attach_direct and a.effect == 6 and directLifecycle(6));
    try t.expect(b.family == .close_live and b.effect == null and b.after() == 7);
    try t.expect(a.matches("48010906480009fffe", "r", 1, 0));
    try t.expect(b.matches("48010906480009fffe", "r", 1, 4));
    try t.expect(decode("r", 1, 0, &.{ 2, 9 }).?.family == .unsupported_mode);
    try t.expect(decode("r", 1, 0, &.{ 2, 9, 1 }) == null);
    try t.expect(decode("r", 1, 0, &.{ 1, 9 }) == null);
    try t.expect(!directLifecycle(2) and familyFor(1, 2) == .attach_direct);
    try t.expect(familyFor(1, 3) == .attach_scaled and familyFor(1, 4) == .attach_pulsed and
        familyFor(1, 5) == .attach_timed and familyFor(1, 12) == .unsupported_effect);
}

test "A48 strict rebind refuses an embedded opcode, literal substitution and omitted close" {
    const t = std.testing;
    const Room = struct { room_id: []const u8, events: []const struct { script_hex: []const u8 } };
    const rooms = [_]Room{.{ .room_id = "r", .events = &.{.{ .script_hex = "70044801090648010906480009fffe" }} }};
    const fake = decode("r", 0, 2, &.{ 1, 9, 6 }).?;
    const open = decode("r", 0, 6, &.{ 1, 9, 6 }).?;
    const close = decode("r", 0, 10, &.{ 0, 9 }).?;
    try verify(t.allocator, rooms, &.{ open, close });
    try t.expect(fake.matches(rooms[0].events[0].script_hex, "r", 0, 2));
    try t.expectError(error.S2ActorEffectMismatch, verify(t.allocator, rooms, &.{ fake, open, close }));
    try t.expectError(error.S2ActorEffectMismatch, verify(t.allocator, rooms, &.{open}));
    var wrong = open;
    wrong.effect = 7;
    try t.expectError(error.S2ActorEffectMismatch, verify(t.allocator, rooms, &.{ wrong, close }));
}
