//! Bounded original-source instruction starts, not a guest VM or a promise
//! of successful effects. Ordinary linear successors are lexical; explicit
//! native forks and label jumps supply independently scoped starts.
const std = @import("std");
pub const width = @import("s2_opcode_width.zig");

pub const Edge = enum {
    ordinary,
    flow_barrier,
    marker, // predicate FF or action FF <label>
    stream_end,
    child_end,
    fork,
    fork_join,
    label,
    conditional_rejoin,
    held_conditional,
    held_fork,
    held_join,
    held_label,
    held_child_label,
    held_unknown,
    held_truncated,
    held_no_success,
    held_conflicting_scope,
};

const max_stream = 1 << 20;
const Work = struct { pc: usize, limit: usize, child: bool = false };
const Site = struct { width: width.Width, edge: Edge, next: ?usize = null };

fn widthHold(w: width.Width) Edge {
    return switch (w) {
        .unknown => .held_unknown,
        .truncated => .held_truncated,
        .no_success => .held_no_success,
        .conditional => .held_conditional,
        .exact => unreachable,
    };
}

fn barrier(op: u8) bool {
    return switch (op) {
        0x0c, 0x0d, 0x20, 0x23, 0x28, 0x29, 0x2a, 0x31, 0x32, 0x33, 0x53, 0x60 => true,
        else => false,
    };
}

fn validNext(pc: usize, n: usize, limit: usize) ?usize {
    if (pc >= limit or n >= limit - pc) return null;
    return pc + 1 + n;
}

fn spend(budget: *usize) error{S2OpcodeAnalysisLimit}!void {
    if (budget.* == 0) return error.S2OpcodeAnalysisLimit;
    budget.* -= 1;
}

// Native A29/A33 begin at the current root event descriptor, not at the
// opcode, and advance one raw byte or one FF pair on a miss. The first
// matched pair is authoritative, even if its destination has no bytes in
// this bounded object. Native child descriptor FFFF is not this owner.
fn labels(bytes: []const u8) [256]?usize {
    var table: [256]?usize = @splat(null);
    var pc: usize = 0;
    var steps: usize = 0;
    while (pc + 1 < bytes.len and steps <= 0xffffe) : (steps += 1) {
        if (bytes[pc] == 0xff) {
            const tag = bytes[pc + 1];
            if (table[tag] == null) table[tag] = pc + 2;
            pc += 2;
        } else pc += 1;
    }
    return table;
}

const Fork = struct { children: [34]Work = undefined, count: u8, join: usize };

// A31 launches each child at its physical start; the native parent's
// scans at 800A8628 / 800A874C preadvance once and consume FF pairs.
// The boundary scan is NOT a walk through the child's opcodes.
fn fork(bytes: []const u8, pc: usize, budget: *usize) error{S2OpcodeAnalysisLimit}!?Fork {
    if (bytes.len - pc < 2) return null;
    const count = bytes[pc + 1];
    if (count == 0 or count > 34) return null;
    var result: Fork = .{ .count = count, .join = 0 };
    var pos = pc + 2;
    for (result.children[0..count]) |*child| {
        const start = pos;
        if (pos >= bytes.len) return null;
        pos += 1; // compare only from the next byte in this child
        var steps: usize = 0;
        while (pos < bytes.len and steps <= 0xfffe) : (steps += 1) {
            try spend(budget);
            const op = bytes[pos];
            pos += 1;
            if (op != 0xff) continue;
            if (pos >= bytes.len) return null;
            const tag = bytes[pos];
            pos += 1;
            if (tag == 0xfe) break;
        } else return null;
        child.* = .{ .pc = start, .limit = pos, .child = true };
    }
    if (pos >= bytes.len or bytes[pos] != 0x32) return null;
    result.join = pos;
    return result;
}

/// Immutable original A31 extent; child end includes its FF FE marker.
/// Call this only for an A31 that the bounded walker reports as .fork.
/// Re-uses the resident marker-search rule above, not a decoded walk.
pub const ForkLayout = struct {
    pub const Child = struct { start_pc: u32, end_pc: u32 };
    children: [34]Child = undefined,
    count: u8,
    join_pc: u32,
};
pub fn forkLayout(bytes: []const u8, pc: usize) !?ForkLayout {
    if (bytes.len > max_stream or pc >= bytes.len or bytes[pc] != 0x31) return null;
    var budget = 16 * bytes.len + 64;
    const original = (try fork(bytes, pc, &budget)) orelse return null;
    var result: ForkLayout = .{ .count = original.count, .join_pc = @intCast(original.join) };
    for (result.children[0..result.count], original.children[0..original.count]) |*out, child| {
        out.* = .{ .start_pc = @intCast(child.pc), .end_pc = @intCast(child.limit) };
    }
    return result;
}

fn commonSuffix(
    bytes: []const u8,
    pc: usize,
    alternatives: width.Alternatives,
    starts: *std.ArrayList(usize),
    a: std.mem.Allocator,
    budget: *usize,
) !?usize {
    const n = alternatives.len();
    if (n == 0) return null;
    try starts.resize(a, n);
    // Every native width remains plausible, even an out-of-slice arm.
    // Never discard those arms to make a convenient consensus.
    for (starts.items, 0..) |*p, i| {
        p.* = validNext(pc, alternatives.at(i), bytes.len) orelse return null;
        if (p.* == bytes.len) return null;
    }

    // Forward-only multiway intersection, bounded by one shared budget.
    // Nested conditional operations are intentionally not speculated across.
    // Neither exclusive starts nor their suspect operands are published.
    var high: usize = 0;
    for (starts.items) |p| high = @max(high, p);
    while (true) {
        try spend(budget);
        var equal = true;
        for (starts.items) |*p| {
            while (p.* < high) {
                try spend(budget);
                if (barrier(bytes[p.*]) or (bytes[p.*] == 0xff and bytes.len - p.* >= 2 and bytes[p.* + 1] == 0xfe)) return null;
                const w = width.action(bytes[p.*..], .{});
                const step = switch (w) {
                    .exact => |n_args| validNext(p.*, n_args, bytes.len) orelse return null,
                    else => return null,
                };
                if (step == bytes.len) return null;
                p.* = step;
            }
            if (p.* > high) {
                high = p.*;
                equal = false;
            }
        }
        if (!equal) continue;
        // Common boundary can itself be a known barrier/end; at no point
        // did an arm step through it. Unknown/truncated/nested widths never
        // manufacture a convergence receipt, even at the same offset.
        return switch (width.action(bytes[high..], .{})) {
            .exact => |n_args| if (validNext(high, n_args, bytes.len) != null) high else null,
            else => null,
        };
    }
}

fn sameWidth(x: width.Width, y: width.Width) bool {
    if (std.meta.activeTag(x) != std.meta.activeTag(y)) return false;
    return switch (x) {
        .exact => |n| n == y.exact,
        .conditional => |parts| equal: {
            if (parts.len() != y.conditional.len()) break :equal false;
            for (0..parts.len()) |i| if (parts.at(i) != y.conditional.at(i)) break :equal false;
            break :equal true;
        },
        else => true,
    };
}

fn record(sites: []?Site, pc: usize, value: Site) void {
    if (sites[pc]) |old| {
        if (old.edge != value.edge or old.next != value.next or !sameWidth(old.width, value.width)) sites[pc] = .{ .width = .unknown, .edge = .held_conflicting_scope };
    } else sites[pc] = value;
}

/// An analysis-cap failure reports S2OpcodeAnalysisLimit before the
/// first callback. An index wrapper may emit a separate PC0 diagnostic
/// for that limit, never a native unknown or partially analyzed packet.
pub fn actions(a: std.mem.Allocator, bytes: []const u8, sink: anytype) !void {
    return actionsBounded(a, bytes, sink, bytes.len *| 32 +| 256);
}

fn actionsBounded(a: std.mem.Allocator, bytes: []const u8, sink: anytype, initial_budget: usize) !void {
    if (bytes.len == 0) return;
    if (bytes.len > max_stream) return error.S2OpcodeAnalysisLimit;
    const sites = try a.alloc(?Site, bytes.len);
    defer a.free(sites);
    @memset(sites, null);
    var queue: std.ArrayList(Work) = .empty;
    defer queue.deinit(a);
    var visited: std.AutoHashMapUnmanaged(Work, void) = .empty;
    defer visited.deinit(a);
    var starts: std.ArrayList(usize) = .empty;
    defer starts.deinit(a);
    var native_labels: ?[256]?usize = null;
    var budget = initial_budget;
    try queue.append(a, .{ .pc = 0, .limit = bytes.len });
    while (queue.pop()) |start| {
        var work = start;
        while (work.pc < work.limit) {
            const seen = try visited.getOrPut(a, work);
            if (seen.found_existing) break;
            if (visited.count() > 3 * bytes.len) return error.S2OpcodeAnalysisLimit;
            const pc = work.pc;
            const op = bytes[pc];
            const w = width.action(bytes[pc..work.limit], .{});
            var site: Site = .{ .width = w, .edge = .ordinary };
            switch (w) {
                .conditional => |alternatives| {
                    site.next = try commonSuffix(bytes[0..work.limit], pc, alternatives, &starts, a, &budget);
                    site.edge = if (site.next != null) .conditional_rejoin else .held_conditional;
                    record(sites, pc, site);
                    work.pc = site.next orelse break;
                    continue;
                },
                .exact => |operand_count| {
                    const next = validNext(pc, operand_count, work.limit) orelse {
                        record(sites, pc, .{ .width = .truncated, .edge = .held_truncated });
                        break;
                    };
                    switch (op) {
                        0xff => {
                            site.edge = if (bytes[pc + 1] != 0xfe) .marker else if (work.child) .child_end else .stream_end;
                            if (site.edge != .marker) {
                                record(sites, pc, site);
                                break;
                            }
                        },
                        0x31 => {
                            const layout = (try fork(bytes[0..work.limit], pc, &budget)) orelse {
                                record(sites, pc, .{ .width = w, .edge = .held_fork });
                                break;
                            };
                            site.edge = .fork;
                            record(sites, layout.join, .{ .width = width.action(bytes[layout.join..work.limit], .{}), .edge = .fork_join });
                            try queue.appendSlice(a, layout.children[0..layout.count]);
                            record(sites, pc, site);
                            work.pc = layout.join + 1;
                            continue;
                        },
                        0x32 => {
                            record(sites, pc, .{ .width = w, .edge = .held_join });
                            break;
                        },
                        0x29, 0x33 => {
                            if (work.child) {
                                record(sites, pc, .{ .width = w, .edge = .held_child_label });
                                break;
                            }
                            if (native_labels == null) native_labels = labels(bytes);
                            const first = if (op == 0x29) pc + 2 else pc + 1;
                            // Demand the complete declared table before
                            // looking at ANY jump target; never fall through.
                            const complete = if (op == 0x29)
                                operand_count >= 1 and bytes[pc + 1] > 0 and operand_count == @as(usize, bytes[pc + 1]) + 1
                            else
                                operand_count == 1;
                            site.edge = if (complete) .label else .held_label;
                            if (complete) {
                                var seen_tags: [256]bool = @splat(false);
                                for (bytes[first..next]) |id| {
                                    if (seen_tags[id]) continue;
                                    seen_tags[id] = true;
                                    if (native_labels.?[id]) |target| {
                                        if (target < work.limit) {
                                            try queue.append(a, .{ .pc = target, .limit = work.limit });
                                            continue;
                                        }
                                    }
                                    site.edge = .held_label;
                                }
                            }
                            record(sites, pc, site);
                            break;
                        },
                        else => if (barrier(op)) {
                            site.edge = .flow_barrier;
                        },
                    }
                    record(sites, pc, site);
                    work.pc = next;
                },
                else => {
                    record(sites, pc, .{ .width = w, .edge = widthHold(w) });
                    break;
                },
            }
        }
    }
    for (sites, 0..) |maybe, pc| if (maybe) |site| {
        try sink.site(pc, site.width, site.edge, site.next);
    };
}

pub fn predicates(a: std.mem.Allocator, bytes: []const u8, sink: anytype) !void {
    _ = a;
    if (bytes.len > max_stream) return error.S2OpcodeAnalysisLimit;
    var pc: usize = 0;
    while (pc < bytes.len) {
        if (bytes[pc] == 0xff) {
            try sink.site(pc, width.predicate(bytes[pc..]), .marker, null);
            break;
        }
        const w = width.predicate(bytes[pc..]);
        switch (w) {
            .exact => |n| {
                const next = validNext(pc, n, bytes.len) orelse {
                    try sink.site(pc, .truncated, .held_truncated, null);
                    break;
                };
                try sink.site(pc, w, .ordinary, null);
                pc = next;
            },
            else => {
                try sink.site(pc, w, widthHold(w), null);
                break;
            },
        }
    }
}

const Capture = struct {
    pcs: [32]usize = undefined,
    edges: [32]Edge = undefined,
    targets: [32]?usize = undefined,
    len: usize = 0,

    fn site(self: *Capture, pc: usize, w: width.Width, edge: Edge, next: ?usize) !void {
        _ = w;
        if (self.len == self.pcs.len) return error.UnexpectedSite;
        if (self.len != 0 and pc <= self.pcs[self.len - 1]) return error.OutOfOrderSite;
        self.pcs[self.len] = pc;
        self.edges[self.len] = edge;
        self.targets[self.len] = next;
        self.len += 1;
    }
    fn check(self: Capture, pcs: []const usize, edges: []const Edge) !void {
        try std.testing.expectEqualSlices(usize, pcs, self.pcs[0..self.len]);
        try std.testing.expectEqualSlices(Edge, edges, self.edges[0..self.len]);
    }
};

test "fork enumerates independently bounded children and raw-scanned parent join" {
    var capture: Capture = .{};
    try actions(std.testing.allocator, &.{ 0x31, 2, 0x06, 0xff, 0xfe, 0x08, 0xff, 0xfe, 0x32, 0x08, 0xff, 0xfe }, &capture);
    try capture.check(&.{ 0, 2, 5, 6, 8, 9, 10 }, &.{ .fork, .held_unknown, .ordinary, .child_end, .fork_join, .ordinary, .stream_end });
    capture.len = 0;
    try actions(std.testing.allocator, &.{ 0x31, 1, 0x08, 0xff, 0xfe, 0x08, 0xff, 0xfe }, &capture);
    try capture.check(&.{0}, &.{.held_fork});
    capture.len = 0;
    try actions(std.testing.allocator, &.{ 0x31, 1, 0x33, 1, 0xff, 0xfe, 0x32, 0x08, 0xff, 0xfe }, &capture);
    try capture.check(&.{ 0, 2, 6, 7, 8 }, &.{ .fork, .held_child_label, .fork_join, .ordinary, .stream_end });
}

test "label jumps neither guess selected index nor follow physical fallthrough" {
    var capture: Capture = .{};
    try actions(std.testing.allocator, &.{ 0x29, 2, 10, 20, 0x08, 0xff, 0xfe, 0xff, 10, 0x08, 0xff, 0xfe, 0xff, 20, 0x08, 0xff, 0xfe }, &capture);
    try capture.check(&.{ 0, 9, 10, 14, 15 }, &.{ .label, .ordinary, .stream_end, .ordinary, .stream_end });
    capture.len = 0;
    try actions(std.testing.allocator, &.{ 0xff, 1, 0x33, 1, 0xff, 0xfe }, &capture);
    try capture.check(&.{ 0, 2 }, &.{ .marker, .label }); // visits the loop once
    capture.len = 0;
    try actions(std.testing.allocator, &.{ 0x29, 5, 0xff, 1, 0x08 }, &capture);
    try capture.check(&.{0}, &.{.held_truncated});
    capture.len = 0;
    try actions(std.testing.allocator, &.{ 0x33, 1, 0x08, 0xff, 0xfe }, &capture);
    try capture.check(&.{0}, &.{.held_label});
}

test "conditional reports only a common suffix, keeps unknown/OOB arms and honors barriers" {
    var capture: Capture = .{};
    try actions(std.testing.allocator, &.{ 0x21, 2, 0xbc, 0xa9, 0x49, 0xb3, 0x39, 0x49, 0x91, 0xff, 0xfe }, &capture);
    try capture.check(&.{ 0, 6, 7, 9 }, &.{ .conditional_rejoin, .ordinary, .ordinary, .stream_end });
    try std.testing.expectEqual(@as(?usize, 6), capture.targets[0]);
    for ([_][]const u8{
        &.{ 0x21, 1, 0x50, 0xff, 0xfe }, // one arm enters the terminator payload
        &.{ 0x21, 1, 0x50, 0x06, 0xff, 0xfe }, // unknown opcode arm
        &.{ 0x21, 1, 0x50, 0x33, 0, 0xff, 0xfe }, // cannot traverse a jump
        &.{ 0x41, 0, 2, 0, 0, 0xff, 0xfe }, // a plausible alternative hits EOF
    }) |script| {
        capture.len = 0;
        try actions(std.testing.allocator, script, &capture);
        try capture.check(&.{0}, &.{.held_conditional});
        try std.testing.expectEqual(@as(?usize, null), capture.targets[0]);
    }
}

test "predicate FF is a one-byte grammatical marker; native false has no success width" {
    var capture: Capture = .{};
    try predicates(std.testing.allocator, &.{ 0x01, 0, 2, 0xff, 0xfe }, &capture);
    try capture.check(&.{ 0, 3 }, &.{ .ordinary, .marker });
    capture.len = 0;
    try predicates(std.testing.allocator, &.{ 0x11, 0xff }, &capture);
    try capture.check(&.{0}, &.{.held_no_success});
}

test "analysis limits are not attributed to original bytes and publish no partial sites" {
    var capture: Capture = .{};
    try std.testing.expectError(error.S2OpcodeAnalysisLimit, actionsBounded(
        std.testing.allocator,
        &.{ 0x08, 0x31, 1, 0x08, 0xff, 0xfe, 0x32, 0xff, 0xfe },
        &capture,
        0,
    ));
    try std.testing.expectEqual(@as(usize, 0), capture.len);
    try std.testing.expectError(error.S2OpcodeAnalysisLimit, actionsBounded(
        std.testing.allocator,
        &.{ 0x08, 0x21, 1, 0x50, 0x2e, 0xff, 0xfe },
        &capture,
        0,
    ));
    try std.testing.expectEqual(@as(usize, 0), capture.len);
}
