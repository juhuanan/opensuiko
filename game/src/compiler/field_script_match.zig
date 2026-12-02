//! Source event graph queries used by room and scene qualification.
const std = @import("std");
const region = @import("region.zig");

pub const Opcode = enum(u8) {
    transfer = 0x03,
    dialogue_box = 0x04,
    actor_parameter = 0x07,
    actor_track = 0x08,
    set_story = 0x09,
    select_scenery = 0x0F,
    hero_alignment = 0x10,
    speaker = 0x12,
    dialogue_page = 0x1C,
    party_join = 0x1F,
    party_leave = 0x20,
    camera = 0x26,
    clear_story = 0x29,
    begin_setup = 0x30,
    end_setup = 0x31,
    actor_track_batch = 0x32,
    actor_placement = 0x34,
    actor_release = 0x3A,
    cast = 0x3B,
    overlay_callback = 0x3D,
    append_scenery = 0x3E,
    scenery_edit = 0x40,
    main_request = 0x41,
    scene_mode = 0x42,
    recruit = 0x45,
    battle = 0x47,
    inventory_edit = 0x4A,
    item_award = 0x4B,
    actor_motion = 0x4D,
    service_request = 0x50,
};

pub const Cue = struct {
    op: Opcode,
    operands: []const u8,
};

pub const Shape = struct {
    choices: usize = 0,
    transfers: usize = 0,
    ends: usize = 1,

    pub fn inspect(graph: region.FieldGraph) Shape {
        var shape: Shape = .{ .ends = 0 };
        for (graph.instructions) |instruction| {
            if (instruction.successors.len > 1) shape.choices += 1;
            switch (instruction.row.op) {
                3 => shape.transfers += 1,
                0xFD => shape.ends += 1,
                else => {},
            }
        }
        return shape;
    }
};

pub const Rule = struct {
    opening: []const u8,
    shape: Shape = .{},
    cues: []const Cue,

    pub fn matches(self: Rule, data: []const u8, start: ?usize) bool {
        const pc = start orelse return false;
        if (pc >= data.len or !std.mem.startsWith(u8, data[pc..], self.opening)) return false;
        var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer scratch.deinit();
        const graph = region.fieldGraph(scratch.allocator(), data, pc, 512) catch return false;
        return self.matchesGraph(data, graph);
    }

    pub fn matchesGraph(self: Rule, data: []const u8, graph: region.FieldGraph) bool {
        if (graph.instructions.len == 0) return false;
        const start = graph.instructions[0].row.pc;
        return start < data.len and std.mem.startsWith(u8, data[start..], self.opening) and
            std.meta.eql(Shape.inspect(graph), self.shape) and containsInOrder(graph, self.cues);
    }
};

pub fn containsInOrder(graph: region.FieldGraph, cues: []const Cue) bool {
    var matched: usize = 0;
    for (graph.instructions) |instruction| {
        if (matched == cues.len) break;
        const cue = cues[matched];
        if (instruction.row.op == @backingInt(cue.op) and std.mem.eql(u8, instruction.row.operands, cue.operands))
            matched += 1;
    }
    return matched == cues.len;
}

test "script cues match decoded instructions in source order" {
    const a = std.testing.allocator;
    // The first story mask is itself a transfer opcode byte.
    const data = [_]u8{ 9, 4, 3, 0x12, 0, 6, 0x29, 4, 3, 0xFD };
    const graph = try region.fieldGraph(a, &data, 0, data.len);
    defer graph.deinit(a);
    const set: Cue = .{ .op = .set_story, .operands = &.{ 4, 3 } };
    const clear: Cue = .{ .op = .clear_story, .operands = &.{ 4, 3 } };
    try std.testing.expect(containsInOrder(graph, &.{ set, clear }));
    try std.testing.expect(!containsInOrder(graph, &.{ clear, set }));
    try std.testing.expectEqual(Shape{}, Shape.inspect(graph));
}

test "script rules require the expected transfer and branch structure" {
    const rule: Rule = .{
        .opening = &.{ 0x15, 2, 5 },
        .shape = .{ .choices = 1, .transfers = 1 },
        .cues = &.{.{ .op = .transfer, .operands = &.{ 1, 24, 76 } }},
    };
    const source = [_]u8{ 0x15, 2, 5, 3, 1, 24, 76, 0xFD };
    try std.testing.expect(rule.matches(&source, 0));
    try std.testing.expect(!rule.matches(source[0..7], 0));
    var edited = source;
    edited[5] = 25;
    try std.testing.expect(!rule.matches(&edited, 0));
}
