//! Startup register order for this portable presentation. Never implies that
//! a PSX transfer completed or that an arbitrary previous frame used it.
const std = @import("std");
const forms = @import("s2_ordinary_formations");
const mat = forms.actor_material;
const layout = forms.backdrop.layout;
const scene = @import("s2_resident_material.zig");

pub const Prior = struct {
    /// The port caller's explicit known-empty graphics setup for ONE visit,
    /// never inferred from a blank texture at the end of the fight.
    reset: ?struct { attempt: *const anyopaque, generation: u64, visit: u64 } = null,
    pub fn afterGraphicsReset(attempt: *const anyopaque, generation: u64, visit: u64) Prior {
        return .{ .reset = .{ .attempt = attempt, .generation = generation, .visit = visit } };
    }
};
pub const Bindings = struct {
    pages: [12]?layout.Batch = @splat(null),

    pub fn allocate(h: anytype, q: anytype, s: *const scene.Scene, prior: *const Prior) !Bindings {
        const reset = prior.reset orelse return error.UnboundS2ActorPagePrior;
        if (reset.attempt != s.request.attempt or reset.generation != s.request.generation or reset.visit != s.request.visit)
            return error.StaleS2ActorPagePrior;
        // BBB60's already-verified receipt records working +62 for each
        // original saved participant. The accepted flags-zero two-human
        // line did not replace either member. C770C walks these physical
        // slots ascending, skips zero IDs, and compacts them. Current
        // front/back rank and number of empty slots are not page indices.
        const saved = h.saved orelse return error.StaleS2ActorPagePrior;
        if (q.n != saved.physical_slots.len or q.m == 0 or s.len != q.n + q.m)
            return error.StaleS2ActorPagePrior;
        const prefix = s.backdrop.actor_pages orelse return error.UnboundS2ActorPageLayout;
        var allocator = try prefix.open();
        var result: Bindings = .{};
        for (saved.physical_slots, 0..) |physical, i| {
            if (physical >= 6 or (i != 0 and physical <= saved.physical_slots[i - 1]) or
                s.actors[i].sprite.source != .party or q.source.people[i].cid != s.actors[i].sprite.source.party.cid)
                return error.StaleS2ActorPagePrior;
            result.pages[i] = try allocator.add(s.actors[i].material.sheet orelse return error.UnboundS2ActorPageLayout);
        }
        const f = try q.source.b.encounter.at(q.source.enemies[0].ref.ordinal);
        if (f.source_offset != s.variant) return error.StaleS2ActorPagePrior;
        // C8090 queues variant +4..9 exactly as stored, including unoccupied
        // enemy resources. One authenticated sheet can serve multiple bodies.
        for (f.setup.preloads) |maybe| if (maybe) |p| {
            const hdr = p.sheet orelse return error.UnboundS2ActorPageLayout;
            const pages = try allocator.add(hdr);
            for (s.items()[q.n..]) |actor| {
                if (actor.sprite.source != .enemy) return error.StaleS2ActorPagePrior;
                const ref = actor.sprite.source.enemy.ref;
                if (ref.local_id != p.local_id) continue;
                const id = actor.material.identity;
                if (id != .enemy or ref.profile != p.enemy_offset or id.enemy.record != ref.profile or
                    id.enemy.section != p.graphics_offset or actor.material.sheet == null or
                    !std.meta.eql(actor.material.sheet.?, hdr) or result.pages[actor.compact] != null)
                    return error.StaleS2ActorPagePrior;
                result.pages[actor.compact] = pages;
            }
        };
        for (result.pages[0..s.len]) |p| if (p == null) return error.UnboundS2ActorPageLayout;
        return result;
    }
    pub fn slot(b: *const Bindings, compact: u8, part: mat.Part) !u8 {
        const sample = part.native orelse return error.UnboundS2ActorPageLayout;
        if (compact >= b.pages.len) return error.UnboundS2ActorPageLayout;
        const pages = b.pages[compact] orelse return error.UnboundS2ActorPageLayout;
        if (sample.page >= pages.count) return error.UnboundS2ActorPageLayout;
        return pages.slots[sample.page];
    }
};
