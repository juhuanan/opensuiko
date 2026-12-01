//! Standalone bridge for running the world layer before shared P5 registration.
//!
//! Usage: <project-root> <upstream-package> <atlas.png|atlas.rgba> <new-layer-dir> [disc]
//!
//! Upstream artifacts are read as ZON (`room.zon`, `journey.zon`,
//! `battle/trial.zon`, `battle/provenance.zon`). The layer is written with
//! compiler-owned documents in ZON (`package/room.zon`, `package/journey.zon`,
//! `builtins/travel/{viki,mirror,water}.zon`, `transport-handoffs.zon`,
//! `crossing-provenance.zon`); binary paths (`.png`, `.rgba`) are unchanged.
const std = @import("std");
const cli_paths = @import("cli_paths.zig");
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
    var image = try disc.resolve(.{ .io = io, .allocator = arena, .environ = init.environ_map }, if (args.len == 6) args[5] else null);
    defer image.close(io);
    const entries = try catalog.readCatalog(io, arena, &image);
    const atlas_bytes = try read(io, arena, cwd, args[3]);
    const is_png = std.mem.endsWith(u8, args[3], ".png");
    const height: u32 = if (is_png and atlas_bytes.len >= 24) std.mem.readInt(u32, atlas_bytes[20..24], .big) else @intCast(atlas_bytes.len / (4096 * 4));
    if (height != 3572 and height != 4096) return error.InvalidWorldAtlasBytes;
    const pixels = if (is_png)
        try @import("rgba_png.zig").decode(arena, atlas_bytes, 4096, height)
    else if (atlas_bytes.len == 4096 * height * 4)
        std.mem.bytesAsSlice([4]u8, atlas_bytes)
    else
        return error.InvalidWorldAtlasBytes;
    const result = try world.compile(io, arena, &image, entries, .{
        .rooms = try readArtifact(io, arena, upstream, "room"),
        .journey = try readArtifact(io, arena, upstream, "journey"),
        .trial = try readArtifact(io, arena, upstream, "battle/trial"),
        .discovery = try readArtifact(io, arena, upstream, "battle/provenance"),
        .viki_qualification = try read(io, arena, repo, "kit/data/curated/world_teleport/viki.zon"),
        .mirror_qualification = try read(io, arena, repo, "kit/data/curated/world_teleport/mirror.zon"),
        .water_qualification = try read(io, arena, repo, "kit/data/curated/world_travel/water.zon"),
        .atlas = .{ .width = 4096, .height = height, .pixels = pixels },
    });
    var dir = try cli_paths.createCandidateDir(cwd, io, path);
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

/// Read the compiler-owned ZON artifact by stem.
fn readArtifact(io: std.Io, arena: std.mem.Allocator, dir: std.Io.Dir, stem: []const u8) ![]u8 {
    return read(io, arena, dir, try std.fmt.allocPrint(arena, "{s}.zon", .{stem}));
}

fn writeLayer(io: std.Io, dir: std.Io.Dir, subdir: []const u8, rows: []const world.File) !void {
    try dir.createDir(io, subdir, .default_dir);
    const root = try dir.openDir(io, subdir, .{});
    defer root.close(io);
    try root.createDir(io, "travel", .default_dir);
    if (std.mem.eql(u8, subdir, "package")) try root.createDir(io, "field", .default_dir);
    for (rows) |row| try root.writeFile(io, .{ .sub_path = row.path, .data = row.bytes });
}

fn candidatePath(io: std.Io, arena: std.mem.Allocator, repo: []const u8, upstream: []const u8, request: []const u8) ![]const u8 {
    const cwd = std.Io.Dir.cwd();
    const project = try cwd.realPathFileAlloc(io, repo, arena);
    const protected = [_][]const u8{
        try std.fs.path.join(arena, &.{ project, "kit/work/accepted" }),
        try std.fs.path.join(arena, &.{ project, "kit/work/build/canonical" }),
    };
    const path = cli_paths.resolveCandidate(io, arena, request, &protected) catch |err| switch (err) {
        error.InvalidCandidatePath => return error.InvalidWorldLayerPath,
        error.ProtectedCandidatePath => return error.ProtectedWorldLayerPath,
        else => return err,
    };
    const input = try cwd.realPathFileAlloc(io, upstream, arena);
    if (cli_paths.sameOrChild(path, input) or cli_paths.sameOrChild(input, path)) return error.ProtectedWorldLayerPath;
    return path;
}
