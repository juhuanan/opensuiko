//! Runtime loader for disc-compiled canonical ZON package files used by tests.
//! Resolves `kit/work/build/canonical/<subpath>` (whether cwd is repo root or `game/`)
//! and caches raw bytes in `std.heap.page_allocator` for the test process lifetime.
const std = @import("std");

const Entry = struct {
    subpath: []const u8,
    bytes: []const u8,
};

var cache: std.ArrayListUnmanaged(Entry) = .empty;

/// Read a file from the compiled canonical ZON package (`kit/work/build/canonical/`).
/// Returned slice is cached for the lifetime of the test process and must not be freed.
pub fn read(subpath: []const u8) ![]const u8 {
    for (cache.items) |entry| {
        if (std.mem.eql(u8, entry.subpath, subpath)) return entry.bytes;
    }

    const alloc = std.heap.page_allocator;
    const io = std.testing.io;
    const candidates = [_][]const u8{
        try std.fmt.allocPrint(alloc, "kit/work/build/canonical/{s}", .{subpath}),
        try std.fmt.allocPrint(alloc, "../kit/work/build/canonical/{s}", .{subpath}),
    };
    defer for (candidates) |p| alloc.free(p);

    for (candidates) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, alloc, .limited(64 * 1024 * 1024)) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        const owned_key = try alloc.dupe(u8, subpath);
        try cache.append(alloc, .{ .subpath = owned_key, .bytes = bytes });
        return bytes;
    }

    std.debug.print(
        "Missing canonical package file '{s}'. Run 'make canonical-assets' with your PS1 disc first.\n",
        .{subpath},
    );
    return error.CanonicalPackageNotBuilt;
}
