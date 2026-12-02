//! Load pinned audio vectors exclusively from native compiler tests.
const std = @import("std");
const zon = @import("zon_fmt.zig");

pub fn read(comptime T: type, comptime filename: []const u8) !zon.Parsed(T) {
    const allocator = std.testing.allocator;
    const bytes = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        "tests/fixtures/compiler_audio/" ++ filename,
        allocator,
        .limited(16 * 1024),
    );
    defer allocator.free(bytes);
    return zon.parseFromSlice(T, allocator, bytes, .{});
}
