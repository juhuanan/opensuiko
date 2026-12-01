//! Preserve the original evidence digest when a typed ZON projection replaces a source file.
const std = @import("std");
const zon = @import("zon_fmt.zig");
const identity = @import("identity.zig");

fn isZon(bytes: []const u8) bool {
    return std.mem.startsWith(u8, std.mem.trimStart(u8, bytes, " \r\t\n"), ".");
}

pub fn read(comptime T: type, arena: std.mem.Allocator, bytes: []const u8) !T {
    if (isZon(bytes)) return zon.parseFromSliceLeaky(T, arena, bytes, .{ .ignore_unknown_fields = true });
    // Explicit legacy input overrides can still import the original evidence.
    return std.json.parseFromSliceLeaky(T, arena, bytes, .{ .ignore_unknown_fields = true });
}

pub const Witness = struct {
    zon_sha256: [64]u8,
    historical_sha256: [64]u8,

    /// Only the verified transcription inherits the original source identity.
    pub fn sourceDigest(self: Witness, bytes: []const u8) [64]u8 {
        const actual = identity.sha256Hex(bytes);
        return if (std.mem.eql(u8, &actual, &self.zon_sha256)) self.historical_sha256 else actual;
    }
};
