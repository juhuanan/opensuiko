//! Pair field message instructions across two editions of an actor's event script.
const std = @import("std");
const region = @import("region.zig");
const Allocator = std.mem.Allocator;

pub const Line = struct { english: region.EventRow, japanese: region.EventRow };
pub const Positions = struct { en: usize, ja: usize };

/// Follow the same branch arm on both discs. A divergent operation ends that
/// path only. Relative jumps may move when the localized script changes size.
fn pairedLines(a: Allocator, en: []const u8, ja: []const u8, initial: Positions) ![]Line {
    var pending: std.ArrayList(Positions) = .empty;
    try pending.append(a, initial);
    var seen: std.AutoHashMapUnmanaged(Positions, void) = .empty;
    var lines: std.ArrayList(Line) = .empty;
    var es: std.ArrayList(usize) = .empty;
    var js: std.ArrayList(usize) = .empty;
    var cursor: usize = 0;
    while (cursor < pending.items.len and seen.count() < 4096) : (cursor += 1) {
        const pc = pending.items[cursor];
        if ((try seen.getOrPut(a, pc)).found_existing) continue;
        es.clearRetainingCapacity();
        js.clearRetainingCapacity();
        const left = region.traceFieldRow(a, en, pc.en, &es) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => continue,
        };
        const right = region.traceFieldRow(a, ja, pc.ja, &js) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => continue,
        };
        if (left.op != right.op or es.items.len != js.items.len) continue;
        switch (left.op) {
            4, 0x1c => {
                if (left.operands[0] != right.operands[0]) continue;
                try lines.append(a, .{ .english = left, .japanese = right });
            },
            0x14, 0x23, 0x15 => {}, // branch offsets; the ordered successors carry their meaning
            else => if (!std.mem.eql(u8, left.operands, right.operands)) continue,
        }
        for (es.items, js.items) |x, y| try pending.append(a, .{ .en = x, .ja = y });
    }
    return lines.toOwnedSlice(a);
}

/// The editions also vary in movement and timing. Keep the binding when the
/// actor's entire ordered sequence of speakers and message references agrees.
fn matchingMessageSequence(a: Allocator, en: []const u8, ja: []const u8, at: Positions) ![]const Line {
    const scripts = [2][]const u8{ en, ja };
    var messages: [2]std.ArrayList(region.EventRow) = @splat(.empty);
    for (scripts, [2]usize{ at.en, at.ja }, &messages) |data, start, *list| {
        const graph = region.fieldGraph(a, data, start, 4096) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => return &.{},
        };
        for (graph.instructions) |ins| switch (ins.row.op) {
            4, 0x1c, 0x12 => try list.append(a, ins.row),
            else => {},
        };
    }
    if (messages[0].items.len != messages[1].items.len) return &.{};
    var result: std.ArrayList(Line) = .empty;
    for (messages[0].items, messages[1].items) |left, right| {
        if (left.op != right.op or !std.mem.eql(u8, left.operands, right.operands)) return &.{};
        if (left.op != 0x12) try result.append(a, .{ .english = left, .japanese = right });
    }
    return result.toOwnedSlice(a);
}

pub fn match(a: Allocator, en: []const u8, ja: []const u8, start: Positions) ![]const Line {
    const sequence = try matchingMessageSequence(a, en, ja, start);
    if (sequence.len != 0) return sequence;
    return pairedLines(a, en, ja, start);
}
