//! Optional graphics control: run the shipped shared S1 scene renderer on a
//! windowless macOS GL framebuffer using the user's real compiled S1 assets.
//! It is expressly not a renderer of the two S2 residents under test.
const std = @import("std");
const rl = @import("raylib");
const platform = @import("raylib_app");
const canvas = platform.completed_canvas;
const battle = @import("battle");
const frames = battle.s2_resident_list.loss_phase.frames;
const views = @import("platform_views");
const io = std.testing.io;

const CGL = struct {
    const Handle = ?*anyopaque;
    extern "c" fn CGLChoosePixelFormat([*]const u32, *Handle, *i32) i32;
    extern "c" fn CGLCreateContext(Handle, Handle, *Handle) i32;
    extern "c" fn CGLSetCurrentContext(Handle) i32;
    extern "c" fn CGLDestroyPixelFormat(Handle) i32;
    extern "c" fn CGLDestroyContext(Handle) i32;
    extern "c" fn dlsym(?*anyopaque, [*:0]const u8) ?*anyopaque;
    extern "c" fn LoadFontDefault() void;
    extern "c" fn UnloadFontDefault() void;
    fn symbol(name: [*:0]const u8) callconv(.c) ?*anyopaque {
        return dlsym(@ptrFromInt(std.math.maxInt(usize) - 1), name);
    }
    fn start() !Handle {
        var format: Handle = null;
        var count: i32 = 0;
        var context: Handle = null;
        // AllowOfflineRenderers, OpenGLProfile/3.2 core, GenericFloat
        // (Apple software renderer). No GLFW/Cocoa window or physical display.
        const attrs = [_]u32{ 96, 99, 0x3200, 70, 0x20400, 0 };
        if (CGLChoosePixelFormat(&attrs, &format, &count) != 0 or format == null) return error.NoSoftwareGL;
        defer _ = CGLDestroyPixelFormat(format);
        if (CGLCreateContext(format, null, &context) != 0 or context == null) return error.NoSoftwareGL;
        errdefer _ = CGLDestroyContext(context);
        if (CGLSetCurrentContext(context) != 0) return error.NoSoftwareGL;
        rl.setTraceLogLevel(.warning);
        rl.gl.rlLoadExtensions(@ptrCast(@constCast(&symbol)));
        rl.gl.rlglInit(640, 480);
        LoadFontDefault();
        return context;
    }
    fn stop(ctx: Handle) void {
        UnloadFontDefault();
        rl.gl.rlglClose();
        _ = CGLSetCurrentContext(null);
        _ = CGLDestroyContext(ctx);
    }
};
const Control = struct {
    journal: *canvas.Canvas,
    page: canvas.Submission,
    observed: u8 = 0,
    fn inspect(raw: *anyopaque, request: frames.Request) anyerror!void {
        const c: *Control = @ptrCast(@alignCast(raw));
        try std.testing.expectEqual(canvas.Source.shared_battle, (try c.journal.observe(c.page)).source);
        try std.testing.expectError(error.UnboundS2ResidentFrame, request.select(c.journal, c.page, 1));
        c.observed += 1;
    }
};
test "completed composed shared battle canvas copies both original rectangles but cannot release two actual S2 losses" {
    if (@import("builtin").os.tag != .macos) return error.SkipZigTest;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_FRAME_BATTLE") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    var d = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer d.close(io);
    var parsed = try battle.load(std.testing.allocator, try d.readFileAlloc(io, "trial.zon", a, .limited(8 * 1024 * 1024)));
    defer parsed.deinit();
    try std.testing.expect(parsed.value.s2_ordinary_formations == null);
    const items = @import("field").items;
    var rules = try items.load(std.testing.allocator, items.zon);
    defer rules.deinit();
    var party: [6]battle.Member = undefined;
    var state = try battle.State.init(parsed.value, rules.value, party[0..parsed.value.initialPartyCount()], 1);
    const ctx = try CGL.start();
    defer CGL.stop(ctx);
    const actors = try platform.loadPointTexture(a, path, "actors.png");
    defer rl.unloadTexture(actors);
    const floor = try platform.loadPointTexture(a, path, "floor.png");
    defer rl.unloadTexture(floor);
    const ground = try platform.loadPointTexture(a, path, "ground.png");
    defer rl.unloadTexture(ground);
    const effect = try platform.loadPointTexture(a, path, "spell_effects.png");
    defer rl.unloadTexture(effect);
    var left = try canvas.Canvas.init(320, 240);
    defer left.deinit();
    var right = try canvas.Canvas.init(320, 240);
    defer right.deinit();
    var dst = try platform.loadPointCanvas(1024, 512);
    defer rl.unloadRenderTexture(dst);
    // Marker only on DESTINATION: the source is the complete actual scene.
    const marker = rl.Color{ .r = 23, .g = 41, .b = 66, .a = 255 };
    rl.beginTextureMode(dst);
    rl.clearBackground(marker);
    rl.endTextureMode();
    const pair = canvas.PagePair{ .surfaces = .{ &left, &right } };
    const owned = [2]*canvas.Canvas{ &left, &right };
    var submitted: [2]canvas.Submission = undefined;
    for (owned, 0..) |target, i| {
        if (i == 1) {
            state.tick(.{ .confirm = true });
            try std.testing.expect(state.phase == .battle_menu);
        }
        const pass = try target.begin(pair, .{ .shared_battle = &state });
        errdefer target.abort(pass);
        try std.testing.expectError(error.IncompleteSceneCanvas, target.observe(.{ .canvas = target, .lifetime = target.lifetime, .serial = pass.serial }));
        try std.testing.expectError(error.AnotherCanvasDrawing, owned[i ^ 1].begin(pair, .{ .shared_battle = &state }));
        rl.clearBackground(.black);
        // Use the existing complete renderer, with its ordinary coordinates
        // scaled into a real 320x240 target. These are two legal S1 states.
        rl.gl.rlPushMatrix();
        rl.gl.rlScalef(0.5, 0.5, 1);
        views.battle_trial_view.draw(&.{}, state, actors, floor, ground, effect, null);
        rl.gl.rlPopMatrix();
        submitted[i] = try target.finish(pass);
    }
    // The first selected page was NOT the most recently rendered one.
    var hashes: [2][2][32]u8 = undefined;
    for (owned, 0..) |target, i| {
        const which: u1 = @intCast(i);
        const last = submitted[i];
        try std.testing.expectError(error.StaleCanvasPass, target.observe(submitted[i ^ 1]));
        const observed = try target.observe(last);
        try std.testing.expect(observed.owner == @as(*const anyopaque, @ptrCast(&state)) and observed.page == which and observed.width == 320 and observed.height == 240);
        var palette: std.AutoHashMapUnmanaged(u32, void) = .empty;
        var read = try target.read(last);
        defer read.deinit();
        for (0..240) |y| for (read.row(y)) |px| try palette.put(a, @bitCast(px), {});
        try std.testing.expect(palette.count() > 64);
        try std.testing.expectError(error.UnboundCanvasTransfer, target.copy(last, which ^ 1, frames.moves(which ^ 1), &dst));
        const got = try target.copy(last, which, frames.moves(which), &dst);
        try std.testing.expect(got.source.canvas == target and got.source.serial == last.serial and got.page == which and got.destination_texture == dst.texture.id);
        hashes[i] = got.rgba_hashes;
        try std.testing.expect(!std.mem.eql(u8, &hashes[i][0], &hashes[i][1]));
        try std.testing.expectError(error.UnboundCanvasTransfer, target.copy(last, which, frames.moves(which), &dst));

        // Independent top-left oracle: flip the real GL images with Raylib,
        // never the tested row helper. Check every pixel, including unchanged
        // destination words around all four edges.
        var orig = try rl.loadImageFromTexture(target.gpu.texture);
        defer rl.unloadImage(orig);
        var dest = try rl.loadImageFromTexture(dst.texture);
        defer rl.unloadImage(dest);
        rl.imageFlipVertical(&orig);
        rl.imageFlipVertical(&dest);
        const src: [*]const u32 = @ptrCast(@alignCast(orig.data));
        const out: [*]const u32 = @ptrCast(@alignCast(dest.data));
        for (0..512) |y| for (0..1024) |x| {
            const expected: u32 = if (y >= 256 and y < 496 and x >= 576 and x < 896) src[(y - 256) * 320 + x - 576] else @bitCast([4]u8{ marker.r, marker.g, marker.b, marker.a });
            if (out[y * 1024 + x] != expected) return error.IncorrectDrawPageCopy;
        };
        std.debug.print("shared battle {s}: page {d}, {d} real RGBA colors; left {s} right {s}\n", .{ state.content.encounters[state.encounter].id, which, palette.count(), std.fmt.bytesToHex(hashes[i][0], .lower), std.fmt.bytesToHex(hashes[i][1], .lower) });
    }
    try std.testing.expect(!std.meta.eql(hashes[0], hashes[1]));
    var control = Control{ .journal = &right, .page = submitted[1] };
    try @import("s2_ordinary_enemy_contact.zig").observeLossCapture(.{ .context = &control, .inspect = Control.inspect });
    try std.testing.expectEqual(@as(u8, 2), control.observed);
    const p = try right.begin(pair, .{ .shared_battle = &state });
    right.abort(p);
    try std.testing.expectError(error.StaleCanvasPass, right.observe(submitted[1]));
    try std.testing.expectError(error.IncompleteSceneCanvas, right.observe(.{ .canvas = &right, .lifetime = p.lifetime, .serial = p.serial }));
    _ = try left.observe(submitted[0]);
}
