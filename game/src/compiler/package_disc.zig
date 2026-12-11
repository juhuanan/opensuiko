//! Select one image for every producer in a native application build.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const seed = @import("new_game_seed.zig");
const zon = @import("zon_fmt.zig");

pub fn run(init: std.process.Init, arena: std.mem.Allocator, args: []const []const u8) !void {
    const io = init.io;
    const allow_patch = args.len > 0 and std.mem.eql(u8, args[0], "--allow-patched-disc");
    const rest = if (allow_patch) args[1..] else args;
    const selecting = rest.len == 2 and std.mem.eql(u8, rest[0], "--select");
    if (!selecting and rest.len != 0) return error.ExpectedOptionalSelectAndReceiptPath;
    const ctx: disc.Context = .{ .io = io, .allocator = arena, .environ = init.environ_map };
    var image = if (selecting) try disc.resolveRaw(ctx, null) else try disc.resolve(ctx, null);
    defer image.close(io);
    const entries = try catalog.readCatalog(io, arena, &image);
    const pair = try ps1.probe(io, arena, &image, entries);
    image.allow_patched = image.allow_patched or allow_patch;
    const profile = if (image.allow_patched) try pair.layout(&image) else pair.known();
    if (selecting and profile == null) {
        std.log.err("Unknown PS1 release. {s} SHA-256 {s}, MAIN.EXE SHA-256 {s}", .{ pair.boot_path, &pair.boot.file_sha256, &pair.main.file_sha256 });
        return error.UnknownPs1Release;
    }
    if (selecting) _ = try profile.?.requireAdapter();
    if (profile) |release| if (release.id.isJapanese()) {
        const directories = try @import("world_points.zig").decodeForLayout(arena, pair.main.body, entries, try ps1.RoomLayout.forRelease(release.id));
        var files: usize = 0;
        for (directories) |directory| {
            for (directory.field_sources) |entry| if (entry != null) {
                files += 1;
            };
        }
        std.log.info("Japanese world loader resolved {d} field file references in {d} region directories", .{ files, directories.len });
    };
    var seed_error: ?[]const u8 = null;
    const found: ?seed.Location = seed.locate(pair.boot.body, catalog.slus_base) catch |err| result: {
        seed_error = @errorName(err);
        break :result null;
    };
    const base = .{
        .schema = "suikoden-ps1-package-source/1",
        .release = if (profile) |p| @as(?ps1.Id, p.id) else null,
        .sector_bytes = image.geometry.sector_bytes,
        .boot = .{ .path = pair.boot_path, .lba = pair.boot.lba, .size = pair.boot.size, .sha256 = pair.boot.file_sha256[0..] },
        .main = .{ .path = "MAIN.EXE", .lba = pair.main.lba, .size = pair.main.size, .sha256 = pair.main.file_sha256[0..] },
        .new_game = if (found) |s| .{ .copy_offset = s.copy_offset, .data_offset = s.data_offset, .size = seed.size, .roster_offset = s.data_offset + seed.roster_field } else null,
        .new_game_error = seed_error,
    };
    const receipt = if (image.allow_patched) blk: {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        var buffer: [65536]u8 = undefined;
        var pos: u64 = 0;
        while (pos < image.size) {
            const len: usize = @intCast(@min(buffer.len, image.size - pos));
            if (try image.file.readPositionalAll(io, buffer[0..len], pos) != len) return error.ShortRead;
            hasher.update(buffer[0..len]);
            pos += len;
        }
        const digest = std.fmt.bytesToHex(hasher.finalResult(), .lower);
        break :blk try zon.stringifyAlloc(arena, .{ .schema = base.schema, .release = base.release, .sector_bytes = base.sector_bytes, .boot = base.boot, .main = base.main, .new_game = base.new_game, .new_game_error = base.new_game_error, .patched = true, .image_sha256 = digest[0..] });
    } else try zon.stringifyAlloc(arena, base);
    const stdout = std.Io.File.stdout();
    if (!selecting) return stdout.writeStreamingAll(io, receipt);
    const cwd = std.Io.Dir.cwd();
    const path = try cwd.realPathFileAlloc(io, image.path, arena);
    const file = try cwd.createFile(io, rest[1], .{ .exclusive = true });
    defer file.close(io);
    try file.writeStreamingAll(io, receipt);
    std.log.info("Building native package from {t} ({s})", .{ profile.?.id, path });
    try stdout.writeStreamingAll(io, path);
}
