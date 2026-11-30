//! Select one image for every producer in a native application build.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const seed = @import("new_game_seed.zig");
const zon = @import("zon_fmt.zig");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    const selecting = args.len == 3 and std.mem.eql(u8, args[1], "--select");
    if (!selecting and args.len != 1) return error.ExpectedOptionalSelectAndReceiptPath;
    const ctx: disc.Context = .{ .io = io, .allocator = arena, .environ = init.environ_map };
    var image = if (selecting) try disc.resolveRaw(ctx, null) else try disc.resolve(ctx, null);
    defer image.close(io);
    const entries = try catalog.readCatalog(io, arena, &image);
    const pair = try ps1.probe(io, arena, &image, entries);
    const profile = pair.known();
    if (selecting and profile == null) {
        std.log.err("Unknown PS1 release. {s} SHA-256 {s}, MAIN.EXE SHA-256 {s}", .{ pair.boot_path, &pair.boot.file_sha256, &pair.main.file_sha256 });
        return error.UnknownPs1Release;
    }
    var seed_error: ?[]const u8 = null;
    const found: ?seed.Location = seed.locate(pair.boot.body, catalog.slus_base) catch |err| result: {
        seed_error = @errorName(err);
        break :result null;
    };
    const receipt = try zon.stringifyAlloc(arena, .{
        .schema = "suikoden-ps1-package-source/1",
        .release = if (profile) |p| @as(?ps1.Id, p.id) else null,
        .sector_bytes = image.geometry.sector_bytes,
        .boot = .{ .path = pair.boot_path, .lba = pair.boot.lba, .size = pair.boot.size, .sha256 = pair.boot.file_sha256[0..] },
        .main = .{ .path = "MAIN.EXE", .lba = pair.main.lba, .size = pair.main.size, .sha256 = pair.main.file_sha256[0..] },
        .new_game = if (found) |s| .{ .copy_offset = s.copy_offset, .data_offset = s.data_offset, .size = seed.size, .roster_offset = s.data_offset + seed.roster_field } else null,
        .new_game_error = seed_error,
    });
    const stdout = std.Io.File.stdout();
    if (!selecting) return stdout.writeStreamingAll(io, receipt);
    const cwd = std.Io.Dir.cwd();
    const path = try cwd.realPathFileAlloc(io, image.path, arena);
    const file = try cwd.createFile(io, args[2], .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, receipt);
    std.log.info("Building native package from {t} ({s})", .{ profile.?.id, path });
    try stdout.writeStreamingAll(io, path);
}
