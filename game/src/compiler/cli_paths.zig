//! Candidate directory resolution, staging-path guards, and fresh directory creation for compiler CLIs.
const std = @import("std");

pub fn sameOrChild(path: []const u8, dir: []const u8) bool {
    return std.mem.eql(u8, path, dir) or
        (std.mem.startsWith(u8, path, dir) and path[dir.len] == std.fs.path.sep);
}

pub fn resolveCandidate(
    io: std.Io,
    allocator: std.mem.Allocator,
    requested: []const u8,
    protected_dirs: []const []const u8,
) ![]const u8 {
    const cwd = std.Io.Dir.cwd();
    const parent = try cwd.realPathFileAlloc(io, std.fs.path.dirname(requested) orelse ".", allocator);
    const leaf = std.fs.path.basename(requested);
    if (leaf.len == 0 or std.mem.eql(u8, leaf, ".") or std.mem.eql(u8, leaf, "..")) {
        return error.InvalidCandidatePath;
    }
    const path = try std.fs.path.join(allocator, &.{ parent, leaf });
    for (protected_dirs) |protected| {
        if (sameOrChild(path, protected)) return error.ProtectedCandidatePath;
        const resolved = cwd.realPathFileAlloc(io, protected, allocator) catch |err| switch (err) {
            error.FileNotFound => blk: {
                // Still prevent creating the protected directory itself if its parent exists.
                const ancestor = cwd.realPathFileAlloc(io, std.fs.path.dirname(protected) orelse ".", allocator) catch |parent_err| switch (parent_err) {
                    error.FileNotFound => continue,
                    else => return parent_err,
                };
                break :blk try std.fs.path.join(allocator, &.{ ancestor, std.fs.path.basename(protected) });
            },
            else => return err,
        };
        if (sameOrChild(path, resolved)) return error.ProtectedCandidatePath;
    }
    return path;
}

pub fn createCandidateDir(cwd: std.Io.Dir, io: std.Io, path: []const u8) !std.Io.Dir {
    // Never overwrite a previous candidate or a production directory.
    try cwd.createDir(io, path, .default_dir);
    return cwd.openDir(io, path, .{});
}

test "sameOrChild matches self and subdirectories without matching sibling prefixes" {
    try std.testing.expect(sameOrChild("/work/accepted", "/work/accepted"));
    try std.testing.expect(sameOrChild("/work/accepted/file.zon", "/work/accepted"));
    try std.testing.expect(!sameOrChild("/work/accepted_v2", "/work/accepted"));
    try std.testing.expect(!sameOrChild("/work/other", "/work/accepted"));
}
