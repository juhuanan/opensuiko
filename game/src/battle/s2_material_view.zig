//! A native texture/piece subpass, not an S2 scene submission.
//! Rendering in source-local coordinates makes color/placement/ordering
//! measurable independently of unresolved background projection and draw OT.
const std = @import("std");
const rl = @import("raylib");
const form = @import("battle").s2_resident_list.loss_phase.material;
pub const Texture = struct {
    handle: rl.Texture2D,
    pub fn init(a: std.mem.Allocator, width: u16, height: u16, source: anytype) !Texture {
        if (width == 0 or height == 0 or width > 2048 or height > 2048) return error.InvalidMaterialRectangle;
        const px = try a.alloc([4]u8, @as(usize, width) * height);
        defer a.free(px);
        for (0..height) |y| for (0..width) |x| {
            const w = try source.word(x, y);
            // This narrowly admitted opaque pass must not flatten STP to
            // guessed shared blend semantics, even when RGB happens to match.
            if (w & 0x8000 != 0) return error.UnboundS2MaterialBlend;
            px[y * @as(usize, width) + x] = @import("../compiler/ps1_color.zig").rgba(w, false);
        };
        const t = try rl.loadTextureFromImage(.{ .data = px.ptr, .width = width, .height = height, .mipmaps = 1, .format = .uncompressed_r8g8b8a8 });
        if (t.id == 0) return error.InvalidMaterialTexture;
        rl.setTextureFilter(t, .point);
        return .{ .handle = t };
    }
    pub fn deinit(t: Texture) void {
        rl.unloadTexture(t.handle);
    }
    pub fn draw(t: Texture, x: i32, y: i32) void {
        rl.drawTexture(t.handle, x, y, .white);
    }
};

/// The first proven consumer deliberately draws just one opaque, authored
/// subpiece. A caller first borrows its real, independently published pose;
/// a numerically similar party, row or unrelated bank does not qualify.
pub const Part = struct {
    texture: Texture,
    offset: [2]i16,
    pub fn load(a: std.mem.Allocator, scene: *const form.Scene, assets: *const form.Assets, compact: u8, idx: usize) !Part {
        const loaded = try assets.actor(scene, compact);
        const row = scene.actors[compact].piece;
        if (idx >= row.parts.len) return error.UnboundS2ActorPiece;
        const p = row.parts[idx];
        if (p.flags & ~@as(u8, 3) != 0) return error.UnboundS2MaterialBlend;
        const raw = try loaded.partWords(row.id, idx);
        return .{ .texture = try Texture.init(a, p.size[0], p.size[1], Words{ .bytes = raw, .stride = p.size[0] }), .offset = p.origin };
    }
    pub fn draw(p: Part, anchor_x: i32, anchor_y: i32) void {
        p.texture.draw(anchor_x + p.offset[0], anchor_y + p.offset[1]);
    }
    pub fn deinit(p: Part) void {
        p.texture.deinit();
    }
};
pub const Words = struct {
    bytes: []const u8,
    stride: u16,
    pub fn word(s: Words, x: usize, y: usize) !u16 {
        const i = (y * @as(usize, s.stride) + x) * 2;
        if (x >= s.stride or i > s.bytes.len or s.bytes.len - i < 2) return error.InvalidMaterialRectangle;
        return std.mem.readInt(u16, s.bytes[i..][0..2], .little);
    }
};
/// Native CFDA0 publishes a common depth for this object. 784E8/78524
/// emits its parts backwards, prepending each to that same draw bucket
/// (78D58..94); head-to-tail drawing therefore visits source indices
/// 0..n. Later opaque texels cover earlier ones; word zero leaves them.
pub const Pose = struct {
    origin: [2]i16,
    size: [2]u16,
    parts: []Part,
    allocator: std.mem.Allocator,
    pub fn load(a: std.mem.Allocator, s: *const form.Scene, available: *const form.Assets, compact: u8) !Pose {
        _ = try available.actor(s, compact);
        const piece = s.actors[compact].piece;
        const parts = try a.alloc(Part, piece.parts.len);
        errdefer a.free(parts);
        var count: usize = 0;
        errdefer for (parts[0..count]) |p| p.deinit();
        for (parts, 0..) |*p, i| {
            p.* = try Part.load(a, s, available, compact, i);
            count += 1;
        }
        return .{ .origin = piece.origin, .size = piece.size, .parts = parts, .allocator = a };
    }
    pub fn draw(p: Pose, anchor_x: i32, anchor_y: i32) void {
        for (p.parts) |part| part.draw(anchor_x, anchor_y);
    }
    pub fn deinit(p: Pose) void {
        for (p.parts) |part| part.deinit();
        p.allocator.free(p.parts);
    }
};

/// A selected source cell, before projection/winding, light and the scene's
/// independent props. Null is the native ground skip, not a black texture.
pub const Tile = struct {
    const Backing = @FieldType(form.Assets, "ground");
    const Source = struct {
        data: *const Backing,
        secondary: bool,
        index: usize,
        pub fn word(s: @This(), x: usize, y: usize) !u16 {
            return try s.data.cellTexel(if (s.secondary) .secondary else .terrain, s.index, @intCast(x), @intCast(y)) orelse error.SkippedS2TerrainCell;
        }
    };
    pub fn load(a: std.mem.Allocator, scene: *const form.Scene, assets: *const form.Assets, secondary: bool, index: usize) !?Texture {
        if (scene.backdrop != assets.package or assets.ground.manifest != assets.package) return error.StaleS2MaterialPublication;
        const sample = Source{ .data = &assets.ground, .secondary = secondary, .index = index };
        if (try assets.ground.cellTexel(if (secondary) .secondary else .terrain, index, 0, 0) == null) return null;
        return try Texture.init(a, 32, 32, sample);
    }
};

/// Point-sampled, affine opaque material pass. It intentionally has no route
/// into completed_canvas: native per-vertex NCCT/NCCS light, actors, secondary
/// and props are separately scheduled owners, not texture-colored triangles.
pub const Primary = struct {
    const Plan = form.primary.Plan;
    const Binding = struct { page: u8, clut: u8, image: Texture };
    const PalettePage = struct {
        r: *const @FieldType(form.Assets, "ground"),
        page: u8,
        clut: u8,
        pub fn word(s: @This(), x: usize, y: usize) !u16 {
            return s.r.texel(.terrain, s.page, s.clut, @intCast(x), @intCast(y));
        }
    };
    plan: Plan,
    textures: []Binding,
    allocator: std.mem.Allocator,

    pub fn load(a: std.mem.Allocator, h: anytype, q: anytype, request: anytype, assets: *const form.Assets) !Primary {
        var plan = try Plan.prepare(a, h, q, request, assets);
        errdefer plan.deinit();
        var bindings: std.ArrayList(Binding) = .empty;
        defer bindings.deinit(a);
        errdefer for (bindings.items) |b| b.image.deinit();
        for (plan.packets) |p| {
            for (p.points[0..p.kind.count()]) |v| if (v.uv[0] >= 128 or v.uv[1] >= 128) return error.UnboundS2BackdropSample;
            for (bindings.items) |b| {
                if (b.page == p.page and b.clut == p.clut) break;
            } else {
                try bindings.ensureUnusedCapacity(a, 1);
                const t = try Texture.init(a, 128, 128, PalettePage{ .r = &assets.ground, .page = p.page, .clut = p.clut });
                bindings.appendAssumeCapacity(.{ .page = p.page, .clut = p.clut, .image = t });
            }
        }
        return .{ .plan = plan, .textures = try bindings.toOwnedSlice(a), .allocator = a };
    }
    const Point = form.primary.Point;
    fn emit(a: Point, b: Point, c: Point, shading: ?*const form.terrain_light.Shading) void {
        // Preserve the native polygon's triangles, while orienting the same
        // three points for this host's GL front-face convention. Drawenv
        // center is (160,120) on the currently selected 320x240 local page.
        const signed_area = (@as(i32, b.xy[0]) - a.xy[0]) * (@as(i32, c.xy[1]) - a.xy[1]) - (@as(i32, b.xy[1]) - a.xy[1]) * (@as(i32, c.xy[0]) - a.xy[0]);
        if (signed_area == 0) return;
        const order = if (signed_area > 0) [3]Point{ a, c, b } else [3]Point{ a, b, c };
        for (order) |v| {
            if (shading) |light| {
                const rgb = light.colors[v.vertex];
                rl.gl.rlColor4ub(rgb[0], rgb[1], rgb[2], 255);
            }
            const u: f32 = @floatFromInt(v.uv[0]);
            const t: f32 = @floatFromInt(v.uv[1]);
            rl.gl.rlTexCoord2f((u + 0.5) / 128, (t + 0.5) / 128);
            rl.gl.rlVertex2f(@floatFromInt(@as(i32, v.xy[0]) + 160), @floatFromInt(@as(i32, v.xy[1]) + 120));
        }
    }
    pub fn drawUnlit(p: *const Primary, h: anytype, q: anytype, request: anytype, assets: *const form.Assets) !void {
        try p.plan.ensureLive(h, q, request, assets);
        try p.drawPolygons(null);
    }
    fn drawPolygons(p: *const Primary, shading: ?*const form.terrain_light.Shading) !void {
        defer rl.gl.rlSetTexture(0);
        for (p.plan.packets) |row| {
            const texture = for (p.textures) |b| {
                if (b.page == row.page and b.clut == row.clut) break b.image.handle.id;
            } else return error.UnboundS2BackdropSample;
            rl.gl.rlSetTexture(texture);
            rl.gl.rlBegin(4);
            if (shading == null) rl.gl.rlColor4ub(255, 255, 255, 255);
            emit(row.points[0], row.points[1], row.points[2], shading);
            if (row.kind == .gt4) emit(row.points[1], row.points[2], row.points[3], shading);
            rl.gl.rlEnd();
        }
    }
    pub fn deinit(p: *Primary) void {
        for (p.textures) |b| b.image.deinit();
        p.allocator.free(p.textures);
        p.plan.deinit();
        p.* = undefined;
    }
};

/// Camera-derived secondary material, independent of its live lighting,
/// native enable byte, and final frame. DA33C emits screen-space tiles; do
/// not feed them through the primary terrain triangles a second time.
pub const Secondary = struct {
    const B = @TypeOf(@as(form.Assets, undefined).ground);
    const Geometry = @TypeOf(@as(B, undefined).secondaryGeometry(0, 0, .{ 0, 0 }) catch unreachable);
    geometry: Geometry,
    owner: *const Primary,
    tiles: [32]?Texture,
    pub fn load(a: std.mem.Allocator, primary: *const Primary, h: anytype, q: anytype, request: anytype, assets: *const form.Assets) !Secondary {
        const g = try primary.plan.secondaryGeometry(h, q, request, assets);
        var result: Secondary = .{ .geometry = g, .owner = primary, .tiles = @splat(null) };
        errdefer result.deinit();
        const s = try form.describe(h, q, request);
        var reader = g;
        while (reader.next()) |part| if (result.tiles[part.cell] == null) {
            result.tiles[part.cell] = (try Tile.load(a, &s, assets, true, part.cell)) orelse return error.UnboundS2BackdropSample;
        };
        return result;
    }
    pub fn drawUnlit(s: *const Secondary, primary: *const Primary, h: anytype, q: anytype, request: anytype, assets: *const form.Assets) !void {
        try s.drawWithColor(primary, h, q, request, assets, .white);
    }
    fn drawWithColor(s: *const Secondary, primary: *const Primary, h: anytype, q: anytype, request: anytype, assets: *const form.Assets, color: rl.Color) !void {
        if (s.owner != primary) return error.StaleS2MaterialPublication;
        var g = try primary.plan.secondaryGeometry(h, q, request, assets);
        if (!std.meta.eql(g, s.geometry)) return error.StaleS2MaterialPublication;
        while (g.next()) |p| {
            const t = s.tiles[p.cell] orelse return error.UnboundS2BackdropSample;
            rl.drawTextureRec(t.handle, .{ .x = @floatFromInt(p.local_uv[0]), .y = @floatFromInt(p.local_uv[1]), .width = @floatFromInt(p.width), .height = @floatFromInt(p.height) }, .{ .x = @floatFromInt(p.xy[0]), .y = @floatFromInt(p.xy[1]) }, color);
        }
    }
    pub fn deinit(s: *Secondary) void {
        for (s.tiles) |t| if (t) |loaded| loaded.deinit();
        s.* = undefined;
    }
};

// This program uses the shared existing texture bindings and the exact same
// native packet vertices. The ordinary 320x240 mode sets DTD=0. Interpolate
// original RGB8 first, modulate each ORIGINAL 5-bit texel, saturate at 31,
// then expand the result to the port's RGBA surface. Tinting expanded RGBA8
// by an arbitrary factor (or interpolating after quantization) is different.
const modulate_555 =
    \\#version 330
    \\in vec2 fragTexCoord;
    \\in vec4 fragColor;
    \\uniform sampler2D texture0;
    \\out vec4 finalColor;
    \\void main(){
    \\  vec4 src = texture(texture0,fragTexCoord);
    \\  if(src.a<0.5) discard;
    \\  ivec3 native5 = ivec3(floor(src.rgb*31.0 + 0.5));
    \\  ivec3 light8 = ivec3(floor(clamp(fragColor.rgb*255.0,0.0,255.0) + 0.0001));
    \\  ivec3 output5 = min(ivec3(31), (native5*light8)>>7);
    \\  finalColor=vec4(vec3(output5*255/31)/255.0,1.0);
    \\}
;

pub const AreaLit = struct {
    source: form.terrain_light.Shading,
    shader: rl.Shader,

    pub fn load(a: std.mem.Allocator, primary: *const Primary, h: anytype, q: anytype, request: anytype, assets: *const form.Assets, prior: *const form.terrain_light.Prior) !AreaLit {
        var source = try form.terrain_light.Shading.fromAreaSetup(a, &primary.plan, h, q, request, assets, prior);
        errdefer source.deinit();
        const shader = try rl.loadShaderFromMemory(null, modulate_555);
        if (shader.id == 0 or shader.id == rl.gl.rlGetShaderIdDefault()) return error.UnboundS2TerrainShader;
        return .{ .source = source, .shader = shader };
    }
    /// Offscreen material submission only. The real draw-enable bytes, other
    /// effects/props, posthook and capture are not inferred from this call.
    pub fn draw(s: *const AreaLit, primary: *const Primary, secondary: ?*const Secondary, h: anytype, q: anytype, request: anytype, assets: *const form.Assets) !void {
        try s.source.ensureLive(&primary.plan, h, q, request, assets);
        if (secondary) |bg| if (bg.owner != primary) return error.StaleS2MaterialPublication;
        rl.beginShaderMode(s.shader);
        defer rl.endShaderMode();
        if (secondary) |bg| {
            const c = s.source.secondaryTint();
            try bg.drawWithColor(primary, h, q, request, assets, .{ .r = c[0], .g = c[1], .b = c[2], .a = 255 });
        }
        try primary.drawPolygons(&s.source);
    }
    pub fn deinit(s: *AreaLit) void {
        rl.unloadShader(s.shader);
        s.source.deinit();
        s.* = undefined;
    }
};
