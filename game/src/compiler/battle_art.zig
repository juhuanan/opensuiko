//! Native PS1 battle sprite-section decoder, pose packer with SHA-256
//! deduplication, actor-script timing parser (cast/attack/knockout/dodge),
//! and item/revival clip exporter.
//!
//! Python reference oracles:
//!   kit/tools/export_battle_trial.py  (section_art, attack_schedule, foot_offset_y)
//!   kit/tools/journey_battle.py       (script_at, track, revival_art, named_actor_art)
//!   kit/tools/export_va2_battle.py    (_va2_attack_schedule, _va2_knockout_ticks)
//!   kit/tools/export_route_battles.py (_decode_enemy_art, _extract_attack, _knockout_ticks)
const std = @import("std");
const actor_script = @import("actor_script.zig");
const area_art = @import("area_art.zig");
const battle_sections = @import("battle_sections.zig");
const lzss = @import("lzss.zig");

pub const PackedPose = struct {
    rect: area_art.Rect,
    anchor_x: u8,
    anchor_y: u8,
};

pub const TimedPoseFrame = struct {
    pose: PackedPose,
    ticks: u16,
    source_pose: usize,
};

pub const Leap = struct {
    ticks: i16,
    acceleration_step: f64,
    offset: struct { x: i16, y: i16, z: i16 },
    velocity: struct { x: f64, y: f64, z: f64 },
};

/// Placeholder stage type: `battle_art.Motion` never exports staged leaps;
/// the runtime `presentation.Motion` expects an empty `stages` slice here.
pub const EmptyStage = struct {};

pub const Motion = struct {
    approach_start: u32,
    approach: Leap,
    impact_tick: u32,
    ready_tick: u32,
    return_start: u32,
    retreat: Leap,
    duration: u32,
    stages: []const EmptyStage = &.{},
};

pub const NamedClip = struct {
    advances: bool,
    loop: bool,
    frames: []TimedPoseFrame,
};

pub const RevivalArt = struct {
    down: NamedClip,
    recovery: NamedClip,
};

pub const ItemArt = struct {
    idle: NamedClip,
    prepare: NamedClip,
    hold: NamedClip,
    recover: NamedClip,
};

pub const SpriteAtlas = struct {
    allocator: std.mem.Allocator,
    shelf: area_art.ShelfAtlas,
    dedup: std.AutoHashMap([32]u8, area_art.Rect),

    pub fn init(allocator: std.mem.Allocator, width: u16, height: u16) !SpriteAtlas {
        return .{
            .allocator = allocator,
            .shelf = try area_art.ShelfAtlas.init(allocator, width, height),
            .dedup = std.AutoHashMap([32]u8, area_art.Rect).init(allocator),
        };
    }

    pub fn deinit(self: *SpriteAtlas) void {
        self.dedup.deinit();
        self.shelf.deinit(self.allocator);
    }

    pub fn add(self: *SpriteAtlas, src: area_art.RgbaImage) !area_art.Rect {
        var hasher = std.crypto.hash.sha2.Sha256.init(.{});
        var dims: [4]u8 = undefined;
        std.mem.writeInt(u16, dims[0..2], @intCast(src.width), .little);
        std.mem.writeInt(u16, dims[2..4], @intCast(src.height), .little);
        hasher.update(&dims);
        hasher.update(std.mem.sliceAsBytes(src.pixels));
        var digest: [32]u8 = undefined;
        hasher.final(&digest);
        if (self.dedup.get(digest)) |existing| return existing;
        const rect = try self.shelf.add(src);
        try self.dedup.put(digest, rect);
        return rect;
    }

    pub fn packPose(self: *SpriteAtlas, pose: DecodedPose) !PackedPose {
        return .{
            .rect = try self.add(pose.image),
            .anchor_x = pose.anchor_x,
            .anchor_y = pose.anchor_y,
        };
    }
};

pub const DecodedPose = struct {
    image: area_art.RgbaImage,
    anchor_x: u8,
    anchor_y: u8,
};

pub const AnimPair = struct {
    pose: u8,
    ticks: u8,
};

pub const SectionArt = struct {
    poses: []?DecodedPose,
    animations: [][]AnimPair,
    anim_flags: []u8,

    pub fn deinit(self: *SectionArt, allocator: std.mem.Allocator) void {
        for (self.poses) |*maybe| {
            if (maybe.*) |*p| p.image.deinit(allocator);
        }
        allocator.free(self.poses);
        for (self.animations) |a| allocator.free(a);
        allocator.free(self.animations);
        allocator.free(self.anim_flags);
    }
};

pub const SectionOpts = struct {
    animation_indices: ?[]const usize = null,
    selected_poses_only: bool = false,
    axis_aligned_packet: bool = false,
    palette_override: ?[32]u16 = null,
    pose_table_end: ?usize = null,
    animation_table_end: ?usize = null,
};

fn readU16(data: []const u8, off: usize) !u16 {
    if (off + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readI16(data: []const u8, off: usize) !i16 {
    if (off + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(i16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) !u32 {
    if (off + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

fn ptr(data: []const u8, off: usize, base: u32) !usize {
    const val = try readU32(data, off);
    if (val < base) return error.PointerBeforeBase;
    const rel: usize = @intCast(val - base);
    if (rel >= data.len) return error.PointerOutsideSource;
    return rel;
}

pub fn decodeSectionArt(
    allocator: std.mem.Allocator,
    data: []const u8,
    section: usize,
    base: u32,
    opts: SectionOpts,
) !SectionArt {
    if (section + 24 > data.len) return error.SourceShort;
    var ne: usize = try readU16(data, section);
    var nf: usize = try readU16(data, section + 2);
    const nc: usize = data[section + 4];
    const flags = data[section + 5];

    const ct = try ptr(data, section + 8, base);
    const dt = try ptr(data, section + 12, base);
    const et = try ptr(data, section + 16, base);
    const ft = try ptr(data, section + 20, base);

    if (opts.pose_table_end) |end| {
        if (end > data.len or end < et + 4 * ne or (end - et) % 4 != 0 or (end - et) / 4 > 256) {
            return error.InvalidProvenPoseExtent;
        }
        ne = (end - et) / 4;
    }

    if (opts.animation_table_end) |end| {
        if (end > data.len or end < ft + 4 * nf or (end - ft) % 4 != 0 or (end - ft) / 4 > 256) {
            return error.InvalidProvenAnimationExtent;
        }
        nf = (end - ft) / 4;
    }

    var selected_set = std.AutoHashMap(usize, void).init(allocator);
    defer selected_set.deinit();
    if (opts.animation_indices) |list| {
        for (list) |idx| {
            if (idx >= nf) return error.AnimationOutOfRange;
            try selected_set.put(idx, {});
        }
    } else {
        for (0..nf) |idx| try selected_set.put(idx, {});
    }

    const planes = try allocator.alloc([]u8, nc);
    @memset(planes, &.{});
    defer {
        for (planes) |p| if (p.len > 0) allocator.free(p);
        allocator.free(planes);
    }
    for (planes, 0..) |*plane, i| {
        const blob = try ptr(data, ct + 4 * i, base);
        const container = try lzss.decodeContainer(allocator, data, blob);
        if (container.output.len != 16384) {
            allocator.free(container.output);
            return error.InvalidSpritePageSize;
        }
        plane.* = container.output;
    }

    const pal_words: usize = if (flags & 0xC0 != 0) 32 else 256;
    const pal_count: usize = flags & 63;
    const palettes = try allocator.alloc([256]u16, pal_count);
    defer allocator.free(palettes);
    for (palettes, 0..) |*pal, i| {
        pal.* = @splat(0);
        const po = try ptr(data, dt + 4 * i, base);
        if (po + pal_words * 2 > data.len) return error.SourceShort;
        for (0..pal_words) |k| {
            pal[k] = try readU16(data, po + k * 2);
        }
    }

    var used_poses: ?std.AutoHashMap(usize, void) = null;
    defer if (used_poses) |*up| up.deinit();
    if (opts.selected_poses_only) {
        var up = std.AutoHashMap(usize, void).init(allocator);
        errdefer up.deinit();
        var it = selected_set.keyIterator();
        while (it.next()) |anim_idx| {
            const foff = try ptr(data, ft + 4 * anim_idx.*, base);
            if (foff + 4 > data.len) return error.SourceShort;
            const cnt: usize = if (data[foff] == 0) 1 else data[foff];
            if (foff + 4 + cnt * 2 > data.len) return error.SourceShort;
            for (0..cnt) |k| {
                try up.put(data[foff + 4 + k * 2], {});
            }
        }
        used_poses = up;
    }

    const poses = try allocator.alloc(?DecodedPose, ne);
    @memset(poses, null);
    errdefer {
        for (poses) |*maybe| if (maybe.*) |*p| p.image.deinit(allocator);
        allocator.free(poses);
    }

    const extra: usize = if (opts.axis_aligned_packet) 0 else 1;
    for (0..ne) |idx| {
        const off = try ptr(data, et + 4 * idx, base);
        if (used_poses) |*up| {
            if (!up.contains(idx)) continue;
        }
        if (off + 8 > data.len) return error.SourceShort;
        const count: usize = data[off];
        if (off + 8 + count * 8 > data.len) return error.SourceShort;
        var width: usize = data[off + 2];
        var height: usize = data[off + 3];
        const ax = data[off + 4];
        const ay = data[off + 5];
        for (0..count) |k| {
            const p = off + 8 + k * 8;
            width = @max(width, @as(usize, data[p]) + data[p + 4] + extra);
            height = @max(height, @as(usize, data[p + 1]) + data[p + 5] + extra);
        }
        var img = try area_art.RgbaImage.init(allocator, @intCast(width), @intCast(height), .{ 0, 0, 0, 0 });
        errdefer img.deinit(allocator);

        for (0..count) |k| {
            const p = off + 8 + k * 8;
            const px_off = data[p];
            const py_off = data[p + 1];
            const page = data[p + 2];
            const tile = data[p + 3];
            const wm = data[p + 4];
            const hm = data[p + 5];
            const pal = data[p + 6];
            const flip = data[p + 7];
            if (opts.axis_aligned_packet and (flip != 0 or wm == 0 or hm == 0)) {
                return error.UnsupportedPacketFootprint;
            }
            const u: usize = @as(usize, tile & 15) * 8;
            const v: usize = @as(usize, tile >> 4) * 8;
            const w: usize = @as(usize, wm) + extra;
            const h: usize = @as(usize, hm) + extra;
            const allow_adjacent = (base == 0 and !opts.axis_aligned_packet);
            if (page >= planes.len or (opts.palette_override == null and pal >= palettes.len) or (flip & ~@as(u8, 3)) != 0 or
                (!allow_adjacent and (u + w > 128 or v + h > 128)) or
                @as(usize, px_off) + w > width or @as(usize, py_off) + h > height)
            {
                return error.UnsupportedBattlePieceSampling;
            }
            var part = try area_art.RgbaImage.init(allocator, @intCast(w), @intCast(h), .{ 0, 0, 0, 0 });
            defer part.deinit(allocator);
            for (0..h) |py| {
                const dy = if (flip & 1 != 0) h - 1 - py else py;
                for (0..w) |px| {
                    const dx = if (flip & 2 != 0) w - 1 - px else px;
                    var spage: usize = page;
                    var sx: usize = u + px;
                    var sy: usize = v + py;
                    if (sx >= 128) {
                        if (spage % 5 == 4) return error.UnsupportedBattlePieceSampling;
                        spage += 1;
                        sx -= 128;
                    }
                    if (sy >= 128) {
                        spage += 5;
                        sy -= 128;
                    }
                    if (spage >= planes.len or sx >= 128 or sy >= 128) return error.UnsupportedBattlePieceSampling;
                    const cidx = planes[spage][sy * 128 + sx];
                    const word: u16 = if (opts.palette_override) |pov| blk: {
                        if (cidx >= 32) return error.UnsupportedBattlePieceSampling;
                        break :blk pov[cidx];
                    } else palettes[pal][cidx];
                    part.pixels[dy * w + dx] = area_art.rgb555Pixel(word, false);
                }
            }
            try img.alphaComposite(part, px_off, py_off);
        }
        poses[idx] = .{ .image = img, .anchor_x = ax, .anchor_y = ay };
    }

    const animations = try allocator.alloc([]AnimPair, nf);
    @memset(animations, &.{});
    errdefer {
        for (animations) |a| allocator.free(a);
        allocator.free(animations);
    }
    const anim_flags = try allocator.alloc(u8, nf);
    @memset(anim_flags, 0);
    errdefer allocator.free(anim_flags);

    for (0..nf) |i| {
        if (!selected_set.contains(i)) continue;
        const off = try ptr(data, ft + 4 * i, base);
        if (off + 4 > data.len) return error.SourceShort;
        const count: usize = data[off];
        anim_flags[i] = data[off + 1];
        if (off + 4 + count * 2 > data.len) return error.SourceShort;
        const pairs = try allocator.alloc(AnimPair, count);
        errdefer allocator.free(pairs);
        for (pairs, 0..) |*pair, k| {
            const e_idx = data[off + 4 + k * 2];
            if (e_idx >= ne) return error.AnimationPoseMissing;
            pair.* = .{ .pose = e_idx, .ticks = data[off + 5 + k * 2] };
        }
        animations[i] = pairs;
    }

    return .{ .poses = poses, .animations = animations, .anim_flags = anim_flags };
}

/// Enemy decoder matching `export_route_battles._decode_enemy_art`.
pub fn decodeEnemyArt(
    allocator: std.mem.Allocator,
    raw: []const u8,
    sec_off: usize,
    atab_off: usize,
    base: u32,
    anim_indices: ?[]const usize,
) !SectionArt {
    return decodeEnemyArtOpts(allocator, raw, sec_off, atab_off, base, anim_indices, false);
}

pub fn decodeEnemyArtOpts(
    allocator: std.mem.Allocator,
    raw: []const u8,
    sec_off: usize,
    atab_off: usize,
    base: u32,
    anim_indices: ?[]const usize,
    axis_aligned_packet: bool,
) !SectionArt {
    if (decodeSectionArt(allocator, raw, sec_off, base, .{
        .selected_poses_only = (anim_indices != null),
        .animation_indices = anim_indices,
        .axis_aligned_packet = axis_aligned_packet,
    })) |ok| {
        return ok;
    } else |err| switch (err) {
        error.UnsupportedBattlePieceSampling, error.UnsupportedPacketFootprint, error.AnimationPoseMissing => {},
        else => return err,
    }

    var used_buf: [256]usize = undefined;
    var used_len: usize = 0;
    if (anim_indices) |list| {
        used_len = list.len;
        @memcpy(used_buf[0..used_len], list);
    } else {
        const nf = try readU16(raw, sec_off + 2);
        var set = std.AutoHashMap(usize, void).init(allocator);
        defer set.deinit();
        for ([3]usize{ 0, 1, 3 }) |b| {
            if (b < nf) try set.put(b, {});
        }
        for ([2]usize{ 1, 4 }) |slot| {
            if (ptr(raw, atab_off + 4 * slot, base)) |p| {
                if (scriptAt(allocator, raw, p)) |ops| {
                    defer {
                        for (ops) |o| allocator.free(o.args);
                        allocator.free(ops);
                    }
                    for (ops) |op| {
                        if (op.op == 4 and op.args.len > 0 and op.args[0] >= 0) {
                            const aid: usize = @intCast(op.args[0]);
                            if (aid < nf) try set.put(aid, {});
                        }
                    }
                } else |_| {}
            } else |_| {}
        }
        var it = set.keyIterator();
        while (it.next()) |k| {
            used_buf[used_len] = k.*;
            used_len += 1;
        }
        std.mem.sort(usize, used_buf[0..used_len], {}, std.sort.asc(usize));
    }

    const used = used_buf[0..used_len];
    if (decodeSectionArt(allocator, raw, sec_off, base, .{
        .selected_poses_only = true,
        .animation_indices = used,
    })) |ok| {
        return ok;
    } else |err| switch (err) {
        error.UnsupportedBattlePieceSampling => {
            return decodeSectionArt(allocator, raw, sec_off, base, .{
                .selected_poses_only = true,
                .animation_indices = used,
                .axis_aligned_packet = true,
            });
        },
        else => return err,
    }
}

pub fn footOffsetY(pose: DecodedPose) !i32 {
    const img = pose.image;
    var max_y: ?usize = null;
    for (0..img.height) |y| {
        for (0..img.width) |x| {
            if (img.pixels[y * img.width + x][3] != 0) {
                max_y = y;
                break;
            }
        }
    }
    const last_y = max_y orelse return error.EmptyBattleIdlePose;
    return @as(i32, @intCast(last_y)) - @as(i32, pose.anchor_y);
}

pub const ScriptOp = struct {
    op: u16,
    args: []i16,
};

pub fn scriptAt(allocator: std.mem.Allocator, data: []const u8, start_cursor: usize) ![]ScriptOp {
    if (start_cursor >= data.len) return error.ActorScriptOutsideSource;
    var ops: std.ArrayList(ScriptOp) = .empty;
    errdefer {
        for (ops.items) |item| allocator.free(item.args);
        ops.deinit(allocator);
    }
    var cursor = start_cursor;
    for (0..512) |_| {
        const op = try readU16(data, cursor);
        if (op == 0 or op == 1 or op == 2) {
            try ops.append(allocator, .{ .op = op, .args = try allocator.alloc(i16, 0) });
            return ops.toOwnedSlice(allocator);
        }
        if (op == 36) {
            const args = try allocator.alloc(i16, 1);
            args[0] = try readI16(data, cursor + 2);
            try ops.append(allocator, .{ .op = op, .args = args });
            return ops.toOwnedSlice(allocator);
        }
        const length: usize = if (op == 42) blk: {
            const cnt = try readI16(data, cursor + 2);
            if (cnt < 0) return error.NegativeInlineOperandCount;
            break :blk 2 + @as(usize, @intCast(cnt));
        } else if (op < actor_script.op_len_hw.len) blk: {
            break :blk actor_script.op_len_hw[op] orelse return error.UnsupportedActorScriptOp;
        } else return error.UnsupportedActorScriptOp;

        const args = try allocator.alloc(i16, length - 1);
        errdefer allocator.free(args);
        for (args, 0..) |*a, i| {
            a.* = try readI16(data, cursor + 2 + i * 2);
        }
        try ops.append(allocator, .{ .op = op, .args = args });
        cursor += 2 * length;
    }
    return error.UnterminatedActorScript;
}

/// Party attack_schedule matching `export_battle_trial.attack_schedule`.
pub fn partyAttackSchedule(
    allocator: std.mem.Allocator,
    data: []const u8,
    poses: []?DecodedPose,
    animations: [][]AnimPair,
    atlas: *SpriteAtlas,
) !struct { frames: []TimedPoseFrame, motion: Motion } {
    const table = try ptr(data, 32, 0);
    var frames: std.ArrayList(TimedPoseFrame) = .empty;
    errdefer frames.deinit(allocator);

    var clock: u32 = 0;
    var pending_ticks: u32 = 0;
    var approach_start: ?u32 = null;
    var approach_leap: ?Leap = null;
    var retreat_start: ?u32 = null;
    var retreat_leap: ?Leap = null;
    var impact: ?u32 = null;
    var ready: ?u32 = null;

    for ([2]usize{ 1, 4 }) |script_idx| {
        const cursor = try ptr(data, table + script_idx * 4, 0);
        const ops = try scriptAt(allocator, data, cursor);
        defer {
            for (ops) |o| allocator.free(o.args);
            allocator.free(ops);
        }
        var selected: usize = 0;
        for (ops) |s| {
            if (s.op == 0 or s.op == 1) break;
            if (s.op == 4) {
                selected = @intCast(s.args[0]);
            } else if (s.op == 5) {
                for (animations[selected]) |pair| {
                    const t: u16 = if (pair.ticks == 0) 256 else pair.ticks;
                    try frames.append(allocator, .{
                        .pose = try atlas.packPose(poses[pair.pose].?),
                        .ticks = t,
                        .source_pose = pair.pose,
                    });
                    clock += t;
                }
            } else if (s.op == 3) {
                const last_pose = animations[selected][animations[selected].len - 1].pose;
                const t: u16 = @intCast(s.args[0]);
                try frames.append(allocator, .{
                    .pose = try atlas.packPose(poses[last_pose].?),
                    .ticks = t,
                    .source_pose = last_pose,
                });
                clock += t;
            } else if (s.op == 23) {
                const mode = s.args[0];
                const dur = s.args[1];
                if ((mode != 2 and mode != 3) or dur < 2) return error.UnsupportedTrialLeap;
                const leap: Leap = .{
                    .ticks = dur,
                    .acceleration_step = 1.0 / 4096.0,
                    .offset = .{ .x = s.args[2], .y = s.args[3], .z = s.args[4] },
                    .velocity = .{
                        .x = @as(f64, @floatFromInt(s.args[5])) / 2.0,
                        .y = @as(f64, @floatFromInt(s.args[6])) / 2.0,
                        .z = @as(f64, @floatFromInt(s.args[7])) / 2.0,
                    },
                };
                if (mode == 2) {
                    approach_start = clock;
                    approach_leap = leap;
                } else {
                    retreat_start = clock;
                    retreat_leap = leap;
                }
                pending_ticks = @intCast(dur);
            } else if (s.op == 21) {
                const last_pose = animations[selected][animations[selected].len - 1].pose;
                try frames.append(allocator, .{
                    .pose = try atlas.packPose(poses[last_pose].?),
                    .ticks = @intCast(pending_ticks),
                    .source_pose = last_pose,
                });
                clock += pending_ticks;
            } else if (s.op == 26 and s.args[0] == 0 and s.args[1] == 2) {
                impact = clock;
            } else if (s.op == 26 and s.args[0] == 0 and s.args[1] == 4 and script_idx == 1) {
                ready = clock;
            }
        }
    }

    if (approach_start == null or retreat_start == null or impact == null or ready == null) {
        return error.MissingTrialAttackStages;
    }
    return .{
        .frames = try frames.toOwnedSlice(allocator),
        .motion = .{
            .approach_start = approach_start.?,
            .approach = approach_leap.?,
            .impact_tick = impact.?,
            .ready_tick = ready.?,
            .return_start = retreat_start.?,
            .retreat = retreat_leap.?,
            .duration = clock,
        },
    };
}

/// Port of `journey_battle.track` for `cast` track (`MAIN.EXE:0x8016C194`).
pub fn castTrack(
    allocator: std.mem.Allocator,
    main_body: []const u8,
    main_base: u32,
    poses: []?DecodedPose,
    animations: [][]AnimPair,
    atlas: *SpriteAtlas,
) !struct { frames: []TimedPoseFrame, impact: u32 } {
    const ops = try scriptAt(allocator, main_body, 0x8016C194 - main_base);
    defer {
        for (ops) |o| allocator.free(o.args);
        allocator.free(ops);
    }
    var frames: std.ArrayList(TimedPoseFrame) = .empty;
    errdefer frames.deinit(allocator);
    var packed_map = std.AutoHashMap(usize, PackedPose).init(allocator);
    defer packed_map.deinit();

    var clock: u32 = 0;
    var selected: usize = 0;
    var selected_at: u32 = 0;
    const pending_end: u32 = 0;
    var impact: ?u32 = null;

    for (ops) |s| {
        if (s.op == 4) {
            selected = @intCast(s.args[0]);
            selected_at = clock;
        } else if (s.op == 26 and s.args[0] == 0 and (s.args[1] == 2 or s.args[1] == 8)) {
            impact = clock;
        }
        const ticks: u32 = switch (s.op) {
            30 => 1,
            3 => @intCast(s.args[0]),
            21 => if (pending_end > clock) pending_end - clock else 0,
            5 => blk: {
                var sum: u32 = 0;
                for (animations[selected]) |p| sum += if (p.ticks == 0) 256 else p.ticks;
                const elapsed = clock - selected_at;
                break :blk if (sum > elapsed) sum - elapsed else 0;
            },
            else => 0,
        };
        for (0..ticks) |_| {
            var elapsed = clock - selected_at;
            var pose_idx: usize = animations[selected][animations[selected].len - 1].pose;
            for (animations[selected]) |p| {
                const dur: u32 = if (p.ticks == 0) 256 else p.ticks;
                if (elapsed < dur) {
                    pose_idx = p.pose;
                    break;
                }
                elapsed -= dur;
            }
            const gop = try packed_map.getOrPut(pose_idx);
            if (!gop.found_existing) gop.value_ptr.* = try atlas.packPose(poses[pose_idx].?);
            if (frames.items.len > 0 and frames.items[frames.items.len - 1].source_pose == pose_idx and frames.items[frames.items.len - 1].ticks < 256) {
                frames.items[frames.items.len - 1].ticks += 1;
            } else {
                try frames.append(allocator, .{ .pose = gop.value_ptr.*, .ticks = 1, .source_pose = pose_idx });
            }
            clock += 1;
        }
    }
    return .{ .frames = try frames.toOwnedSlice(allocator), .impact = impact orelse 0 };
}

pub fn namedClip(
    allocator: std.mem.Allocator,
    data: []const u8,
    section: usize,
    art: SectionArt,
    index: usize,
    atlas: *SpriteAtlas,
) !NamedClip {
    const ftab = try ptr(data, section + 20, 0);
    const foff = try ptr(data, ftab + index * 4, 0);
    const flags = data[foff + 1];
    const anim = art.animations[index];
    if (anim.len == 0) return error.MissingNamedActorAnimation;
    var packed_map = std.AutoHashMap(usize, PackedPose).init(allocator);
    defer packed_map.deinit();
    const frames = try allocator.alloc(TimedPoseFrame, anim.len);
    for (anim, frames) |pair, *dst| {
        const gop = try packed_map.getOrPut(pair.pose);
        if (!gop.found_existing) gop.value_ptr.* = try atlas.packPose(art.poses[pair.pose].?);
        dst.* = .{
            .pose = gop.value_ptr.*,
            .ticks = if (pair.ticks == 0) 256 else pair.ticks,
            .source_pose = pair.pose,
        };
    }
    return .{
        .advances = flags & 1 != 0,
        .loop = flags & 2 != 0,
        .frames = frames,
    };
}

pub fn decodePlayNamedArts(
    allocator: std.mem.Allocator,
    data: []const u8,
    atlas: *SpriteAtlas,
) !struct { revival: RevivalArt, item: ItemArt } {
    const section = try ptr(data, 36, 0);
    const revival_sel = [_]usize{ 2, 3 };
    var rev_art = try decodeSectionArt(allocator, data, section, 0, .{
        .animation_indices = &revival_sel,
        .selected_poses_only = true,
        .axis_aligned_packet = true,
    });
    defer rev_art.deinit(allocator);
    const item_sel = [_]usize{ 0, 13, 14, 15 };
    var itm_art = try decodeSectionArt(allocator, data, section, 0, .{
        .animation_indices = &item_sel,
        .selected_poses_only = true,
        .axis_aligned_packet = true,
    });
    defer itm_art.deinit(allocator);

    return .{
        .revival = .{
            .down = try namedClip(allocator, data, section, rev_art, 3, atlas),
            .recovery = try namedClip(allocator, data, section, rev_art, 2, atlas),
        },
        .item = .{
            .idle = try namedClip(allocator, data, section, itm_art, 0, atlas),
            .prepare = try namedClip(allocator, data, section, itm_art, 13, atlas),
            .hold = try namedClip(allocator, data, section, itm_art, 14, atlas),
            .recover = try namedClip(allocator, data, section, itm_art, 15, atlas),
        },
    };
}

pub fn bonbonMotion(allocator: std.mem.Allocator, data: []const u8, rec_off: usize, base: u32) !Motion {
    const table = try ptr(data, rec_off + 40, base);
    var clock: u32 = 0;
    var pending_end: u32 = 0;
    var app_start: ?u32 = null;
    var app_leap: ?Leap = null;
    var ret_start: ?u32 = null;
    var ret_leap: ?Leap = null;
    var impact: ?u32 = null;
    var ready: ?u32 = null;

    for ([2]usize{ 1, 4 }) |idx| {
        const cursor = try ptr(data, table + 4 * idx, base);
        const ops = try scriptAt(allocator, data, cursor);
        defer {
            for (ops) |o| allocator.free(o.args);
            allocator.free(ops);
        }
        for (ops) |s| {
            if (s.op == 23) {
                const mode = s.args[0];
                const dur = s.args[1];
                if ((mode != 2 and mode != 3) or dur < 2) return error.UnsupportedBonbonMotion;
                const leap: Leap = .{
                    .ticks = dur,
                    .acceleration_step = 1.0 / 4096.0,
                    .offset = .{ .x = s.args[2], .y = s.args[3], .z = s.args[4] },
                    .velocity = .{
                        .x = @as(f64, @floatFromInt(s.args[5])) / 2.0,
                        .y = @as(f64, @floatFromInt(s.args[6])) / 2.0,
                        .z = @as(f64, @floatFromInt(s.args[7])) / 2.0,
                    },
                };
                if (mode == 2) {
                    app_start = clock;
                    app_leap = leap;
                } else {
                    ret_start = clock;
                    ret_leap = leap;
                }
                pending_end = clock + @as(u32, @intCast(dur));
            } else if (s.op == 3) {
                clock += @intCast(s.args[0]);
            } else if (s.op == 21) {
                clock = @max(clock, pending_end);
            } else if (s.op == 26 and s.args[0] == 0 and s.args[1] == 2) {
                impact = clock;
            } else if (s.op == 26 and s.args[0] == 0 and s.args[1] == 4) {
                ready = clock;
            }
        }
    }
    return .{
        .approach_start = app_start orelse return error.MissingBonbonMotion,
        .approach = app_leap.?,
        .impact_tick = impact orelse return error.MissingBonbonMotion,
        .ready_tick = ready orelse return error.MissingBonbonMotion,
        .return_start = ret_start orelse return error.MissingBonbonMotion,
        .retreat = ret_leap.?,
        .duration = clock,
    };
}

/// Port of `export_va2_battle._va2_attack_schedule`.
pub fn va2AttackSchedule(
    allocator: std.mem.Allocator,
    raw: []const u8,
    atab_off: usize,
    base: u32,
    animations: [][]AnimPair,
    packed_poses: []?PackedPose,
) !struct { frames: []TimedPoseFrame, motion: Motion } {
    var frames: std.ArrayList(TimedPoseFrame) = .empty;
    errdefer frames.deinit(allocator);
    var clock: u32 = 0;
    var app_start: ?u32 = null;
    var app_leap: ?Leap = null;
    var ret_start: ?u32 = null;
    var ret_leap: ?Leap = null;
    var impact: ?u32 = null;
    var ready: ?u32 = null;
    var has_approach = false;

    for ([2]usize{ 1, 4 }) |slot| {
        const cursor = try ptr(raw, atab_off + slot * 4, base);
        const ops = try scriptAt(allocator, raw, cursor);
        defer {
            for (ops) |o| allocator.free(o.args);
            allocator.free(ops);
        }
        var selected: usize = 0;
        var pending_ticks: u32 = 0;
        for (ops) |s| {
            if (s.op == 0 or s.op == 1) break;
            if (s.op == 9 or s.op == 15 or s.op == 16 or s.op == 34) continue;
            if (s.op == 4) {
                selected = @intCast(s.args[0]);
            } else if (s.op == 5) {
                if (selected >= animations.len) return error.InvalidVa2Anim;
                for (animations[selected]) |p| {
                    const dur: u16 = if (p.ticks == 0) 256 else p.ticks;
                    try frames.append(allocator, .{
                        .pose = packed_poses[p.pose] orelse return error.MissingPackedPose,
                        .ticks = dur,
                        .source_pose = p.pose,
                    });
                    clock += dur;
                }
            } else if (s.op == 3) {
                if (selected >= animations.len or animations[selected].len == 0) return error.InvalidVa2Anim;
                const p_idx = animations[selected][animations[selected].len - 1].pose;
                const dur: u16 = @intCast(s.args[0]);
                try frames.append(allocator, .{
                    .pose = packed_poses[p_idx] orelse return error.MissingPackedPose,
                    .ticks = dur,
                    .source_pose = p_idx,
                });
                clock += dur;
            } else if (s.op == 23) {
                const mode = s.args[0];
                const dur = s.args[1];
                if ((mode != 2 and mode != 3) or dur < 2) return error.UnsupportedVa2Leap;
                const leap: Leap = .{
                    .ticks = dur,
                    .acceleration_step = 1.0 / 4096.0,
                    .offset = .{ .x = s.args[2], .y = s.args[3], .z = s.args[4] },
                    .velocity = .{
                        .x = @as(f64, @floatFromInt(s.args[5])) / 2.0,
                        .y = @as(f64, @floatFromInt(s.args[6])) / 2.0,
                        .z = @as(f64, @floatFromInt(s.args[7])) / 2.0,
                    },
                };
                if (mode == 2) {
                    app_start = clock;
                    app_leap = leap;
                    has_approach = true;
                } else {
                    ret_start = clock;
                    ret_leap = leap;
                }
                pending_ticks = @intCast(dur);
            } else if (s.op == 21) {
                if (selected >= animations.len or animations[selected].len == 0) return error.InvalidVa2Anim;
                const p_idx = animations[selected][animations[selected].len - 1].pose;
                try frames.append(allocator, .{
                    .pose = packed_poses[p_idx] orelse return error.MissingPackedPose,
                    .ticks = @intCast(pending_ticks),
                    .source_pose = p_idx,
                });
                clock += pending_ticks;
            } else if (s.op == 26) {
                if (slot == 1 and s.args[0] == 0 and s.args[1] == 2) impact = clock;
                if (slot == 1 and s.args[0] == 0 and s.args[1] == 4) ready = clock;
            } else if (s.op == 24 or s.op == 28) {
                if (s.op == 28 and s.args[0] == 0 and s.args[1] == 2 and slot == 1 and impact == null) impact = clock;
            } else {
                return error.UnsupportedVa2EnemyOp;
            }
        }
    }

    if (!has_approach) {
        if (impact == null or impact.? < 2) return error.MissingVa2ArcherImpact;
        app_start = 0;
        app_leap = .{
            .ticks = 2,
            .acceleration_step = 1.0 / 4096.0,
            .offset = .{ .x = 0, .y = 0, .z = 0 },
            .velocity = .{ .x = 0.0, .y = 0.0, .z = 0.0 },
        };
    }
    if (ret_start == null or impact == null or ready == null or impact.? > ready.? or ready.? > ret_start.?) {
        return error.MissingVa2EnemyAttackStages;
    }
    return .{
        .frames = try frames.toOwnedSlice(allocator),
        .motion = .{
            .approach_start = app_start.?,
            .approach = app_leap.?,
            .impact_tick = impact.?,
            .ready_tick = ready.?,
            .return_start = ret_start.?,
            .retreat = ret_leap.?,
            .duration = clock,
        },
    };
}

/// Port of `export_route_battles._extract_attack`.
pub fn extractRouteEnemyAttack(
    allocator: std.mem.Allocator,
    raw: []const u8,
    atab_off: usize,
    base: u32,
    animations: [][]AnimPair,
    packed_poses: []?PackedPose,
    allowed_anims: ?[]const usize,
) !struct { frames: []TimedPoseFrame, motion: ?Motion } {
    if (va2AttackSchedule(allocator, raw, atab_off, base, animations, packed_poses)) |res| {
        return .{ .frames = res.frames, .motion = res.motion };
    } else |_| {}

    const s1 = try ptr(raw, atab_off + 4, base);
    const ops = try scriptAt(allocator, raw, s1);
    defer {
        for (ops) |o| allocator.free(o.args);
        allocator.free(ops);
    }
    var selected: usize = 0;
    for (ops) |s| {
        if (s.op == 4 and s.args.len > 0 and s.args[0] >= 0) {
            const candidate: usize = @intCast(s.args[0]);
            if (candidate < animations.len and animations[candidate].len > 0) {
                var ok = true;
                if (allowed_anims) |al| {
                    ok = std.mem.indexOfScalar(usize, al, candidate) != null;
                }
                if (ok) {
                    selected = candidate;
                    break;
                }
            }
        }
    }
    const pairs = if (animations[selected].len > 0) animations[selected] else animations[0];
    const frames = try allocator.alloc(TimedPoseFrame, pairs.len);
    for (pairs, frames) |p, *dst| {
        dst.* = .{
            .pose = packed_poses[p.pose].?,
            .ticks = if (p.ticks == 0) 256 else p.ticks,
            .source_pose = p.pose,
        };
    }
    return .{ .frames = frames, .motion = null };
}

pub fn squirrelKnockoutTicks(allocator: std.mem.Allocator, data: []const u8, table_off: usize) !u32 {
    return knockoutTicksAt(allocator, data, table_off, 0x80080000);
}

pub fn knockoutTicksAt(allocator: std.mem.Allocator, data: []const u8, table_off: usize, base: u32) !u32 {
    const cursor = try readU32(data, table_off + 7 * 4);
    if (cursor < base) return error.PointerBeforeBase;
    const ops = try scriptAt(allocator, data, @intCast(cursor - base));
    defer {
        for (ops) |o| allocator.free(o.args);
        allocator.free(ops);
    }
    var sum3: u32 = 0;
    var count30: u32 = 0;
    for (ops) |s| {
        if (s.op == 3) sum3 += @intCast(s.args[0]);
        if (s.op == 30) count30 += 1;
    }
    return sum3 + count30;
}

pub fn enemyDodge(allocator: std.mem.Allocator, data: []const u8, table_off: usize) !struct {
    animation: i16,
    back: Leap,
    ready_wait: i16,
    retreat: Leap,
} {
    const base: u32 = 0x80080000;
    const addr = try readU32(data, table_off + 12);
    const ops = try scriptAt(allocator, data, @intCast(addr - base));
    defer {
        for (ops) |o| allocator.free(o.args);
        allocator.free(ops);
    }
    // Expected layout matching `export_world_travel.enemy_dodge`: [1]=op4, [2]=op23(back), [9]=op3(ready), [10]=op23(retreat)
    const leapFrom = struct {
        fn build(args: []const i16) Leap {
            return .{
                .ticks = args[1],
                .acceleration_step = 1.0 / 4096.0,
                .offset = .{ .x = args[2], .y = args[3], .z = args[4] },
                .velocity = .{
                    .x = @as(f64, @floatFromInt(args[5])) / 2.0,
                    .y = @as(f64, @floatFromInt(args[6])) / 2.0,
                    .z = @as(f64, @floatFromInt(args[7])) / 2.0,
                },
            };
        }
    }.build;
    return .{
        .animation = ops[1].args[0],
        .back = leapFrom(ops[2].args),
        .ready_wait = ops[9].args[0],
        .retreat = leapFrom(ops[10].args),
    };
}

/// Exact port of `export_battle_trial.section_art(..., individual_pieces=True)` for one pose.
pub fn decodePosePieces(
    allocator: std.mem.Allocator,
    data: []const u8,
    section: usize,
    base: u32,
    pose_index: usize,
    axis_aligned_packet: bool,
) ![]DecodedPose {
    if (section + 24 > data.len) return error.SourceShort;
    const ne: usize = try readU16(data, section);
    if (pose_index >= ne) return error.AnimationPoseMissing;
    const nc: usize = data[section + 4];
    const flags = data[section + 5];
    const ct = try ptr(data, section + 8, base);
    const dt = try ptr(data, section + 12, base);
    const et = try ptr(data, section + 16, base);

    const planes = try allocator.alloc([]u8, nc);
    @memset(planes, &.{});
    defer {
        for (planes) |p| if (p.len > 0) allocator.free(p);
        allocator.free(planes);
    }
    for (planes, 0..) |*plane, i| {
        const blob = try ptr(data, ct + 4 * i, base);
        const container = try lzss.decodeContainer(allocator, data, blob);
        if (container.output.len != 16384) {
            allocator.free(container.output);
            return error.InvalidSpritePageSize;
        }
        plane.* = container.output;
    }

    const pal_words: usize = if (flags & 0xC0 != 0) 32 else 256;
    const pal_count: usize = flags & 63;
    const palettes = try allocator.alloc([256]u16, pal_count);
    defer allocator.free(palettes);
    for (palettes, 0..) |*pal, i| {
        pal.* = @splat(0);
        const po = try ptr(data, dt + 4 * i, base);
        if (po + pal_words * 2 > data.len) return error.SourceShort;
        for (0..pal_words) |k| pal[k] = try readU16(data, po + k * 2);
    }

    const off = try ptr(data, et + 4 * pose_index, base);
    if (off + 8 > data.len) return error.SourceShort;
    const count: usize = data[off];
    if (off + 8 + count * 8 > data.len) return error.SourceShort;
    const ax: i32 = data[off + 4];
    const ay: i32 = data[off + 5];
    const extra: usize = if (axis_aligned_packet) 0 else 1;

    var pieces = try allocator.alloc(DecodedPose, count);
    var built: usize = 0;
    errdefer {
        for (pieces[0..built]) |*pc| pc.image.deinit(allocator);
        allocator.free(pieces);
    }

    for (0..count) |k| {
        const p = off + 8 + k * 8;
        const px_off: i32 = data[p];
        const py_off: i32 = data[p + 1];
        const page = data[p + 2];
        const tile = data[p + 3];
        const wm = data[p + 4];
        const hm = data[p + 5];
        const pal = data[p + 6];
        const flip = data[p + 7];
        const u: usize = @as(usize, tile & 15) * 8;
        const v: usize = @as(usize, tile >> 4) * 8;
        const w: usize = @as(usize, wm) + extra;
        const h: usize = @as(usize, hm) + extra;
        if (page >= planes.len or pal >= palettes.len or (flip & ~@as(u8, 3)) != 0 or u + w > 128 or v + h > 128) {
            return error.UnsupportedBattlePieceSampling;
        }
        var part = try area_art.RgbaImage.init(allocator, @intCast(w), @intCast(h), .{ 0, 0, 0, 0 });
        const plane = planes[page];
        const words = palettes[pal];
        for (0..h) |py| {
            const dy = if (flip & 1 != 0) h - 1 - py else py;
            for (0..w) |px| {
                const dx = if (flip & 2 != 0) w - 1 - px else px;
                const cidx = plane[(v + py) * 128 + u + px];
                part.pixels[dy * w + dx] = area_art.rgb555Pixel(words[cidx], false);
            }
        }
        pieces[k] = .{
            .image = part,
            .anchor_x = @intCast(ax - px_off),
            .anchor_y = @intCast(ay - py_off),
        };
        built += 1;
    }
    return pieces;
}

/// Exact port of `journey_battle.export_blue_poses` single-age channel modulation.
pub fn tintBlueTrailPose(allocator: std.mem.Allocator, src: DecodedPose, age: usize) !DecodedPose {
    const img = try area_art.RgbaImage.init(allocator, src.image.width, src.image.height, .{ 0, 0, 0, 0 });
    const f_rg: u32 = @intCast((255 * (7 - age)) / 7);
    const factors = [3]u32{ f_rg, f_rg, 255 };
    for (src.image.pixels, img.pixels) |s, *d| {
        var out: area_art.Pixel = .{ 0, 0, 0, s[3] };
        inline for (0..3) |c| {
            const r5: u32 = @min(@as(u32, 31), ((@as(u32, s[c]) >> 3) * factors[c]) / 128);
            out[c] = @truncate((r5 << 3) | (r5 >> 2));
        }
        d.* = out;
    }
    return .{
        .image = img,
        .anchor_x = src.anchor_x,
        .anchor_y = src.anchor_y,
    };
}

test "sprite atlas deduplicates identical poses" {
    const alloc = std.testing.allocator;
    var atlas = try SpriteAtlas.init(alloc, 256, 256);
    defer atlas.deinit();

    var p1 = try area_art.RgbaImage.init(alloc, 8, 8, .{ 10, 20, 30, 255 });
    defer p1.deinit(alloc);
    var p2 = try area_art.RgbaImage.init(alloc, 8, 8, .{ 10, 20, 30, 255 });
    defer p2.deinit(alloc);

    const r1 = try atlas.add(p1);
    const r2 = try atlas.add(p2);
    try std.testing.expectEqual(r1, r2);
}

test "tintBlueTrailPose matches RGB555 channel modulation" {
    const alloc = std.testing.allocator;
    const src_img = try area_art.RgbaImage.init(alloc, 1, 1, .{ 255, 255, 255, 255 });
    var src = DecodedPose{ .image = src_img, .anchor_x = 12, .anchor_y = 34 };
    defer src.image.deinit(alloc);

    var age0 = try tintBlueTrailPose(alloc, src, 0);
    defer age0.image.deinit(alloc);
    try std.testing.expectEqual([4]u8{ 255, 255, 255, 255 }, age0.image.pixels[0]);
    try std.testing.expectEqual(@as(u8, 12), age0.anchor_x);

    var age7 = try tintBlueTrailPose(alloc, src, 7);
    defer age7.image.deinit(alloc);
    try std.testing.expectEqual([4]u8{ 0, 0, 255, 255 }, age7.image.pixels[0]);
}
