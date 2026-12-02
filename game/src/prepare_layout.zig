//! Restore the relative paths used by the historical extraction tools.
const std = @import("std");
const Dir = std.Io.Dir;
const Alias = struct { link: []const u8, target: []const u8 };

fn ensureDir(io: std.Io, root: Dir, path: []const u8) !void {
    if (root.statFile(io, path, .{})) |stat| {
        if (stat.kind != .directory) return error.NotDir;
        return;
    } else |err| if (err != error.FileNotFound) return err;
    if (std.fs.path.dirname(path)) |parent| try ensureDir(io, root, parent);
    root.createDir(io, path, .default_dir) catch |err| switch (err) {
        error.PathAlreadyExists => if ((try root.statFile(io, path, .{})).kind != .directory) return error.NotDir,
        else => return err,
    };
}

fn link(io: std.Io, allocator: std.mem.Allocator, root: Dir, alias: Alias) !void {
    const target = try root.realPathFileAlloc(io, alias.target, allocator);
    defer allocator.free(target);
    const current = root.statFile(io, alias.link, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    if (current) |stat| {
        if (stat.kind != .sym_link) return;
        const existing = root.realPathFileAlloc(io, alias.link, allocator) catch |err| switch (err) {
            error.FileNotFound => return error.ConflictingLegacyLink,
            else => return err,
        };
        defer allocator.free(existing);
        if (!std.mem.eql(u8, existing, target)) return error.ConflictingLegacyLink;
        return;
    }
    const parent = std.fs.path.dirname(alias.link) orelse ".";
    try ensureDir(io, root, parent);
    const physical_parent = try root.realPathFileAlloc(io, parent, allocator);
    defer allocator.free(physical_parent);
    const relative = try std.fs.path.relativeAlloc(allocator, physical_parent, null, physical_parent, target);
    defer allocator.free(relative);
    const kind = (try root.statFile(io, alias.target, .{})).kind;
    root.symLink(io, if (relative.len == 0) "." else relative, alias.link, .{ .is_directory = kind == .directory }) catch |err| switch (err) {
        error.PathAlreadyExists => return link(io, allocator, root, alias),
        else => return err,
    };
}

fn prepare(io: std.Io, arena: std.mem.Allocator, root: Dir) !void {
    for ([_][]const u8{ "kit/work/cache/extracted", "kit/work/build", "kit/work/accepted", "kit/work/scratch" }) |path| try ensureDir(io, root, path);
    const aliases = [_]Alias{
        .{ .link = "kit/extracted", .target = "kit/work/cache/extracted" },
        .{ .link = "kit/work/assets_zig", .target = "kit/work/accepted" },
    };
    for (aliases) |alias| link(io, arena, root, alias) catch |err| {
        std.log.err("cannot prepare {s} -> {s}: {s}", .{ alias.link, alias.target, @errorName(err) });
        return err;
    };
    const optional_aliases = [_]Alias{
        .{ .link = "goals", .target = "archive/goals" },
    };
    for (optional_aliases) |alias| {
        if (root.statFile(io, alias.target, .{})) |_| {
            link(io, arena, root, alias) catch |err| {
                std.log.err("cannot prepare {s} -> {s}: {s}", .{ alias.link, alias.target, @errorName(err) });
                return err;
            };
        } else |err| if (err != error.FileNotFound) {
            return err;
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.ExpectedProjectRoot;
    const root = try Dir.cwd().openDir(init.io, args[1], .{});
    defer root.close(init.io);
    try prepare(init.io, arena, root);
}

test "relative aliases through a redirected parent preserve local files and reject conflicts" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const gpa = std.testing.allocator;
    try tmp.dir.createDirPath(io, "moved/deep");
    try tmp.dir.symLink(io, "moved/deep", "alias", .{ .is_directory = true });
    try tmp.dir.writeFile(io, .{ .sub_path = "source", .data = "source" });
    const row: Alias = .{ .link = "alias/link", .target = "source" };
    try link(io, gpa, tmp.dir, row);
    try link(io, gpa, tmp.dir, row);
    var buf: [64]u8 = undefined;
    const len = try tmp.dir.readLink(io, row.link, &buf);
    try std.testing.expectEqualStrings("../../source", buf[0..len]);
    try std.testing.expectError(error.ConflictingLegacyLink, link(io, gpa, tmp.dir, .{ .link = row.link, .target = "alias" }));
    try std.testing.expectError(error.FileNotFound, link(io, gpa, tmp.dir, .{ .link = row.link, .target = "missing" }));
    try link(io, gpa, tmp.dir, .{ .link = "source", .target = "alias" });
    try std.testing.expectEqual(.file, (try tmp.dir.statFile(io, "source", .{ .follow_symlinks = false })).kind);
}
