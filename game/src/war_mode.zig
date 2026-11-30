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

pub fn check(init: std.process.Init) !void {
    const allocator = init.gpa;
    const rules = try war.load(allocator, scenarios_data.zon);
    defer rules.deinit();
    const manifest = try content.load(allocator, manifest_data.zon);
    defer manifest.deinit();
    for (rules.value.scenarios) |scenario| {
        var battle = try session.Session.init(allocator, .{ .scenario = scenario, .rng = .{ .state = 1 } });
        defer battle.deinit();
        _ = try view.View.init(manifest.value, scenario.id);
    }
    const report = try zon.stringifyAlloc(allocator, .{ .schema = "suikoden-war-check/1", .scenarios = rules.value.scenarios.len });
    defer allocator.free(report);
    std.debug.print("{s}", .{report});
}

pub fn run(init: std.process.Init, selector_arg: ?[]const u8) !void {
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
        rl.beginDrawing();
        defer rl.endDrawing();
        rl.clearBackground(.black);
        try platform.draw(&model, &session_value.engine, session_value.command_index, "Press R to restart", &.{});
    }
}
