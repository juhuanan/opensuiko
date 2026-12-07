//! Wire schema for the native candidate package and its resource digest index.
const std = @import("std");

pub const filename = "manifest.zon";
// The complete private package already indexes thousands of files.
pub const max_bytes = 2 * 1024 * 1024;

pub const File = struct {
    path: []const u8,
    sha256: [64]u8,
};

pub const Document = struct {
    pub const version = "suikoden-journey-manifest/2";

    schema: []const u8,
    status: []const u8,
    files: []const File,
};

pub fn hashFile(dir: std.Io.Dir, io: std.Io, path: []const u8) ![64]u8 {
    const file = try dir.openFile(io, path, .{ .follow_symlinks = false, .allow_directory = false });
    defer file.close(io);
    var buffer: [8192]u8 = undefined;
    var reader = file.reader(io, &buffer);
    var chunk: [64 * 1024]u8 = undefined;
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    while (true) {
        const n = try reader.interface.readSliceShort(&chunk);
        sha.update(chunk[0..n]);
        if (n < chunk.len) break;
    }
    return std.fmt.bytesToHex(sha.finalResult(), .lower);
}
