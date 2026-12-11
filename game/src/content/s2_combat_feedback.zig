//! A projection of one ordinary battle actor program, not field sprites.
//! Offsets name its own PLAY/area container. Timing comes from the authored
//! sequence or movement/wait instruction; no guessed attack duration.
const std = @import("std");
pub const child = @import("s2_recipient_children.zig");
pub const recipient = @import("s2_recipient_effect.zig");
pub const Frame = @import("s2_sprite_sequence.zig").Frame;
pub const Cursor = @import("s2_sprite_sequence.zig").Cursor;
pub const Sequence = @import("s2_sprite_sequence.zig").Sequence;
pub const Mask = struct { set: bool, other: bool, bits: u16 };
pub const Cue = union(enum) {
    sequence: u8,
    wait_sequence,
    delay: u16,
    motion: struct { mode: u8, ticks: u16, offset: [3]i16, velocity: [3]i16 },
    wait_motion,
    signal: Mask, // actor object +128, read at impact/finish
    wait_signal: Mask, // native 35 tests object +128; never a write to the visual-row busy byte
    busy: Mask, // visual row +4, not the same as +128
    handoff: bool, // current playback issuer writes battle+8560
    sound: u16,
    particle: struct { kind: u8, script: u8, delay: u8, offset: [2]i16 },
    halt: u1, // distinct source 0 / 1; never dispatch an unknown suffix
};
pub const Step = struct { word: u16, cue: Cue };
pub const Track = struct {
    id: u8,
    source: u32,
    steps: []const Step,
    clips: []const Sequence,

    pub fn find(t: Track, id: u8) ?Sequence {
        for (t.clips) |c| if (c.id == id) return c;
        return null;
    }
    pub fn validate(t: Track) !void {
        if ((t.id != 1 and t.id != 3 and t.id != 5) or t.source == 0 or t.source & 1 != 0 or t.steps.len == 0 or t.steps.len > 128 or t.clips.len == 0 or t.clips.len > 64) return error.InvalidS2ActionTrack;
        for (t.clips, 0..) |c, i| {
            try c.validate();
            for (t.clips[0..i]) |prev| if (prev.id == c.id) return error.InvalidS2ActionTrack;
        }
        var last_word: u16 = 0;
        var expected_word: u16 = 0;
        var clip: ?Sequence = null;
        var movement = false;
        for (t.steps, 0..) |step, i| {
            if ((i == 0 and step.word != 0) or (i != 0 and step.word <= last_word) or (step.cue == .halt) != (i + 1 == t.steps.len)) return error.InvalidS2ActionTrack;
            {
                if (step.word != expected_word) return error.InvalidS2ActionTrack;
                expected_word += @as(u16, switch (step.cue) {
                    .halt, .wait_sequence, .wait_motion => 1,
                    .sequence, .delay, .sound => 2,
                    .handoff => 3,
                    .signal, .wait_signal, .busy => 4,
                    .particle => 6,
                    .motion => 9,
                });
            }
            last_word = step.word;
            switch (step.cue) {
                .sequence => |id| clip = t.find(id) orelse return error.InvalidS2ActionTrack,
                .wait_sequence => if (clip == null or clip.?.loops) return error.UnboundS2ActionWait,
                .delay => |n| if (n == 0 or n > 32767) return error.InvalidS2ActionTrack,
                .motion => |m| {
                    if ((m.mode != 6 and m.mode != 7 and !(t.id == 3 and m.mode == 5)) or m.ticks < 2 or m.ticks > 1000) return error.UnboundS2ActionMotion;
                    movement = true;
                },
                .wait_motion => if (!movement) return error.UnboundS2ActionMotion,
                .busy => |m| if (m.bits == 0 or m.bits > 255) return error.InvalidS2ActionTrack,
                .signal => |m| if (m.bits == 0) return error.InvalidS2ActionTrack,
                .wait_signal => |m| if (t.id != 3 or m.bits == 0) return error.UnboundS2ActionWait,
                .particle => |p| if (p.kind != 26 or p.script > 1) return error.UnboundS2ActionParticle,
                else => {},
            }
        }
    }
};
pub fn validateBank(tracks: []const Track, container_size: usize) !void {
    if (tracks.len > 3) return error.InvalidS2ActionTrack;
    for (tracks, 0..) |t, i| {
        try t.validate();
        if (@as(u64, t.source) + 2 * @as(u64, t.steps[t.steps.len - 1].word) + 2 > container_size) return error.InvalidS2ActionTrack;
        for (tracks[0..i]) |prior| if (prior.id == t.id) return error.InvalidS2ActionTrack;
    }
}

// One normalized set per physical enemy record. The legacy opening packet
// may omit binding/clip; a general catalog profile never accepts that as a
// source identity. No formation selection or callback permission is implied.
pub const IdleProgram = struct {
    id: u8,
    source: u32,
    row: u32,
    count: ?u16,
    clip: Sequence,

    pub fn validate(p: IdleProgram, extent: u32) !void {
        try p.clip.validate();
        if (p.source == 0 or p.source & 1 != 0 or @as(u64, p.source) + @as(u32, if (p.count != null) 12 else 8) > extent or
            p.row == 0 or p.row & 3 != 0 or @as(u64, p.row) + 8 > extent or p.clip.loops or p.count == 0 or (p.count orelse 0) > 32767) return error.InvalidS2ResidentIdle;
    }
};
pub const EnemyIdle = struct {
    selector: u8,
    rate: u8,
    normal: IdleProgram,
    alternate: ?IdleProgram,
    pub fn validate(e: EnemyIdle, programs: EnemyPrograms) !void {
        const b = programs.binding orelse return error.StaleS2ActorPrograms;
        try e.normal.validate(programs.extent);
        if (e.normal.source >= b.table and e.normal.source < @as(u64, b.table) + 4 * @as(u64, b.count)) return error.InvalidS2ResidentIdle;
        if (e.normal.id != 0 or e.rate > 100 or (e.selector != 0 and e.selector & 0xf0 != 0x80) or
            (e.alternate != null) != (e.selector != 0)) return error.InvalidS2ResidentIdle;
        if (e.alternate) |alt| {
            try alt.validate(programs.extent);
            if (alt.id != e.selector & 15 or alt.id >= b.count or (alt.source >= b.table and alt.source < @as(u64, b.table) + 4 * @as(u64, b.count))) return error.InvalidS2ResidentIdle;
            for (EnemyPrograms.slots, b.entries) |id, off| if (alt.id == id and off != alt.source) return error.StaleS2ActorPrograms;
        }
    }
};
pub const EnemyPrograms = struct {
    material: ?@import("s2_battle_actor_material.zig").Material = null,
    idle: ?EnemyIdle = null,
    record: u32,
    lift: ?u8 = null, // C7E34: enemy record+A4 becomes visual row +5

    extent: u32,
    acts: []const Track,
    recipient_program: ?recipient.Plan,
    knockout: ?recipient.Plan = null,
    binding: ?Binding = null,
    // This is THIS target's sequence 1. Its attack result program is
    // different: the issuer supplies the recipient program.
    recipient_clip: ?Sequence = null,

    pub const slots = [5]u8{ 1, 3, 5, 7, 8 }; // attack, evade, return, knockout, recipient
    pub const Binding = struct { region: u8, area: u8, base: u32, table: u32, sprite: u32, count: u8, entries: [5]?u32 };
    pub fn validate(e: EnemyPrograms) !void {
        if (e.material) |*m| {
            const b = e.binding orelse return error.StaleS2ActorMaterial;
            if (m.source_bytes != e.extent) return error.StaleS2ActorMaterial;
            try m.checkEnemy(.{ .region = b.region, .area = b.area, .base = b.base, .record = e.record, .section = b.sprite });
        }
        if (e.record == 0 or e.record >= e.extent) return error.StaleS2ActorPrograms;
        try validateBank(e.acts, e.extent);
        if (e.idle) |idle| try idle.validate(e);
        if (e.recipient_program) |p| try p.validate(e.extent);
        if (e.knockout) |p| try p.validate(e.extent);
        if (e.binding) |b| {
            if (b.base == 0 or b.count == 0 or b.count >= 128 or b.table == 0 or b.table & 3 != 0 or
                b.sprite == 0 or b.sprite & 3 != 0 or b.table == b.sprite or e.extent - e.record < 0xc0 or
                @as(u64, b.table) + 4 * @as(u64, b.count) > e.extent or @as(u64, b.sprite) + 32 > e.extent) return error.StaleS2ActorPrograms;
            for (slots, b.entries) |id, ptr| {
                if ((id < b.count) != (ptr != null)) return error.StaleS2ActorPrograms;
                if (ptr) |off| if (off == 0 or off & 1 != 0 or off >= e.extent or (off >= b.table and off < @as(u64, b.table) + 4 * @as(u64, b.count))) return error.StaleS2ActorPrograms;
            }
            for (e.acts) |t| {
                const i = std.mem.indexOfScalar(u8, &slots, t.id) orelse return error.StaleS2ActorPrograms;
                if (b.entries[i] != t.source) return error.StaleS2ActorPrograms;
            }
            if (e.knockout) |p| if (b.entries[3] != p.program) return error.StaleS2ActorPrograms;
            if (e.recipient_program) |p| if (b.entries[4] != p.program) return error.StaleS2ActorPrograms;
            if (e.recipient_program != null and b.count <= 8 or e.knockout != null and b.count <= 7) return error.StaleS2ActorPrograms;
        }
        if (e.recipient_clip) |c| {
            try c.validate();
            if (c.id != 1) return error.StaleS2ActorPrograms;
        }
    }
    pub fn checkOwner(e: EnemyPrograms, region: u8, area: u8, record: u32, sprite: u32) !void {
        const b = e.binding orelse return error.StaleS2ActorPrograms;
        if (b.region != region or b.area != area or e.record != record or b.sprite != sprite) return error.StaleS2ActorPrograms;
        try e.validate();
    }
};

/// Resident C9DAC dispatches SLUS EE6B8 on a plain KO'd active
/// human. That script selects sequence 3 from the CURRENT PLAY battle
/// section. This is only its image sequence, not its command/release.
pub const PartyCorpse = struct {
    row: u32,
    frames_at: u32,
    clip: Sequence,

    pub fn validate(c: PartyCorpse, owner: ActivePrograms) !void {
        const row: u32, const at: u32, const piece: u8 = switch (owner.cid) {
            1 => if (owner.lba == 91_212 and owner.extent == 40_944 and owner.table == 0x34 and owner.sprite == 0x3250)
                .{ 0x31d0, 0x3100, 23 }
            else
                return error.StaleS2PartyCorpse,
            80 => if (owner.lba == 90_792 and owner.extent == 19_544 and owner.table == 0x24 and owner.sprite == 0x34a4)
                .{ 0x342c, 0x3368, 24 }
            else
                return error.StaleS2PartyCorpse,
            else => return error.UnboundS2PartyCorpse,
        };
        try c.clip.validate();
        if (c.row != row or c.frames_at != at or c.clip.id != 3 or c.clip.loops or c.clip.frames.len != 1 or
            !std.meta.eql(c.clip.frames[0], Frame{ .piece = piece, .duration = 1, .params = .{ 0, 0 } }))
            return error.StaleS2PartyCorpse;
    }
};

/// Active (slots 0..5) PLAY resource. The character selects a different
/// executable directory from guests. The battle section is NOT the field atlas.
pub const ActivePrograms = struct {
    material: ?@import("s2_battle_actor_material.zig").Material = null,
    cid: u8,
    lba: u32,
    extent: u32,
    table: u32,
    sprite: u32,
    count: u8,
    evade_offset: u32,
    evade: ?Track,
    hit_row: u32,
    hit_clip: Sequence,
    corpse: ?PartyCorpse = null,
    /// table[0] of this exact active PLAY. Present only for the ordinary
    /// zero-selector/rate, select own sequence 0, wait, then halt-0 loop.
    neutral_idle: ?u32 = null,
    // Section+24's own 20-byte piece row, pointer at +16. The first
    // signed pair is selected by CF268 mode zero, not the part rectangle.
    hit_anchors: []const child.Anchor = &.{},
    pub fn hitAnchor(p: ActivePrograms, piece: u8) !child.Anchor {
        for (p.hit_anchors) |a| if (a.piece == piece) return a;
        return error.UnboundS2ChildAnchor;
    }
    pub fn corpseSequence(p: ActivePrograms) !Sequence {
        try p.validate();
        return (p.corpse orelse return error.UnboundS2PartyCorpse).clip;
    }

    pub fn validate(p: ActivePrograms) !void {
        if (p.material) |*m| try m.checkActive(.{ .cid = p.cid, .lba = p.lba, .extent = p.extent, .section = p.sprite });
        if (p.cid == 0 or p.cid >= 85 or p.lba == 0 or p.extent < 36 or
            p.table < 36 or p.table & 3 != 0 or p.sprite < 36 or p.sprite & 3 != 0 or p.sprite == p.table or
            @as(u64, p.sprite) + 32 > p.extent or p.count <= 3 or @as(u64, p.table) + 4 * (@as(u64, p.count) + 1) > p.extent or
            p.evade_offset & 1 != 0 or p.evade_offset < @as(u64, p.table) + 4 * (@as(u64, p.count) + 1) or p.evade_offset >= p.extent or
            p.hit_row & 3 != 0 or p.hit_row == 0 or @as(u64, p.hit_row) + 8 > p.extent or p.hit_clip.id != 1)
            return error.StaleS2ActorPrograms;
        if (p.neutral_idle) |pc| if (pc & 1 != 0 or pc < @as(u64, p.table) + 4 * (@as(u64, p.count) + 1) or @as(u64, pc) + 8 > p.sprite or pc == p.evade_offset) return error.StaleS2ActorPrograms;
        try p.hit_clip.validate();
        if (p.corpse) |c| try c.validate(p);
        if (p.hit_anchors.len > p.hit_clip.frames.len) return error.StaleS2ActorPrograms;
        for (p.hit_anchors, 0..) |v, i| {
            if (v.row & 3 != 0 or v.row == 0 or @as(u64, v.row) + 20 > p.extent or v.attachment == 0 or @as(u64, v.attachment) + 2 > p.extent) return error.StaleS2ActorPrograms;
            for (p.hit_anchors[0..i]) |o| if (o.piece == v.piece) return error.StaleS2ActorPrograms;
            for (p.hit_clip.frames) |fr| {
                if (fr.piece == v.piece) break;
            } else return error.StaleS2ActorPrograms;
        }
        if (p.evade) |t| {
            if (t.id != 3 or t.source != p.evade_offset) return error.StaleS2ActorPrograms;
            try validateBank(&.{t}, p.extent);
        }
    }
};
