//! Ordinary S2 group-1 child resource. These are sprite sequences and resident
//! occupancy rules, not copied textures or a grant of BF program readiness.
const std = @import("std");
const sprite = @import("s2_sprite_sequence.zig");

pub const Anchor = struct { piece: u8, row: u32, attachment: u32, xy: [2]i8 };
pub const Visual = struct { row: u32, clip: sprite.Sequence };
pub const Script = struct { source: u32, active_ticks: u8, random_angle: bool };
pub const Packet = struct {
    lba: u32,
    extent: u32,
    descriptor: u32,
    effects: u32,
    section: u32,
    sequences: u32,
    scripts: [6]Script,
    visuals: []const Visual,
    pub fn validate(p: Packet) !void {
        // The registered BF root comes from FST table[12]. Other disc
        // revisions/sections aren't interchangeable, even at the same index.
        if (p.lba != 97031 or p.extent != 47560 or p.descriptor != 0x6f7c or p.effects != 0x6f38 or p.section != 0x9ffc or p.sequences != 0x9ec4 or p.visuals.len == 0 or p.visuals.len > 37) return error.UnboundS2ChildBank;
        const starts = [_]u32{ 0x800edf38, 0x800edf7c, 0x800edfc8, 0x800ee010, 0x800ee064, 0x800ee0b0 };
        const spans = [_]u8{ 16, 16, 17, 23, 25, 15 };
        for (p.scripts, 0..) |s, i| if (s.source != starts[i] or s.active_ticks != spans[i] or s.random_angle != (i == 1 or i == 3 or i == 4)) return error.UnboundS2ChildBank;
        for (p.visuals, 0..) |v, i| {
            try v.clip.validate();
            if (v.clip.id >= 37 or v.row != p.sequences + 8 * @as(u32, v.clip.id) or (i > 0 and p.visuals[i - 1].clip.id >= v.clip.id)) return error.UnboundS2ChildBank;
            for (v.clip.frames) |frame| if (frame.piece >= 36) return error.UnboundS2ChildBank;
        }
    }
    pub fn visual(p: Packet, id: u16) !*const Visual {
        for (p.visuals) |*v| if (v.clip.id == id) return v;
        return error.UnboundS2ChildVisual;
    }
};
