//! Semantic coverage of the portable Journey S2 event VM and its qualified host.
//! This does not decode widths, qualify a running site, or authorize a
//! command. Classify only verified instruction boundaries from the decoder.
const std = @import("std");

pub const Status = enum {
    modeled, // the VM/host owns the named operation, not pixel/cycle parity
    partial, // some real work, but missing routes, timing or dependencies
    consume_only, // operands may advance the cursor; native effect is absent
    no_op, // source-matched native no-op that the runtime accepts
    unsupported, // absent runtime case or deliberate unsupported hold
};

pub const Native = enum {
    handler,
    no_op,
    always_false,
    null_slot,
    action_marker, // FF <label> or FF FE; inspect context, never raw-byte count
    fork_join, // A32 at the fork's grammar boundary, not a native handler
    predicate_end, // FF, not the trailing physical padding byte FE
    outside_dispatch,
};

pub const Entry = struct {
    native: Native = .handler,
    // Structural grammar tokens are not executable handler coverage.
    status: ?Status,
};

pub fn action(op: u8) Entry {
    return switch (op) {
        0xff => .{ .native = .action_marker, .status = null },
        0x32 => .{ .native = .fork_join, .status = null },
        0x06, 0x0e...0x11, 0x13 => .{ .native = .null_slot, .status = .unsupported },
        0x08 => .{ .native = .no_op, .status = .no_op },
        0x3b, 0x6e => .{ .native = .no_op, .status = .unsupported }, // default terminates
        // Actor state, flag banks, fast mode/input lock, tick wait.
        0x00, 0x01, 0x09, 0x0a, 0x24, 0x25, 0x2e, 0x2f, 0x35, 0x36, 0x39, 0x3a, 0x49, 0x4f, 0x50, 0x61...0x64, 0x7c, 0x7d, 0x83, 0x84 => .{ .status = .modeled },
        // Native actor sites need a physical row/hero, a bounded field or
        // still-live child source. Legacy packages retain their old lower
        // fidelity projections. An issued path/fork does not prove an arrival.
        // 2A/53 record a typed request; never claim launched combat.
        0x02...0x05, 0x0c, 0x0d, 0x12, 0x17...0x1a, 0x1c, 0x1f, 0x23, 0x28...0x2d, 0x30, 0x31, 0x3e, 0x42, 0x46, 0x47, 0x48, 0x53, 0x54, 0x65, 0x70, 0x71, 0x73, 0x86 => .{ .status = .partial },
        // Some have zero operands (15); none are native no-ops.
        0x07, 0x0b, 0x14...0x16, 0x44, 0x45, 0x59, 0x68 => .{ .status = .consume_only },
        else => if (op <= 0x86) .{ .status = .unsupported } else .{ .native = .outside_dispatch, .status = .unsupported },
    };
}

pub fn predicate(op: u8) Entry {
    return switch (op) {
        0xff => .{ .native = .predicate_end, .status = null },
        // The portable default happens to reject the event, but does not
        // explicitly dispatch this unconditionally failing native handler.
        0x11 => .{ .native = .always_false, .status = .unsupported },
        0x00...0x04, 0x06, 0x07, 0x09...0x0d, 0x13, 0x14, 0x1b...0x1e, 0x22, 0x23 => .{ .status = .modeled },
        0x05, 0x17, 0x18 => .{ .status = .partial },
        else => if (op <= 0x28) .{ .status = .unsupported } else .{ .native = .outside_dispatch, .status = .unsupported },
    };
}

pub const Route = enum {
    // Operand classification only: a real host may still lack the assets,
    // prior, party, target or other prerequisites for this site.
    modeled_subset,
    consume_only,
    hosted_subset,
    diagnostic_request,
    held_request,
    held_on_cache_miss, // matching observed pair can pass without loading material
    unsupported_mode,
    runtime_width_mismatch, // native verified extent differs from the clean handler's read count
};

/// Optional finer labels for verified operands of mode-dependent PARTIAL
/// opcodes; null means no classification here, never assumed support.
/// Inspecting two operand bytes is not a command-length or decode rule.
pub fn actionRoute(op: u8, operands: []const u8) ?Route {
    if (operands.len == 0) return null;
    const first = operands[0];
    return switch (op) {
        2 => if (operands.len == 3 and first != 0xff) .hosted_subset else .unsupported_mode,
        3 => if (operands.len == 2 and first != 0xff and operands[1] <= 3) .hosted_subset else .unsupported_mode,
        5 => blk: {
            if (first == 0xff or operands.len < 2 or operands.len > 254 or operands.len % 2 != 0 or operands[operands.len - 1] != 0x1e) break :blk .unsupported_mode;
            const pairs = operands[1 .. operands.len - 1];
            var i: usize = 0;
            while (i < pairs.len) : (i += 2) {
                const step: @import("s2_program_args").actor_paths.Step = .{ .command = pairs[i], .argument = pairs[i + 1] };
                if (!step.hosted(first)) break :blk .unsupported_mode;
            }
            break :blk .hosted_subset;
        },
        // Syntax only: an active actor is not identified by this literal.
        // Holding a source-marked 04/30 work lease is not an arrival receipt.
        0x2b => if (operands.len == 2 and first != 0xff) .hosted_subset else .unsupported_mode,
        4 => if (operands.len == 4 and first != 0xff) .hosted_subset else .unsupported_mode,
        0x30 => if (operands.len == 7 and first != 0xff and operands[1] != 0xff) .hosted_subset else .unsupported_mode,
        // The structural walker, not this one-byte discriminator, must
        // authenticate all marker spans before a fork can actually issue.
        0x31 => if (operands.len == 1 and first > 0 and first <= 34) .hosted_subset else .unsupported_mode,
        0x0d, 0x23 => if (first == 5) .hosted_subset else .unsupported_mode,
        0x1c => if (@import("s2_program_args").pan.qualified(operands)) .hosted_subset else .unsupported_mode,
        // Operands choose a buffer and outer mode, not the loaded program.
        // Even PARTYIN's hosted opening window cannot complete this call.
        0x46 => if (operands.len == 2 and first <= 2) .held_request else .unsupported_mode,
        // A matching sampled pair may pass without certifying its contents.
        // Only the two proper bank/region/selector combinations can return
        // normalized constructor data from a qualified package on a miss.
        0x1f => if (operands.len != 3 or first > 2)
            .unsupported_mode
        else if (operands[1] == 13 and operands[2] == (if (first == 0) @as(u8, 27) else @as(u8, 28)))
            .hosted_subset
        else
            .held_on_cache_miss,
        0x65 => if (first == 0 or first == 2) .hosted_subset else .consume_only,
        // Static source shapes only. The shared host additionally requires
        // a matching visit, actual actor, installed atlas and live close.
        // Preset 7 has mirrored UV/edge geometry beyond this port draw.
        0x48 => blk: {
            const effects = @import("s2_program_args").effects;
            const site = effects.decode("", 0, 0, operands) orelse break :blk .unsupported_mode;
            if (site.family == .unsupported_mode or site.family == .unsupported_effect) break :blk .unsupported_mode;
            if ((site.slot > 0 and site.slot < 8) or site.slot == 0xff or site.effect == 7) break :blk .held_request;
            break :blk .hosted_subset;
        },
        // This consume-only handler can still land at the wrong next byte.
        0x59 => if (operands.len >= 2 and operands.len != 2 + @as(usize, @intFromBool(operands[1] != 5))) .runtime_width_mismatch else null,
        // Counted staging is modeled for the bounded 14-byte shared prefix.
        // A literal write does not run the next registered module.
        0x70, 0x86 => if (operands.len == 1 + @as(usize, first) and @import("s2_program_args").supported(op, first)) .modeled_subset else .unsupported_mode,
        // Bounded mode-3 sites are conditionally hosted. A live level at or
        // above the floor needs no growth; otherwise the owner either applies
        // its separately admitted transaction or holds, never just consumes.
        0x73 => if (@import("s2_program_args").levels.qualified(operands)) .hosted_subset else .unsupported_mode,
        0x47 => statusWriteRoute(first),
        0x54 => if (operands.len >= 2) statusWriteRoute(operands[1]) else null,
        0x53 => if (operands.len < 2)
            null
        else if (first == 1 and operands[1] != 0 and operands[1] != 0xf0)
            .diagnostic_request
        else
            .held_request,
        else => null,
    };
}

fn statusWriteRoute(mode: u8) Route {
    return switch (mode) {
        30...33, 35...40 => .modeled_subset,
        // Runtime CharacterStatus.write falls through with true, no change.
        else => .consume_only,
    };
}

pub fn predicateRoute(op: u8, operands: []const u8) ?Route {
    // evalPredicate calls predicateOperandLen (fixed 4 for P27) before its switch.
    if (op == 0x27 and operands.len == 3) return .runtime_width_mismatch;
    if ((op != 0x17 and op != 0x18) or operands.len < 2) return null;
    return switch (operands[1]) {
        0...5, 7...9 => .modeled_subset,
        else => .unsupported_mode,
    };
}

test "native structural membership is not portable execution coverage" {
    try std.testing.expectEqual(@as(?Status, null), action(0xff).status);
    try std.testing.expectEqual(Native.fork_join, action(0x32).native);
    try std.testing.expectEqual(@as(?Status, null), action(0x32).status);
    try std.testing.expectEqual(Native.predicate_end, predicate(0xff).native);
    try std.testing.expectEqual(Native.outside_dispatch, action(0xfe).native);
    try std.testing.expectEqual(Native.no_op, action(0x3b).native);
    try std.testing.expectEqual(Status.unsupported, action(0x3b).status.?);
    try std.testing.expectEqual(Status.no_op, action(0x08).status.?);
    try std.testing.expectEqual(Native.always_false, predicate(0x11).native);
    try std.testing.expectEqual(Status.unsupported, predicate(0x11).status.?);
}

test "clean dispatcher categories do not inherit richer work in progress" {
    try std.testing.expectEqual(Status.unsupported, action(0x20).status.?);
    try std.testing.expectEqual(Status.unsupported, action(0x4b).status.?);
    try std.testing.expectEqual(Status.unsupported, predicate(0x1f).status.?);
    try std.testing.expectEqual(Status.partial, action(0x1f).status.?);
    try std.testing.expectEqual(Status.partial, action(0x46).status.?);
    try std.testing.expectEqual(Route.held_request, actionRoute(0x46, &.{ 2, 0 }).?);
    try std.testing.expectEqual(Route.unsupported_mode, actionRoute(0x46, &.{ 3, 0 }).?);
    try std.testing.expectEqual(Status.partial, action(0x70).status.?);
    try std.testing.expectEqual(Status.partial, action(0x1c).status.?);
    try std.testing.expectEqual(Route.hosted_subset, actionRoute(0x1c, &.{ 3, 8, 1 }).?);
    try std.testing.expectEqual(Route.unsupported_mode, actionRoute(0x1c, &.{ 3, 8, 0 }).?);
    try std.testing.expectEqual(Status.partial, action(0x86).status.?);
    try std.testing.expectEqual(Status.partial, action(0x2a).status.?);
    try std.testing.expectEqual(Status.partial, action(0x53).status.?);
    try std.testing.expectEqual(Status.modeled, action(0x09).status.?);
}

test "partial route receipts stay mode specific and do not assert a completed effect" {
    for ([_][]const u8{ &.{ 0, 13, 27 }, &.{ 1, 13, 28 }, &.{ 2, 13, 28 } }) |ops|
        try std.testing.expectEqual(Route.hosted_subset, actionRoute(0x1f, ops).?);
    try std.testing.expectEqual(Route.held_on_cache_miss, actionRoute(0x1f, &.{ 2, 13, 27 }).?);
    try std.testing.expectEqual(Route.held_on_cache_miss, actionRoute(0x1f, &.{ 0, 0, 0 }).?);
    try std.testing.expectEqual(Route.unsupported_mode, actionRoute(0x1f, &.{ 3, 13, 28 }).?);
    try std.testing.expectEqual(Route.hosted_subset, actionRoute(0x23, &.{5}).?);
    try std.testing.expectEqual(Route.unsupported_mode, actionRoute(0x0d, &.{1}).?);
    try std.testing.expectEqual(Route.consume_only, actionRoute(0x65, &.{1}).?);
    try std.testing.expectEqual(Route.diagnostic_request, actionRoute(0x53, &.{ 1, 7 }).?);
    try std.testing.expectEqual(Route.held_request, actionRoute(0x53, &.{ 2, 7 }).?);
    try std.testing.expectEqual(Route.held_request, actionRoute(0x53, &.{ 1, 0xf0 }).?);
    try std.testing.expectEqual(Route.modeled_subset, actionRoute(0x47, &.{ 31, 1 }).?);
    try std.testing.expectEqual(Route.modeled_subset, actionRoute(0x54, &.{ 1, 31 }).?);
    try std.testing.expectEqual(Route.consume_only, actionRoute(0x54, &.{ 1, 34 }).?);
    try std.testing.expectEqual(Route.unsupported_mode, predicateRoute(0x18, &.{ 1, 6 }).?);
}

test "portable read-count drift is diagnostic, not a native width or a new runtime handler" {
    const eq = std.testing.expectEqual;
    try eq(Route.runtime_width_mismatch, actionRoute(0x59, &.{ 9, 0 }).?);
    try eq(@as(?Route, null), actionRoute(0x59, &.{ 9, 2, 7 }));
    try std.testing.expectEqual(Status.partial, action(0x48).status.?);
    try eq(Route.unsupported_mode, actionRoute(0x48, &.{ 2, 9 }).?);
    try eq(Route.unsupported_mode, actionRoute(0x48, &.{ 0, 9, 7 }).?);
    try eq(Route.hosted_subset, actionRoute(0x48, &.{ 0, 9 }).?);
    try eq(Route.hosted_subset, actionRoute(0x48, &.{ 1, 9, 6 }).?);
    try eq(Route.hosted_subset, actionRoute(0x48, &.{ 1, 9, 2 }).?);
    try eq(Route.hosted_subset, actionRoute(0x48, &.{ 1, 9, 5 }).?);
    try eq(Route.held_request, actionRoute(0x48, &.{ 1, 9, 7 }).?);
    try eq(Route.held_request, actionRoute(0x48, &.{ 0, 2 }).?);
    try eq(Route.held_request, actionRoute(0x48, &.{ 1, 255, 0 }).?);
    try eq(Route.modeled_subset, actionRoute(0x70, &.{ 2, 4, 5 }).?);
    try eq(Route.modeled_subset, actionRoute(0x86, &.{ 1, 0 }).?);
    try eq(Route.unsupported_mode, actionRoute(0x86, &[_]u8{ 8, 0, 0, 0, 0, 0, 0, 0, 0 }).?);
    try eq(Route.runtime_width_mismatch, predicateRoute(0x27, &.{ 2, 0, 1 }).?);
    try eq(@as(?Route, null), predicateRoute(0x27, &.{ 0, 0, 1, 2 }));
    try eq(Status.unsupported, predicate(0x27).status.?);
}

test "actor route is a bounded operand family, not proof of a legal move or allocated fiber" {
    const t = std.testing;
    try t.expectEqual(Route.hosted_subset, actionRoute(5, &.{ 0, 4, 3, 3, 21, 0x1e }).?);
    try t.expectEqual(Route.unsupported_mode, actionRoute(5, &.{ 0, 6, 1, 0x1e }).?);
    try t.expectEqual(Route.hosted_subset, actionRoute(5, &.{ 8, 6, 1, 0x1e }).?);
    try t.expectEqual(Route.unsupported_mode, actionRoute(5, &.{ 0, 0x10, 1, 0x1e }).?);
    try t.expectEqual(Route.unsupported_mode, actionRoute(5, &.{ 0, 4, 9, 0x1e }).?);
    try t.expectEqual(Route.unsupported_mode, actionRoute(0x31, &.{35}).?);
}
