//! Source-bound actor placement, facing, movement, and fork bounds. A site
//! records authoring; it neither owns a live actor nor executes an effect.
const std = @import("std");
const isa = @import("s2_field_isa");
const eq = std.mem.eql;

pub const ground = @import("s2_actor_ground.zig");
pub const Ground = ground.Ground;

pub const MotionSeed = struct {
    kind: u8,
    speed: u8,
    facing: ?u8 = null,
    /// Original ordinary type-1 row+8 (live +14). Null for unknown/nonordinary
    /// rows, including initial activation bytes outside the simple 0/1 domain.
    direct_flags: ?u16 = null,
};
// Earlier /1 event packets carry only place/face/path/fork. A qualified
// producer opts in to the additional opcodes on that same ordered site list.
pub const Commands = enum { resident_direct_v1 };
pub const Absolute = struct { hx: u8, hy: u8, axis: u8 };
pub const Relative = struct {
    anchor: u8,
    x_sign: u8,
    x_cells: u8,
    y_sign: u8,
    y_cells: u8,
    axis: u8,
};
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
        speed: u8,
        absolute: Absolute,
        relative: Relative,
        path: Path,
        fork: Fork,
    },

    pub fn isCommand(s: Site) bool {
        return switch (s.body) {
            .absolute, .relative, .speed => true,
            else => false,
        };
    }
    pub fn after(s: Site) usize {
        return switch (s.body) {
            .place => @as(usize, s.pc) + 4,
            .face, .speed => @as(usize, s.pc) + 3,
            .absolute => @as(usize, s.pc) + 5,
            .relative => @as(usize, s.pc) + 8,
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
            .speed => |v| return s.slot != null and byte(script, pc) == 0x2b and
                byte(script, pc + 1) == s.slot and byte(script, pc + 2) == v,
            .absolute => |v| return s.slot != null and byte(script, pc) == 4 and byte(script, pc + 1) == s.slot and
                byte(script, pc + 2) == v.hx and byte(script, pc + 3) == v.hy and byte(script, pc + 4) == v.axis,
            .relative => |v| return s.slot != null and byte(script, pc) == 0x30 and byte(script, pc + 1) == s.slot and
                byte(script, pc + 2) == v.anchor and byte(script, pc + 3) == v.x_sign and byte(script, pc + 4) == v.x_cells and
                byte(script, pc + 5) == v.y_sign and byte(script, pc + 6) == v.y_cells and byte(script, pc + 7) == v.axis,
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
            .speed => |v| v == other.body.speed,
            .absolute => |v| std.meta.eql(v, other.body.absolute),
            .relative => |v| std.meta.eql(v, other.body.relative),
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
        // A2B writes a literal byte; A04/A30 capture a target then share
        // 800A57EC. Do not bake a room actor, a speed, or a route at compile time.
        0x2b => if (w.exact == 2) {
            row.body = .{ .speed = raw[pc + 2] };
        } else return null,
        4 => if (w.exact == 4) {
            row.body = .{ .absolute = .{ .hx = raw[pc + 2], .hy = raw[pc + 3], .axis = raw[pc + 4] } };
        } else return null,
        0x30 => if (w.exact == 7) {
            row.body = .{ .relative = .{ .anchor = raw[pc + 2], .x_sign = raw[pc + 3], .x_cells = raw[pc + 4], .y_sign = raw[pc + 5], .y_cells = raw[pc + 6], .axis = raw[pc + 7] } };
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

/// The strictly rebound array contains each physical (room,event,PC) once.
/// This verifies the leased row without repeating the whole-disc lookup.
pub fn owns(rows: []const Site, row: *const Site) bool {
    const start = @intFromPtr(rows.ptr);
    const addr = @intFromPtr(row);
    if (addr < start) return false;
    const offset = addr - start;
    return offset % @sizeOf(Site) == 0 and offset / @sizeOf(Site) < rows.len;
}

pub fn lookup(rows: []const Site, room: []const u8, event: u16, pc: usize) ?*const Site {
    for (rows) |*r| if (r.event == event and r.pc == pc and eq(u8, r.room_id, room)) return r;
    return null;
}

const Rebind = struct {
    a: std.mem.Allocator,
    rest: []const Site,
    commands: ?Commands,
    room: []const u8,
    event: u16,
    hex: []const u8,
    raw: []const u8,

    pub fn site(s: *Rebind, pc: usize, w: isa.width.Width, edge: isa.Edge, _: ?usize) !void {
        const row = (try lower(s.a, s.room, s.event, s.hex, s.raw, pc, w, edge)) orelse return;
        if (row.isCommand() and s.commands == null) return;
        if (s.rest.len == 0 or !row.same(s.rest[0]) or !row.matches(s.hex, s.room, s.event, pc)) return error.S2ActorPathMismatch;
        s.rest = s.rest[1..];
    }
};
fn possible(hex: []const u8, commands: ?Commands) bool {
    var i: usize = 0;
    while (i + 1 < hex.len) : (i += 2) {
        if (commands != null and (std.mem.eql(u8, hex[i..][0..2], "04") or
            std.ascii.eqlIgnoreCase(hex[i..][0..2], "2b") or std.mem.eql(u8, hex[i..][0..2], "30"))) return true;
        switch (hex[i]) {
            '0' => if (hex[i + 1] == '2' or hex[i + 1] == '3' or hex[i + 1] == '5') return true,
            '3' => if (hex[i + 1] == '1') return true,
            else => {},
        }
    }
    return false;
}

pub fn verify(a: std.mem.Allocator, rooms: anytype, rows: []const Site) !void {
    return verifyCommands(a, rooms, rows, null);
}

pub fn verifyCommands(a: std.mem.Allocator, rooms: anytype, rows: []const Site, commands: ?Commands) !void {
    var rest = rows;
    for (rooms) |r| for (r.events, 0..) |e, ordinal| {
        const hex = e.script_hex;
        if (!possible(hex, commands)) continue;
        if (hex.len % 2 != 0 or ordinal > std.math.maxInt(u16)) return error.S2ActorPathMismatch;
        var mem = std.heap.ArenaAllocator.init(a);
        defer mem.deinit();
        const tmp = mem.allocator();
        const raw = std.fmt.hexToBytes(try tmp.alloc(u8, hex.len / 2), hex) catch return error.S2ActorPathMismatch;
        var sink = Rebind{ .a = tmp, .commands = commands, .rest = rest, .room = r.room_id, .event = @intCast(ordinal), .hex = hex, .raw = raw };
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

test "bounded direct actor orders rebind the same script, parameters, and version" {
    const t = std.testing;
    const R = struct { room_id: []const u8, events: []const struct { script_hex: []const u8 } };
    // An operand 04 or 2B is not a new PC. Final A30 is truncated.
    const data = "2b080404082b080930080903010002080509042b1e3008";
    const rooms = [_]R{.{ .room_id = "r", .events = &.{.{ .script_hex = data }} }};
    const old: Site = .{ .room_id = "r", .event = 0, .pc = 16, .slot = 9, .body = .{ .path = .{ .pairs_hex = "042b", .after_pc = 21 } } };
    const rows = [_]Site{
        .{ .room_id = "r", .event = 0, .pc = 0, .slot = 8, .body = .{ .speed = 4 } },
        .{ .room_id = "r", .event = 0, .pc = 3, .slot = 8, .body = .{ .absolute = .{ .hx = 43, .hy = 8, .axis = 9 } } },
        .{ .room_id = "r", .event = 0, .pc = 8, .slot = 8, .body = .{ .relative = .{ .anchor = 9, .x_sign = 3, .x_cells = 1, .y_sign = 0, .y_cells = 2, .axis = 8 } } },
        old,
    };
    try verifyCommands(t.allocator, &rooms, &rows, .resident_direct_v1);
    try verify(t.allocator, &rooms, &.{old});
    try t.expectError(error.S2ActorPathMismatch, verify(t.allocator, &rooms, &rows));
    try t.expectError(error.S2ActorPathMismatch, verifyCommands(t.allocator, &rooms, rows[1..], .resident_direct_v1));
    var bad = rows;
    bad[2].body.relative.x_sign = 2;
    try t.expectError(error.S2ActorPathMismatch, verifyCommands(t.allocator, &rooms, &bad, .resident_direct_v1));
    bad = rows;
    bad[2].body.relative.anchor = 8;
    try t.expect(!bad[2].matches(data, "r", 0, 8));
}
