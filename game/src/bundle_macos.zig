//! Assemble and verify a private canonical macOS candidate without Python.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const Io = std.Io;
const Digest = [64]u8;
const Hashes = std.StringArrayHashMapUnmanaged(Digest);
const version = "suikoden-journey-manifest/1";

const plist =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    \\<plist version="1.0"><dict>
    \\<key>CFBundleExecutable</key><string>Suikoden</string>
    \\<key>CFBundleIdentifier</key><string>local.suikoden.zig.prototype</string>
    \\<key>CFBundleName</key><string>Suikoden</string>
    \\<key>CFBundlePackageType</key><string>APPL</string>
    \\<key>CFBundleShortVersionString</key><string>0.1.0</string>
    \\<key>CFBundleVersion</key><string>1</string>
    \\<key>NSHighResolutionCapable</key><true/>
    \\<key>LSMinimumSystemVersion</key><string>13.0</string>
    \\</dict></plist>
;

const notice =
    \\Private behavior-based Suikoden prototype. Candidate content only.
    \\Original game content is Konami's and comes from the owner's private disc.
    \\Do not redistribute this package. Extraction provenance is in the content.
    \\The pinned raylib and raylib-zig source archives retain their notices.
    \\
;

fn join(a: Allocator, parts: []const []const u8) ![]const u8 {
    return std.fs.path.join(a, parts);
}

fn hash(dir: Dir, io: Io, path: []const u8) !Digest {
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

fn less(_: void, a: []const u8, b: []const u8) bool {
    return std.mem.order(u8, a, b) == .lt;
}

fn files(a: Allocator, io: Io, dir: Dir) ![][]const u8 {
    var walker = try dir.walk(a);
    defer walker.deinit();
    var paths: std.ArrayList([]const u8) = .empty;
    while (try walker.next(io)) |entry| switch (entry.kind) {
        .directory => {},
        .file => try paths.append(a, try a.dupe(u8, entry.path)),
        else => return error.CandidateMustContainOnlyRegularFiles,
    };
    std.mem.sort([]const u8, paths.items, {}, less);
    return paths.toOwnedSlice(a);
}

fn hashes(a: Allocator, io: Io, dir: Dir, paths: []const []const u8) !Hashes {
    var result: Hashes = .{};
    for (paths) |path| try result.put(a, path, try hash(dir, io, path));
    return result;
}

fn json(a: Allocator, io: Io, dir: Dir, path: []const u8, value: anytype) !void {
    try dir.writeFile(io, .{ .sub_path = path, .data = try std.json.Stringify.valueAlloc(a, value, .{ .whitespace = .indent_2 }) });
}

const Manifest = struct {
    files: Hashes,

    pub fn jsonStringify(self: Manifest, writer: anytype) !void {
        try writer.beginObject();
        try writer.objectField("schema");
        try writer.write(version);
        try writer.objectField("status");
        try writer.write("candidate");
        try writer.objectField("files");
        try writer.write(FileDigests{ .files = self.files });
        try writer.endObject();
    }
};

const FileDigests = struct {
    files: Hashes,

    pub fn jsonStringify(self: FileDigests, writer: anytype) !void {
        try writer.beginObject();
        for (self.files.keys(), self.files.values()) |path, *digest| {
            try writer.objectField(path);
            try writer.write(digest);
        }
        try writer.endObject();
    }
};

fn run(init: std.process.Init, cwd: Dir, args: []const []const u8, expected: ?[]const u8, log: *std.ArrayList(u8)) !void {
    const a = init.arena.allocator();
    const result = try std.process.run(a, init.io, .{
        .argv = args,
        .cwd = .{ .dir = cwd },
        .environ_map = init.environ_map,
        .stdout_limit = .limited(1024 * 1024),
        .stderr_limit = .limited(1024 * 1024),
    });
    try log.appendSlice(a, result.stdout);
    try log.appendSlice(a, result.stderr);
    if (result.term != .exited or result.term.exited != 0 or
        (expected != null and std.mem.indexOf(u8, result.stderr, expected.?) == null and
            std.mem.indexOf(u8, result.stdout, expected.?) == null))
    {
        std.log.err("{s} failed: {s}", .{ args[0], result.stderr });
        return error.CandidateVerificationFailed;
    }
}

fn expectUnchanged(before: Hashes, after: Hashes) !void {
    if (before.count() != after.count()) return error.PersistenceCheckChangedFiles;
    for (before.keys(), before.values()) |path, digest| {
        const later = after.get(path) orelse return error.PersistenceCheckChangedFiles;
        if (!std.mem.eql(u8, &digest, &later)) return error.PersistenceCheckChangedFiles;
    }
}

fn checkPersistence(init: std.process.Init, stage: Dir, stage_path: []const u8, outside: Dir, executable: []const u8, payload: []const u8, log: *std.ArrayList(u8)) !void {
    const a = init.arena.allocator();
    try stage.createDir(init.io, "persistence", .default_dir);
    const user_path = try join(a, &.{ stage_path, "persistence" });
    try init.environ_map.put("SUIKODEN_USER_DATA", user_path);
    try run(init, outside, &.{ executable, "--check-content", payload }, "is a loadable content package", log);
    try run(init, outside, &.{ executable, "--check-persistence", "write", payload }, "OK: isolated persistence write across all three save slots", log);
    var saves = try stage.openDir(init.io, "persistence", .{ .iterate = true });
    defer saves.close(init.io);
    const paths = try files(a, init.io, saves);
    const before = try hashes(a, init.io, saves, paths);
    var slots: usize = 0;
    for (paths) |path| {
        if (!std.mem.endsWith(u8, path, ".json")) continue;
        const backup = try std.fmt.allocPrint(a, "{s}.bak", .{path});
        if (!before.contains(backup)) return error.PersistenceCheckMissingBackup;
        slots += 1;
    }
    if (slots != 3) return error.PersistenceCheckMissingSlot;
    try run(init, outside, &.{ executable, "--check-persistence", "load", payload }, "OK: isolated persistence load across all three save slots", log);
    try expectUnchanged(before, try hashes(a, init.io, saves, try files(a, init.io, saves)));
    for (paths) |path| {
        if (std.mem.endsWith(u8, path, ".json")) try saves.writeFile(init.io, .{ .sub_path = path, .data = "incomplete save\n" });
    }
    const damaged = try hashes(a, init.io, saves, paths);
    try run(init, outside, &.{ executable, "--check-persistence", "recover", payload }, "OK: isolated persistence recover across all three save slots", log);
    try expectUnchanged(damaged, try hashes(a, init.io, saves, try files(a, init.io, saves)));
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const cwd = Dir.cwd();
    const args = try init.minimal.args.toSlice(a);
    if (args.len != 4) return error.ExpectedContentAppAndExecutable;
    const name = std.fs.path.basename(args[2]);
    if (!std.mem.endsWith(u8, name, ".app")) return error.ExpectedAppPath;
    const parent_path = try cwd.realPathFileAlloc(io, std.fs.path.dirname(args[2]) orelse ".", a);
    const build = try cwd.realPathFileAlloc(io, "../kit/work/build", a);
    const scratch = try cwd.realPathFileAlloc(io, "../kit/work/scratch", a);
    if (!under(parent_path, build) and !under(parent_path, scratch)) return error.AppMustBeInCandidateDirectory;
    const content_path = try cwd.realPathFileAlloc(io, args[1], a);
    if (under(parent_path, content_path)) return error.AppMustBeOutsideContent;
    var parent = try cwd.openDir(io, parent_path, .{});
    defer parent.close(io);
    if (parent.access(io, name, .{})) |_| return error.PathAlreadyExists else |err| if (err != error.FileNotFound) return err;
    var nonce: [12]u8 = undefined;
    io.random(&nonce);
    const stage_name = try std.fmt.allocPrint(a, ".bundle-{s}", .{std.fmt.bytesToHex(nonce, .lower)});
    try parent.createDir(io, stage_name, .default_dir);
    defer parent.deleteTree(io, stage_name) catch {};
    var stage = try parent.openDir(io, stage_name, .{});
    defer stage.close(io);
    const stage_path = try join(a, &.{ parent_path, stage_name });
    const app_path = try join(a, &.{ stage_path, name });
    var app = try stage.createDirPathOpen(io, name, .{});
    defer app.close(io);
    var resources = try app.createDirPathOpen(io, "Contents/Resources", .{ .open_options = .{ .iterate = true } });
    defer resources.close(io);
    var payload = try resources.createDirPathOpen(io, "content", .{ .open_options = .{ .iterate = true } });
    defer payload.close(io);
    var source = try cwd.openDir(io, content_path, .{ .iterate = true });
    defer source.close(io);
    const paths = try files(a, io, source);
    var has_manifest = false;
    for (paths) |path| {
        try source.copyFile(path, payload, path, io, .{ .make_path = true });
        has_manifest = has_manifest or std.mem.eql(u8, path, "manifest.json");
    }
    if (!has_manifest) try json(a, io, payload, "manifest.json", Manifest{ .files = try hashes(a, io, payload, paths) });
    try cwd.copyFile(args[3], app, "Contents/MacOS/Suikoden", io, .{ .make_path = true });
    try app.writeFile(io, .{ .sub_path = "Contents/Info.plist", .data = plist });
    try resources.writeFile(io, .{ .sub_path = "NOTICE.txt", .data = notice });
    try copyNotices(init, resources);
    try json(a, io, resources, "bundle-manifest.json", .{
        .schema = "suikoden-local-app/1",
        .status = "candidate",
        .executable = "Contents/MacOS/Suikoden",
        .files = FileDigests{ .files = try hashes(a, io, resources, try files(a, io, resources)) },
    });
    var log: std.ArrayList(u8) = .empty;
    try run(init, stage, &.{ "codesign", "--force", "--sign", "-", "--timestamp=none", app_path }, null, &log);
    try run(init, stage, &.{ "codesign", "--verify", "--deep", "--strict", app_path }, null, &log);
    const executable = try join(a, &.{ app_path, "Contents/MacOS/Suikoden" });
    const payload_path = try join(a, &.{ app_path, "Contents/Resources/content" });
    var outside = try cwd.openDir(io, "../..", .{});
    defer outside.close(io);
    try checkPersistence(init, stage, stage_path, outside, executable, payload_path, &log);
    try stage.renamePreserve(name, parent, name, io);
    const stem = name[0 .. name.len - ".app".len];
    try parent.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}-content-check.log", .{stem}), .data = log.items });
    try json(a, io, parent, try std.fmt.allocPrint(a, "{s}-receipt.json", .{stem}), .{
        .schema = "suikoden-local-app-receipt/1",
        .status = "candidate",
        .signature = "ad-hoc; codesign --verify --deep --strict passed",
        .executable_sha256 = try hash(app, io, "Contents/MacOS/Suikoden"),
        .manifest_sha256 = try hash(resources, io, "bundle-manifest.json"),
        .outside_repository_content_check = true,
        .headless_content_check = true,
        .persistence_check = "passed for all three primary and backup slots in separate processes",
    });
}

fn under(path: []const u8, root: []const u8) bool {
    return std.mem.eql(u8, path, root) or
        (path.len > root.len and path[root.len] == '/' and std.mem.startsWith(u8, path, root));
}

fn copyNotices(init: std.process.Init, resources: Dir) !void {
    const a = init.arena.allocator();
    const cache = init.environ_map.get("ZIG_GLOBAL_CACHE_DIR") orelse return error.MissingZigCache;
    var packages = try Dir.cwd().openDir(init.io, try join(a, &.{ cache, "p" }), .{ .iterate = true });
    defer packages.close(init.io);
    var found: [2]?[]const u8 = @splat(null);
    var entries = packages.iterate();
    while (try entries.next(init.io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".tar.gz")) continue;
        for ([_][]const u8{ "raylib-6.0.0-", "raylib_zig-6.0.0-" }, &found) |prefix, *slot| {
            if (!std.mem.startsWith(u8, entry.name, prefix)) continue;
            if (slot.* != null) return error.AmbiguousBundledLicenseSource;
            slot.* = try a.dupe(u8, entry.name);
        }
    }
    for (found) |file| {
        const path = file orelse return error.MissingBundledLicenseSource;
        try packages.copyFile(path, resources, try join(a, &.{ "licenses", path }), init.io, .{ .make_path = true });
    }
}

test "candidate manifest writes a flat map of hexadecimal digests" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var entries: Hashes = .{};
    try entries.put(a, "field/room.png", @splat('a'));
    const encoded = try std.json.Stringify.valueAlloc(a, Manifest{ .files = entries }, .{});
    const parsed = try std.json.parseFromSliceLeaky(std.json.Value, a, encoded, .{});
    try std.testing.expectEqualStrings(version, parsed.object.get("schema").?.string);
    const expected: Digest = @splat('a');
    try std.testing.expectEqualStrings(&expected, parsed.object.get("files").?.object.get("field/room.png").?.string);
    try std.testing.expect(!under("/candidate-other", "/candidate"));
    try std.testing.expect(under("/candidate/app", "/candidate"));
}
