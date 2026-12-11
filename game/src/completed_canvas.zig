//! Retain the identity of a completed *scene* canvas. A texture upload,
//! an in-progress pass, and the window's last swap are not completed scenes.
//! Raylib stays on the presentation thread; simulation never reads GL IDs.
const std = @import("std");
const rl = @import("raylib");
const Sha = std.crypto.hash.sha2.Sha256;
pub const Input = union(enum) {
    journey_scene: *const anyopaque,
    shared_battle: *const anyopaque,
};
pub const Source = enum { journey_scene, shared_battle, s2_resident };
pub const Evidence = struct {
    source: Source,
    owner: *const anyopaque,
    // Only a renderer actually composing a resident can produce this stamp.
    // Current Journey draws its ordinary battle.State, never that controller.
    visit: u64 = 0,
    generation: u64 = 0,
    simulation_frame: ?u32 = null,
    page: ?u1,
    width: u16,
    height: u16,
};
// Track the lifetime of the allocation separately from reusable OpenGL IDs.
// These targets are owned and mutated on the presentation thread only.
var next_lifetime: u64 = 0;
pub const PagePair = struct {
    surfaces: [2]*const Canvas,
    fn pageOf(p: PagePair, surface: *const Canvas) !u1 {
        const a = p.surfaces[0];
        const b = p.surfaces[1];
        if (!a.owns() or !b.owns() or a == b or a.lifetime == b.lifetime or a.gpu.id == b.gpu.id or
            a.gpu.texture.id == b.gpu.texture.id or a.gpu.texture.width != b.gpu.texture.width or
            a.gpu.texture.height != b.gpu.texture.height) return error.UnboundDrawPages;
        return if (surface == a) 0 else if (surface == b) 1 else error.UnboundDrawPages;
    }
};
pub const Submission = struct { canvas: *const Canvas, lifetime: u64, serial: u64 };
pub const Pass = struct { canvas: *Canvas, lifetime: u64, serial: u64 };
pub const Receipt = struct { source: Submission, page: u1, destination_id: u32, destination_texture: u32, rgba_hashes: [2][32]u8 };

pub const Canvas = struct {
    gpu: rl.RenderTexture2D,
    lifetime: u64,
    anchor: ?*const Canvas = null,
    serial: u64 = 0,
    page: ?u1 = null,
    input: ?Input = null,
    resource: struct { fbo: u32, color: u32, width: i32, height: i32 },
    state: enum { none, drawing, completed } = .none,
    copied: bool = false,

    pub fn init(width: i32, height: i32) !Canvas {
        if (width <= 0 or height <= 0 or width > 65535 or height > 65535 or next_lifetime == std.math.maxInt(u64)) return error.UnboundSceneCanvas;
        const target = try rl.loadRenderTexture(width, height);
        errdefer rl.unloadRenderTexture(target);
        if (target.id == 0 or target.texture.id == 0 or target.texture.width != width or target.texture.height != height) return error.UnboundSceneCanvas;
        rl.setTextureFilter(target.texture, .point);
        next_lifetime += 1;
        return .{ .gpu = target, .lifetime = next_lifetime, .resource = .{ .fbo = target.id, .color = target.texture.id, .width = width, .height = height } };
    }
    fn owns(c: *const Canvas) bool {
        return (c.anchor == null or c.anchor == c) and c.lifetime != 0 and c.gpu.id != 0 and c.gpu.id == c.resource.fbo and c.gpu.texture.id == c.resource.color and
            c.gpu.texture.width == c.resource.width and c.gpu.texture.height == c.resource.height;
    }
    pub fn deinit(c: *Canvas) void {
        std.debug.assert(c.owns() and c.state != .drawing);
        rl.unloadRenderTexture(c.gpu);
        c.lifetime = 0;
        c.state = .none;
        c.input = null;
    }
    pub fn begin(c: *Canvas, pages: ?PagePair, input: Input) !Pass {
        if (!c.owns() or c.state == .drawing or c.serial == std.math.maxInt(u64)) return error.StaleCanvasPass;
        if (rl.gl.rlGetActiveFramebuffer() != 0) return error.AnotherCanvasDrawing;
        const page: ?u1 = if (pages) |pair| try pair.pageOf(c) else null;
        rl.beginTextureMode(c.gpu);
        if (rl.gl.rlGetActiveFramebuffer() != c.gpu.id) {
            rl.endTextureMode();
            return error.UnboundSceneCanvas;
        }
        c.anchor = c;
        c.serial += 1;
        c.page = page;
        c.input = input;
        c.copied = false;
        c.state = .drawing;
        return .{ .canvas = c, .lifetime = c.lifetime, .serial = c.serial };
    }
    fn check(c: *const Canvas, s: anytype) !void {
        if (!c.owns() or c.anchor != c or s.canvas != c or s.lifetime != c.lifetime or s.serial != c.serial or c.input == null)
            return error.StaleCanvasPass;
    }
    pub fn abort(c: *Canvas, p: Pass) void {
        c.check(p) catch return;
        if (c.state != .drawing) return;
        if (rl.gl.rlGetActiveFramebuffer() == c.gpu.id) rl.endTextureMode();
        c.state = .none;
    }
    pub fn finish(c: *Canvas, p: Pass) !Submission {
        try c.check(p);
        if (c.state != .drawing or rl.gl.rlGetActiveFramebuffer() != c.gpu.id) return error.StaleCanvasPass;
        rl.endTextureMode(); // flush this real target's draw batch before publishing
        c.state = .completed;
        return .{ .canvas = c, .lifetime = c.lifetime, .serial = c.serial };
    }
    pub fn observe(c: *const Canvas, s: Submission) !Evidence {
        try c.check(s);
        if (c.state != .completed) return error.IncompleteSceneCanvas;
        // Derive provenance from the actual render input: no public resident
        // input exists until the renderer consumes the ordinary resident itself.
        const actual = c.input.?;
        return .{ .source = switch (actual) {
            .journey_scene => .journey_scene,
            .shared_battle => .shared_battle,
        }, .owner = switch (actual) {
            inline else => |ptr| ptr,
        }, .page = c.page, .width = @intCast(c.gpu.texture.width), .height = @intCast(c.gpu.texture.height) };
    }
    pub fn read(c: *const Canvas, s: Submission) !Pixels {
        _ = try c.observe(s);
        if (rl.gl.rlGetActiveFramebuffer() != 0) return error.AnotherCanvasDrawing;
        return Pixels.read(&c.gpu);
    }
    /// Copy from the actual submitted page; both rectangles are measured
    /// through the GL readback after drawing. No device timing or PS1 pixel
    /// mask bit is inferred from the port's lossless RGBA representation.
    pub fn copy(j: *Canvas, s: Submission, page: u1, copies: anytype, dst: *const rl.RenderTexture2D) !Receipt {
        const e = try j.observe(s);
        const src = &j.gpu;
        if (j.copied or e.page != page or e.width != 320 or e.height != 240 or copies.len != 2 or dst == src or dst.id == 0 or dst.id == src.id or
            dst.texture.id == 0 or dst.texture.id == src.texture.id or dst.texture.width != 1024 or dst.texture.height != 512)
            return error.UnboundCanvasTransfer;
        const page_y: u16 = @as(u16, page) * 240;
        for (copies) |r| if (r.w == 0 or r.h == 0 or r.sy < page_y or @as(u32, r.sy) + r.h > page_y + 240 or
            @as(u32, r.sx) + r.w > 320 or @as(u32, r.dx) + r.w > 1024 or @as(u32, r.dy) + r.h > 512) return error.InvalidCanvasRectangle;
        var source = try j.read(s);
        defer source.deinit();
        // Once commands go out, a readback failure is not permission to
        // resubmit a partially completed transfer.
        j.copied = true;
        rl.beginTextureMode(dst.*);
        rl.gl.rlDisableColorBlend();
        for (copies) |r| {
            // Render textures store screen top at the high-V end.
            const rec: rl.Rectangle = .{ .x = @floatFromInt(r.sx), .y = @floatFromInt(240 - (r.sy - page_y) - r.h), .width = @floatFromInt(r.w), .height = -@as(f32, @floatFromInt(r.h)) };
            rl.drawTextureRec(src.texture, rec, .{ .x = @floatFromInt(r.dx), .y = @floatFromInt(r.dy) }, .white);
        }
        rl.gl.rlDrawRenderBatchActive();
        rl.gl.rlEnableColorBlend();
        rl.endTextureMode();
        var dest = try Pixels.read(dst);
        defer dest.deinit();
        var hashes: [2][32]u8 = undefined;
        for (copies, &hashes) |r, *hash| {
            var sum = Sha.init(.{});
            for (0..r.h) |i| {
                const a = source.row(@as(usize, r.sy - page_y) + i)[r.sx..][0..r.w];
                const b = dest.row(@as(usize, r.dy) + i)[r.dx..][0..r.w];
                if (!std.mem.eql(u8, std.mem.sliceAsBytes(a), std.mem.sliceAsBytes(b))) return error.CanvasReadbackMismatch;
                sum.update(std.mem.sliceAsBytes(b));
            }
            hash.* = sum.finalResult();
        }
        return .{ .source = s, .page = page, .destination_id = dst.id, .destination_texture = dst.texture.id, .rgba_hashes = hashes };
    }
};
pub const Pixels = struct {
    image: rl.Image,
    pub fn read(target: *const rl.RenderTexture2D) !Pixels {
        const image = try rl.loadImageFromTexture(target.texture);
        errdefer rl.unloadImage(image);
        if (image.width != target.texture.width or image.height != target.texture.height or
            image.format != .uncompressed_r8g8b8a8) return error.UnsupportedSceneReadback;
        return .{ .image = image };
    }
    /// The stored image is bottom-up; this view is top-to-bottom screen coordinates.
    pub fn row(p: *const Pixels, y: usize) []const [4]u8 {
        const w: usize = @intCast(p.image.width);
        const h: usize = @intCast(p.image.height);
        std.debug.assert(y < h);
        const raw: [*]const [4]u8 = @ptrCast(p.image.data);
        return raw[(h - 1 - y) * w ..][0..w];
    }
    pub fn deinit(p: *Pixels) void {
        rl.unloadImage(p.image);
        p.* = undefined;
    }
};
