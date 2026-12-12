//! The compact drawable's lighting-control byte in the bounded loss path.
//! D0294 -> CFBCC allocates the 48-byte object; CFC0C writes +0=1 and
//! CFC9C..CFCA8 establishes base RGB. D03EC binds it at compact work+28.
//! CFDA0/D000C selects computed light or the base RGB; BC180 only clears
//! that selector. It does not hide the sprite, stop its VM, or free a row.
const std = @import("std");
const ko = @import("s2_knockout_playback.zig");
const host = @import("../battle_actor_host.zig");
const form = @import("s2_ordinary_formations");
const f = form.feedback;

pub const constructor_bind: u32 = 0x800d03ec;
pub const constructor_control: u32 = 0x800cfc0c;
pub const lighting_test: u32 = 0x800d000c;
pub const loss_clear: u32 = 0x800bc180;
const base_rgb = [3]u8{ 128, 128, 128 };

pub const Sprite = struct {
    source: union(enum) {
        party: struct { cid: u8, lba: u32, row: u32 },
        enemy: struct { ref: form.EnemyRef, program: u32, row: u32 },
    },
    sequence: u8,
    frame: u8,
    piece: u8,
    position_q12: [3]i32,
};

pub const Record = struct {
    row: *const ko.Row,
    actor: *const host.Actor,
    control0: u8 = 1,
    rgb: [3]u8 = base_rgb,
    sprite: Sprite,
};

fn sameClip(a: f.Sequence, b: f.Sequence) bool {
    return a.id == b.id and a.loops == b.loops and a.frames.ptr == b.frames.ptr and a.frames.len == b.frames.len;
}
fn sameFrame(a: *const host.Actor, c: f.Cursor, clip: f.Sequence) bool {
    return sameClip(c.sequence, clip) and c.index < clip.frames.len and a.animation == c.sequence.id and
        a.frame == c.index and a.frame_remaining == c.remaining and a.animating == c.playing;
}
fn checkClear(countdown: i16, already: bool, control0: u8) !void {
    if (countdown != 1 or already) return error.StaleS2LossLighting;
    if (control0 != 1) return error.UnboundS2LossLighting;
}

pub const Bank = struct {
    anchor: ?*const Bank = null,
    owner: *const anyopaque = undefined,
    view: *const ko.View = undefined,
    rows: [*]const ko.Row = undefined,
    actors: [*]const host.Actor = undefined,
    generation: u64 = 0,
    len: u8 = 0,
    installed_at: ?u32 = null,
    captured_at: ?u32 = null,
    cleared_at: ?u32 = null,
    records: [12]Record = undefined,

    pub fn items(b: *const Bank) []const Record {
        return b.records[0..b.len];
    }

    fn requireScope(q: anytype) !void {
        if (q.anchor != q or q.generation == 0 or q.source.anchor != q.source or q.source.generation != q.generation or
            q.source.playback_owner != @as(*const anyopaque, @ptrCast(q)) or q.loss == null or q.source.round != 2 or
            q.view.list != q.source or q.view.runtime != q.runtime or q.view.runtime.actors.ptr != q.body or q.view.rows.ptr != q.rows or
            q.view.party_updates != true or q.view.enemy_updates != true or q.source.flags != 0)
            return error.StaleS2LossLighting;
        const n: usize = @as(usize, q.n) + q.m;
        if (q.n == 0 or q.m == 0 or n > 12 or q.n != q.source.n or q.m != q.source.m or q.view.rows.len != n or
            q.view.runtime.actors.len != n) return error.UnboundS2LossLighting;
    }

    fn sourceSprite(q: anytype, i: u8) !Sprite {
        const row = &q.view.rows[i];
        const body = &q.view.runtime.actors[i];
        const idle = &q.idle[i];
        // Admitted scripts have no base-RGB op (C0848), except a reset to
        // base (C08B8); contact tint is nested palette state, not base RGB.
        // No active/unbound holder or generic drawable modifier can stand in
        // for the scoped PLAY/area clip. Offscreen does not mean absent.
        if (idle.active != null or row.flags & 3 != 3 or row.tint != null or !std.meta.eql(row.object_offset, [2]i16{ 0, 0 }) or
            body.color != null or body.highlights != 0 or body.owner != i or body.movement != null)
            return error.UnboundS2LossLighting;
        const machine = body.machine orelse return error.UnboundS2LossLighting;
        if (machine.actor != i) return error.StaleS2LossLighting;
        if (i < q.n) {
            const active = idle.active_play orelse return error.UnboundS2LossLighting;
            const dead = if (idle.dead) |*d| d else return error.UnboundS2LossLighting;
            if (row.identity != .party or row.identity.party != q.source.people[i].cid or row.identity.party != active.cid or
                !row.ko_ack or row.status != 0x00800000 or q.source.people[i].hp != 0 or body.animation != 3)
                return error.UnboundS2LossLighting;
            const program = for (q.source.b.active_programs) |*p| {
                if (p.cid == active.cid) break p;
            } else return error.UnboundS2LossLighting;
            if (program != active) return error.StaleS2LossLighting;
            try dead.verify(body, row, i, active);
            const clip = try active.corpseSequence();
            const c = dead.cursor orelse return error.UnboundS2LossLighting;
            if (!sameFrame(body, c, clip)) return error.StaleS2LossLighting;
            return .{ .source = .{ .party = .{ .cid = active.cid, .lba = active.lba, .row = active.corpse.?.row } }, .sequence = c.sequence.id, .frame = c.index, .piece = c.frame().piece, .position_q12 = body.position_q12 };
        }
        const ref = q.source.enemies[i - q.n].ref;
        if (row.identity != .enemy or !std.meta.eql(row.identity.enemy, ref) or !std.meta.eql(ref, try q.source.b.actorAt(ref.ordinal, ref.physical)) or
            row.status != 0 or row.ko_ack or q.source.enemies[i - q.n].hp == 0 or idle.dead != null or
            machine.instructions.ptr != &idle.code) return error.UnboundS2LossLighting;
        const variant = try q.source.b.encounter.at(ref.ordinal);
        const profile = q.source.b.area.enemies[variant.slots[ref.physical].?.profile];
        const programs = profile.programs orelse return error.UnboundS2LossLighting;
        try programs.checkOwner(ref.region, ref.area, ref.profile, profile.graphics_offset);
        const bank = programs.idle orelse return error.UnboundS2LossLighting;
        const id = row.program_id orelse return error.UnboundS2LossLighting;
        const src = if (id == bank.normal.id) bank.normal else if (bank.alternate) |p| (if (p.id == id) p else return error.UnboundS2LossLighting) else return error.UnboundS2LossLighting;
        const c = idle.cursor;
        if (!sameFrame(body, c, src.clip)) return error.StaleS2LossLighting;
        return .{ .source = .{ .enemy = .{ .ref = ref, .program = src.source, .row = src.row } }, .sequence = c.sequence.id, .frame = c.index, .piece = c.frame().piece, .position_q12 = body.position_q12 };
    }

    /// Only the source-bound post-contact/pre-disposal controller may
    /// publish this portable record. No claim about arbitrary prior art.
    pub fn install(b: *Bank, q: anytype) !void {
        try requireScope(q);
        if (b.anchor != null or q.stage != .before_disposal or q.loss.?.freed != null or q.count == 0 or q.count > 30 or q.next != q.count or
            q.source.phase != .list_exhausted or q.source.released_contacts != @as(u30, @truncate((@as(u32, 1) << @as(u5, @intCast(q.count))) - 1)))
            return error.StaleS2LossLighting;
        const len: u8 = @intCast(q.view.rows.len);
        var entries: [12]Record = undefined;
        for (0..len) |i| entries[i] = .{ .row = &q.view.rows[i], .actor = &q.view.runtime.actors[i], .sprite = try sourceSprite(q, @intCast(i)) };
        b.* = .{ .anchor = b, .owner = q, .view = q.view, .rows = q.rows, .actors = q.body, .generation = q.generation, .len = len, .installed_at = q.ordinal, .captured_at = q.ordinal, .records = entries };
    }

    fn attached(b: *const Bank, q: anytype) !void {
        try requireScope(q);
        if (b.anchor != b or b.owner != @as(*const anyopaque, @ptrCast(q)) or b.view != q.view or b.rows != q.rows or
            b.actors != q.body or b.generation != q.generation or b.len != q.view.rows.len)
            return error.StaleS2LossLighting;
        for (b.items(), 0..) |r, i| {
            if (r.row != &q.view.rows[i] or r.actor != &q.view.runtime.actors[i] or !std.meta.eql(r.rgb, base_rgb))
                return error.StaleS2LossLighting;
        }
    }

    /// Capture the completed real sprite tick using its published ordinal. No
    /// camera approximation, projection, pixel work or extra actor update.
    pub fn capture(b: *Bank, q: anytype) !void {
        try b.attached(q);
        if (q.pass != .after_sprites or q.stage != .loss_fading or b.captured_at == null or @as(u64, b.captured_at.?) + 1 != q.ordinal)
            return error.StaleS2LossLighting;
        var proposed: [12]Sprite = undefined;
        for (0..b.len) |i| proposed[i] = try sourceSprite(q, @intCast(i));
        for (b.records[0..b.len], proposed[0..b.len]) |*r, pose| r.sprite = pose;
        b.captured_at = q.ordinal;
    }

    /// Only a completed sprite publication may lend actor rows to a material
    /// consumer. Never re-select an animation or advance a cursor to draw it.
    pub fn published(b: *const Bank, q: anytype) ![]const Record {
        try b.attached(q);
        if (b.captured_at != q.ordinal or b.cleared_at == null or b.cleared_at.? > q.ordinal)
            return error.StaleS2LossLighting;
        for (b.items(), 0..) |r, i| {
            if (r.control0 != 0 or !std.meta.eql(r.sprite, try sourceSprite(q, @intCast(i)))) return error.StaleS2LossLighting;
        }
        return b.items();
    }

    /// BC180 (already decremented to 1), within its actual main pass.
    /// Unlike a sprite retirement, no pointer or eligibility flag is cleared.
    pub fn clear(b: *Bank, q: anytype) !u8 {
        try b.attached(q);
        if (q.pass != .main or q.stage != .loss_fading or q.loss.?.freed == null or q.source.phase != .disposed or
            q.ordinal == std.math.maxInt(u32) or b.captured_at != q.ordinal) return error.StaleS2LossLighting;
        for (b.items(), 0..) |r, i| {
            try checkClear(q.delay, b.cleared_at != null, r.control0);
            _ = try sourceSprite(q, @intCast(i));
        }
        for (b.records[0..b.len]) |*r| r.control0 = 0;
        b.cleared_at = q.ordinal + 1;
        return b.len;
    }
};

test "BC180 requires the exact one-count edge and a still-lit record" {
    try checkClear(1, false, 1);
    try std.testing.expectError(error.StaleS2LossLighting, checkClear(2, false, 1));
    try std.testing.expectError(error.StaleS2LossLighting, checkClear(0, false, 1));
    try std.testing.expectError(error.StaleS2LossLighting, checkClear(1, true, 1));
    try std.testing.expectError(error.UnboundS2LossLighting, checkClear(1, false, 0));
}
