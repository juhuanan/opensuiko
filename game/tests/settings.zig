const std = @import("std");
const settings = @import("settings");

test "settings roundtrip as ZON and leave legacy JSON untouched" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const value: settings.Value = .{ .music = 7, .effects = 9, .fullscreen = true, .vsync = false };
    try settings.write(io, allocator, temp.dir, value);
    const zon_bytes = try temp.dir.readFileAlloc(io, settings.filename, allocator, .limited(4096));
    defer allocator.free(zon_bytes);
    try std.testing.expect(std.mem.indexOf(u8, zon_bytes, "music") != null);
    const loaded = try settings.read(io, allocator, temp.dir);
    try std.testing.expectEqual(value, loaded);

    try temp.dir.deleteFile(io, settings.filename);
    const legacy = "{\"schema\":\"suikoden-settings/1\",\"music\":3,\"effects\":4,\"fullscreen\":false,\"vsync\":true}";
    try temp.dir.writeFile(io, .{ .sub_path = "settings.json", .data = legacy });
    try std.testing.expectError(error.FileNotFound, settings.read(io, allocator, temp.dir));
    try settings.write(io, allocator, temp.dir, value);
    const retained = try temp.dir.readFileAlloc(io, "settings.json", allocator, .limited(4096));
    defer allocator.free(retained);
    try std.testing.expectEqualStrings(legacy, retained);
}

test "malformed ZON settings are refused" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.writeFile(io, .{ .sub_path = settings.filename, .data = ".{" });
    try std.testing.expectError(error.ParseZon, settings.read(io, allocator, temp.dir));
}

test "unsupported settings schema is refused" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.writeFile(io, .{ .sub_path = settings.filename, .data = ".{ .schema = \"suikoden-settings/99\", .music = 1, .effects = 1, .fullscreen = false, .vsync = true }" });
    try std.testing.expectError(error.UnsupportedSettings, settings.read(io, allocator, temp.dir));
}

test "shader, scaling, and refresh rate roundtrip cleanly and preserve old settings.zon compatibility" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();

    // Old 5-field settings.zon without scaling/refresh_rate/shader must still parse with defaults.
    try temp.dir.writeFile(io, .{
        .sub_path = settings.filename,
        .data = ".{ .schema = \"suikoden-settings/1\", .music = 6, .effects = 7, .fullscreen = false, .vsync = true }",
    });
    const old_loaded = try settings.read(io, allocator, temp.dir);
    try std.testing.expectEqual(settings.Scaling.integer, old_loaded.scaling);
    try std.testing.expectEqual(settings.RefreshRate.hz60, old_loaded.refresh_rate);
    try std.testing.expectEqualStrings("none", old_loaded.shader.slice());

    // New display/shader fields roundtrip cleanly.
    var next: settings.Value = .{
        .music = 9,
        .effects = 8,
        .fullscreen = true,
        .vsync = true,
        .widescreen = true,
        .scaling = .fit,
        .refresh_rate = .hz120,
        .shader = settings.ShaderId.fromSlice("crt-trinitron"),
    };
    try settings.write(io, allocator, temp.dir, next);
    const loaded = try settings.read(io, allocator, temp.dir);
    try std.testing.expectEqual(next, loaded);
    try std.testing.expectEqualStrings("crt-trinitron", loaded.shader.slice());

    // Adjusting rows 5, 6, 7 cycles scaling, refresh_rate, and built-in shaders.
    next.adjust(5, true);
    try std.testing.expectEqual(settings.Scaling.integer, next.scaling);
    next.adjust(6, true);
    try std.testing.expectEqual(settings.RefreshRate.hz240, next.refresh_rate);
    next.adjust(7, true);
    try std.testing.expectEqualStrings("crt-glow", next.shader.slice());
}
