const std = @import("std");
const zon = @import("zon_load");
const rl = @import("raylib");
const raylib_app = @import("raylib_app");
const war = @import("war");
const session = @import("war_session");
const content = @import("war_content");
const view = @import("war_view");
const view_platform = @import("war_view_platform");
const scenarios_data = @import("war_scenarios_data");
const manifest_data = @import("war_manifest_data");
const audio = @import("war_audio_platform");
const packages = @import("package_host");
const settings = @import("settings_platform");
const saves = @import("save_file");

pub fn check(init: std.process.Init, root: ?[]const u8) !void {
    const allocator = init.gpa;
    const rules = try war.load(allocator, scenarios_data.zon);
    defer rules.deinit();
    const manifest = try content.load(allocator, manifest_data.zon);
    defer manifest.deinit();
    if (root) |path| try packages.verifyDisc(allocator, init.io, path);
    var player: ?audio.Platform = if (root) |path| try audio.Platform.open(init.io, allocator, path, false) else null;
    defer if (player) |*checked| checked.deinit();
    for (rules.value.scenarios) |scenario| {
        var battle = try session.Session.init(allocator, .{ .scenario = scenario, .rng = .{ .state = 1 } });
        defer battle.deinit();
        _ = try view.View.init(manifest.value, scenario.id);
        if (player) |*checked| {
            checked.update(&battle, 0, 0);
            if (checked.transport.active.?.selector != scenario.selector or checked.transport.active.?.score != .battle) return error.InvalidWarAudioEntry;
        }
    }
    const report = try zon.stringifyAlloc(allocator, .{ .schema = "suikoden-war-check/1", .scenarios = rules.value.scenarios.len, .audio_checked = root != null });
    defer allocator.free(report);
    std.debug.print("{s}", .{report});
}

pub fn run(init: std.process.Init, selector_arg: ?[]const u8, root: ?[]const u8) !void {
    const allocator = init.gpa;
    const selector: u8 = if (selector_arg) |arg| try std.fmt.parseInt(u8, arg, 10) else 0;
    const rules = try war.load(allocator, scenarios_data.zon);
    defer rules.deinit();
    if (selector >= rules.value.scenarios.len) return error.UnknownWarScenario;
    const scenario = rules.value.scenarios[selector];
    var session_value = try session.Session.init(allocator, .{ .scenario = scenario, .rng = .{ .state = 1 } });
    defer session_value.deinit();
    const manifest = try content.load(allocator, manifest_data.zon);
    defer manifest.deinit();
    var model = try view.View.init(manifest.value, scenario.id);
    const exe_dir = try std.process.executableDirPathAlloc(init.io, allocator);
    defer allocator.free(exe_dir);
    var diagnostic = packages.Diagnostic.init(allocator);
    defer diagnostic.deinit();
    var package = packages.resolveContent(allocator, init.io, exe_dir, root, init.environ_map, &diagnostic) catch |err| {
        std.log.err("War audio package: {s}", .{diagnostic.hint orelse @errorName(err)});
        return err;
    };
    defer package.deinit();

    try raylib_app.initWindow(.{
        .width = 960,
        .height = 720,
        .title = "Suikoden - War",
        .min_width = 640,
        .min_height = 480,
        .resizable = true,
        .vsync = true,
    });
    defer rl.closeWindow();

    var platform = try view_platform.Platform.init();
    defer platform.deinit();
    var external_backdrop: view_platform.ExternalBackdrop = .{};
    defer external_backdrop.deinit();
    if (std.fmt.allocPrint(allocator, "war/scenarios/{s}_battlefield.png", .{scenario.id})) |bf_rel| {
        defer allocator.free(bf_rel);
        if (raylib_app.loadPointTexture(allocator, package.path, bf_rel)) |bf_tex| {
            external_backdrop.battlefield = bf_tex;
            if (std.fmt.allocPrint(allocator, "war/scenarios/{s}_sky.png", .{scenario.id})) |sky_rel| {
                defer allocator.free(sky_rel);
                external_backdrop.sky = raylib_app.loadPointTexture(allocator, package.path, sky_rel) catch null;
            } else |_| {}
        } else |_| {}
    } else |_| {}
    rl.initAudioDevice();
    const device = rl.isAudioDeviceReady();
    defer if (device) rl.closeAudioDevice();
    var player = try audio.Platform.openForPlayback(init.io, allocator, package.path, device);
    defer player.deinit();
    const default_dir = if (init.environ_map.get("SUIKODEN_USER_DATA") == null) saves.defaultDirectory(allocator, init.environ_map) catch null else null;
    defer if (default_dir) |dir| allocator.free(dir);
    const preferences = settings.load(init, init.environ_map.get("SUIKODEN_USER_DATA") orelse default_dir);

    while (!rl.windowShouldClose()) {
        const input: session.Input = .{
            .up = rl.isKeyDown(.up) or rl.isKeyDown(.w),
            .down = rl.isKeyDown(.down) or rl.isKeyDown(.s),
            .left = rl.isKeyDown(.left) or rl.isKeyDown(.a),
            .right = rl.isKeyDown(.right) or rl.isKeyDown(.d),
            .confirm = rl.isKeyDown(.enter) or rl.isKeyDown(.space),
            .cancel = rl.isKeyDown(.backspace) or rl.isKeyDown(.escape),
            .target = rl.isKeyDown(.tab),
            .restart = rl.isKeyDown(.r),
        };
        try session_value.update(input);
        player.update(&session_value, preferences.musicVolume(), preferences.effectsVolume());
        rl.beginDrawing();
        defer rl.endDrawing();
        rl.clearBackground(.black);
        try platform.drawWithBackdrop(&model, &session_value.engine, session_value.command_index, "Press R to restart", &.{}, external_backdrop);
    }
}
