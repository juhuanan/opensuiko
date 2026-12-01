//! Lower a decoded overlay query and its immediately following 2F switch.
const std = @import("std");
const region = @import("region.zig");
const Builder = @import("field_command_builder.zig").Builder;
const HorizontalSide = @import("event_runtime").HorizontalSide;

pub const Branch = struct { command: Builder, destinations: []const usize };

pub const Permissions = struct {
    funds: bool = false,
    story: bool = false,
    party_count: bool = false,

    pub fn allows(self: Permissions, query: region.BinaryQuery) bool {
        return switch (query) {
            .currency => self.funds,
            .story_mask => self.story,
            .none => false,
        };
    }
};

fn binaryBranch(allocator: std.mem.Allocator, command: Builder, branch: region.FieldInstruction) !Branch {
    // Source result 1 falls through. Binary IR targets are [false, true].
    return .{ .command = command, .destinations = try allocator.dupe(usize, &.{ branch.successors[1], branch.successors[0] }) };
}

pub fn lower(allocator: std.mem.Allocator, graph: region.FieldGraph, i: usize, permissions: Permissions) !?Branch {
    if (i == 0 or i >= graph.instructions.len) return null;
    const branch = graph.instructions[i];
    if (branch.binary_query != .none) {
        if (!permissions.allows(branch.binary_query)) return null;
        const command: Builder = switch (branch.binary_query) {
            .currency => |hundreds| .from(.{ .kind = .branch_funds, .amount = @as(u32, hundreds) * 100 }),
            .story_mask => |flag| .from(.{ .kind = .branch_story_mask, .flag = try @import("field_predicates.zig").storyFlagTyped(allocator, flag.index, flag.mask) }),
            .none => unreachable,
        };
        return try binaryBranch(allocator, command, branch);
    }
    const query = graph.instructions[i - 1];
    if (query.end != branch.row.pc or branch.row.op != 0x2F) return null;
    const args = query.row.operands;
    const cmd: Builder = switch (query.callback orelse return null) {
        .party_count => if (permissions.party_count) switch (args[1]) {
            2 => .from(.{ .kind = .branch_party_size }),
            5 => .from(.{ .kind = .branch_party_full }),
            else => return error.UnsupportedScript,
        } else return null,
        .party_full => .from(.{ .kind = .branch_party_full }),
        .party_member => .from(.{ .kind = .branch_party, .index = args[1] }),
        .recruit_dead => .from(.{ .kind = .branch_recruit_dead, .index = args[1] }),
        .actor_side => .from(.{ .kind = .branch_actor_side, .side = @as(HorizontalSide, switch (args[2]) {
            2 => .left,
            3 => .right,
            else => return error.UnsupportedScript,
        }) }),
        else => return null,
    };
    if (cmd.value.index) |index| if (index >= 108) return error.UnsupportedScript;
    const arms: usize = if (cmd.value.kind == .branch_party_size) 4 else 2;
    if (!branch.hasSwitchArms(arms)) return error.UnsupportedScript;
    if (arms == 4) return .{ .command = cmd, .destinations = branch.successors };
    return try binaryBranch(allocator, cmd, branch);
}
