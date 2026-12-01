const std = @import("std");
const journey = @import("journey");
const canonical_field_input = @import("../canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const scenarioBitSet = canonical_field_input.scenarioBitSet;

pub const ReplayCheckpoint = enum(usize) {
    toran,
    final_partial,
    final_full,

    pub const directory = "../kit/work/scratch/campaign-replay";

    fn validate(point: ReplayCheckpoint, state: *journey.State) !void {
        try std.testing.expectEqualStrings(if (point == .toran) "vb5a1_room_0" else "vb5c4_room_0", currentRoomName(state));
        if (point == .toran) {
            try std.testing.expect(!scenarioBitSet(state, 19, 16));
        } else {
            try std.testing.expect(!scenarioBitSet(state, 32, 64));
            try std.testing.expectEqual(point == .final_full, state.field_state.progress.story.scenario.?.recruitCount() == 107);
        }
    }

    pub fn write(point: ReplayCheckpoint, dir: std.Io.Dir, state: *journey.State) !void {
        try point.validate(state);
        try journey.saveSlot(std.testing.io, std.testing.allocator, dir, state.*, @backingInt(point), state.save_name);
    }

    pub fn capture(point: ReplayCheckpoint, state: *journey.State) !void {
        const dir = try std.Io.Dir.cwd().createDirPathOpen(std.testing.io, directory, .{});
        defer dir.close(std.testing.io);
        try point.write(dir, state);
    }

    pub fn read(point: ReplayCheckpoint, dir: std.Io.Dir, state: *journey.State) !void {
        try std.testing.expectEqual(journey.RestoreSource.primary, try journey.restoreSlotWithSource(std.testing.io, std.testing.allocator, dir, state, @backingInt(point)));
        try point.validate(state);
    }
};
