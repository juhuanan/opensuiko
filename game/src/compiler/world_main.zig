//! Standalone bridge for running the world layer before shared P5 registration.
//!
//! Usage: <project-root> <upstream-package> <atlas.rgba> <new-layer-dir> [disc]
//!
//! Upstream artifacts are read as ZON and fall back to the legacy JSON name
//! during the asset cutover: `room.zon`/`room.json`, `journey.zon`/
//! `journey.json`, `battle/trial.zon`/`battle/trial.json` and
//! `battle/provenance.zon`/`battle/provenance.json`. The layer is written with
//! compiler-owned documents in ZON (`package/room.zon`, `package/journey.zon`,
//! `builtins/travel/{viki,mirror,water}.zon`, `transport-handoffs.zon`,
//! `crossing-provenance.zon`); binary paths (`.png`, `.rgba`) are unchanged.
const std = @import("std");
const world = @import("world_package.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 5 and args.len != 6) return error.ExpectedRootUpstreamAtlasOutputAndOptionalDisc;
    const cwd = std.Io.Dir.cwd();
    const repo = try cwd.openDir(io, args[1], .{});
    defer repo.close(io);
    const upstream = try cwd.openDir(io, args[2], .{});
    defer upstream.close(io);
    const path = try candidatePath(io, arena, args[1], args[2], args[4]);
    const entries = try catalog.parseCatalog(arena, try read(io, arena, repo, "kit/data/catalogs/extracted/iso_files.json"));
    var image = try disc.resolve(.{ .io = io, .allocator = arena, .environ = init.environ_map }, if (args.len == 6) args[5] else null);
    defer image.close(io);
    const rgba = try read(io, arena, cwd, args[3]);
    if (rgba.len % 4 != 0) return error.InvalidWorldAtlasBytes;
    const result = try world.compile(io, arena, &image, entries, .{
        .rooms = try readArtifact(io, arena, upstream, "room"),
        .journey = try readArtifact(io, arena, upstream, "journey"),
        .trial = try readArtifact(io, arena, upstream, "battle/trial"),
        .discovery = try readArtifact(io, arena, upstream, "battle/provenance"),
        .viki_qualification = try read(io, arena, repo, "kit/data/curated/world_teleport/viki.json"),
        .mirror_qualification = try read(io, arena, repo, "kit/data/curated/world_teleport/mirror.json"),
        .water_qualification = try read(io, arena, repo, "kit/data/curated/world_travel/water.json"),
        .atlas = .{ .width = 4096, .height = 3572, .pixels = std.mem.bytesAsSlice([4]u8, rgba) },
    });
    try cwd.createDir(io, path, .default_dir);
    const dir = try cwd.openDir(io, path, .{});
    defer dir.close(io);
    try writeLayer(io, dir, "package", result.package);
    try writeLayer(io, dir, "builtins", result.embedded);
    // Evidence is separate from the package and not consumed at runtime.
    try dir.writeFile(io, .{
        .sub_path = "transport-handoffs.zon",
        .data = try world.transportHandoffsZon(arena, result.transport_handoffs),
    });
    try dir.writeFile(io, .{
        .sub_path = "crossing-provenance.zon",
        .data = try world.crossingProvenanceZon(arena, result.crossing_provenance),
    });
}

fn read(io: std.Io, arena: std.mem.Allocator, dir: std.Io.Dir, path: []const u8) ![]u8 {
    return dir.readFileAlloc(io, path, arena, .limited(96 * 1024 * 1024));
}

/// Prefer the native ZON artifact; fall back to the legacy JSON name so the
/// compiler can run against an upstream tree that has not been cut over yet.
fn readArtifact(io: std.Io, arena: std.mem.Allocator, dir: std.Io.Dir, stem: []const u8) ![]u8 {
    const zon_path = try std.fmt.allocPrint(arena, "{s}.zon", .{stem});
    return read(io, arena, dir, zon_path) catch |err| switch (err) {
        error.FileNotFound => read(io, arena, dir, try std.fmt.allocPrint(arena, "{s}.json", .{stem})),
        else => err,
    };
}

fn writeLayer(io: std.Io, dir: std.Io.Dir, subdir: []const u8, rows: []const world.File) !void {
    try dir.createDir(io, subdir, .default_dir);
    const root = try dir.openDir(io, subdir, .{});
    defer root.close(io);
    try root.createDir(io, "travel", .default_dir);
    if (std.mem.eql(u8, subdir, "package")) try root.createDir(io, "field", .default_dir);
    for (rows) |row| try root.writeFile(io, .{ .sub_path = row.path, .data = row.bytes });
}

fn sameOrChild(path: []const u8, parent: []const u8) bool {
    return std.mem.eql(u8, path, parent) or
        (std.mem.startsWith(u8, path, parent) and path[parent.len] == std.fs.path.sep);
}

fn candidatePath(io: std.Io, arena: std.mem.Allocator, repo: []const u8, upstream: []const u8, request: []const u8) ![]const u8 {
    const cwd = std.Io.Dir.cwd();
    const parent = try cwd.realPathFileAlloc(io, std.fs.path.dirname(request) orelse ".", arena);
    const leaf = std.fs.path.basename(request);
    if (leaf.len == 0 or std.mem.eql(u8, leaf, ".") or std.mem.eql(u8, leaf, "..")) return error.InvalidWorldLayerPath;
    const path = try std.fs.path.join(arena, &.{ parent, leaf });
    const input = try cwd.realPathFileAlloc(io, upstream, arena);
    if (sameOrChild(path, input) or sameOrChild(input, path)) return error.ProtectedWorldLayerPath;
    const project = try cwd.realPathFileAlloc(io, repo, arena);
    for ([_][]const u8{ "kit/work/accepted", "kit/work/build/canonical" }) |relative| {
        const candidate = try std.fs.path.join(arena, &.{ project, relative });
        if (sameOrChild(path, candidate)) return error.ProtectedWorldLayerPath;
        const resolved = cwd.realPathFileAlloc(io, candidate, arena) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        if (sameOrChild(path, resolved)) return error.ProtectedWorldLayerPath;
    }
    return path;
}
