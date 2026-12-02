//! Candidate directory resolution, staging-path guards, and shared file writers for compiler CLIs.
const std = @import("std");
const zon_fmt = @import("zon_fmt.zig");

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

pub const FileSpec = struct { []const u8, []const u8 };

pub fn writeFiles(io: std.Io, dir: std.Io.Dir, files: []const FileSpec) !void {
    for (files) |entry| try dir.writeFile(io, .{ .sub_path = entry[0], .data = entry[1] });
}

/// Serialize `value` to ZON and write `sub_path` exclusively inside `root`.
pub fn writeZon(io: std.Io, allocator: std.mem.Allocator, root: std.Io.Dir, sub_path: []const u8, value: anytype) !void {
    const raw = try zon_fmt.stringifyAlloc(allocator, value);
    defer allocator.free(raw);
    const file = try root.createFile(io, sub_path, .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, raw);
}

pub const WriteResult = enum { reused, wrote };

/// Atomically write `payload` to `path` unless the existing file already matches byte-for-byte.
pub fn writeFileIfChanged(io: std.Io, path: []const u8, payload: []const u8) !WriteResult {
    return writeFileIfChangedDir(std.Io.Dir.cwd(), io, path, payload);
}

pub fn writeFileIfChangedDir(dir: std.Io.Dir, io: std.Io, path: []const u8, payload: []const u8) !WriteResult {
    const existing = dir.openFile(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    if (existing) |file| {
        defer file.close(io);
        if (try file.length(io) == payload.len) {
            var buffer: [128 * 1024]u8 = undefined;
            var pos: usize = 0;
            while (pos < payload.len) {
                const chunk = buffer[0..@min(buffer.len, payload.len - pos)];
                if (try file.readPositionalAll(io, chunk, pos) != chunk.len or !std.mem.eql(u8, chunk, payload[pos..][0..chunk.len])) break;
                pos += chunk.len;
            } else return .reused;
        }
    }
    var atomic = try dir.createFileAtomic(io, path, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, payload);
    try atomic.replace(io);
    return .wrote;
}

test "sameOrChild matches self and subdirectories without matching sibling prefixes" {
    try std.testing.expect(sameOrChild("/work/accepted", "/work/accepted"));
    try std.testing.expect(sameOrChild("/work/accepted/file.zon", "/work/accepted"));
    try std.testing.expect(!sameOrChild("/work/accepted_v2", "/work/accepted"));
    try std.testing.expect(!sameOrChild("/work/other", "/work/accepted"));
}

test "writeFileIfChangedDir reuses identical payloads and updates changed ones" {
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try std.testing.expectEqual(WriteResult.wrote, try writeFileIfChangedDir(temp.dir, io, "sample.zon", ".{ .ok = true }\n"));
    try std.testing.expectEqual(WriteResult.reused, try writeFileIfChangedDir(temp.dir, io, "sample.zon", ".{ .ok = true }\n"));
    try std.testing.expectEqual(WriteResult.wrote, try writeFileIfChangedDir(temp.dir, io, "sample.zon", ".{ .ok = false }\n"));
}
