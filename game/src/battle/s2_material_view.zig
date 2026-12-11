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
