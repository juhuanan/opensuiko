//! Retained S2 backdrop material, not a rendered floor. Source vertices
//! remain on Ground; neither PS1 GPU placement nor draw order is invented.
const std = @import("std");

pub const secondary_projection = @import("s2_battle_secondary.zig");
pub const light = @import("s2_battle_light.zig");
pub const topology = @import("s2_battle_topology.zig");

pub const layout = @import("s2_actor_page_layout.zig");

pub const Layer = enum { terrain, secondary };
pub const Span = struct { source: u32, offset: u32, bytes: u32 };
pub const Resource = struct { span: Span, source_id: u8 };
pub const Texture = struct {
    section: u32,
    width: u16,
    height: u16,
    flags: u8,
    pages: []const Resource,
    cluts: []const Resource,
    tiles: Span, // each authored template is four original bytes
    cells: Span, // each cell indexes that template table

    pub fn is4bpp(t: Texture) bool {
        return t.flags & 0x20 != 0;
    }
    fn validate(t: Texture, end: u32, next: *u32) !void {
        if (t.section == 0 or t.width == 0 or t.height == 0 or t.width > 64 or t.height > 64 or
            t.pages.len == 0 or t.pages.len > 32 or t.cluts.len == 0 or t.cluts.len != t.flags & 31 or
            (t.flags & 0xe0 != 0x20 and t.flags & 0xe0 != 0x80) or t.tiles.bytes == 0 or t.tiles.bytes > 1024 or
            t.tiles.bytes & 3 != 0 or t.cells.bytes != @as(u32, t.width) * t.height) return error.UnboundS2Backdrop;
        for (t.pages) |r| {
            if (r.span.bytes != @as(u32, if (t.is4bpp()) 8192 else 16384)) return error.UnboundS2Backdrop;
            try checkSpan(r.span, end, next);
        }
        for (t.cluts) |r| {
            if (r.span.bytes != @as(u32, if (t.is4bpp()) 32 else 512)) return error.UnboundS2Backdrop;
            try checkSpan(r.span, end, next);
        }
        try checkSpan(t.tiles, end, next);
        try checkSpan(t.cells, end, next);
    }
};
fn checkSpan(s: Span, end: u32, next: *u32) !void {
    if (s.source == 0 or s.offset != next.* or s.offset > end or s.bytes > end - s.offset) return error.UnboundS2Backdrop;
    next.* += s.bytes;
}

pub const Placement = struct {
    source: u32,
    flags: u8,
    sequence: u8,
    raw04: u16,
    raw_06_0a: [3]i16, // flags bit 0: first operand names a terrain vertex

    pub fn location(p: Placement) union(enum) { terrain_vertex: i16, absolute: [3]i16 } {
        return if (p.flags & 1 != 0) .{ .terrain_vertex = p.raw_06_0a[0] } else .{ .absolute = p.raw_06_0a };
    }
};
pub const Decoration = struct {
    group: u32,
    sprite_section: u32,
    list: u32,
    placements: []const Placement,
};

/// Certificates are scoped to the original native resolver code, not just
/// the shape of an ordinary texture section.
pub const NativeCells = struct {
    callback_code: u32,
    initializer_code: u32,
    terrain_code: u32,
    secondary_code: u32,
    secondary_edge: u8,
    secondary_count: u8,
};

pub const Material = struct {
    region: u8,
    area: u8,
    source: u32,
    width: u16,
    height: u16,
    flags: u32,
    terrain: Texture,
    secondary: Texture,
    decoration: ?Decoration = null, // source placements only, not rendered props
    bytes: u32,
    digest: [32]u8,
    source_digest: [32]u8,
    native_cells: ?NativeCells = null,
    native_topology: ?topology.Proof = null,
    native_secondary: ?secondary_projection.Proof = null,
    native_light: ?light.Source = null,
    actor_pages: ?layout.Prefix = null,

    pub fn filename(m: *const Material, buffer: []u8) ![]const u8 {
        return std.fmt.bufPrint(buffer, "backdrop-{d}-{d}-{x}.bin", .{ m.region, m.area, m.source });
    }
    pub fn checkGround(m: *const Material, source: u32, width: u8, height: u8) !void {
        if (m.source != source or m.width != width or m.height != height)
            return error.StaleS2BackdropMaterial;
        try m.validate();
    }
    pub fn validate(m: *const Material) !void {
        if (m.source == 0 or m.flags != 0x51 or m.region >= 11 or m.width != m.terrain.width or m.height != m.terrain.height or
            m.bytes == 0 or m.bytes > 2 * 1024 * 1024 or std.mem.allEqual(u8, &m.digest, 0) or
            std.mem.allEqual(u8, &m.source_digest, 0)) return error.UnboundS2Backdrop;
        var next: u32 = 0;
        try m.terrain.validate(m.bytes, &next);
        try m.secondary.validate(m.bytes, &next);
        if (next != m.bytes) return error.UnboundS2Backdrop;
        if (m.native_cells) |proof| {
            if (proof.callback_code == 0 or proof.initializer_code == 0 or proof.terrain_code == 0 or proof.secondary_code == 0 or proof.secondary_edge != 32 or
                proof.secondary_count == 0 or @as(u32, proof.secondary_count) * 4 != m.secondary.tiles.bytes)
                return error.UnboundS2Backdrop;
        }
        if (m.native_topology) |proof| {
            const cells = m.native_cells orelse return error.UnboundS2BackdropTopology;
            try proof.validate(m.width, m.height, cells.initializer_code);
        }
        if (m.native_secondary) |proof| {
            if (m.native_cells == null) return error.UnboundS2SecondaryProjection;
            try proof.validate(m.secondary.width, m.secondary.height, m.secondary.flags);
        }
        if (m.native_light) |s| {
            const cells = m.native_cells orelse return error.UnboundS2TerrainLighting;
            if (m.native_topology == null) return error.UnboundS2TerrainLighting;
            try s.validate(cells.initializer_code);
        }
        if (m.actor_pages) |p| {
            if (m.native_topology == null or p.terrain.count != m.terrain.pages.len or p.terrain.flags != m.terrain.flags or
                p.secondary.count != m.secondary.pages.len or p.secondary.flags != m.secondary.flags or
                (p.decoration == null) != (m.decoration == null)) return error.UnboundS2ActorPageLayout;
            _ = try p.open();
        }
        if (m.decoration) |d| {
            if (d.group == 0 or d.sprite_section == 0 or d.list == 0 or d.placements.len == 0 or d.placements.len > 24) return error.UnboundS2Backdrop;
            for (d.placements, 0..) |p, i| {
                if (p.source == 0 or p.flags & ~@as(u8, 0xf) != 0 or
                    (p.flags & 1 != 0 and (p.raw_06_0a[0] < 0 or @as(u32, @intCast(p.raw_06_0a[0])) >= (@as(u32, m.width) + 1) * (@as(u32, m.height) + 1))) or
                    (i != 0 and @as(u64, p.source) != @as(u64, d.placements[i - 1].source) + 12)) return error.UnboundS2Backdrop;
            }
        }
    }
};

pub const Cell = struct { tile: u8, source_template: [4]u8 };
pub const Ready = struct {
    manifest: *const Material,
    bytes: []const u8,

    pub fn open(m: *const Material, bytes: []const u8) !Ready {
        try m.validate();
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        if (bytes.len != m.bytes or !std.mem.eql(u8, &digest, &m.digest)) return error.UnboundS2Backdrop;
        const r = Ready{ .manifest = m, .bytes = bytes };
        for ([_]Layer{ .terrain, .secondary }) |l| {
            const t = r.layer(l);
            // All referenced indices have existing source template rows.
            for (r.span(t.cells)) |id| {
                const tile = if (l == .terrain and m.native_cells != null) id & 0x7f else id;
                if (tile >= t.tiles.bytes / 4) return error.UnboundS2Backdrop;
            }
        }
        return r;
    }
    /// Success hands the allocator-owned words to the caller, which must
    /// preserve the same const manifest and bytes until all samples finish.
    pub fn load(m: *const Material, io: std.Io, battle_dir: std.Io.Dir, allocator: std.mem.Allocator) !Ready {
        try m.validate();
        var path: [64]u8 = undefined;
        const bytes = try battle_dir.readFileAlloc(io, try m.filename(&path), allocator, .limited(@as(usize, m.bytes) + 1));
        errdefer allocator.free(bytes);
        return open(m, bytes);
    }
    fn layer(r: Ready, l: Layer) Texture {
        return switch (l) {
            .terrain => r.manifest.terrain,
            .secondary => r.manifest.secondary,
        };
    }
    fn span(r: Ready, s: Span) []const u8 {
        return r.bytes[s.offset..][0..s.bytes];
    }

    /// Raw coordinate in the proven 128×128 decoded page. The caller
    /// supplies the source CLUT row, not a portable VRAM handle. RGB555
    /// retains STP bit 15; light/semitransparency are renderer decisions.
    pub fn texel(r: Ready, l: Layer, page: u8, clut: u8, u: u8, v: u8) !u16 {
        const t = r.layer(l);
        if (page >= t.pages.len or clut >= t.cluts.len or u >= 128 or v >= 128) return error.UnboundS2BackdropSample;
        const i = @as(usize, v) * 128 + u;
        const pixels = r.span(t.pages[page].span);
        const ix: usize = if (t.is4bpp()) (pixels[i / 2] >> @as(u3, if (i & 1 == 0) 0 else 4)) & 15 else pixels[i];
        return std.mem.readInt(u16, r.span(t.cluts[clut].span)[ix * 2 ..][0..2], .little);
    }

    /// Local coordinates inside an authored 32x32 cell, not screen
    /// coordinates. A null terrain result is the native template-0 skip;
    /// an RGB555 value of zero instead means a real transparent texel.
    /// Secondary reads its authored template without promising submission.
    pub fn cellTexel(r: Ready, l: Layer, index: usize, x: u8, y: u8) !?u16 {
        if (r.manifest.native_cells == null or x >= 32 or y >= 32) return error.UnboundS2BackdropSample;
        const c = try r.cell(l, index);
        if (l == .terrain and c.tile & 0x7f == 0) return null;
        const uv = try localCellUv(c, l, x, y);
        return try r.texel(l, c.source_template[0], c.source_template[2], uv[0], uv[1]);
    }

    /// Secondary is a separate native screen-space tiled band, not a
    /// Ground face. Use secondaryPlan with the current camera inputs.
    pub fn face(r: Ready, l: Layer, index: usize) !?topology.Face {
        if (l != .terrain or r.manifest.native_topology == null) return error.UnboundS2BackdropTopology;
        const c = try r.cell(l, index);
        if (c.tile & 0x7f == 0) return null;
        if (c.source_template[0] >= r.manifest.terrain.pages.len or
            c.source_template[2] >= r.manifest.terrain.cluts.len) return error.UnboundS2BackdropSample;
        const cell_index: u16 = @intCast(index);
        return .{
            .cell = cell_index,
            .vertices = topology.vertices(r.manifest.width, cell_index),
            .uv = .{
                try localCellUv(c, l, 0, 0),
                try localCellUv(c, l, 31, 0),
                try localCellUv(c, l, 0, 31),
                try localCellUv(c, l, 31, 31),
            },
            .page = c.source_template[0],
            .clut = c.source_template[2],
        };
    }

    pub fn areaLight(r: Ready) !*const light.Source {
        return if (r.manifest.native_light) |*s| s else error.UnboundS2TerrainLighting;
    }
    pub fn secondaryGeometry(r: Ready, yaw: i16, projected_y: i16, draw_offset: [2]i16) !secondary_projection.Geometry {
        if (r.manifest.native_secondary == null) return error.UnboundS2SecondaryProjection;
        return secondary_projection.Geometry.fromProjection(yaw, projected_y, draw_offset);
    }

    pub fn secondaryPlan(r: Ready, inputs: secondary_projection.Inputs) !?secondary_projection.Plan {
        if (r.manifest.native_secondary == null) return error.UnboundS2SecondaryProjection;
        return secondary_projection.Plan.open(inputs);
    }

    pub fn workRect(r: Ready, slot: usize) !topology.WorkRect {
        if (r.manifest.native_topology == null) return error.UnboundS2BackdropTopology;
        return topology.rect(r.manifest.width, r.manifest.height, slot);
    }

    /// Exposes the original cell and template. This notably does NOT claim
    /// an S2-specific UV transform, winding, secondary projection, palette
    /// blend, or that this alone is sufficient to rasterize the floor.
    pub fn cell(r: Ready, l: Layer, index: usize) !Cell {
        const t = r.layer(l);
        if (index >= t.cells.bytes) return error.UnboundS2BackdropSample;
        const id = r.span(t.cells)[index];
        const tile = if (l == .terrain and r.manifest.native_cells != null) id & 0x7f else id;
        return .{ .tile = id, .source_template = r.span(t.tiles)[@as(usize, tile) * 4 ..][0..4].* };
    }
};

// Primary 8010FF40..58 and 8010FFF0..80110078 (VB17); same VC02
// 8010F124..3C and 8010F1D4..8010F25C. The primary renderer supplies
// the bottom +31 edge. Secondary 80110204..2DC resolves base UV by the
// section byte37, proven 32 by the transport, without applying a flip.
fn localCellUv(c: Cell, l: Layer, x: u8, y: u8) ![2]u8 {
    const t = c.source_template;
    if (t[1] >= 16 or t[3] != 0) return error.UnboundS2BackdropSample;
    const local_x = if (l == .terrain and c.tile & 0x80 != 0) 31 - x else x;
    return .{ (t[1] & 3) * 32 + local_x, (t[1] >> 2) * 32 + y };
}

test "authored 32-cell origin and isolated native primary horizontal mirror" {
    const c = Cell{ .tile = 0x81, .source_template = .{ 1, 6, 2, 0 } };
    try std.testing.expectEqual([2]u8{ 95, 32 }, try localCellUv(c, .terrain, 0, 0));
    try std.testing.expectEqual([2]u8{ 64, 63 }, try localCellUv(c, .terrain, 31, 31));
    try std.testing.expectEqual([2]u8{ 64, 32 }, try localCellUv(c, .secondary, 0, 0));
    try std.testing.expectError(error.UnboundS2BackdropSample, localCellUv(.{ .tile = 1, .source_template = .{ 0, 16, 0, 0 } }, .terrain, 0, 0));
    try std.testing.expectError(error.UnboundS2BackdropSample, localCellUv(.{ .tile = 1, .source_template = .{ 0, 0, 0, 1 } }, .secondary, 0, 0));
}
