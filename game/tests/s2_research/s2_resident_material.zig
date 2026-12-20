//! This is a read-only borrow of an actual resident sprite publication and
//! the selected encounter's backdrop. It contains material inputs, never a
//! completed draw-page submission or an authorization to dispose a battle.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
pub const actor_submission = @import("s2_actor_submission.zig");
pub const actor_pages = @import("s2_actor_page_bindings.zig");
pub const page_layout = forms.backdrop.layout;
pub const terrain_light = @import("s2_terrain_lighting.zig");
pub const primary = @import("s2_terrain_submission.zig");
const light = @import("s2_loss_lighting.zig");
const frames = @import("s2_loss_frame.zig");
pub const Actor = struct {
    compact: u8,
    sprite: light.Sprite,
    material: *const forms.actor_material.Material,
    piece: *const forms.actor_material.Piece,
};
pub const Scene = struct {
    request: frames.Request,
    descriptor: u32,
    variant: u32,
    ground: *const forms.Ground,
    backdrop: *const forms.backdrop.Material,
    len: u8,
    actors: [12]Actor = undefined,

    pub fn items(s: *const Scene) []const Actor {
        return s.actors[0..s.len];
    }
};

/// The render caller may load/check the actual original bytes and inspect a
/// published piece. Neither raw formation positions nor numeric HP imply a pose.
pub fn describe(h: anytype, q: anytype, request: frames.Request) !Scene {
    const pending = try h.pendingFrame(q, request.callback);
    if (!std.meta.eql(request, pending) or h.lighting.captured_at != request.previous_submission)
        return error.StaleS2MaterialPublication;
    const sprites = try h.lighting.published(q);
    const b = &q.source.b;
    const ground = b.area.ground(b.encounter.*) orelse return error.UnboundS2Ground;
    const backdrop = if (ground.material) |*m| m else return error.UnboundS2Backdrop;
    try ground.validate();
    if (backdrop.region != b.area.region or backdrop.area != b.area.area) return error.StaleS2MaterialPublication;
    if (q.m == 0) return error.StaleS2MaterialPublication;
    const form = try b.encounter.at(q.source.enemies[0].ref.ordinal);
    var out = Scene{ .request = request, .descriptor = b.encounter.source_offset, .variant = form.source_offset, .ground = ground, .backdrop = backdrop, .len = @intCast(sprites.len) };
    for (sprites, 0..) |rec, i| {
        const s = rec.sprite;
        const mat: *const forms.actor_material.Material = switch (s.source) {
            .party => |r| blk: {
                const p = q.idle[i].active_play orelse return error.StaleS2MaterialPublication;
                const c = p.corpse orelse return error.UnboundS2PartyCorpse;
                if (r.lba != p.lba or r.cid != p.cid or r.row != c.row) return error.StaleS2MaterialPublication;
                const m = if (p.material) |*m| m else return error.UnboundS2ActorPiece;
                try m.checkActive(.{ .cid = p.cid, .lba = p.lba, .extent = p.extent, .section = p.sprite });
                if (c.clip.id != s.sequence or (try m.getFrame(c.clip, s.frame)).id != s.piece) return error.StaleS2MaterialPublication;
                break :blk m;
            },
            .enemy => |r| blk: {
                const owned = try b.actorAt(r.ref.ordinal, r.ref.physical);
                if (!std.meta.eql(r.ref, owned) or r.ref.formation != out.variant) return error.StaleS2MaterialPublication;
                const e = &b.area.enemies[form.slots[r.ref.physical].?.profile];
                const p = if (e.programs) |*p| p else return error.UnboundS2ActorPiece;
                try p.checkOwner(b.area.region, b.area.area, r.ref.profile, e.graphics_offset);
                const idle = p.idle orelse return error.StaleS2MaterialPublication;
                const cycle = if (r.program == idle.normal.source) idle.normal else if (idle.alternate) |c| (if (r.program == c.source) c else return error.StaleS2MaterialPublication) else return error.StaleS2MaterialPublication;
                const m = if (p.material) |*m| m else return error.UnboundS2ActorPiece;
                if (cycle.row != r.row or cycle.clip.id != s.sequence or (try m.getFrame(cycle.clip, s.frame)).id != s.piece or
                    !std.mem.eql(u8, &m.source_hash, &backdrop.source_digest)) return error.StaleS2MaterialPublication;
                break :blk m;
            },
        };
        out.actors[i] = .{ .compact = @intCast(i), .sprite = s, .material = mat, .piece = try mat.get(s.piece) };
    }
    return out;
}

/// Load once per distinct physical resource; duplicate roster slots borrow
/// the same immutable pixels without collapsing their pose or compact identity.
pub const Assets = struct {
    ground: forms.backdrop.Ready,
    actors: [12]forms.actor_material.Loaded = undefined,
    ref: [12]u8 = undefined,
    count: u8 = 0,
    len: u8 = 0,
    allocator: std.mem.Allocator,
    package: *const forms.backdrop.Material,

    pub fn load(scene: *const Scene, io: std.Io, dir: std.Io.Dir, a: std.mem.Allocator) !Assets {
        const bg = try forms.backdrop.Ready.load(scene.backdrop, io, dir, a);
        var out = Assets{ .ground = bg, .allocator = a, .package = scene.backdrop };
        errdefer out.deinit();
        for (scene.items()) |s| {
            const n = for (out.actors[0..out.count], 0..) |old, i| {
                if (old.material == s.material) break @as(u8, @intCast(i));
            } else n: {
                const idx = out.count;
                out.actors[idx] = try forms.actor_material.Loaded.load(s.material, io, dir, a);
                out.count += 1;
                break :n idx;
            };
            out.ref[out.len] = n;
            out.len += 1;
        }
        return out;
    }
    pub fn actor(a: *const Assets, scene: *const Scene, compact: u8) !*const forms.actor_material.Loaded {
        if (a.package != scene.backdrop or a.ground.manifest != a.package or compact >= scene.len or compact >= a.len or a.ref[compact] >= a.count)
            return error.StaleS2MaterialPublication;
        const use = scene.actors[compact];
        const src = &a.actors[a.ref[compact]];
        if (use.compact != compact or src.material != use.material or (try src.material.get(use.sprite.piece)) != use.piece)
            return error.StaleS2MaterialPublication;
        return src;
    }
    pub fn deinit(a: *Assets) void {
        for (a.actors[0..a.count]) |x| a.allocator.free(x.bytes);
        a.allocator.free(a.ground.bytes);
        a.* = undefined;
    }
};
