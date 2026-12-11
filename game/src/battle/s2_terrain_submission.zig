//! The original ordinary primary mesh in draw order, before its independent
//! NCCT lighting and the other battlefield layers. This is not a frame.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const scene_material = @import("s2_resident_material.zig");
const camera = @import("s2_ground_projection.zig");
const frames = @import("s2_loss_frame.zig");
const top = forms.backdrop.topology;
pub const Point = struct { vertex: u16 = 0, xy: [2]i16, sz: u16, uv: [2]u8 };
pub const Packet = struct {
    cell: u16,
    issued: u16,
    kind: top.Kind,
    page: u8,
    clut: u8,
    bucket: u8,
    points: [4]Point,
    fn earlier(_: void, p: Packet, q: Packet) bool {
        // Original list heads run far to near; inserting a primitive
        // prepends it, so later submissions in a bucket are visited first.
        return p.bucket > q.bucket or (p.bucket == q.bucket and p.issued > q.issued);
    }
};
pub const Counts = struct {
    rectangles: u16 = 0,
    coarse_rejected: u16 = 0,
    empty: u16 = 0,
    culled: u16 = 0,
    offscreen_x: u16 = 0,
    gt4: u16 = 0,
    gt3: u16 = 0,
};
pub const Plan = struct {
    projection: camera.Projection,
    request: frames.Request,
    descriptor: u32,
    variant: u32,
    packets: []const Packet,
    counts: Counts,
    allocator: std.mem.Allocator,

    /// Describe the original actor/ground owner; a matching shot in another
    /// encounter or an old material-less package cannot authorize this pass.
    pub fn prepare(a: std.mem.Allocator, h: anytype, q: anytype, request: frames.Request, assets: *const scene_material.Assets) !Plan {
        const s = try scene_material.describe(h, q, request);
        if (s.backdrop != assets.package or assets.ground.manifest != s.backdrop) return error.StaleS2MaterialPublication;
        const g = s.ground;
        const projection = try camera.Projection.fromSettledDefault(q.cam, g, &assets.ground);
        const vertices = try a.alloc(camera.Vertex, g.vertices.len);
        defer a.free(vertices);
        for (g.vertices, vertices) |v, *dest| dest.* = projection.vertex(v);

        var list: std.ArrayList(Packet) = .empty;
        defer list.deinit(a);
        var counts: Counts = .{};
        const stride = @as(usize, g.width) + 1;
        for (0..@as(usize, g.width / 2) * (g.height / 2)) |block| {
            const r = try assets.ground.workRect(block);
            const first = @as(usize, r.y) * stride + r.x;
            const corners = [4]camera.Vertex{ vertices[first], vertices[first + 2], vertices[first + 2 * stride], vertices[first + 2 * stride + 2] };
            counts.rectangles += 1;
            if (outside(&corners, 0, 160) or outside(&corners, 1, 120)) {
                counts.coarse_rejected += 1;
                continue;
            }
            for (r.cellIndices(g.width)) |ix| {
                const f = try assets.ground.face(.terrain, ix) orelse {
                    counts.empty += 1;
                    continue;
                };
                const v = [4]camera.Vertex{ vertices[f.vertices[0]], vertices[f.vertices[1]], vertices[f.vertices[2]], vertices[f.vertices[3]] };
                const p = try f.select(v[0].geometry_flags | v[1].geometry_flags | v[2].geometry_flags, nclip(v[0], v[1], v[2]), nclip(v[1], v[2], v[3])) orelse {
                    counts.culled += 1;
                    continue;
                };
                // Only X is retested per surviving face. The native raster
                // handles the remaining clipping, including out-of-bounds Y.
                const n = p.kind.count();
                if (outside(if (n == 4) &v else v[1..], 0, 160)) {
                    counts.offscreen_x += 1;
                    continue;
                }
                var points: [4]Point = @splat(.{ .xy = .{ 0, 0 }, .sz = 0, .uv = .{ 0, 0 } });
                var sum_sz: u32 = 0;
                for (0..n) |i| {
                    const w = vertices[p.vertices[i]];
                    points[i] = .{ .vertex = p.vertices[i], .xy = w.xy, .sz = w.sz, .uv = p.uv[i] };
                    sum_sz += w.sz;
                }
                const b = bucket(p.kind, sum_sz);
                try list.append(a, .{ .cell = f.cell, .issued = @intCast(list.items.len), .page = f.page, .clut = f.clut, .kind = p.kind, .bucket = b, .points = points });
                if (n == 4) counts.gt4 += 1 else counts.gt3 += 1;
            }
        }
        std.mem.sort(Packet, list.items, {}, Packet.earlier);
        return .{ .projection = projection, .request = request, .descriptor = s.descriptor, .variant = s.variant, .counts = counts, .packets = try list.toOwnedSlice(a), .allocator = a };
    }
    pub fn ensureLive(p: *const Plan, h: anytype, q: anytype, request: frames.Request, assets: *const scene_material.Assets) !void {
        if (!std.meta.eql(p.request, request)) return error.StaleS2MaterialPublication;
        const s = try scene_material.describe(h, q, request);
        if (s.descriptor != p.descriptor or s.variant != p.variant or s.backdrop != assets.package or
            s.ground != p.projection.ground or &assets.ground != p.projection.ready) return error.StaleS2MaterialPublication;
        try p.projection.ensureLive(q.cam);
    }
    /// Independent of screen offset/color, so a caller can inspect the source
    /// band without asserting the separate +8610 enable or an OT write.
    pub fn secondaryGeometry(p: *const Plan, h: anytype, q: anytype, request: frames.Request, assets: *const scene_material.Assets) !forms.backdrop.secondary_projection.Geometry {
        try p.ensureLive(h, q, request, assets);
        const yaw: i16 = @intCast(q.cam.sample().angles[2]);
        const pair = @import("s2_child_attachment.zig").sincos(1024 - @as(i32, yaw));
        const world = forms.backdrop.secondary_projection.horizonVector(@intCast(pair[1]), @intCast(pair[0]));
        const screen = p.projection.vertex(world);
        return assets.ground.secondaryGeometry(yaw, screen.xy[1], .{ 160, 120 });
    }
    pub const Anchor = struct { world: [3]i16, centered: [2]i16, depth: u16 };
    /// BF95C first copies the *post-ground* current Q12 position into the
    /// drawable. CFDA0 projects that source point, not the formation home
    /// or a piece's top-left. No mirror/scale/lighting is inferred here.
    pub fn actorAnchor(p: *const Plan, h: anytype, q: anytype, request: frames.Request, assets: *const scene_material.Assets, id: u8) !Anchor {
        try p.ensureLive(h, q, request, assets);
        const s = try scene_material.describe(h, q, request);
        _ = try assets.actor(&s, id);
        const f = try q.source.b.encounter.at(q.source.enemies[0].ref.ordinal);
        if (f.flags != 0) return error.UnboundS2DrawableAnchor;
        const actor = q.view.runtime.actors[id];
        const sprite = s.actors[id].sprite;
        if (!std.meta.eql(actor.position_q12, sprite.position_q12)) return error.StaleS2MaterialPublication;
        const x = sprite.position_q12[0] >> 12;
        const y = sprite.position_q12[1] >> 12;
        const raw_z = sprite.position_q12[2] >> 12;
        var final_z = raw_z;
        if (actor.signals & 0x400 == 0) {
            const floor = try s.ground.at(x, y);
            final_z = if (actor.signals & 0x200 != 0) @max(raw_z, floor) else floor;
        }
        // This is a read-only receipt. Never modify the resident's position
        // to make an unobserved native pre-pass look completed.
        if (final_z != raw_z) return error.UnobservedS2PostGroundAnchor;
        const world = [3]i16{ @truncate(x), @truncate(y), @truncate(final_z) };
        const v = p.projection.vertex(world);
        const depths = q.view.rows[id].depth_inputs orelse return error.UnboundS2DrawableAnchor;
        const depth: u16 = if (depths.fixed != 0) depths.fixed else @intCast(std.math.clamp(@as(i32, v.sz >> 3) + depths.bias, 7, 498));
        return .{ .world = world, .centered = v.xy, .depth = depth };
    }

    /// Placement-group +12: C6DDC..C6E8C selects either a real vertex or
    /// three signed literals. This is the authored anchor, *not* proof that
    /// the prop's separate sprite/shadow/mesh/update flags are drawable.
    pub fn authoredPropAnchor(p: *const Plan, h: anytype, q: anytype, request: frames.Request, assets: *const scene_material.Assets, index: usize) !camera.Vertex {
        try p.ensureLive(h, q, request, assets);
        const m = assets.package.decoration orelse return error.UnboundS2Decoration;
        if (index >= m.placements.len) return error.UnboundS2Decoration;
        const loc = m.placements[index].location();
        return p.projection.vertex(switch (loc) {
            .absolute => |xyz| xyz,
            .terrain_vertex => |n| p.projection.ground.vertices[@intCast(n)],
        });
    }
    pub fn deinit(p: *Plan) void {
        p.allocator.free(p.packets);
        p.* = undefined;
    }
};
fn outside(vertices: []const camera.Vertex, axis: u1, edge: i16) bool {
    var low: i16 = std.math.maxInt(i16);
    var high: i16 = std.math.minInt(i16);
    for (vertices) |v| {
        low = @min(low, v.xy[axis]);
        high = @max(high, v.xy[axis]);
    }
    return high < -edge or low > edge;
}
fn nclip(a: camera.Vertex, b: camera.Vertex, c: camera.Vertex) i32 {
    return (@as(i32, b.xy[0]) - a.xy[0]) * (@as(i32, c.xy[1]) - a.xy[1]) -
        (@as(i32, b.xy[1]) - a.xy[1]) * (@as(i32, c.xy[0]) - a.xy[0]);
}
fn bucket(kind: top.Kind, sum_sz: u32) u8 {
    // DDC44..54 sets ZSF3=341, ZSF4=256; AVSZ feeds original OTZ>>3.
    const otz = @min(65535, (sum_sz * @as(u32, if (kind == .gt3) 341 else 256)) >> 12);
    return @intCast(@min(127, otz >> 3));
}
test "primary native signed bounds, OT depth, same bucket prepend" {
    const V = camera.Vertex;
    const a = V{ .xy = .{ -160, -120 }, .sz = 1000, .geometry_flags = 0 };
    const b = V{ .xy = .{ 160, 120 }, .sz = 1000, .geometry_flags = 0 };
    const c = V{ .xy = .{ 0, 121 }, .sz = 1000, .geometry_flags = 0 };
    try std.testing.expect(!outside(&.{ a, b }, 0, 160) and !outside(&.{ a, b }, 1, 120) and outside(&.{c}, 1, 120));
    try std.testing.expect(nclip(a, b, c) > 0 and nclip(c, b, a) < 0);
    try std.testing.expectEqual(@as(u8, 31), bucket(.gt3, 3000));
    try std.testing.expectEqual(@as(u8, 32), bucket(.gt4, 4096));
    try std.testing.expectEqual(@as(u8, 127), bucket(.gt4, 4 * 65535));
    const x = Packet{ .cell = 1, .issued = 3, .kind = .gt4, .page = 1, .clut = 0, .bucket = 4, .points = undefined };
    var y = x;
    y.issued = 4;
    try std.testing.expect(Packet.earlier({}, y, x) and !Packet.earlier({}, x, y));
    y.bucket = 1;
    try std.testing.expect(!Packet.earlier({}, y, x));
}
