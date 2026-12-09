//! Compare directory metadata with the tracked listing on each private image.
const std = @import("std");
const disc = @import("disc.zig");
const catalog = @import("catalog.zig");
const zon = @import("zon_fmt.zig");

fn expectCatalog(path: []const u8) !void {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var env = std.process.Environ.Map.init(a);
    defer env.deinit();
    var image = try disc.resolve(.{ .io = io, .allocator = a, .environ = &env }, path);
    defer {
        image.close(io);
        a.free(image.path);
    }
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, "kit/data/catalogs/extracted/iso_files.zon", a, .limited(1024 * 1024));
    defer a.free(bytes);
    const expected = try zon.parseFromSlice([]const catalog.CatalogEntry, a, bytes, .{ .ignore_unknown_fields = true });
    defer expected.deinit();
    const actual = try catalog.readCatalog(io, a, &image);
    defer {
        for (actual) |entry| a.free(entry.path);
        a.free(actual);
    }
    try std.testing.expectEqual(expected.value.len, actual.len);
    for (expected.value, actual) |reference, entry| try std.testing.expectEqualDeep(reference, entry);
}

test "disc catalog matches every tracked row in order from ISO" {
    try expectCatalog("disc/" ++ disc.iso_name);
}

test "disc catalog matches every tracked row in order from MODE2 BIN" {
    try expectCatalog("disc/" ++ disc.bin_name);
}
