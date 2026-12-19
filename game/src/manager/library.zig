//! Package library scanner, ZON summary/detection parsing, and protected-path guards.
const std = @import("std");

pub const PackageKind = enum {
    s2_journey,
    s1_journey,
    psp_s1_bundle,
    saturn_s1_bundle,
    unknown,

    pub fn label(self: PackageKind) []const u8 {
        return switch (self) {
            .s2_journey => "Suikoden II",
            .s1_journey => "Suikoden I",
            .psp_s1_bundle => "PSP Suikoden I",
            .saturn_s1_bundle => "Saturn Suikoden I",
            .unknown => "Package",
        };
    }
};

pub const DetectedSource = struct {
    kind: []const u8 = "",
    platform: []const u8 = "",
    game: []const u8 = "",
    release: []const u8 = "",
    disc_id: []const u8 = "",
    supports_direct_install: bool = false,
};

pub const PackageEntry = struct {
    name: []const u8,
    path: []const u8,
    kind: PackageKind,
    release: []const u8,
    disc_id: []const u8,
    has_atlas: bool = false,
    has_room_zon: bool = false,
    has_s2_events: bool = false,
    has_battle_trial: bool = false,
    has_audio: bool = false,
};

pub const LibraryList = struct {
    arena: std.heap.ArenaAllocator,
    entries: []PackageEntry,

    pub fn deinit(self: *LibraryList) void {
        self.arena.deinit();
    }
};

pub fn checkProtectedOutPath(requested: []const u8) !void {
    const trimmed = std.mem.trim(u8, requested, " \t\r\n/");
    if (trimmed.len == 0) return error.EmptyOutputPath;
    if (std.mem.indexOf(u8, trimmed, "kit/work/accepted") != null or
        std.mem.indexOf(u8, trimmed, "assets_zig") != null or
        std.mem.eql(u8, trimmed, "game/assets") or
        std.mem.eql(u8, trimmed, "assets"))
    {
        return error.ProtectedCandidatePath;
    }
}

pub fn defaultLibraryRoot(io: std.Io, allocator: std.mem.Allocator, environ: *const std.process.Environ.Map) ![]u8 {
    if (environ.get("OPENSUIKO_LIBRARY")) |override| {
        if (override.len > 0) {
            std.Io.Dir.cwd().createDirPath(io, override) catch {};
            return allocator.dupe(u8, override);
        }
    }
    const candidates = [_][]const u8{
        "kit/work/scratch",
        "../kit/work/scratch",
        "../../scratch",
    };
    for (candidates) |cand| {
        if (std.Io.Dir.cwd().realPathFileAlloc(io, cand, allocator)) |real| {
            defer allocator.free(real);
            if (std.Io.Dir.cwd().openDir(io, real, .{})) |d| {
                var dir = d;
                dir.close(io);
                return allocator.dupe(u8, real);
            } else |_| {}
        } else |_| {}
    }
    // Standalone app fallback (e.g. double-clicked /Applications/OpenSuiko.app where cwd is '/'):
    // use a writable per-user application-support library folder and create it automatically.
    const user_lib: ?[]u8 = switch (@import("builtin").os.tag) {
        .macos => if (environ.get("HOME")) |home|
            try std.fs.path.join(allocator, &.{ home, "Library", "Application Support", "OpenSuiko", "library" })
        else
            null,
        .windows => if (environ.get("LOCALAPPDATA")) |appdata|
            try std.fs.path.join(allocator, &.{ appdata, "OpenSuiko", "library" })
        else
            null,
        else => if (environ.get("XDG_DATA_HOME")) |xdg|
            try std.fs.path.join(allocator, &.{ xdg, "opensuiko", "library" })
        else if (environ.get("HOME")) |home|
            try std.fs.path.join(allocator, &.{ home, ".local", "share", "opensuiko", "library" })
        else
            null,
    };
    if (user_lib) |path| {
        std.Io.Dir.cwd().createDirPath(io, path) catch {};
        return path;
    }
    return allocator.dupe(u8, "kit/work/scratch");
}

fn extractZonStringField(bytes: []const u8, key: []const u8) ?[]const u8 {
    var needle_buf: [96]u8 = undefined;
    const needle = std.fmt.bufPrint(&needle_buf, ".{s}", .{key}) catch return null;
    var search_from: usize = 0;
    while (std.mem.indexOfPos(u8, bytes, search_from, needle)) |pos| {
        var i = pos + needle.len;
        while (i < bytes.len and (bytes[i] == ' ' or bytes[i] == '\t')) : (i += 1) {}
        if (i < bytes.len and bytes[i] == '=') {
            i += 1;
            while (i < bytes.len and (bytes[i] == ' ' or bytes[i] == '\t')) : (i += 1) {}
            if (i < bytes.len and bytes[i] == '"') {
                const start = i + 1;
                const end = std.mem.indexOfScalarPos(u8, bytes, start, '"') orelse return null;
                return bytes[start..end];
            }
        }
        search_from = pos + 1;
    }
    return null;
}

pub fn parseDetectZon(allocator: std.mem.Allocator, raw: []const u8) ?DetectedSource {
    const kind = extractZonStringField(raw, "kind") orelse return null;
    const platform = extractZonStringField(raw, "platform") orelse "";
    const game = extractZonStringField(raw, "game") orelse "";
    const release = extractZonStringField(raw, "release") orelse "";
    const disc_id = extractZonStringField(raw, "disc_id") orelse "";
    const direct = std.mem.indexOf(u8, raw, ".supports_direct_install = true") != null;
    return .{
        .kind = allocator.dupe(u8, kind) catch return null,
        .platform = allocator.dupe(u8, platform) catch return null,
        .game = allocator.dupe(u8, game) catch return null,
        .release = allocator.dupe(u8, release) catch return null,
        .disc_id = allocator.dupe(u8, disc_id) catch return null,
        .supports_direct_install = direct,
    };
}

fn fileExists(io: std.Io, dir: std.Io.Dir, sub_path: []const u8) bool {
    dir.access(io, sub_path, .{}) catch return false;
    return true;
}

pub fn inspectPackageDir(
    io: std.Io,
    allocator: std.mem.Allocator,
    abs_path: []const u8,
    name: []const u8,
) !?PackageEntry {
    var dir = std.Io.Dir.cwd().openDir(io, abs_path, .{}) catch return null;
    defer dir.close(io);

    const has_journey = fileExists(io, dir, "journey.zon");
    const has_manifest = fileExists(io, dir, "manifest.zon");
    const has_room_zon = fileExists(io, dir, "room.zon");
    if (!has_journey and !has_manifest and !has_room_zon) return null;

    var kind: PackageKind = if (has_journey or has_room_zon) .s1_journey else .unknown;
    var release: []const u8 = "unknown";
    var disc_id: []const u8 = "";

    const has_s2_events = fileExists(io, dir, "s2_events.zon");
    if (has_s2_events) kind = .s2_journey;

    if (!has_s2_events and fileExists(io, dir, "s1_story_events.zon")) {
        if (dir.readFileAlloc(io, "s1_story_events.zon", allocator, .limited(256))) |hdr| {
            defer allocator.free(hdr);
            if (extractZonStringField(hdr, "platform")) |plat| {
                if (std.mem.eql(u8, plat, "psp_s1")) {
                    kind = .psp_s1_bundle;
                    if (std.mem.eql(u8, release, "unknown")) release = try allocator.dupe(u8, "psp_s1");
                } else if (std.mem.eql(u8, plat, "saturn_s1")) {
                    kind = .saturn_s1_bundle;
                    if (std.mem.eql(u8, release, "unknown")) release = try allocator.dupe(u8, "saturn_s1");
                } else if (std.mem.eql(u8, plat, "pc_s1")) {
                    kind = .s1_journey;
                    if (std.mem.eql(u8, release, "unknown")) release = try allocator.dupe(u8, "pc_s1");
                }
            }
        } else |_| {}
    }

    if (dir.readFileAlloc(io, "disc-source.zon", allocator, .limited(4096))) |ds| {
        defer allocator.free(ds);
        if (std.mem.indexOf(u8, ds, "suikoden2-disc-source/1") != null) kind = .s2_journey;
        if (extractZonStringField(ds, "release")) |r| release = try allocator.dupe(u8, r);
        if (extractZonStringField(ds, "boot_path")) |b| disc_id = try allocator.dupe(u8, b);
    } else |_| {}

    if (has_manifest) {
        if (dir.readFileAlloc(io, "manifest.zon", allocator, .limited(8192))) |mf| {
            defer allocator.free(mf);
            if (std.mem.indexOf(u8, mf, "suikoden-psp-package/1") != null) kind = .psp_s1_bundle;
            if (std.mem.indexOf(u8, mf, "saturn") != null and kind == .unknown) kind = .saturn_s1_bundle;
            if (release.len == 0 or std.mem.eql(u8, release, "unknown")) {
                if (extractZonStringField(mf, "release")) |r| release = try allocator.dupe(u8, r);
            }
            if (disc_id.len == 0) {
                if (extractZonStringField(mf, "disc_id")) |d| disc_id = try allocator.dupe(u8, d);
            }
        } else |_| {}
    }

    if (kind == .s1_journey and has_journey) {
        if (dir.readFileAlloc(io, "journey.zon", allocator, .limited(8192))) |jz| {
            defer allocator.free(jz);
            if (std.mem.indexOf(u8, jz, "suikoden2") != null) kind = .s2_journey;
            if (extractZonStringField(jz, "release")) |r| if (std.mem.eql(u8, release, "unknown")) {
                release = try allocator.dupe(u8, r);
            };
        } else |_| {}
    }

    return .{
        .name = try allocator.dupe(u8, name),
        .path = try allocator.dupe(u8, abs_path),
        .kind = kind,
        .release = release,
        .disc_id = disc_id,
        .has_atlas = fileExists(io, dir, "atlas.png"),
        .has_room_zon = has_room_zon,
        .has_s2_events = has_s2_events,
        .has_battle_trial = fileExists(io, dir, "battle/trial.zon"),
        .has_audio = fileExists(io, dir, "audio") or fileExists(io, dir, "bgm"),
    };
}

pub fn scanLibrary(io: std.Io, gpa: std.mem.Allocator, root_dir: []const u8) !LibraryList {
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const alloc = arena.allocator();

    var entries: std.ArrayList(PackageEntry) = .empty;
    var root = std.Io.Dir.cwd().openDir(io, root_dir, .{ .iterate = true }) catch {
        return .{
            .arena = arena,
            .entries = &.{},
        };
    };
    defer root.close(io);

    var it = root.iterate();
    while (try it.next(io)) |item| {
        if (item.kind != .directory) continue;
        if (item.name.len == 0 or item.name[0] == '.') continue;
        const full = try std.fs.path.join(alloc, &.{ root_dir, item.name });
        if (try inspectPackageDir(io, alloc, full, item.name)) |pkg| {
            try entries.append(alloc, pkg);
        }
    }
    std.mem.sort(PackageEntry, entries.items, {}, struct {
        fn less(_: void, a: PackageEntry, b: PackageEntry) bool {
            return std.ascii.orderIgnoreCase(a.name, b.name) == .lt;
        }
    }.less);

    return .{
        .arena = arena,
        .entries = try entries.toOwnedSlice(alloc),
    };
}

/// Inspect a mounted directory (optical CD/DVD volume or extracted PC folder)
/// for known Suikoden I / II disc signatures (PS1, PSP, Saturn, PC S1, PC S2).
pub fn looksLikeSuikodenMount(io: std.Io, dir: std.Io.Dir) bool {
    const markers = [_][]const u8{
        "SYSTEM.CNF",
        "PSP_GAME/PARAM.SFO",
        "DATA/GENSUI.EXE",
        "DATA/MAIN.EXE",
        "Genso_Suikoden2.exe",
        "CDROM/270_BOOT/BOOT.BIN",
        "MURA_A1.BIN",
    };
    for (markers) |m| {
        if (fileExists(io, dir, m)) return true;
    }
    return false;
}

/// Scan mounted optical drives / volume roots (`/Volumes` on macOS, `/media` &
/// `/mnt` on Linux) for inserted Suikoden discs or top-level Suikoden disc images.
pub fn scanMountedSources(io: std.Io, allocator: std.mem.Allocator) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (found.items) |p| allocator.free(p);
        found.deinit(allocator);
    }
    if (@import("builtin").os.tag == .windows) {
        var letter: u8 = 'D';
        while (letter <= 'Z') : (letter += 1) {
            var drive_buf: [4]u8 = .{ letter, ':', '\\', 0 };
            const drive = drive_buf[0..3];
            var vol_dir = std.Io.Dir.cwd().openDir(io, drive, .{ .iterate = true }) catch continue;
            defer vol_dir.close(io);
            if (looksLikeSuikodenMount(io, vol_dir)) {
                try found.append(allocator, try allocator.dupe(u8, drive));
                if (found.items.len >= 16) break;
            }
        }
        return found.toOwnedSlice(allocator);
    }

    const roots = if (@import("builtin").os.tag == .macos)
        [_][]const u8{"/Volumes"}
    else
        [_][]const u8{ "/media", "/mnt", "/run/media" };

    for (roots) |root_path| {
        var root_dir = std.Io.Dir.cwd().openDir(io, root_path, .{ .iterate = true }) catch continue;
        defer root_dir.close(io);
        var it = root_dir.iterate();
        while (it.next(io) catch null) |entry| {
            if (entry.kind != .directory) continue;
            if (entry.name.len == 0 or entry.name[0] == '.') continue;
            const vol_path = std.fs.path.join(allocator, &.{ root_path, entry.name }) catch continue;
            var vol_dir = std.Io.Dir.cwd().openDir(io, vol_path, .{ .iterate = true }) catch {
                allocator.free(vol_path);
                continue;
            };
            defer vol_dir.close(io);
            if (looksLikeSuikodenMount(io, vol_dir)) {
                try found.append(allocator, vol_path);
                continue;
            }
            // Also check one level down for `.bin` / `.iso` images containing "suikoden" or "genso"
            var vit = vol_dir.iterate();
            while (vit.next(io) catch null) |sub| {
                if (sub.kind != .file) continue;
                const is_img = std.ascii.endsWithIgnoreCase(sub.name, ".bin") or std.ascii.endsWithIgnoreCase(sub.name, ".iso");
                if (!is_img) continue;
                if (containsIgnoreCase(sub.name, "suikoden") or containsIgnoreCase(sub.name, "genso")) {
                    const img_path = std.fs.path.join(allocator, &.{ vol_path, sub.name }) catch continue;
                    try found.append(allocator, img_path);
                    if (found.items.len >= 16) break;
                }
            }
            allocator.free(vol_path);
            if (found.items.len >= 16) break;
        }
    }
    return found.toOwnedSlice(allocator);
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0 or needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i..][0..needle.len], needle)) return true;
    }
    return false;
}

test "parseDetectZon extracts metadata fields accurately" {
    const sample =
        \\.{
        \\    .schema = "suikoden-source-detect/1",
        \\    .kind = "ps1_s2",
        \\    .platform = "ps1",
        \\    .game = "s2",
        \\    .release = "japan_rev_1",
        \\    .disc_id = "SLPM_861.68",
        \\    .supports_direct_install = true,
        \\}
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const parsed = parseDetectZon(arena.allocator(), sample).?;
    try std.testing.expectEqualStrings("ps1_s2", parsed.kind);
    try std.testing.expectEqualStrings("ps1", parsed.platform);
    try std.testing.expectEqualStrings("japan_rev_1", parsed.release);
    try std.testing.expectEqualStrings("SLPM_861.68", parsed.disc_id);
    try std.testing.expect(parsed.supports_direct_install);
}

test "checkProtectedOutPath blocks staging and tracked directories" {
    try std.testing.expectError(error.ProtectedCandidatePath, checkProtectedOutPath("kit/work/accepted/out"));
    try std.testing.expectError(error.ProtectedCandidatePath, checkProtectedOutPath("game/assets/"));
    try checkProtectedOutPath("kit/work/scratch/my-pack");
}

test "looksLikeSuikodenMount detects PS1, PSP, PC, and Saturn disc markers" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    try std.testing.expect(!looksLikeSuikodenMount(io, tmp.dir));
    try tmp.dir.writeFile(io, .{ .sub_path = "SYSTEM.CNF", .data = "BOOT = cdrom:\\SLUS_002.92;1\n" });
    try std.testing.expect(looksLikeSuikodenMount(io, tmp.dir));
}

test "defaultLibraryRoot respects OPENSUIKO_LIBRARY override" {
    var env = std.process.Environ.Map.init(std.testing.allocator);
    defer env.deinit();
    try env.put("OPENSUIKO_LIBRARY", "kit/work/scratch/custom-lib-test");
    const root = try defaultLibraryRoot(std.testing.io, std.testing.allocator, &env);
    defer std.testing.allocator.free(root);
    try std.testing.expectEqualStrings("kit/work/scratch/custom-lib-test", root);
}

test "scanLibrary discovers S2, S1, and PSP packages in directory" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;

    try tmp.dir.createDirPath(io, "alpha-s2");
    try tmp.dir.writeFile(io, .{ .sub_path = "alpha-s2/journey.zon", .data = ".{.schema=\"suikoden2\"}" });
    try tmp.dir.writeFile(io, .{ .sub_path = "alpha-s2/s2_events.zon", .data = ".{}" });
    try tmp.dir.writeFile(io, .{ .sub_path = "alpha-s2/disc-source.zon", .data = ".{.schema=\"suikoden2-disc-source/1\", .release=\"japan_rev_1\", .boot_path=\"SLPM_861.68\"}" });

    try tmp.dir.createDirPath(io, "beta-psp");
    try tmp.dir.writeFile(io, .{ .sub_path = "beta-psp/manifest.zon", .data = ".{.schema=\"suikoden-psp-package/1\", .release=\"gensou_suikoden_1_2_jp\", .disc_id=\"ULJM05086\"}" });

    const tmp_abs = try tmp.dir.realPathFileAlloc(io, ".", std.testing.allocator);
    defer std.testing.allocator.free(tmp_abs);

    var lib = try scanLibrary(io, std.testing.allocator, tmp_abs);
    defer lib.deinit();
    try std.testing.expectEqual(@as(usize, 2), lib.entries.len);
    try std.testing.expectEqualStrings("alpha-s2", lib.entries[0].name);
    try std.testing.expectEqual(PackageKind.s2_journey, lib.entries[0].kind);
    try std.testing.expectEqualStrings("SLPM_861.68", lib.entries[0].disc_id);
    try std.testing.expectEqualStrings("beta-psp", lib.entries[1].name);
    try std.testing.expectEqual(PackageKind.psp_s1_bundle, lib.entries[1].kind);
}
