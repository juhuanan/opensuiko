const std = @import("std");
const journey = @import("journey");
const canonical_field_input = @import("../canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const scenarioBitSet = canonical_field_input.scenarioBitSet;

pub const ReplayCheckpoint = enum(usize) {
    toran,
    final_partial,
    final_full,

    /// Keep manual reruns for the default campaign at their historical path.
    /// Concurrent regional replays each write the saves for their selected package.
    pub fn directory(allocator: std.mem.Allocator) ![]u8 {
        const root = "../kit/work/scratch/campaign-replay";
        const package = std.testing.environ.getAlloc(allocator, "SUIKODEN_TEST_CANONICAL_PACKAGE") catch |err| switch (err) {
            error.EnvironmentVariableMissing => return allocator.dupe(u8, root),
            else => return err,
        };
        defer allocator.free(package);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(package, &digest, .{});
        return std.fmt.allocPrint(allocator, "{s}/{s}", .{ root, std.fmt.bytesToHex(digest[0..12].*, .lower) });
    }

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
        const path = try directory(std.testing.allocator);
        defer std.testing.allocator.free(path);
        const dir = try std.Io.Dir.cwd().createDirPathOpen(std.testing.io, path, .{});
        defer dir.close(std.testing.io);
        try point.write(dir, state);
    }

    pub fn read(point: ReplayCheckpoint, dir: std.Io.Dir, state: *journey.State) !void {
        try std.testing.expectEqual(journey.RestoreSource.primary, try journey.restoreSlotWithSource(std.testing.io, std.testing.allocator, dir, state, @backingInt(point)));
        try point.validate(state);
    }
};
