//! Decode battle actor reaction scripts and schedule their samples on spell timelines.
const std = @import("std");
const actor_script = @import("actor_script.zig");
const assets = @import("battle_spells/packet.zig");
const mips = @import("battle_spells/mips.zig");
const ps1 = @import("ps1_release.zig");
const main_base = @import("items.zig").main_base;

fn bodyAndLayout(src: anytype) struct { body: []const u8, layout: ps1.MainLayout } {
    return if (@TypeOf(src) == mips.Image)
        .{ .body = src.body, .layout = src.layout }
    else
        .{ .body = src, .layout = .reference };
}

fn readI16(main_body: []const u8, addr: u32) i16 {
    const off: usize = @intCast(addr - main_base);
    return std.mem.readInt(i16, main_body[off..][0..2], .little);
}

pub const RawReactionTrack = struct {
    offsets: []const [2]i16,
    flash_frames: []const ?u8,
    release: u16,

    pub fn at(self: RawReactionTrack, start: u16) assets.SpellReaction {
        return .{
            .start = start,
            .release = self.release,
            .offsets = self.offsets,
            .flash_frames = self.flash_frames,
        };
    }
};

pub fn reactionTrack(arena: std.mem.Allocator, src: anytype, address: u32) !RawReactionTrack {
    const info = bodyAndLayout(src);
    const main_body = info.body;
    var cursor = info.layout.data(address);
    var offset = [2]i16{ 0, 0 };
    var result: std.ArrayList([2]i16) = .empty;
    var flash_start: ?usize = null;
    var flash_end: ?usize = null;
    var period: i16 = 0;
    var release: ?usize = null;
    var palette_start: i16 = 1;
    var white = false;

    for (0..64) |_| {
        const op = readI16(main_body, cursor);
        if (op == 0) {
            if (flash_start == null or flash_end == null or release == null or (!white and period != 4)) {
                return error.UnresolvedReactionPaletteTiming;
            }
            const offsets = result.items[1..];
            const frames = try arena.alloc(?u8, offsets.len);
            const fs = flash_start.?;
            const fe = flash_end.?;
            for (0..offsets.len) |age| {
                if (white) {
                    frames[age] = if (fs <= age and age < fe) 3 else null;
                } else {
                    frames[age] = if (fs < age and age < fe)
                        @intCast(@as(usize, @intCast(@mod(@divFloor(@as(i32, @intCast(age - fs)), period), 3))) + @as(usize, if (palette_start == 4) 4 else 0))
                    else
                        null;
                }
            }
            return .{
                .offsets = try arena.dupe([2]i16, offsets),
                .flash_frames = frames,
                .release = @intCast(release.?),
            };
        }
        const op_u: usize = @intCast(op);
        const length: usize = if (op == 42)
            2 + @as(usize, @intCast(readI16(main_body, cursor + 2)))
        else
            actor_script.op_len_hw[op_u] orelse return error.UnsupportedReactionOp;
        var args_buf: [8]i16 = undefined;
        for (0..length - 1) |ai| args_buf[ai] = readI16(main_body, cursor + @as(u32, @intCast(2 + ai * 2)));
        const args = args_buf[0 .. length - 1];

        if (op == 3) {
            for (0..@as(usize, @intCast(args[0]))) |_| try result.append(arena, offset);
        } else if (op == 30) {
            if (args.len == 1 and args[0] == 99 and !white) flash_end = result.items.len - 1;
            try result.append(arena, offset);
        } else if (op == 25) {
            if (args[0] != 1) return error.UnsupportedReactionOffsetMode;
            offset = .{ args[1], args[2] };
        } else if (op == 4) {
            if (!((args.len == 1 and args[0] == 1) or (white and args.len == 1 and args[0] == 0))) {
                return error.UnresolvedMagicHurtAnimation;
            }
        } else if (op == 35) {
            if (!(args.len == 2 and args[0] == 0 and args[1] == 13)) return error.UnresolvedMagicColorCallback;
            flash_start = result.items.len - 1;
        } else if (op == 38) {
            if (flash_start != null) return error.MixedReactionPaletteModes;
            white = true;
            flash_start = result.items.len - 1;
        } else if (op == 39) {
            if (!white) return error.WhiteReactionResetWithoutStart;
            flash_end = result.items.len - 1;
        } else if (op == 42) {
            if (args.len != 4 or args[0] != 3 or args[1] != 0 or (args[2] != 1 and args[2] != 4) or args[3] != 4) {
                return error.UnresolvedReactionPaletteParams;
            }
            palette_start = args[2];
            period = args[3];
        } else if (op == 16) {
            if (!(args.len == 2 and args[0] == 0 and args[1] == 1)) return error.UnresolvedReactionReleaseFlags;
            release = result.items.len - 1;
        } else if (op != 15) {
            return error.UnresolvedMagicReactionOpcode;
        }
        cursor += @intCast(length * 2);
    }
    return error.UnterminatedMagicReaction;
}

pub fn fogTrack(arena: std.mem.Allocator, src: anytype) !RawReactionTrack {
    const info = bodyAndLayout(src);
    const main_body = info.body;
    var cursor: u32 = info.layout.data(0x8016F1CC);
    var offsets: std.ArrayList([2]i16) = .empty;
    var frames: std.ArrayList(?u8) = .empty;
    var offset = [2]i16{ 0, 0 };
    var white = false;
    var release: ?usize = null;

    for (0..64) |_| {
        const op = readI16(main_body, cursor);
        if (op == 0) {
            const rel = release orelse return error.MissingFogActorRelease;
            return .{
                .release = @intCast(rel),
                .offsets = try arena.dupe([2]i16, offsets.items[1..]),
                .flash_frames = try arena.dupe(?u8, frames.items[1..]),
            };
        }
        const count: usize = actor_script.op_len_hw[@intCast(op)] orelse return error.UnsupportedFogReactionOp;
        if (op == 3) {
            const cnt: usize = @intCast(readI16(main_body, cursor + 2));
            for (0..cnt) |_| {
                try offsets.append(arena, offset);
                try frames.append(arena, if (white) 3 else null);
            }
        } else if (op == 25) {
            offset = .{ readI16(main_body, cursor + 4), readI16(main_body, cursor + 6) };
        } else if (op == 38) {
            white = true;
        } else if (op == 39) {
            white = false;
        } else if (op == 16) {
            release = offsets.items.len - 1;
        } else if (op != 4 and op != 15) {
            return error.UnsupportedFogHitOpcode;
        }
        cursor += @intCast(count * 2);
    }
    return error.UnterminatedFogReaction;
}

const SupportTrack = struct {
    animation: u8,
    tints: []const assets.ReactionTint,
    flashes: []const ?u8,
};

fn supportTrack(arena: std.mem.Allocator, src: anytype) !SupportTrack {
    const info = bodyAndLayout(src);
    const main_body = info.body;
    var cursor: u32 = info.layout.data(0x8016F234);
    var colors: std.ArrayList(assets.ReactionTint) = .empty;
    var flashes: std.ArrayList(?u8) = .empty;
    var white = false;
    var color = assets.ReactionTint{ 128, 128, 128 };
    var animation: u8 = 1;

    for (0..32) |_| {
        const op = readI16(main_body, cursor);
        if (op == 0) {
            return .{
                .animation = animation,
                .tints = colors.items[1..],
                .flashes = flashes.items[1..],
            };
        }
        const length: usize = actor_script.op_len_hw[@intCast(op)] orelse return error.UnsupportedSupportOp;
        if (op == 4) {
            animation = @intCast(readI16(main_body, cursor + 2));
        } else if (op == 3) {
            const cnt: usize = @intCast(readI16(main_body, cursor + 2));
            try colors.appendNTimes(arena, color, cnt);
            try flashes.appendNTimes(arena, if (white) 3 else null, cnt);
        } else if (op == 38) {
            white = true;
        } else if (op == 39) {
            white = false;
        } else if (op == 41) {
            color = .{
                @intCast(readI16(main_body, cursor + 2)),
                @intCast(readI16(main_body, cursor + 4)),
                @intCast(readI16(main_body, cursor + 6)),
            };
        } else {
            return error.UnsupportedSupportResponseOperation;
        }
        cursor += @intCast(length * 2);
    }
    return error.UnterminatedSupportResponse;
}

fn ageSinceRestart(frame: usize, restarts: []const usize) usize {
    var latest = restarts[0];
    for (restarts) |at| {
        if (at <= frame) latest = at;
    }
    return frame - latest;
}

pub fn supportReaction(arena: std.mem.Allocator, src: anytype, start: u16, duration: usize) !assets.SpellReaction {
    return supportRestarts(arena, src, start, duration, &.{start});
}

/// A scene end pads with neutral samples. Without one the last restart plays to completion.
pub fn supportRestarts(arena: std.mem.Allocator, src: anytype, start: u16, scene_end: ?usize, restarts: []const usize) !assets.SpellReaction {
    const base = try supportTrack(arena, src);
    const last = restarts[restarts.len - 1];
    const stop = scene_end orelse last + base.tints.len;
    const span = stop - start;
    const len = @max(span, base.tints.len);
    const offsets = try arena.alloc([2]i16, len);
    @memset(offsets, .{ 0, 0 });
    const tints = try arena.alloc(assets.ReactionTint, len);
    const flashes = try arena.alloc(?u8, len);
    for (0..len) |i| {
        const age = if (i < span) ageSinceRestart(start + i, restarts) else i;
        tints[i] = if (age < base.tints.len) base.tints[age] else .{ 128, 128, 128 };
        flashes[i] = if (age < base.flashes.len) base.flashes[age] else null;
    }
    return .{
        .start = start,
        .release = @intCast(last + base.tints.len - start),
        .animation = base.animation,
        .offsets = offsets,
        .tints = tints,
        .flash_frames = flashes,
    };
}

pub const RestartOptions = struct {
    active_samples: bool = false,
    stop_at: enum { track_end, release } = .track_end,
};

pub fn buildRestartedReaction(
    arena: std.mem.Allocator,
    src: anytype,
    addr: u32,
    start: u16,
    restarts: []const usize,
    options: RestartOptions,
) !assets.SpellReaction {
    const base = try reactionTrack(arena, src, addr);
    const last = restarts[restarts.len - 1];
    const stop = last + switch (options.stop_at) {
        .track_end => base.offsets.len,
        .release => @as(usize, base.release),
    };
    const len = stop - start;
    const offs = try arena.alloc([2]i16, len);
    const flashes = try arena.alloc(?u8, len);
    const active = if (options.active_samples) try arena.alloc(bool, len) else try arena.alloc(bool, 0);
    for (start..stop) |u| {
        const idx = u - start;
        const age = ageSinceRestart(u, restarts);
        const on = age < base.offsets.len;
        offs[idx] = if (on) base.offsets[age] else .{ 0, 0 };
        flashes[idx] = if (on) base.flash_frames[age] else null;
        if (options.active_samples) active[idx] = on;
    }
    return .{
        .start = start,
        .release = @intCast(last + base.release - start),
        .offsets = offs,
        .flash_frames = flashes,
        .active_samples = active,
    };
}

pub fn windReaction(arena: std.mem.Allocator, src: anytype, start: u16) !assets.SpellReaction {
    const info = bodyAndLayout(src);
    const main_body = info.body;
    var cursor: u32 = info.layout.data(0x8016F088);
    var offset = [2]i16{ 0, 0 };
    var color = assets.ReactionTint{ 128, 128, 128 };
    var white = false;
    var offsets: std.ArrayList([2]i16) = .empty;
    var tints: std.ArrayList(assets.ReactionTint) = .empty;
    var flashes: std.ArrayList(?u8) = .empty;
    for (0..32) |_| {
        const op = readI16(main_body, cursor);
        if (op == 0) {
            const rel: u16 = @intCast(offsets.items.len - 1);
            return .{
                .start = start,
                .release = rel,
                .animation = 1,
                .offsets = try arena.dupe([2]i16, offsets.items[1..]),
                .tints = try arena.dupe(assets.ReactionTint, tints.items[1..]),
                .flash_frames = try arena.dupe(?u8, flashes.items[1..]),
            };
        }
        const length: usize = actor_script.op_len_hw[@intCast(op)] orelse return error.UnsupportedWindReactionOp;
        if (op == 3) {
            const cnt: usize = @intCast(readI16(main_body, cursor + 2));
            for (0..cnt) |_| {
                try offsets.append(arena, offset);
                try tints.append(arena, color);
                try flashes.append(arena, if (white) 3 else null);
            }
        } else if (op == 25) {
            offset = .{ readI16(main_body, cursor + 4), readI16(main_body, cursor + 6) };
        } else if (op == 41) {
            color = .{
                @intCast(readI16(main_body, cursor + 2)),
                @intCast(readI16(main_body, cursor + 4)),
                @intCast(readI16(main_body, cursor + 6)),
            };
        } else if (op == 38) {
            white = true;
        } else if (op == 39) {
            white = false;
        }
        cursor += @intCast(length * 2);
    }
    return error.UnterminatedWindReaction;
}
