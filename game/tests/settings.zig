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

test "shader parameter overrides roundtrip as ZON, update per shader, and clear on reset" {
    const io = std.testing.io;
    const allocator = std.testing.allocator;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();

    var overrides: settings.ShaderOverrides = .{};
    try std.testing.expectEqual(@as(?f32, null), overrides.get("crt-lottes", "u_hard_scan"));

    overrides.set("crt-lottes", "u_hard_scan", -6.5);
    overrides.set("crt-lottes", "u_mask_dark", 0.7);
    overrides.set("crt-glow", "u_bloom", 0.45);
    // Updating an existing uniform overwrites in place rather than duplicating.
    overrides.set("crt-lottes", "u_hard_scan", -5.0);
    // "none" and non-finite values are ignored.
    overrides.set("none", "u_foo", 1.0);
    overrides.set("crt-lottes", "u_nan", std.math.nan(f32));

    try std.testing.expectApproxEqAbs(@as(f32, -5.0), overrides.get("crt-lottes", "u_hard_scan").?, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.7), overrides.get("crt-lottes", "u_mask_dark").?, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.45), overrides.get("crt-glow", "u_bloom").?, 1e-5);
    try std.testing.expectEqual(@as(?f32, null), overrides.get("crt-lottes", "u_nan"));

    try settings.writeShaderOverrides(io, allocator, temp.dir, &overrides);
    const loaded = try settings.readShaderOverrides(io, allocator, temp.dir);
    try std.testing.expectApproxEqAbs(@as(f32, -5.0), loaded.get("crt-lottes", "u_hard_scan").?, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.7), loaded.get("crt-lottes", "u_mask_dark").?, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.45), loaded.get("crt-glow", "u_bloom").?, 1e-5);

    // Clearing one shader (R reset) leaves other shaders intact and persists cleanly.
    var cleared = loaded;
    cleared.clearShader("crt-lottes");
    try std.testing.expectEqual(@as(?f32, null), cleared.get("crt-lottes", "u_hard_scan"));
    try std.testing.expectApproxEqAbs(@as(f32, 0.45), cleared.get("crt-glow", "u_bloom").?, 1e-5);
    try settings.writeShaderOverrides(io, allocator, temp.dir, &cleared);
    const reloaded = try settings.readShaderOverrides(io, allocator, temp.dir);
    try std.testing.expectEqual(@as(?f32, null), reloaded.get("crt-lottes", "u_hard_scan"));
    try std.testing.expectApproxEqAbs(@as(f32, 0.45), reloaded.get("crt-glow", "u_bloom").?, 1e-5);

    // Unsupported schema and malformed ZON are refused.
    try temp.dir.writeFile(io, .{
        .sub_path = settings.shader_overrides_filename,
        .data = ".{ .schema = \"opensuiko-shader-overrides/99\", .shaders = .{} }",
    });
    try std.testing.expectError(error.UnsupportedShaderOverrides, settings.readShaderOverrides(io, allocator, temp.dir));
    try temp.dir.writeFile(io, .{ .sub_path = settings.shader_overrides_filename, .data = ".{" });
    try std.testing.expectError(error.ParseZon, settings.readShaderOverrides(io, allocator, temp.dir));
}
