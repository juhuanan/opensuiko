const std = @import("std");
const rl = @import("raylib");
const settings = @import("pause_menu").settings;
pub fn load(init: std.process.Init, path: ?[]const u8) settings.Value {
    const directory = std.Io.Dir.cwd().openDir(init.io, path orelse return .{}, .{}) catch |err| {
        if (err != error.FileNotFound) std.log.warn("Settings directory: {s}", .{@errorName(err)});
        return .{};
    };
    defer directory.close(init.io);
    return settings.read(init.io, init.gpa, directory) catch |err| {
        if (err != error.FileNotFound) std.log.warn("Settings: {s}; using defaults", .{@errorName(err)});
        return .{};
    };
}
pub fn effectiveRefreshHz(value: settings.Value) i32 {
    const mon = rl.getCurrentMonitor();
    const mon_hz = rl.getMonitorRefreshRate(mon);
    return switch (value.refresh_rate) {
        .hz60 => 60,
        .display => if (mon_hz >= 60) mon_hz else 60,
        .hz120 => 120,
        .hz240 => 240,
    };
}

pub fn apply(value: settings.Value) void {
    if (rl.isWindowFullscreen() != value.fullscreen) rl.toggleFullscreen();
    if (value.vsync) rl.setWindowState(.{ .vsync_hint = true }) else rl.clearWindowState(.{ .vsync_hint = true });
    const target_fps: i32 = switch (value.refresh_rate) {
        .hz60 => 60,
        .display => if (value.vsync) 0 else effectiveRefreshHz(value),
        .hz120 => 120,
        .hz240 => 240,
    };
    rl.setTargetFPS(target_fps);
}
pub fn save(init: std.process.Init, path: ?[]const u8, value: settings.Value) !void {
    apply(value);
    const directory = try std.Io.Dir.cwd().createDirPathOpen(init.io, path orelse return error.SaveDirectoryUnavailable, .{});
    defer directory.close(init.io);
    try settings.write(init.io, init.gpa, directory, value);
}

pub fn loadShaderOverrides(init: std.process.Init, path: ?[]const u8) settings.ShaderOverrides {
    const directory = std.Io.Dir.cwd().openDir(init.io, path orelse return .{}, .{}) catch |err| {
        if (err != error.FileNotFound) std.log.warn("Shader overrides directory: {s}", .{@errorName(err)});
        return .{};
    };
    defer directory.close(init.io);
    return settings.readShaderOverrides(init.io, init.gpa, directory) catch |err| {
        if (err != error.FileNotFound) std.log.warn("Shader overrides: {s}; using defaults", .{@errorName(err)});
        return .{};
    };
}

pub fn saveShaderOverrides(init: std.process.Init, path: ?[]const u8, overrides: *const settings.ShaderOverrides) !void {
    const directory = try std.Io.Dir.cwd().createDirPathOpen(init.io, path orelse return error.SaveDirectoryUnavailable, .{});
    defer directory.close(init.io);
    try settings.writeShaderOverrides(init.io, init.gpa, directory, overrides);
}
