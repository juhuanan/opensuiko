//! Source-qualified lighting for an ordinary submitted mesh. This immutable
//! diagnostic reconstructs the area initializer and unmodified stage root;
//! it neither invents a pre-battle third light nor presents a complete scene.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const lamp = forms.backdrop.light;
const material = @import("s2_resident_material.zig");
const attachment = @import("s2_child_attachment.zig");
const native = @import("s2_terrain_submission.zig");
const frames = @import("s2_loss_frame.zig");

/// Holds the renderer's actual retained third direction row/color column.
/// Creating a fresh output texture does not reset these global registers.
/// No mutable or unknown source-setting override can claim this setup pass.
pub const Prior = struct {
    third: ?lamp.ThirdLamp = null,
    pub fn afterGraphicsReset() Prior {
        return .{ .third = lamp.ThirdLamp.afterGraphicsReset() };
    }
};
pub const Shading = struct {
    owner: *const native.Plan,
    source: *const lamp.Source,
    prior: *const Prior,
    captured: lamp.ThirdLamp,
    normals: []lamp.Vec,
    colors: []lamp.RGB,
    registers: lamp.Registers,
    allocator: std.mem.Allocator,

    pub fn fromAreaSetup(a: std.mem.Allocator, p: *const native.Plan, h: anytype, q: anytype, request: frames.Request, assets: *const material.Assets, previous: *const Prior) !Shading {
        try p.ensureLive(h, q, request, assets);
        const source = try assets.ground.areaLight();
        const third = previous.third orelse return error.UnboundS2PreviousLight;
        const g = p.projection.ground;
        const colors = try a.alloc(lamp.RGB, g.vertices.len);
        errdefer a.free(colors);
        const norms = try lamp.normals.build(a, g.width, g.height, g.vertices);
        errdefer a.free(norms);
        const regs = try lamp.Registers.initial(source.*, attachment.sincos(source.azimuth), third);
        // The proven submit routine loads RGBC 0x3c808080 / 0x34808080.
        // GT4 NCCT then NCCS and GT3's NCCT all consume the SAME table;
        // preserve source indices (GT3 skips corner 0).
        for (norms, colors) |n, *c| c.* = regs.shade(n, @splat(128));
        return .{ .owner = p, .source = source, .prior = previous, .captured = third, .normals = norms, .colors = colors, .registers = regs, .allocator = a };
    }
    pub fn ensureLive(s: *const Shading, p: *const native.Plan, h: anytype, q: anytype, request: frames.Request, assets: *const material.Assets) !void {
        if (s.owner != p or s.prior.third == null or !std.meta.eql(s.prior.third.?, s.captured) or assets.package.native_light == null or s.source != &assets.package.native_light.?)
            return error.StaleS2TerrainLighting;
        try p.ensureLive(h, q, request, assets);
    }
    /// The mature backdrop's D3710/DA33C color uses live RGB*clamped
    /// angle >>10, then masks off three low bits; no GTE NCCS per tile.
    /// Only reconstruct the sourced area-initial color here; the enable
    /// and ordering of an actual secondary draw are separate state.
    pub fn secondaryTint(s: *const Shading) lamp.RGB {
        return forms.backdrop.secondary_projection.setupTint(s.source.color1, s.source.tilt);
    }
    pub fn deinit(s: *Shading) void {
        s.allocator.free(s.normals);
        s.allocator.free(s.colors);
        s.* = undefined;
    }
};
