//! The native A04/A05/A30 workers borrow a scene actor or Journey's real player.
//! Per-fiber command/timer work is separate from each actor's public pose.
const std = @import("std");
const field = @import("field");
pub const paths = @import("s2_program_args").actor_paths;

pub const Target = struct {
    slot: u8,
    x: *i32,
    y: *i32,
    facing: *field.Direction,
    speed: *?u8,
    hero: ?*field.State = null,
    visible: bool = true,

    fn walking(t: Target, value: bool) void {
        if (t.hero) |h| h.walking = value;
    }
    fn publish(t: Target) void {
        if (t.hero) |h| h.destination = .{ .x = t.x.*, .y = t.y.* };
    }
};

const Cell = struct {
    direction: field.Direction,
    cells: u8,
    updates: u16 = 0,
    velocity: i32 = 0,
    fraction: u16 = 0,

    /// 800A4FCC/50CC sample the destination probe for each new half-cell.
    /// Same authored facing as travel is required by this cardinal subset.
    fn arm(c: *Cell, t: Target, room: *const field.Room, ground: ?paths.Ground) !void {
        const speed = t.speed.* orelse return error.UnboundS2ActorSpeed;
        if (speed > 7) return error.UnboundS2ActorSpeed;
        const delta = step(c.direction);
        const x = t.x.*;
        const y = t.y.*;
        // Only integer half-cell anchors have a qualified two-shoe probe.
        if (@mod(x, 8) != 0 or @mod(y, 8) != 0) return error.UnboundS2ActorGround;
        const g = ground orelse return error.UnboundS2ActorGround;
        if (!g.allowsStep(room, t.slot, x, y, x + delta.x, y + delta.y)) return error.UnboundS2ActorGround;
        const v = @as(i32, 4096) << @as(u5, @intCast(speed));
        c.updates = @intCast(@divExact(@as(i32, 8 << 16), v));
        c.velocity = if (delta.x < 0 or delta.y < 0) -v else v;
        t.facing.* = c.direction;
        t.walking(true);
    }

    fn advance(c: *Cell, t: Target) void {
        if (c.updates == 0) return;
        const frac = @as(i32, c.fraction) + c.velocity;
        c.fraction = @truncate(@as(u32, @bitCast(frac)));
        const p = if (c.direction == .left or c.direction == .right) t.x else t.y;
        p.* += frac >> 16;
        c.updates -= 1;
        if (c.updates == 0) c.cells -= 1;
        t.publish();
    }
};

fn step(dir: field.Direction) field.Point {
    return switch (dir) {
        .down => .{ .x = 0, .y = 8 },
        .up => .{ .x = 0, .y = -8 },
        .left => .{ .x = -8, .y = 0 },
        .right => .{ .x = 8, .y = 0 },
    };
}

const Vertical = struct {
    remaining: u16,
    velocity: i32,
    floor: i32,
    fraction: u16 = 0,

    fn integrate(v: *Vertical, t: Target) void {
        // Token 6 invokes native 800A65F0 immediately and on worker
        // revisits. It never borrows the usual post-VM actor integration.
        const frac = @as(i32, v.fraction) + v.velocity;
        t.y.* += frac >> 16;
        v.fraction = @truncate(@as(u32, @bitCast(frac)));
        if (v.remaining == 0) {
            t.y.* &= ~@as(i32, 7);
            v.fraction = 0;
        } else {
            v.velocity += 20480;
        }
    }
};

/// Stable destination held by the live calling fiber, never a copied actor,
/// target actor lease, room exit, or a second source of position.
pub const Goal = struct {
    point: field.Point,
    y_first: bool,

    pub fn absolute(v: paths.Absolute) Goal {
        return .{ .point = .{ .x = @as(i32, v.hx) * 8, .y = @as(i32, v.hy) * 8 }, .y_first = v.axis == 9 };
    }
    pub fn relative(v: paths.Relative, x: i32, y: i32) !Goal {
        const px = std.math.cast(i16, x) orelse return error.UnboundS2ActorAnchor;
        const py = std.math.cast(i16, y) orelse return error.UnboundS2ActorAnchor;
        const dx = @as(i16, v.x_cells) * 8;
        const dy = @as(i16, v.y_cells) * 8;
        return .{ .point = .{ .x = px +% (if (v.x_sign == 3) dx else -dx), .y = py +% (if (v.y_sign == 0) dy else -dy) }, .y_first = v.axis == 9 };
    }
};

pub const Path = struct {
    site: *const paths.Site,
    visit: u64,
    cursor: usize = 0,
    goal: ?Goal = null,
    phase: union(enum) { command, walking: Cell, waiting: u16, jumping: Vertical, retired } = .command,

    /// 800A57EC: only observe the goal after the preceding field tail has
    /// exhausted the current actor timer. Both direct opcodes use exactly
    /// the same one-cell gait as A05. Equal first axis needs no extra poll.
    pub fn pumpDirect(p: *Path, t: Target, room: *const field.Room, ground: ?paths.Ground) !bool {
        const goal = p.goal orelse return error.UnboundS2ActorPath;
        if ((p.site.body != .absolute and p.site.body != .relative) or p.site.slot != t.slot or
            (t.slot == 0) != (t.hero != null)) return error.UnboundS2ActorPath;
        switch (p.phase) {
            .retired => return false,
            .walking => |c| if (c.updates != 0) return false,
            .command => {},
            else => return error.UnboundS2ActorPath,
        }
        const x = t.x.*;
        const y = t.y.*;
        const to = goal.point;
        if (x == to.x and y == to.y) {
            t.walking(false);
            p.phase = .retired;
            return true;
        }
        // Unaligned native positions can overshoot forever. Never snap,
        // pathfind with S1, or walk the known prefix of an impossible target.
        if (@mod(x, 8) != 0 or @mod(y, 8) != 0 or @mod(to.x, 8) != 0 or @mod(to.y, 8) != 0)
            return error.UnboundS2ActorGround;
        const vertical = x == to.x or (goal.y_first and y != to.y);
        const direction: field.Direction = if (vertical) (if (y < to.y) .down else .up) else (if (x < to.x) .right else .left);
        var c = Cell{ .direction = direction, .cells = 1 };
        try c.arm(t, room, ground); // sample the live speed, not the issue-time byte
        p.phase = .{ .walking = c };
        return false;
    }

    /// A05 owns one source PC through its worker and only retires at aligned
    /// 1E. Check the whole grammar before the very first live mutation.
    pub fn pump(p: *Path, t: Target, room: *const field.Room, ground: ?paths.Ground) !bool {
        if (p.site.body != .path or p.site.slot != t.slot or (t.slot == 0) != (t.hero != null))
            return error.UnboundS2ActorPath;
        const source = p.site.body.path;
        if (p.cursor == 0 and p.phase == .command) {
            if (source.pairs_hex.len % 4 != 0 or source.count() > 126) return error.UnboundS2ActorPath;
            for (0..source.count()) |i| {
                const row = source.step(i) orelse return error.UnboundS2ActorPath;
                if (!row.hosted(t.slot)) return if (row.command == 4) error.UnboundS2ActorSpeed else error.UnboundS2ActorPath;
            }
        }
        switch (p.phase) {
            .retired => return false,
            .walking => |*c| {
                if (c.updates != 0) return false;
                if (c.cells != 0) {
                    // 800A57EC enters its axis helper on this very poll
                    // when actor+26 is zero; only the final target clears
                    // moving. The following field pass sees the fresh timer.
                    try c.arm(t, room, ground);
                } else {
                    // 800A6D78/800A57EC observes the settled final cell
                    // and drops the moving bit before reading the next pair.
                    t.walking(false);
                    p.phase = .command;
                }
                return false;
            },
            .waiting => |n| {
                const remaining = n -% 1; // zero is native u16 wrap, not immediate
                p.phase = if (remaining == 0) .command else .{ .waiting = remaining };
                return false;
            },
            .jumping => |*v| {
                if (v.remaining == 0) {
                    p.phase = .command; // separate 800A6E34 observation after landing
                } else {
                    v.remaining -= 1;
                    v.integrate(t);
                }
                return false;
            },
            .command => {},
        }
        if (p.cursor == source.count()) {
            t.walking(false);
            p.phase = .retired;
            return true;
        }
        const row = source.step(p.cursor) orelse return error.UnboundS2ActorPath;
        switch (row.command) {
            0...3 => {
                const dir: field.Direction = switch (row.command) {
                    0 => .down,
                    1 => .up,
                    2 => .left,
                    3 => .right,
                    else => unreachable,
                };
                if (row.argument == 0) {
                    // The 6750/67F0 zero-count paths go via 6848 with the
                    // original selector in t0 (delay slot sets the comparator).
                    t.facing.* = dir;
                } else {
                    var c: Cell = .{ .direction = dir, .cells = row.argument };
                    try c.arm(t, room, ground);
                    p.phase = .{ .walking = c };
                }
            },
            4 => t.speed.* = row.argument,
            5 => {
                t.walking(false);
                p.phase = .{ .waiting = row.argument };
            },
            6 => {
                // A6A04: N=8*arg. A6A0C..20: initial vy=−(5*arg)<<14.
                var v: Vertical = .{ .remaining = @as(u16, row.argument) * 8, .velocity = -(@as(i32, row.argument) * 5 << 14), .floor = t.y.* };
                v.integrate(t);
                p.phase = .{ .jumping = v };
            },
            8, 9, 0x14...0x1d => {}, // literal shared inert entries at 800A6C50
            else => return error.UnboundS2ActorPath,
        }
        p.cursor += 1;
        return false;
    }

    /// Real post-VM field integration, not another opcode visit.
    pub fn after(p: *Path, t: Target) void {
        if ((t.slot != 0 and !t.visible) or p.site.slot != t.slot) return;
        if (p.phase == .walking) p.phase.walking.advance(t);
    }

    pub fn groundedY(p: *const Path) ?i32 {
        return switch (p.phase) {
            .jumping => |v| if (v.remaining > 0) v.floor else null,
            else => null,
        };
    }
};

test "A05 cardinal starts only as native work, publishes in the field pass, and retires separately" {
    const t = std.testing;
    const site: paths.Site = .{ .room_id = "r", .event = 0, .pc = 0, .slot = 8, .body = .{ .path = .{ .pairs_hex = "0407010105020300", .after_pc = 11 } } };
    const room: field.Room = .{ .id = "r", .title = "r", .width = 32, .height = 32, .walkable = &.{}, .draws = &.{}, .npcs = &.{}, .exits = &.{} };
    const g: paths.Ground = .{ .width = 32, .height = 32, .anchors = "ffff" };
    var x: i32 = 8;
    var y: i32 = 16;
    var d: field.Direction = .left;
    var speed: ?u8 = null;
    const who: Target = .{ .slot = 8, .x = &x, .y = &y, .facing = &d, .speed = &speed };
    var p: Path = .{ .site = &site, .visit = 1 };
    try t.expect(!try p.pump(who, &room, g));
    try t.expect(speed == 7 and y == 16);
    try t.expect(!try p.pump(who, &room, g));
    try t.expect(d == .up and y == 16);
    var hidden = who;
    hidden.visible = false;
    p.after(hidden);
    try t.expectEqual(@as(i32, 16), y);
    p.after(who);
    try t.expectEqual(@as(i32, 8), y);
    p.after(who);
    try t.expectEqual(@as(i32, 8), y);
    for (0..5) |_| try t.expect(!try p.pump(who, &room, g)); // observe, issue wait, twice count, face
    try t.expectEqual(field.Direction.right, d);
    try t.expect(try p.pump(who, &room, g));
    try t.expect(!try p.pump(who, &room, g));
}

test "successive source half-cells rearm before the following field pass; zero cardinal faces" {
    const t = std.testing;
    const site: paths.Site = .{ .room_id = "r", .event = 0, .pc = 0, .slot = 8, .body = .{ .path = .{ .pairs_hex = "030201000200", .after_pc = 9 } } };
    const room: field.Room = .{ .id = "r", .title = "r", .width = 32, .height = 32, .walkable = &.{}, .draws = &.{}, .npcs = &.{}, .exits = &.{} };
    const g: paths.Ground = .{ .width = 32, .height = 32, .anchors = "ffff" };
    var x: i32 = 8;
    var y: i32 = 8;
    var d: field.Direction = .left;
    var speed: ?u8 = 3;
    const who: Target = .{ .slot = 8, .x = &x, .y = &y, .facing = &d, .speed = &speed };
    var p: Path = .{ .site = &site, .visit = 1 };
    for (1..33) |tick| {
        try t.expect(!try p.pump(who, &room, g));
        p.after(who);
        try t.expectEqual(@as(i32, @intCast(8 + tick / 2)), x);
        try t.expectEqual(field.Direction.right, d);
    }
    try t.expect(!try p.pump(who, &room, g)); // final target observed
    try t.expectEqual(field.Direction.right, d);
    try t.expect(!try p.pump(who, &room, g)); // zero up
    try t.expectEqual(field.Direction.up, d);
    try t.expect(!try p.pump(who, &room, g)); // zero left
    try t.expectEqual(field.Direction.left, d);
    try t.expect(try p.pump(who, &room, g));
}

test "direct actor relative captures signed high halves, wraps at 16 bits, and never invents a coordinate" {
    const t = std.testing;
    const rel = paths.Relative{ .anchor = 9, .x_sign = 3, .x_cells = 1, .y_sign = 77, .y_cells = 2, .axis = 9 };
    const point = try Goal.relative(rel, 32760, -32760);
    try t.expectEqual(field.Point{ .x = -32768, .y = 32760 }, point.point);
    try t.expect(point.y_first);
    try t.expectError(error.UnboundS2ActorAnchor, Goal.relative(rel, 32768, 0));
    const other = try Goal.relative(.{ .anchor = 8, .x_sign = 99, .x_cells = 2, .y_sign = 0, .y_cells = 3, .axis = 1 }, 100, 48);
    try t.expectEqual(field.Point{ .x = 84, .y = 72 }, other.point);
    try t.expect(!other.y_first);
}
