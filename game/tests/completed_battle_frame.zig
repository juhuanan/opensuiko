//! Optional graphics control: run the shipped shared S1 scene renderer on a
//! windowless macOS GL framebuffer using the user's real compiled S1 assets.
//! It is expressly not a renderer of the two S2 residents under test.
const std = @import("std");
const rl = @import("raylib");
const platform = @import("raylib_app");
const canvas = platform.completed_canvas;
const battle = @import("battle");
const s2_research = @import("s2_research/root.zig");
const frames = s2_research.resident_list.loss_phase.frames;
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
        views.battle_trial_view.draw(&.{}, &state, actors, floor, ground, effect, null);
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

const Resident = s2_research.resident_list;
const material = Resident.loss_phase.material;
const fv = @import("s2_research/s2_material_view.zig");
const wf = @import("s2_ordinary_formations");
const Sha = std.crypto.hash.sha2.Sha256;
const MaterialProbe = struct {
    dir: std.Io.Dir,
    samples: u8 = 0,
    poses: u8 = 0,
    overlaps: usize = 0,
    fn rgba(w: u16) [4]u8 {
        return if (w == 0) @splat(0) else .{ @intCast((w & 31) * 255 / 31), @intCast(((w >> 5) & 31) * 255 / 31), @intCast(((w >> 10) & 31) * 255 / 31), 255 };
    }
    fn asHex(bytes: []const u8) [64]u8 {
        var h: [32]u8 = undefined;
        Sha.hash(bytes, &h, .{});
        return std.fmt.bytesToHex(h, .lower);
    }
    fn checkWhole(r: *const wf.actor_material.Loaded) !void {
        // Independent renderer-free source reader visited each original bank.
        const expected: []const u8 = switch (r.material.identity) {
            .active => |x| switch (x.cid) {
                1 => "70b3fe92e96a22a4c7dc886341a270a8ac66d3fdc9e850f2c97b37b918b1524b",
                80 => "54a7320869a15d6af5458c16732b1ca0ba972011bb436a36c51fd1817cd6cd72",
                else => return error.WrongOriginalBank,
            },
            .enemy => |x| switch (x.record) {
                0x34e34 => "a958b6d4c1df316814a992d824fc4ad808a3f5e620dfcbadd66b6ea0717062ed",
                0x37340 => "7760527f4c30ff0fd6be8ea06fd14d57e6e561cf14334fb65e87f19b8ee69704",
                0x42124 => "1bf4d280b07b3d1743b967092f88d2a7be9b08d6e8f64302fa212cd4c9823c03",
                0x4690c => "03d8001bbcb74e3732391e9a48d0f266d4f8a578e411794d0974c4545d86fcec",
                else => return error.WrongOriginalBank,
            },
        };
        try std.testing.expectEqualStrings(expected, &asHex(r.bytes));
        try std.testing.expectError(error.InvalidS2ActorWords, wf.actor_material.Loaded.open(r.material, r.bytes[2..]));
    }
    fn inspect(raw: *anyopaque, q: *Resident, h: *const Resident.loss_phase.Handoff, request: frames.Request) anyerror!void {
        const p: *MaterialProbe = @ptrCast(@alignCast(raw));
        const a = std.testing.allocator;
        const vb = q.source.b.area.region == 1;
        const scene = try material.describe(h, q, request);
        const before = q.draws.*;
        try std.testing.expect(scene.len == if (vb) @as(u8, 5) else 4);
        try std.testing.expectEqual(@as(u32, if (vb) 0x294a8 else 0x37cd4), scene.descriptor);
        var stale = request;
        stale.generation += 1;
        try std.testing.expectError(error.StaleS2MaterialPublication, material.describe(h, q, stale));
        const body = &q.runtime.actors[0];
        const old_frame = body.frame;
        body.frame +%= 1;
        {
            defer body.frame = old_frame;
            try std.testing.expectError(error.StaleS2PartyCorpse, material.describe(h, q, request));
        }
        var assets = try material.Assets.load(&scene, io, p.dir, a);
        defer assets.deinit();
        try std.testing.expectEqual(@as(u8, 4), assets.count);
        for (assets.actors[0..assets.count]) |*r| try checkWhole(r);
        try std.testing.expectEqualStrings(if (vb) "806a0dafbb8c13bbdac71344e4c1b54d9f10b93ccee918e50760764ffbf2e511" else "dd6f151032d193ddec926b0ce9871c676b2513a0fba71823309b198971e058c2", &std.fmt.bytesToHex(scene.backdrop.source_digest, .lower));
        try std.testing.expectEqualStrings(if (vb) "84d985bab111b630d52669fddac0b4717578337469894d04cbd00d748ce2794a" else "9b16a66fecab57eaaaced8af352cdde4ed7b26d977df6a4c18faeae9c44f9230", &asHex(assets.ground.bytes));
        try std.testing.expectError(error.UnboundS2Backdrop, wf.backdrop.Ready.open(scene.backdrop, assets.ground.bytes[2..]));
        const corrupt = try a.dupe(u8, assets.ground.bytes);
        defer a.free(corrupt);
        corrupt[0] ^= 1;
        try std.testing.expectError(error.UnboundS2Backdrop, wf.backdrop.Ready.open(scene.backdrop, corrupt));
        var wrong = scene;
        wrong.actors[0].material = scene.actors[1].material;
        try std.testing.expectError(error.StaleS2MaterialPublication, assets.actor(&wrong, 0));
        try std.testing.expectEqual(if (vb) @as(u16, 0x0462) else 0x2d49, try assets.ground.texel(.terrain, 0, 0, 36, 54));
        try std.testing.expectEqual(if (vb) @as(u16, 0x3def) else 0x312a, try assets.ground.texel(.secondary, 0, 0, 36, 54));
        try std.testing.expectEqual(@as(?u16, if (vb) 0x4e94 else 0x396b), try assets.ground.cellTexel(.terrain, 0, if (vb) 0 else 4, if (vb) 0 else 7));
        if (vb) try std.testing.expectEqual(@as(?u16, null), try assets.ground.cellTexel(.terrain, 1, 0, 0));
        if (!vb) {
            const props = scene.backdrop.decoration.?.placements;
            try std.testing.expectEqual(@as(i16, 284), props[0].location().terrain_vertex);
            try std.testing.expectEqual([3]i16{ -260, 192, 0 }, props[1].location().absolute);
        }
        // Separate material surface for each genuine, published pose. This is
        // never submitted as the 320x240 battle scene or used for loss capture.
        for (scene.items(), 0..) |r, i| {
            const native = try assets.actor(&scene, @intCast(i));
            if (i < 2) try std.testing.expect(r.sprite.sequence == 3 and r.piece.id == @as(u8, if (i == 0) 23 else 24));
            var pose = try fv.Pose.load(a, &scene, &assets, @intCast(i));
            defer pose.deinit();
            const w: usize = pose.size[0] + 4;
            const ht: usize = pose.size[1] + 4;
            const expected = try a.alloc([4]u8, w * ht);
            defer a.free(expected);
            @memset(expected, @splat(0));
            for (r.piece.parts, 0..) |part, idx| {
                const b = try native.partWords(r.piece.id, idx);
                const left: usize = @intCast(2 + @as(i32, part.origin[0]) - r.piece.origin[0]);
                const top: usize = @intCast(2 + @as(i32, part.origin[1]) - r.piece.origin[1]);
                for (0..part.size[1]) |y| for (0..part.size[0]) |x| {
                    const word = std.mem.readInt(u16, b[(y * @as(usize, part.size[0]) + x) * 2 ..][0..2], .little);
                    if (word != 0) {
                        const dest = &expected[(top + y) * w + left + x];
                        if (dest[3] != 0) p.overlaps += 1;
                        dest.* = rgba(word);
                    }
                };
            }
            const fbo = try platform.loadPointCanvas(@intCast(w), @intCast(ht));
            defer rl.unloadRenderTexture(fbo);
            rl.beginTextureMode(fbo);
            rl.clearBackground(.blank);
            pose.draw(2 - @as(i32, pose.origin[0]), 2 - @as(i32, pose.origin[1]));
            rl.endTextureMode();
            var img = try rl.loadImageFromTexture(fbo.texture);
            defer rl.unloadImage(img);
            rl.imageFlipVertical(&img);
            const actual: [*]const [4]u8 = @ptrCast(img.data);
            try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(expected), std.mem.sliceAsBytes(actual[0 .. w * ht]));
            std.debug.print("S2 material {s} actor{d} seq{d}/frame{d}/piece{d} anchor={any} {d}x{d} RGBA {s}\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", i, r.sprite.sequence, r.sprite.frame, r.piece.id, r.piece.origin, pose.size[0], pose.size[1], &asHex(std.mem.sliceAsBytes(expected)) });
            p.poses += 1;
        }
        // Draw actual sampled native terrain + secondary tiles into separate
        // targets, not the projected battlefield or a generated stand-in floor.
        for ([_]bool{ false, true }) |secondary| {
            const ix: usize = if (secondary) (if (vb) @as(usize, 5) else 18) else 0;
            const tile = (try fv.Tile.load(a, &scene, &assets, secondary, ix)) orelse return error.MissingOriginalTile;
            defer tile.deinit();
            const fbo = try platform.loadPointCanvas(32, 32);
            defer rl.unloadRenderTexture(fbo);
            rl.beginTextureMode(fbo);
            rl.clearBackground(.blank);
            tile.draw(0, 0);
            rl.endTextureMode();
            var img = try rl.loadImageFromTexture(fbo.texture);
            defer rl.unloadImage(img);
            rl.imageFlipVertical(&img);
            const actual: [*]const [4]u8 = @ptrCast(img.data);
            for (0..32) |y| for (0..32) |x| {
                const native = (try assets.ground.cellTexel(if (secondary) .secondary else .terrain, ix, @intCast(x), @intCast(y))) orelse return error.MissingOriginalTile;
                try std.testing.expectEqual(rgba(native), actual[y * 32 + x]);
            };
        }
        try std.testing.expect(before.cursor == q.draws.cursor and before.bios_state == q.draws.bios_state and h.phase == .frame_capture and q.stage == .loss_cleanup);
        p.samples += 1;
    }
};

test "published S2 resident pieces and native backdrop cells draw on the shared offscreen backend without a false complete frame" {
    if (@import("builtin").os.tag != .macos) return error.SkipZigTest;
    const a = std.testing.allocator;
    const root = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_MATERIAL_RENDER") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(root);
    var d = try std.Io.Dir.cwd().openDir(io, root, .{});
    defer d.close(io);
    var battle_dir = try d.openDir(io, "battle", .{});
    defer battle_dir.close(io);
    const context = try CGL.start();
    defer CGL.stop(context);
    var probe = MaterialProbe{ .dir = battle_dir };
    try @import("s2_ordinary_enemy_contact.zig").observeLossCapture(.{ .context = &probe, .materials = MaterialProbe.inspect });
    try std.testing.expect(probe.samples == 2 and probe.poses == 9 and probe.overlaps > 0);
}

const ProjectedProbe = struct {
    dir: std.Io.Dir,
    samples: u8 = 0,
    pixels: [2][32]u8 = undefined,
    fn updateInt(d: *Sha, comptime T: type, value: T) void {
        var buf: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(T, &buf, value, .little);
        d.update(&buf);
    }
    fn inspect(raw: *anyopaque, q: *Resident, h: *const Resident.loss_phase.Handoff, request: frames.Request) anyerror!void {
        const self: *ProjectedProbe = @ptrCast(@alignCast(raw));
        const a = std.testing.allocator;
        const vb = q.source.b.area.region == 1;
        const before = q.draws.*;
        const scene = try material.describe(h, q, request);
        var assets = try material.Assets.load(&scene, io, self.dir, a);
        defer assets.deinit();
        var floor = try fv.Primary.load(a, h, q, request, &assets);
        defer floor.deinit();
        const P = material.primary;
        const got = floor.plan.counts;
        const want: P.Counts = if (vb) .{ .rectangles = 64, .coarse_rejected = 30, .empty = 44, .culled = 1, .offscreen_x = 3, .gt4 = 84, .gt3 = 4 } else .{ .rectangles = 120, .coarse_rejected = 68, .empty = 16, .offscreen_x = 24, .gt4 = 168 };
        try std.testing.expectEqualDeep(want, got);
        var hash = Sha.init(.{});
        for (floor.plan.packets) |p| {
            updateInt(&hash, u16, p.cell);
            updateInt(&hash, u16, p.issued);
            hash.update(&.{ @intCast(p.kind.count()), p.page, p.clut, p.bucket });
            for (p.points[0..p.kind.count()]) |pt| {
                updateInt(&hash, i16, pt.xy[0]);
                updateInt(&hash, i16, pt.xy[1]);
                updateInt(&hash, u16, pt.sz);
                hash.update(&pt.uv);
            }
        }
        // An independent reader of the two original area overlays decoded
        // their geometry/CLUT independently and walked linked OT buckets.
        const expected = if (vb) @as([]const u8, "ae27d7e06da61215f97fc212c00138411bd1196856dd696e790dd647ca5b011d") else "cefd040eaf09e420da487c0950d103d7addd1a28ef56a2891d06d1dbcee192ca";
        try std.testing.expectEqualStrings(expected, &std.fmt.bytesToHex(hash.finalResult(), .lower));
        var bad = request;
        bad.generation += 1;
        try std.testing.expectError(error.StaleS2MaterialPublication, floor.plan.ensureLive(h, q, bad, &assets));
        const parent = q.cam.current;
        q.cam.current[0][0] += 1;
        {
            defer q.cam.current = parent;
            try std.testing.expectError(error.UnboundS2GroundCamera, floor.plan.ensureLive(h, q, request, &assets));
        }
        var alias = assets;
        try std.testing.expectError(error.StaleS2MaterialPublication, floor.plan.ensureLive(h, q, request, &alias));
        const texture = try platform.loadPointCanvas(320, 240);
        defer rl.unloadRenderTexture(texture);
        rl.beginTextureMode(texture);
        {
            defer rl.endTextureMode();
            rl.clearBackground(.blank);
            try floor.drawUnlit(h, q, request, &assets);
        }
        var image = try rl.loadImageFromTexture(texture.texture);
        defer rl.unloadImage(image);
        rl.imageFlipVertical(&image);
        const data: [*]const [4]u8 = @ptrCast(image.data);
        const samples = if (vb) [_][3]u16{ .{ 62, 136, 0x216c }, .{ 153, 150, 0x256b }, .{ 12, 174, 0x0442 }, .{ 41, 174, 0x298c }, .{ 179, 174, 0x298d }, .{ 202, 174, 0x1908 } } else [_][3]u16{ .{ 111, 55, 0x2529 }, .{ 279, 55, 0x1cc6 }, .{ 259, 72, 0x18a5 }, .{ 279, 72, 0x14a5 }, .{ 41, 94, 0x314b }, .{ 232, 94, 0x316a } };
        for (samples) |s| try std.testing.expectEqual(MaterialProbe.rgba(s[2]), data[@as(usize, s[1]) * 320 + s[0]]);
        var covered: usize = 0;
        for (data[0 .. 320 * 240]) |px| {
            if (px[3] != 0) covered += 1;
        }
        try std.testing.expect(covered > 1000 and covered < 320 * 240);
        // DA33C's 8×4 secondary sheet uses the projected horizon and wraps
        // horizontally. Check every texel on a separate surface before
        // composing the same two unlit materials; don't equate that surface
        // with a completed page of the original game.
        var back = try fv.Secondary.load(a, &floor, h, q, request, &assets);
        defer back.deinit();
        try std.testing.expectEqual([2]i32{ 0, 0 }, back.geometry.xy);
        try std.testing.expectEqual([2]u8{ 0, 93 }, back.geometry.scroll);
        try std.testing.expectEqual(@as(u8, 35), back.geometry.height);
        const backdrop = try platform.loadPointCanvas(320, 240);
        defer rl.unloadRenderTexture(backdrop);
        rl.beginTextureMode(backdrop);
        {
            defer rl.endTextureMode();
            rl.clearBackground(.blank);
            try back.drawUnlit(&floor, h, q, request, &assets);
        }
        var back_pixels = try rl.loadImageFromTexture(backdrop.texture);
        defer rl.unloadImage(back_pixels);
        rl.imageFlipVertical(&back_pixels);
        const bg_px: [*]const [4]u8 = @ptrCast(back_pixels.data);
        for (0..240) |yy| for (0..320) |xx| {
            const expected_pixel: [4]u8 = if (yy >= 35) @splat(0) else pixel: {
                const u = xx % 256;
                const v = yy + 93;
                const word = (try assets.ground.cellTexel(.secondary, (v / 32) * 8 + u / 32, @intCast(u % 32), @intCast(v % 32))) orelse return error.MissingOriginalTile;
                break :pixel MaterialProbe.rgba(word);
            };
            try std.testing.expectEqual(expected_pixel, bg_px[yy * 320 + xx]);
        };
        rl.beginTextureMode(backdrop);
        {
            defer rl.endTextureMode();
            try floor.drawUnlit(h, q, request, &assets);
        }
        var layers = try rl.loadImageFromTexture(backdrop.texture);
        defer rl.unloadImage(layers);
        rl.imageFlipVertical(&layers);
        const mixed: [*]const [4]u8 = @ptrCast(layers.data);
        for (0..320 * 240) |i| try std.testing.expectEqual(if (data[i][3] != 0) data[i] else bg_px[i], mixed[i]);
        var raw_anchors: [12]P.Plan.Anchor = undefined;
        for (0..scene.len) |i| {
            raw_anchors[i] = try floor.plan.actorAnchor(h, q, request, &assets, @intCast(i));
            try std.testing.expect(raw_anchors[i].depth >= 7 and raw_anchors[i].depth <= 498);
        }
        const d0 = q.view.rows[0].depth_inputs;
        q.view.rows[0].depth_inputs = null;
        {
            defer q.view.rows[0].depth_inputs = d0;
            try std.testing.expectError(error.UnboundS2DrawableAnchor, floor.plan.actorAnchor(h, q, request, &assets, 0));
        }
        if (vb) {
            try std.testing.expectError(error.UnboundS2Decoration, floor.plan.authoredPropAnchor(h, q, request, &assets, 0));
        } else {
            const first = try floor.plan.authoredPropAnchor(h, q, request, &assets, 0);
            const second = try floor.plan.authoredPropAnchor(h, q, request, &assets, 1);
            try std.testing.expectEqual([2]i16{ 95, 10 }, first.xy);
            try std.testing.expectEqual(@as(u16, 1272), first.sz);
            try std.testing.expectEqual([2]i16{ 73, 2 }, second.xy);
            try std.testing.expectEqual(@as(u16, 1335), second.sz);
            try std.testing.expectError(error.UnboundS2Decoration, floor.plan.authoredPropAnchor(h, q, request, &assets, 2));
        }
        std.debug.print("S2 source geometry: secondary {d}x{d}; {d} published actor anchors {any}; composed unlit RGBA {s} (not native lighting, prop or actor draw)\n", .{ 320, back.geometry.height, scene.len, raw_anchors[0..scene.len], &MaterialProbe.asHex(std.mem.sliceAsBytes(mixed[0 .. 320 * 240])) });
        Sha.hash(std.mem.sliceAsBytes(data[0 .. 320 * 240]), &self.pixels[self.samples], .{});
        std.debug.print("S2 primary material {s}: {d} GT4 + {d} GT3, {d}/{d} work blocks, {d} real nontransparent pixels, RGBA {s}; not a completed resident frame\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", got.gt4, got.gt3, got.rectangles - got.coarse_rejected, got.rectangles, covered, std.fmt.bytesToHex(self.pixels[self.samples], .lower) });
        try std.testing.expect(before.cursor == q.draws.cursor and before.bios_state == q.draws.bios_state and h.phase == .frame_capture and q.stage == .loss_cleanup);
        self.samples += 1;
    }
};
test "native primary terrain projects actual ordinary mesh on two resident offscreen passes while final scene stays unbound" {
    if (@import("builtin").os.tag != .macos) return error.SkipZigTest;
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_PROJECTED_TERRAIN") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    var d = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer d.close(io);
    var dir = try d.openDir(io, "battle", .{});
    defer dir.close(io);
    const ctx = try CGL.start();
    defer CGL.stop(ctx);
    var probe = ProjectedProbe{ .dir = dir };
    try @import("s2_ordinary_enemy_contact.zig").observeLossCapture(.{ .context = &probe, .materials = ProjectedProbe.inspect });
    try std.testing.expect(probe.samples == 2 and !std.mem.eql(u8, &probe.pixels[0], &probe.pixels[1]));
}

test "native primary terrain projection rejects previous material-only packages without rejecting their source actor and cell material" {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_PREVIOUS_TERRAIN") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(path);
    var d = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer d.close(io);
    var dir = try d.openDir(io, "battle", .{});
    defer dir.close(io);
    const bytes = try dir.readFileAlloc(io, "trial.zon", a, .limited(8 * 1024 * 1024));
    defer a.free(bytes);
    var parsed = try battle.load(a, bytes);
    defer parsed.deinit();
    const cat = parsed.value.s2_ordinary_formations orelse return error.MissingOriginalMaterial;
    var count: usize = 0;
    for (cat.areas) |area| for (area.grounds) |*g| {
        const m = if (g.material) |*material_source| material_source else continue;
        const ready = try wf.backdrop.Ready.load(m, io, dir, a);
        defer a.free(ready.bytes);
        try std.testing.expect(m.native_cells != null and m.native_topology == null and m.native_secondary == null);
        try std.testing.expect((try ready.cellTexel(.terrain, 0, 0, 0)) != null);
        try std.testing.expectError(error.UnboundS2BackdropTopology, ready.face(.terrain, 0));
        try std.testing.expectError(error.UnboundS2SecondaryProjection, ready.secondaryGeometry(0, 0, .{ 160, 120 }));
        count += 1;
    };
    try std.testing.expectEqual(@as(usize, 2), count);
}

const LitTerrainProbe = struct {
    dir: std.Io.Dir,
    count: u8 = 0,
    images: [2][32]u8 = undefined,

    fn inspect(raw: *anyopaque, q: *Resident, h: *const Resident.loss_phase.Handoff, request: frames.Request) anyerror!void {
        const self: *LitTerrainProbe = @ptrCast(@alignCast(raw));
        const a = std.testing.allocator;
        const vb = q.source.b.area.region == 1;
        const before = q.draws.*;
        const scene = try material.describe(h, q, request);
        var assets = try material.Assets.load(&scene, io, self.dir, a);
        defer assets.deinit();
        var primary = try fv.Primary.load(a, h, q, request, &assets);
        defer primary.deinit();
        var secondary = try fv.Secondary.load(a, &primary, h, q, request, &assets);
        defer secondary.deinit();
        // These two controlled renderer runs start with the original cold
        // graphics initialization. No accepted draw with a missing prior.
        var prior: material.terrain_light.Prior = .{};
        try std.testing.expectError(error.UnboundS2PreviousLight, fv.AreaLit.load(a, &primary, h, q, request, &assets, &prior));
        prior = material.terrain_light.Prior.afterGraphicsReset();
        var lit = try fv.AreaLit.load(a, &primary, h, q, request, &assets, &prior);
        defer lit.deinit();
        try std.testing.expectEqual(if (vb) @as(u32, 0x29644) else 0x37e80, lit.source.source.descriptor);
        try std.testing.expectEqual(@as([3]u8, @splat(120)), lit.source.secondaryTint());
        var normals = Sha.init(.{});
        var packets = Sha.init(.{});
        var nonflat: u16 = 0;
        var varying: u16 = 0;
        for (lit.source.normals) |n| {
            if (!std.meta.eql(n, [3]i16{ 0, 0, 4096 })) nonflat += 1;
            for (n) |coord| ProjectedProbe.updateInt(&normals, i16, coord);
        }
        for (primary.plan.packets) |p| {
            var varied = false;
            for (p.points[0..p.kind.count()]) |v| {
                const color = lit.source.colors[v.vertex];
                packets.update(&color);
                if (!std.meta.eql(color, lit.source.colors[p.points[0].vertex])) varied = true;
            }
            if (varied) varying += 1;
        }
        try std.testing.expectEqual(if (vb) @as(u16, 146) else 57, nonflat);
        try std.testing.expectEqual(if (vb) @as(u16, 79) else 18, varying);
        const nh = std.fmt.bytesToHex(normals.finalResult(), .lower);
        const ch = std.fmt.bytesToHex(packets.finalResult(), .lower);
        try std.testing.expectEqualStrings(if (vb) "fdbf0d327f9695ecbb737b2de834d8eb9fd93c5c90c1b363c8b3fed9d46a5011" else "4b7c9d645e0692ea3e2a3090e5184316b01ad8e242d27e0ca8b4a061d289202b", &nh);
        try std.testing.expectEqualStrings(if (vb) "d58bbe72c452d900da6a41030ac9a2f1c225719a3ce56b43fcc7a78a5df84be4" else "c5351bfa919f1b6af271edbfe5975e2a6da4ec8b2d185919385f1e00bace50f4", &ch);
        const oldprior = prior;
        prior.third.?.column[0] = 1;
        try std.testing.expectError(error.StaleS2TerrainLighting, lit.source.ensureLive(&primary.plan, h, q, request, &assets));
        prior = oldprior;
        var stale = request;
        stale.generation += 1;
        try std.testing.expectError(error.StaleS2MaterialPublication, lit.source.ensureLive(&primary.plan, h, q, stale, &assets));
        const target = try platform.loadPointCanvas(320, 240);
        defer rl.unloadRenderTexture(target);
        rl.beginTextureMode(target);
        {
            defer rl.endTextureMode();
            rl.clearBackground(.blank);
            try lit.draw(&primary, null, h, q, request, &assets);
        }
        var fg = try rl.loadImageFromTexture(target.texture);
        defer rl.unloadImage(fg);
        rl.imageFlipVertical(&fg);
        const fg_px: [*]const [4]u8 = @ptrCast(fg.data);
        // Geometrically interior original samples, with original palette words
        // and independent software projection/shade. Includes sloped VB17.
        const samples = if (vb) [_][3]u16{ .{ 56, 123, 0x214a }, .{ 46, 144, 0x258c }, .{ 116, 117, 0x216b } } else [_][3]u16{ .{ 241, 51, 0x18a4 }, .{ 216, 57, 0x0c63 }, .{ 111, 54, 0x18c6 } };
        for (samples) |s| try std.testing.expectEqual(MaterialProbe.rgba(s[2]), fg_px[@as(usize, s[1]) * 320 + s[0]]);
        rl.beginTextureMode(target);
        {
            defer rl.endTextureMode();
            rl.clearBackground(.blank);
            try lit.draw(&primary, &secondary, h, q, request, &assets);
        }
        var composed = try rl.loadImageFromTexture(target.texture);
        defer rl.unloadImage(composed);
        rl.imageFlipVertical(&composed);
        const px: [*]const [4]u8 = @ptrCast(composed.data);
        var covered: u32 = 0;
        var ground_pixels: u32 = 0;
        for (0..240) |y| for (0..320) |x| {
            const i = y * 320 + x;
            var want: [4]u8 = @splat(0);
            if (fg_px[i][3] != 0) {
                ground_pixels += 1;
                want = fg_px[i];
            } else if (y < 35) {
                const u = x % 256;
                const v = y + 93;
                const word = (try assets.ground.cellTexel(.secondary, (v / 32) * 8 + u / 32, @intCast(u % 32), @intCast(v % 32))) orelse return error.MissingOriginalTile;
                if (word != 0) {
                    var combined: u16 = 0;
                    for ([_]u4{ 0, 5, 10 }) |shift| combined |= ((((word >> shift) & 31) * 120) >> 7) << shift;
                    want = MaterialProbe.rgba(combined);
                    want[3] = 255; // opaque even if quantized RGB is black
                }
            }
            try std.testing.expectEqual(want, px[i]);
            if (px[i][3] != 0) covered += 1;
        };
        try std.testing.expectEqual(if (vb) @as(u32, 40176) else 60536, ground_pixels);
        Sha.hash(std.mem.sliceAsBytes(px[0 .. 320 * 240]), &self.images[self.count], .{});
        std.debug.print("S2 ordinary area light {s}: {d} normals, {d} nonflat; {d}/{d} varied-color primitives; {d} ground and {d} composed opaque pixels, RGBA {s}. Stage setup, not a final frame.\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", lit.source.normals.len, nonflat, varying, primary.plan.packets.len, ground_pixels, covered, std.fmt.bytesToHex(self.images[self.count], .lower) });
        try std.testing.expect(before.cursor == q.draws.cursor and before.bios_state == q.draws.bios_state and h.phase == .frame_capture and q.stage == .loss_cleanup);
        self.count += 1;
    }
};
test "ordinary source lighting modulates two real primary meshes and their own secondary bands" {
    if (@import("builtin").os.tag != .macos) return error.SkipZigTest;
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_LIT_TERRAIN") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(path);
    var d = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer d.close(io);
    var dir = try d.openDir(io, "battle", .{});
    defer dir.close(io);
    const ctx = try CGL.start();
    defer CGL.stop(ctx);
    var probe = LitTerrainProbe{ .dir = dir };
    try @import("s2_ordinary_enemy_contact.zig").observeLossCapture(.{ .context = &probe, .materials = LitTerrainProbe.inspect });
    try std.testing.expect(probe.count == 2 and !std.mem.eql(u8, &probe.images[0], &probe.images[1]));
}
test "ordinary source lighting refuses older valid projected material with no normal constructor" {
    const a = std.testing.allocator;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_PREVIOUS_LIGHT") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(path);
    var d = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer d.close(io);
    var dir = try d.openDir(io, "battle", .{});
    defer dir.close(io);
    const bytes = try dir.readFileAlloc(io, "trial.zon", a, .limited(8 * 1024 * 1024));
    defer a.free(bytes);
    var parsed = try battle.load(a, bytes);
    defer parsed.deinit();
    const cat = parsed.value.s2_ordinary_formations orelse return error.NoOldFormations;
    var count: usize = 0;
    for (cat.areas) |area| for (area.grounds) |*g| {
        const m = if (g.material) |*v| v else continue;
        const ready = try wf.backdrop.Ready.load(m, io, dir, a);
        defer a.free(ready.bytes);
        try std.testing.expect(m.native_topology != null);
        try std.testing.expectError(error.UnboundS2TerrainLighting, ready.areaLight());
        _ = try ready.workRect(0);
        count += 1;
    };
    try std.testing.expectEqual(@as(usize, 2), count);
}

const ActorStageProbe = struct {
    dir: std.Io.Dir,
    seen: u8 = 0,
    hashes: [2][32]u8 = undefined,

    fn inspect(raw: *anyopaque, q: *Resident, h: *const Resident.loss_phase.Handoff, request: frames.Request) anyerror!void {
        const self: *ActorStageProbe = @ptrCast(@alignCast(raw));
        const a = std.testing.allocator;
        const vb = q.source.b.area.region == 1;
        const before = q.draws.*;
        const history = q.ordinal;
        const scene = try material.describe(h, q, request);
        var assets = try material.Assets.load(&scene, io, self.dir, a);
        defer assets.deinit();
        var primary = try fv.Primary.load(a, h, q, request, &assets);
        defer primary.deinit();
        var secondary = try fv.Secondary.load(a, &primary, h, q, request, &assets);
        defer secondary.deinit();
        var prior = material.terrain_light.Prior.afterGraphicsReset();
        var lit = try fv.AreaLit.load(a, &primary, h, q, request, &assets, &prior);
        defer lit.deinit();
        var initial: fv.ActorStage.Prior = .{};
        try std.testing.expectError(error.UnboundS2ActorPagePrior, fv.ActorStage.load(a, &primary, h, q, request, &assets, &initial));
        initial = .afterGraphicsReset(q, request.generation, request.visit + 1);
        try std.testing.expectError(error.StaleS2ActorPagePrior, fv.ActorStage.load(a, &primary, h, q, request, &assets, &initial));
        // Original controlled party supplied to the numerical list. Source
        // physical save order determines PLAY allocation, not current HP.
        initial = .afterGraphicsReset(q, request.generation, request.visit);
        var stage = try fv.ActorStage.load(a, &primary, h, q, request, &assets, &initial);
        defer stage.deinit();
        try std.testing.expectEqual(if (vb) @as(usize, 5) else 6, stage.primitives.len);
        var stale = request;
        stale.generation += 1;
        try std.testing.expectError(error.StaleS2MaterialPublication, stage.draw(&lit, &primary, &secondary, h, q, stale, &assets));
        const saved = initial.reset;
        initial.reset = null;
        try std.testing.expectError(error.StaleS2ActorSubmission, stage.draw(&lit, &primary, &secondary, h, q, request, &assets));
        initial.reset = saved;
        try std.testing.expectEqual(if (vb) [2]u8{ 0, 1 } else [2]u8{ 1, 4 }, stage.physical_party);
        const canvas_tex = try platform.loadPointCanvas(320, 240);
        defer rl.unloadRenderTexture(canvas_tex);
        rl.beginTextureMode(canvas_tex);
        {
            defer rl.endTextureMode();
            rl.clearBackground(.blank);
            try lit.draw(&primary, &secondary, h, q, request, &assets);
        }
        var base = try rl.loadImageFromTexture(canvas_tex.texture);
        defer rl.unloadImage(base);
        rl.imageFlipVertical(&base);
        const terrain: [*]const [4]u8 = @ptrCast(base.data);
        const want = try a.dupe([4]u8, terrain[0 .. 320 * 240]);
        defer a.free(want);
        // Independent original source rows + raw page-allocation/camera
        // replay. Columns are compact, subpiece, physical texture slot,
        // upper-left/visible extent and main OT. Prior GL terrain is kept
        // under all transparent source words. Neither dimensions nor offsets
        // here are copied from our new Quad or its sorting implementation.
        const Check = struct { id: u8, part: u8, slot: u8, x: u16, y: u16, w: u8, ht: u8, depth: u16 };
        const jo = Check{ .id = 1, .part = 0, .slot = 15, .x = 171, .y = 169, .w = 55, .ht = 48, .depth = 113 };
        const ri = Check{ .id = 0, .part = 0, .slot = 11, .x = 127, .y = 169, .w = 48, .ht = 48, .depth = 111 };
        const expected: []const Check = if (vb) &.{
            .{ .id = 4, .part = 0, .slot = 18, .x = 150, .y = 81, .w = 32, .ht = 64, .depth = 145 },
            .{ .id = 3, .part = 0, .slot = 22, .x = 92, .y = 84, .w = 48, .ht = 63, .depth = 142 },
            .{ .id = 2, .part = 0, .slot = 18, .x = 48, .y = 87, .w = 32, .ht = 64, .depth = 140 },
            jo,
            ri,
        } else &.{
            .{ .id = 3, .part = 0, .slot = 17, .x = 142, .y = 89, .w = 40, .ht = 56, .depth = 145 },
            .{ .id = 3, .part = 1, .slot = 18, .x = 142, .y = 105, .w = 48, .ht = 32, .depth = 145 },
            .{ .id = 2, .part = 0, .slot = 20, .x = 48, .y = 87, .w = 32, .ht = 64, .depth = 140 },
            .{ .id = 2, .part = 1, .slot = 21, .x = 48, .y = 87, .w = 16, .ht = 40, .depth = 140 },
            jo,
            ri,
        };
        for (stage.primitives, expected) |draw, ref| {
            const p = draw.placement;
            try std.testing.expect(p.actor == ref.id and p.part == ref.part and p.slot == ref.slot and p.depth == ref.depth);
            try std.testing.expect(p.shape.xy[0][0] + 160 == ref.x and p.shape.xy[0][1] + 120 == ref.y and
                p.shape.xy[3][0] - p.shape.xy[0][0] == ref.w and p.shape.xy[3][1] - p.shape.xy[0][1] == ref.ht);
            const src = try assets.actor(&scene, ref.id);
            const piece = scene.actors[ref.id].piece;
            const words = try src.partWords(piece.id, ref.part);
            for (0..ref.ht) |y| for (0..ref.w) |x| {
                const i = (y * piece.parts[ref.part].size[0] + x) * 2;
                const word = std.mem.readInt(u16, words[i..][0..2], .little);
                if (word != 0) want[(y + ref.y) * 320 + x + ref.x] = MaterialProbe.rgba(word);
            };
        }
        rl.beginTextureMode(canvas_tex);
        {
            defer rl.endTextureMode();
            rl.clearBackground(.blank);
            try stage.draw(&lit, &primary, &secondary, h, q, request, &assets);
        }
        var image = try rl.loadImageFromTexture(canvas_tex.texture);
        defer rl.unloadImage(image);
        rl.imageFlipVertical(&image);
        const stage_px: [*]const [4]u8 = @ptrCast(image.data);
        try std.testing.expectEqualSlices([4]u8, want, stage_px[0 .. 320 * 240]);
        // Original CLUT samples are independent of this package. The two
        // enemy banks and the uncovered underlying terrain differ by area.
        const samples: []const [3]u16 = if (vb) &.{ .{ 151, 198, 0x14e7 }, .{ 194, 185, 0x7de8 }, .{ 56, 137, 0x30e4 }, .{ 107, 99, 0x35ad }, .{ 158, 131, 0x30e4 } } else &.{ .{ 151, 198, 0x14e7 }, .{ 194, 185, 0x7de8 }, .{ 58, 131, 0x35ad }, .{ 160, 125, 0x35ad } };
        for (samples) |v| try std.testing.expectEqual(MaterialProbe.rgba(v[2]), stage_px[@as(usize, v[1]) * 320 + v[0]]);
        // Terrain uses the already-qualified port pixel-center / nearest-UV
        // convention. Do not use the PSX integer sample for the host subpass.
        try std.testing.expectEqual(MaterialProbe.rgba(if (vb) 0x1d2a else 0x396b), terrain[198 * 320 + 151]);
        var changed: usize = 0;
        for (stage_px[0 .. 320 * 240], terrain[0 .. 320 * 240]) |actual, old| if (!std.meta.eql(actual, old)) {
            changed += 1;
        };
        try std.testing.expect(changed > 0);
        Sha.hash(std.mem.sliceAsBytes(stage_px[0 .. 320 * 240]), &self.hashes[self.seen], .{});
        std.debug.print("S2 resident actors over lit material {s}: {d} actors, {d} admitted packets, {d} changed pixels; RGBA {s}. No completed frame.\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", scene.len, expected.len, changed, std.fmt.bytesToHex(self.hashes[self.seen], .lower) });
        try std.testing.expect(before.cursor == q.draws.cursor and before.bios_state == q.draws.bios_state and history == q.ordinal and h.phase == .frame_capture and q.stage == .loss_cleanup);
        self.seen += 1;
    }
};

test "ordinary native actor stage draws two source loss rosters on lit areas without completing capture" {
    if (@import("builtin").os.tag != .macos) return error.SkipZigTest;
    const a = std.testing.allocator;
    const p = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_ACTOR_STAGE") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(p);
    var d = try std.Io.Dir.cwd().openDir(io, p, .{});
    defer d.close(io);
    var dir = try d.openDir(io, "battle", .{});
    defer dir.close(io);
    const ctx = try CGL.start();
    defer CGL.stop(ctx);
    var probe = ActorStageProbe{ .dir = dir };
    try @import("s2_ordinary_enemy_contact.zig").observeLossCapture(.{ .context = &probe, .materials = ActorStageProbe.inspect });
    try std.testing.expect(probe.seen == 2 and !std.mem.eql(u8, &probe.hashes[0], &probe.hashes[1]));
}

test "ordinary native actor stage keeps prior cropped-only actors valid but cannot place them as native submissions" {
    const a = std.testing.allocator;
    const p = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_PREVIOUS_ACTOR_STAGE") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(p);
    var d = try std.Io.Dir.cwd().openDir(io, p, .{});
    defer d.close(io);
    var dir = try d.openDir(io, "battle", .{});
    defer dir.close(io);
    const bytes = try dir.readFileAlloc(io, "trial.zon", a, .limited(8 * 1024 * 1024));
    defer a.free(bytes);
    var parsed = try battle.load(a, bytes);
    defer parsed.deinit();
    const cat = parsed.value.s2_ordinary_formations orelse return error.NoOldFormations;
    var count: usize = 0;
    for (cat.active_programs) |*actor| if (actor.material) |*old| {
        try std.testing.expect(old.sheet == null);
        const loaded = try wf.actor_material.Loaded.load(old, io, dir, a);
        defer a.free(loaded.bytes);
        for (old.pieces) |x| for (x.parts) |s| try std.testing.expect(s.native == null);
        count += 1;
    };
    try std.testing.expect(count == 2);
    for (cat.areas) |area| for (area.grounds) |g| if (g.material) |s| {
        try std.testing.expect(s.native_light != null and s.actor_pages == null);
    };
}
