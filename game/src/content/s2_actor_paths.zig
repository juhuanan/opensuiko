//! Source-bound actor placement, facing, movement, and fork bounds. A site
//! records authoring; it neither owns a live actor nor executes an effect.
const std = @import("std");
const isa = @import("s2_field_isa");
const eq = std.mem.eql;

pub const ground = @import("s2_actor_ground.zig");
pub const Ground = ground.Ground;

pub const MotionSeed = struct { kind: u8, speed: u8, facing: ?u8 = null };
pub const Child = isa.ForkLayout.Child;
pub const Fork = struct { join_pc: u32, children: []const Child };
pub const Step = struct {
    command: u8,
    argument: u8,

    /// A syntax/operand admission only, not evidence of an actor or ground.
    pub fn hosted(step: Step, slot: u8) bool {
        return switch (step.command) {
            0...3, 5, 8, 9, 0x14...0x1d => true,
            4 => step.argument <= 7,
            6 => slot >= 8 and slot != 0xff,
            else => false,
        };
    }
};
pub const Path = struct {
    /// Authored (command, argument) pairs, excluding actor and aligned 1E.
    pairs_hex: []const u8,
    after_pc: u32,

    pub fn count(p: Path) usize {
        return p.pairs_hex.len / 4;
    }
    pub fn step(p: Path, index: usize) ?Step {
        if (p.pairs_hex.len % 4 != 0 or index >= p.count()) return null;
        var raw: [2]u8 = undefined;
        _ = std.fmt.hexToBytes(&raw, p.pairs_hex[index * 4 ..][0..4]) catch return null;
        return .{ .command = raw[0], .argument = raw[1] };
    }
    pub fn cardinalOnly(p: Path) bool {
        if (p.pairs_hex.len % 4 != 0 or p.count() == 0) return false;
        for (0..p.count()) |i| if ((p.step(i) orelse return false).command > 3) return false;
        return true;
    }
};

pub const Site = struct {
    room_id: []const u8,
    event: u16,
    pc: u32,
    /// A31 belongs to the event's fiber, not an actor.
    slot: ?u8,
    body: union(enum) {
        place: struct { hx: u8, hy: u8 },
        face: u8,
        path: Path,
        fork: Fork,
    },

    pub fn after(s: Site) usize {
        return switch (s.body) {
            .place => @as(usize, s.pc) + 4,
            .face => @as(usize, s.pc) + 3,
            .path => |p| p.after_pc,
            .fork => |f| @as(usize, f.join_pc) + 1,
        };
    }
    pub fn release(s: Site, a: std.mem.Allocator) void {
        if (s.body == .fork) a.free(s.body.fork.children);
    }
    pub fn matches(s: Site, script: []const u8, room: []const u8, event: u16, pc: usize) bool {
        if (!eq(u8, s.room_id, room) or s.event != event or s.pc != pc or script.len % 2 != 0 or
            pc >= script.len / 2 or s.after() <= pc or s.after() > script.len / 2) return false;
        switch (s.body) {
            .place => |p| {
                const actor = s.slot orelse return false;
                return byte(script, pc) == 2 and byte(script, pc + 1) == actor and byte(script, pc + 2) == p.hx and byte(script, pc + 3) == p.hy;
            },
            .face => |dir| {
                const actor = s.slot orelse return false;
                return byte(script, pc) == 3 and byte(script, pc + 1) == actor and byte(script, pc + 2) == dir;
            },
            .path => |p| {
                const actor = s.slot orelse return false;
                if (s.after() - pc != p.pairs_hex.len / 2 + 3 or p.pairs_hex.len % 4 != 0) return false;
                return byte(script, pc) == 5 and byte(script, pc + 1) == actor and
                    eq(u8, script[(pc + 2) * 2 .. (s.after() - 1) * 2], p.pairs_hex) and byte(script, s.after() - 1) == 0x1e;
            },
            .fork => |f| {
                if (s.slot != null or f.children.len == 0 or f.children.len > 34 or byte(script, pc) != 0x31 or
                    byte(script, pc + 1) != @as(u8, @intCast(f.children.len)) or byte(script, f.join_pc) != 0x32) return false;
                var start = pc + 2;
                for (f.children) |child| {
                    if (child.start_pc != start or child.end_pc <= start or child.end_pc - start < 3 or child.end_pc > f.join_pc or
                        byte(script, child.end_pc - 2) != 0xff or byte(script, child.end_pc - 1) != 0xfe) return false;
                    start = child.end_pc;
                }
                return start == f.join_pc;
            },
        }
    }
    pub fn same(s: Site, other: Site) bool {
        if (!eq(u8, s.room_id, other.room_id) or s.event != other.event or s.pc != other.pc or s.slot != other.slot or
            std.meta.activeTag(s.body) != std.meta.activeTag(other.body)) return false;
        return switch (s.body) {
            .place => |v| std.meta.eql(v, other.body.place),
            .face => |v| v == other.body.face,
            .path => |v| v.after_pc == other.body.path.after_pc and eq(u8, v.pairs_hex, other.body.path.pairs_hex),
            .fork => |v| sameFork(v, other.body.fork),
        };
    }
};

fn sameFork(a: Fork, b: Fork) bool {
    if (a.join_pc != b.join_pc or a.children.len != b.children.len) return false;
    for (a.children, b.children) |x, y| if (!std.meta.eql(x, y)) return false;
    return true;
}
fn byte(hex: []const u8, pc: usize) ?u8 {
    if (pc >= hex.len / 2) return null;
    var raw: [1]u8 = undefined;
    _ = std.fmt.hexToBytes(&raw, hex[pc * 2 ..][0..2]) catch return null;
    return raw[0];
}

/// The bounded walker has already determined PC ownership. Select all
/// physically named slots (including NPCs); runtimes decide when a slot,
/// type, movement command, or whole fork is actually available.
pub fn lower(a: std.mem.Allocator, room: []const u8, event: u16, hex: []const u8, raw: []const u8, pc: usize, w: isa.width.Width, edge: isa.Edge) !?Site {
    if (w != .exact or raw.len != hex.len / 2 or hex.len % 2 != 0 or pc >= raw.len or w.exact >= raw.len - pc) return null;
    const op = raw[pc];
    const rhs = pc + 1 + w.exact;
    var row: Site = .{ .room_id = room, .event = event, .pc = @intCast(pc), .slot = null, .body = undefined };
    if (op == 0x31 and w.exact == 1 and edge == .fork) {
        const layout = (try isa.forkLayout(raw, pc)) orelse return error.S2ActorForkMismatch;
        row.body = .{ .fork = .{ .join_pc = layout.join_pc, .children = try a.dupe(Child, layout.children[0..layout.count]) } };
        return row;
    }
    if (edge != .ordinary or w.exact < 2) return null;
    row.slot = raw[pc + 1];
    switch (op) {
        // 800A4D40, 800A4EC8: raw half-cells and raw actor-facing byte.
        2 => if (w.exact == 3) {
            row.body = .{ .place = .{ .hx = raw[pc + 2], .hy = raw[pc + 3] } };
        } else return null,
        3 => if (w.exact == 2) {
            row.body = .{ .face = raw[pc + 2] };
        } else return null,
        // 800A6E84, 800A66E4 and 8006BC28: aligned pairs ending at 1E.
        // Keep raw forms, including explicit waits and speed changes.
        5 => if (w.exact % 2 == 0 and raw[rhs - 1] == 0x1e) {
            row.body = .{ .path = .{ .pairs_hex = hex[(pc + 2) * 2 .. (rhs - 1) * 2], .after_pc = @intCast(rhs) } };
        } else return null,
        else => return null,
    }
    return row;
}

pub fn lookup(rows: []const Site, room: []const u8, event: u16, pc: usize) ?*const Site {
    for (rows) |*r| if (r.event == event and r.pc == pc and eq(u8, r.room_id, room)) return r;
    return null;
}

const Rebind = struct {
    a: std.mem.Allocator,
    rest: []const Site,
    room: []const u8,
    event: u16,
    hex: []const u8,
    raw: []const u8,

    pub fn site(s: *Rebind, pc: usize, w: isa.width.Width, edge: isa.Edge, _: ?usize) !void {
        const row = (try lower(s.a, s.room, s.event, s.hex, s.raw, pc, w, edge)) orelse return;
        if (s.rest.len == 0 or !row.same(s.rest[0]) or !row.matches(s.hex, s.room, s.event, pc)) return error.S2ActorPathMismatch;
        s.rest = s.rest[1..];
    }
};
fn possible(hex: []const u8) bool {
    var i: usize = 0;
    while (i + 1 < hex.len) : (i += 2) {
        switch (hex[i]) {
            '0' => if (hex[i + 1] == '2' or hex[i + 1] == '3' or hex[i + 1] == '5') return true,
            '3' => if (hex[i + 1] == '1') return true,
            else => {},
        }
    }
    return false;
}

pub fn verify(a: std.mem.Allocator, rooms: anytype, rows: []const Site) !void {
    var rest = rows;
    for (rooms) |r| for (r.events, 0..) |e, ordinal| {
        const hex = e.script_hex;
        if (!possible(hex)) continue;
        if (hex.len % 2 != 0 or ordinal > std.math.maxInt(u16)) return error.S2ActorPathMismatch;
        var mem = std.heap.ArenaAllocator.init(a);
        defer mem.deinit();
        const tmp = mem.allocator();
        const raw = std.fmt.hexToBytes(try tmp.alloc(u8, hex.len / 2), hex) catch return error.S2ActorPathMismatch;
        var sink = Rebind{ .a = tmp, .rest = rest, .room = r.room_id, .event = @intCast(ordinal), .hex = hex, .raw = raw };
        isa.actions(tmp, raw, &sink) catch |err| switch (err) {
            error.S2OpcodeAnalysisLimit => {}, // no starts delivered in this case
            else => return err,
        };
        rest = sink.rest;
    };
    if (rest.len != 0) return error.S2ActorPathMismatch;
}

test "native fork marker spans and both player and NPC path owners rebind" {
    const t = std.testing;
    const R = struct { room_id: []const u8, events: []const struct { script_hex: []const u8 } };
    const script = "3102050000031efffe050803001efffe32fffe";
    const rooms = [_]R{.{ .room_id = "r", .events = &.{.{ .script_hex = script }} }};
    const children: []const Child = &.{ .{ .start_pc = 2, .end_pc = 9 }, .{ .start_pc = 9, .end_pc = 16 } };
    const rows = [_]Site{
        .{ .room_id = "r", .event = 0, .pc = 0, .slot = null, .body = .{ .fork = .{ .join_pc = 16, .children = children } } },
        .{ .room_id = "r", .event = 0, .pc = 2, .slot = 0, .body = .{ .path = .{ .pairs_hex = "0003", .after_pc = 7 } } },
        .{ .room_id = "r", .event = 0, .pc = 9, .slot = 8, .body = .{ .path = .{ .pairs_hex = "0300", .after_pc = 14 } } },
    };
    try verify(t.allocator, rooms, &rows);
    try t.expectEqual(@as(usize, 17), rows[0].after());
    try t.expectEqual(Step{ .command = 3, .argument = 0 }, rows[2].body.path.step(0).?);
    var wrong = rows;
    wrong[2].slot = 0;
    try t.expectError(error.S2ActorPathMismatch, verify(t.allocator, rooms, &wrong));
    wrong = rows;
    wrong[0].body.fork.join_pc += 1;
    try t.expectError(error.S2ActorPathMismatch, verify(t.allocator, rooms, &wrong));
    try t.expectError(error.S2ActorPathMismatch, verify(t.allocator, rooms, rows[1..]));
}

test "placement or facing bytes inside a movement pair are not opcode roots" {
    const t = std.testing;
    const R = struct { room_id: []const u8, events: []const struct { script_hex: []const u8 } };
    const script = "05000403021e1efffe";
    const rooms = [_]R{.{ .room_id = "r", .events = &.{.{ .script_hex = script }} }};
    const only = Site{ .room_id = "r", .event = 0, .pc = 0, .slot = 0, .body = .{ .path = .{ .pairs_hex = "0403021e", .after_pc = 7 } } };
    try verify(t.allocator, rooms, &.{only});
    try t.expect(!only.body.path.cardinalOnly()); // an authentic speed token, not a fake cardinal
    try t.expectEqual(Step{ .command = 2, .argument = 0x1e }, only.body.path.step(1).?);
    try t.expect(!only.matches(script, "r", 1, 0));
}
