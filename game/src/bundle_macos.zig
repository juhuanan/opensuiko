//! Assemble and verify a private canonical macOS candidate without Python.
const std = @import("std");
const zon = @import("zon_load");
const manifest = @import("journey_manifest");
const Allocator = std.mem.Allocator;
const Dir = std.Io.Dir;
const Io = std.Io;
const Digest = [64]u8;
const BundleManifest = struct {
    schema: []const u8,
    status: []const u8,
    executable: []const u8,
    files: []const manifest.File,
};
const Receipt = struct {
    schema: []const u8,
    status: []const u8,
    signature: []const u8,
    executable_sha256: Digest,
    manifest_sha256: Digest,
    outside_repository_content_check: bool,
    headless_content_check: bool,
    persistence_check: []const u8,
};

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
    \\
    \\Bundled third-party library notices:
    \\- raylib 6.0.0: zlib/libpng License, Copyright (c) 2013-2026 Ramon Santamaria (@raysan5). See licenses/raylib-LICENSE.txt.
    \\- raylib-zig 6.0.0: zlib/libpng License, Copyright (c) 2020-2024 Nikolas Wipper. See licenses/raylib-zig-build.zig.zon.
    \\
    \\Bundled community shader attributions:
    \\- crt-lottes: Public Domain CRT Styled Scan-Line Shader by Timothy Lottes.
    \\- crt-hyllian: MIT License, Copyright (C) 2011-2021 Hyllian (sergiogdb@gmail.com) & DOSBox Staging / Tyrells; CRT mask_weights by hunterk (Public Domain).
    \\- crt-blurbusters: MIT License, Copyright (C) 2024 Mark Rejhon (@BlurBusters) & Timothy Lottes (@NOTimothyLottes).
    \\
;

fn join(a: Allocator, parts: []const []const u8) ![]const u8 {
    return std.fs.path.join(a, parts);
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

fn hashes(a: Allocator, io: Io, dir: Dir, paths: []const []const u8) ![]const manifest.File {
    const result = try a.alloc(manifest.File, paths.len);
    for (paths, result) |path, *entry| entry.* = .{ .path = path, .sha256 = try manifest.hashFile(dir, io, path) };
    return result;
}

fn writeZon(a: Allocator, io: Io, dir: Dir, path: []const u8, value: anytype) !void {
    const bytes = try zon.stringifyAlloc(a, value);
    if (@TypeOf(value) == manifest.Document and bytes.len > manifest.max_bytes) return error.NativeManifestTooLarge;
    try dir.writeFile(io, .{ .sub_path = path, .data = bytes });
}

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

fn expectUnchanged(before: []const manifest.File, after: []const manifest.File) !void {
    // Both digest lists inherit the same sorted traversal order from files().
    if (before.len != after.len) return error.PersistenceCheckChangedFiles;
    for (before, after) |earlier, later| {
        if (!std.mem.eql(u8, earlier.path, later.path) or !std.mem.eql(u8, &earlier.sha256, &later.sha256))
            return error.PersistenceCheckChangedFiles;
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
        if (!std.mem.endsWith(u8, path, ".zon")) continue;
        const backup = try std.fmt.allocPrint(a, "{s}.bak", .{path});
        for (paths) |candidate| {
            if (std.mem.eql(u8, candidate, backup)) break;
        } else return error.PersistenceCheckMissingBackup;
        slots += 1;
    }
    if (slots != 3) return error.PersistenceCheckMissingSlot;
    try run(init, outside, &.{ executable, "--check-persistence", "load", payload }, "OK: isolated persistence load across all three save slots", log);
    try expectUnchanged(before, try hashes(a, init.io, saves, try files(a, init.io, saves)));
    for (paths) |path| {
        if (std.mem.endsWith(u8, path, ".zon")) try saves.writeFile(init.io, .{ .sub_path = path, .data = "incomplete save\n" });
    }
    const damaged = try hashes(a, init.io, saves, paths);
    try run(init, outside, &.{ executable, "--check-persistence", "recover", payload }, "OK: isolated persistence recover across all three save slots", log);
    try expectUnchanged(damaged, try hashes(a, init.io, saves, try files(a, init.io, saves)));
}

const universal_plist =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    \\<plist version="1.0"><dict>
    \\<key>CFBundleExecutable</key><string>OpenSuiko</string>
    \\<key>CFBundleIdentifier</key><string>org.opensuiko.universal</string>
    \\<key>CFBundleName</key><string>OpenSuiko</string>
    \\<key>CFBundlePackageType</key><string>APPL</string>
    \\<key>CFBundleShortVersionString</key><string>0.2.0</string>
    \\<key>CFBundleVersion</key><string>2</string>
    \\<key>NSHighResolutionCapable</key><true/>
    \\<key>LSMinimumSystemVersion</key><string>13.0</string>
    \\</dict></plist>
    \\
;

fn bundleUniversal(init: std.process.Init, a: Allocator, io: Io, cwd: Dir, out_arg: []const u8, bin_dir_arg: []const u8, assets_dir_arg: []const u8) !void {
    const name = std.fs.path.basename(out_arg);
    if (!std.mem.endsWith(u8, name, ".app")) return error.ExpectedAppPath;
    const parent_path = try cwd.realPathFileAlloc(io, std.fs.path.dirname(out_arg) orelse ".", a);
    const build = try cwd.realPathFileAlloc(io, "../kit/work/build", a);
    const scratch = try cwd.realPathFileAlloc(io, "../kit/work/scratch", a);
    if (!under(parent_path, build) and !under(parent_path, scratch)) return error.AppMustBeInCandidateDirectory;
    var parent = try cwd.openDir(io, parent_path, .{});
    defer parent.close(io);
    if (parent.access(io, name, .{})) |_| return error.PathAlreadyExists else |err| if (err != error.FileNotFound) return err;

    var nonce: [12]u8 = undefined;
    io.random(&nonce);
    const stage_name = try std.fmt.allocPrint(a, ".universal-{s}", .{std.fmt.bytesToHex(nonce, .lower)});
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

    // Copy universal Asset Manager + Journey engine + all-platform ripper binaries
    const bin_dir = try cwd.realPathFileAlloc(io, bin_dir_arg, a);
    const bins = [_][2][]const u8{
        .{ "suikoden-manager", "Contents/MacOS/OpenSuiko" },
        .{ "suikoden-journey", "Contents/MacOS/suikoden-journey" },
        .{ "suikoden-install", "Contents/MacOS/suikoden-install" },
        .{ "suikoden-compiler", "Contents/MacOS/suikoden-compiler" },
        .{ "suikoden-party-package", "Contents/MacOS/suikoden-party-package" },
    };
    for (bins) |pair| {
        const src = try join(a, &.{ bin_dir, pair[0] });
        try cwd.copyFile(src, app, pair[1], io, .{ .make_path = true });
    }

    // Copy non-copyrighted tracked ZON policy/catalogue assets needed by standalone PS1 S1 ripping
    const assets_path = try cwd.realPathFileAlloc(io, assets_dir_arg, a);
    var assets_src = try cwd.openDir(io, assets_path, .{ .iterate = true });
    defer assets_src.close(io);
    var assets_dst = try resources.createDirPathOpen(io, "assets", .{ .open_options = .{ .iterate = true } });
    defer assets_dst.close(io);
    var asset_walker = try assets_src.walk(a);
    defer asset_walker.deinit();
    while (try asset_walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const is_zon = std.mem.endsWith(u8, entry.path, ".zon");
        const is_shader_asset = std.mem.startsWith(u8, entry.path, "shaders/") and
            (std.mem.endsWith(u8, entry.path, ".fs") or
                std.mem.endsWith(u8, entry.path, ".vs") or
                std.mem.endsWith(u8, entry.path, ".glsl") or
                std.mem.endsWith(u8, entry.path, ".png"));
        if (!is_zon and !is_shader_asset) continue;
        try assets_src.copyFile(entry.path, assets_dst, entry.path, io, .{ .make_path = true });
    }

    try app.writeFile(io, .{ .sub_path = "Contents/Info.plist", .data = universal_plist });
    try resources.writeFile(io, .{ .sub_path = "NOTICE.txt", .data = notice });
    try copyNotices(init, resources);

    var log: std.ArrayList(u8) = .empty;
    try run(init, stage, &.{ "codesign", "--force", "--deep", "--sign", "-", "--timestamp=none", app_path }, null, &log);
    try run(init, stage, &.{ "codesign", "--verify", "--deep", "--strict", app_path }, null, &log);
    try stage.renamePreserve(name, parent, name, io);
    const stem = name[0 .. name.len - ".app".len];
    try parent.writeFile(io, .{ .sub_path = try std.fmt.allocPrint(a, "{s}-universal-check.log", .{stem}), .data = log.items });
}

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const cwd = Dir.cwd();
    const args = try init.minimal.args.toSlice(a);
    if (args.len == 5 and std.mem.eql(u8, args[1], "--universal")) {
        return bundleUniversal(init, a, io, cwd, args[2], args[3], args[4]);
    }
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
        if (std.mem.endsWith(u8, path, ".json")) return error.JsonArtifactInNativeBundle;
        try source.copyFile(path, payload, path, io, .{ .make_path = true });
        has_manifest = has_manifest or std.mem.eql(u8, path, manifest.filename);
    }
    if (!has_manifest) try writeZon(a, io, payload, manifest.filename, manifest.Document{
        .schema = manifest.Document.version,
        .status = "candidate",
        .files = try hashes(a, io, payload, paths),
    });
    try cwd.copyFile(args[3], app, "Contents/MacOS/Suikoden", io, .{ .make_path = true });
    try app.writeFile(io, .{ .sub_path = "Contents/Info.plist", .data = plist });
    try resources.writeFile(io, .{ .sub_path = "NOTICE.txt", .data = notice });
    try copyNotices(init, resources);
    try writeZon(a, io, resources, "bundle-manifest.zon", BundleManifest{
        .schema = "suikoden-local-app/2",
        .status = "candidate",
        .executable = "Contents/MacOS/Suikoden",
        .files = try hashes(a, io, resources, try files(a, io, resources)),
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
    try writeZon(a, io, parent, try std.fmt.allocPrint(a, "{s}-receipt.zon", .{stem}), Receipt{
        .schema = "suikoden-local-app-receipt/2",
        .status = "candidate",
        .signature = "ad-hoc; codesign --verify --deep --strict passed",
        .executable_sha256 = try manifest.hashFile(app, io, "Contents/MacOS/Suikoden"),
        .manifest_sha256 = try manifest.hashFile(resources, io, "bundle-manifest.zon"),
        .outside_repository_content_check = true,
        .headless_content_check = true,
        .persistence_check = "passed for all three primary and backup slots in separate processes",
    });
}

fn under(path: []const u8, root: []const u8) bool {
    return std.mem.eql(u8, path, root) or
        (path.len > root.len and path[root.len] == '/' and std.mem.startsWith(u8, path, root));
}

fn copyNoticesFromDir(a: Allocator, io: Io, pkg_dir: Dir, resources: Dir) !bool {
    var raylib_dir: ?[]const u8 = null;
    var raylib_zig_dir: ?[]const u8 = null;
    var tarballs: [2]?[]const u8 = @splat(null);
    var entries = pkg_dir.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind == .directory) {
            if (std.mem.startsWith(u8, entry.name, "raylib-6.0.0-")) {
                if (raylib_dir != null) return error.AmbiguousBundledLicenseSource;
                raylib_dir = try a.dupe(u8, entry.name);
            } else if (std.mem.startsWith(u8, entry.name, "raylib_zig-6.0.0-")) {
                if (raylib_zig_dir != null) return error.AmbiguousBundledLicenseSource;
                raylib_zig_dir = try a.dupe(u8, entry.name);
            }
        } else if (entry.kind == .file and std.mem.endsWith(u8, entry.name, ".tar.gz")) {
            for ([_][]const u8{ "raylib-6.0.0-", "raylib_zig-6.0.0-" }, &tarballs) |prefix, *slot| {
                if (!std.mem.startsWith(u8, entry.name, prefix)) continue;
                if (slot.* != null) return error.AmbiguousBundledLicenseSource;
                slot.* = try a.dupe(u8, entry.name);
            }
        }
    }
    if (raylib_dir != null and raylib_zig_dir != null) {
        const rl_lic = try join(a, &.{ raylib_dir.?, "LICENSE" });
        try pkg_dir.copyFile(rl_lic, resources, "licenses/raylib-LICENSE.txt", io, .{ .make_path = true });
        const rz_lic = try join(a, &.{ raylib_zig_dir.?, "LICENSE" });
        pkg_dir.copyFile(rz_lic, resources, "licenses/raylib-zig-LICENSE.txt", io, .{ .make_path = true }) catch {
            const rz_zon = try join(a, &.{ raylib_zig_dir.?, "build.zig.zon" });
            try pkg_dir.copyFile(rz_zon, resources, "licenses/raylib-zig-build.zig.zon", io, .{ .make_path = true });
        };
        return true;
    }
    if (tarballs[0] != null and tarballs[1] != null) {
        for (tarballs) |file| {
            const path = file.?;
            try pkg_dir.copyFile(path, resources, try join(a, &.{ "licenses", path }), io, .{ .make_path = true });
        }
        return true;
    }
    return false;
}

fn copyNotices(init: std.process.Init, resources: Dir) !void {
    const a = init.arena.allocator();
    const io = init.io;
    // Zig 0.17 unpacks fetched dependencies into game/zig-pkg/ (or $ZIG_GLOBAL_CACHE_DIR/p/).
    // Prefer copying the compact LICENSE/manifest notice files over bundling a 52 MB source tarball.
    if (Dir.cwd().openDir(io, "zig-pkg", .{ .iterate = true })) |dir| {
        var pkg_dir = dir;
        defer pkg_dir.close(io);
        if (try copyNoticesFromDir(a, io, pkg_dir, resources)) return;
    } else |_| {}
    if (init.environ_map.get("ZIG_GLOBAL_CACHE_DIR")) |cache| {
        if (Dir.cwd().openDir(io, try join(a, &.{ cache, "p" }), .{ .iterate = true })) |dir| {
            var pkg_dir = dir;
            defer pkg_dir.close(io);
            if (try copyNoticesFromDir(a, io, pkg_dir, resources)) return;
        } else |_| {}
    }
    return error.MissingBundledLicenseSource;
}

test "candidate manifest round-trips typed file hashes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const expected: manifest.Document = .{
        .schema = manifest.Document.version,
        .status = "candidate",
        .files = &.{.{ .path = "field/room.png", .sha256 = @splat('a') }},
    };
    const encoded = try zon.stringifyAlloc(a, expected);
    const parsed = try zon.parseFromSliceLeaky(manifest.Document, a, encoded, .{});
    try std.testing.expectEqualDeep(expected, parsed);
    try std.testing.expect(!under("/candidate-other", "/candidate"));
    try std.testing.expect(under("/candidate/app", "/candidate"));
}

test "copyNoticesFromDir extracts compact license notices from unpacked zig-pkg directories" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();

    var pkgs = try tmp.dir.createDirPathOpen(io, "zig-pkg", .{ .open_options = .{ .iterate = true } });
    defer pkgs.close(io);
    var res = try tmp.dir.createDirPathOpen(io, "resources", .{ .open_options = .{ .iterate = true } });
    defer res.close(io);

    var rl_dir = try pkgs.createDirPathOpen(io, "raylib-6.0.0-test", .{});
    defer rl_dir.close(io);
    try rl_dir.writeFile(io, .{ .sub_path = "LICENSE", .data = "zlib license raylib\n" });

    var rz_dir = try pkgs.createDirPathOpen(io, "raylib_zig-6.0.0-test", .{});
    defer rz_dir.close(io);
    try rz_dir.writeFile(io, .{ .sub_path = "build.zig.zon", .data = ".{ .name = .raylib_zig }\n" });

    try std.testing.expect(try copyNoticesFromDir(a, io, pkgs, res));
    const copied_rl = try res.readFileAlloc(io, "licenses/raylib-LICENSE.txt", a, .limited(1024));
    try std.testing.expectEqualStrings("zlib license raylib\n", copied_rl);
    const copied_rz = try res.readFileAlloc(io, "licenses/raylib-zig-build.zig.zon", a, .limited(1024));
    try std.testing.expectEqualStrings(".{ .name = .raylib_zig }\n", copied_rz);
}
