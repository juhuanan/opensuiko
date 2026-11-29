//! Shared spell geometry, math, reaction/camera extractors, and first batch of
//! Phase 2C-3 choreography generators (flaming, firestorm, fire, scolding, sound,
//! charm, fog, earth, voice, judgment).
//!
//! Python reference oracles:
//!   kit/tools/export_spell_scenes.py
//!   kit/tools/spell_scene_{fire,scolding,sound,erosion,earth,warp,judgment}.py
//!   kit/tools/battle_drops.py / kit/tools/battle_mock.py
const std = @import("std");
const actor_script = @import("actor_script.zig");
const assets = @import("battle_spell_assets.zig");
const battle_unites = @import("battle_unites.zig");
const items = @import("items.zig");
const source = @import("battle_spell_source.zig");
const spell_resources = @import("spell_resources.zig");

pub const main_base = items.main_base;
pub const sin_cos_table_va: u32 = 0x801725BC;
pub const base_cam_block_va: u32 = 0x8016B878;

pub const SpellInput = struct {
    native: u8, // 1..33
    initializer: u32,
    section_id: usize,
    section: spell_resources.Section,
    mapping: []const usize,
    pieces: []const []const u16,
    wave_rows: ?[64]u16 = null,
    sound_split: ?[3]u16 = null,
    charm_entry_id: ?u16 = null,
    charm_rgba: ?[][4]u16 = null,
    charm_raw_page: ?[]const u8 = null,
    aux6_section: spell_resources.Section,
    aux6_mapping: []const usize,
};

pub fn signedWord(main_body: []const u8, addr: u32) i32 {
    const off: usize = @intCast(addr - main_base);
    return std.mem.readInt(i32, main_body[off..][0..4], .little);
}

pub fn readI16(main_body: []const u8, addr: u32) i16 {
    const off: usize = @intCast(addr - main_base);
    return std.mem.readInt(i16, main_body[off..][0..2], .little);
}

pub fn truncDiv(value: i32, divisor: i32) i32 {
    return @divTrunc(value, divisor);
}

pub fn truncDiv64(value: i64, divisor: i64) i64 {
    return @divTrunc(value, divisor);
}

pub fn shortClamp(v: i32) i32 {
    const u: u16 = @truncate(@as(u32, @bitCast(v)));
    const s: i16 = @bitCast(u);
    return s;
}

pub fn effectSine(main_body: []const u8, angle: i32) i32 {
    return battle_unites.effectSine(main_body, angle);
}

pub fn sinCosLookup(main_body: []const u8, theta: i32) struct { s: i32, c: i32 } {
    const off_base: usize = @intCast(sin_cos_table_va - main_base);
    if (theta >= 0) {
        const idx: usize = @intCast(theta & 0xFFF);
        const s = std.mem.readInt(i16, main_body[off_base + idx * 4 ..][0..2], .little);
        const c = std.mem.readInt(i16, main_body[off_base + idx * 4 + 2 ..][0..2], .little);
        return .{ .s = s, .c = c };
    }
    const idx: usize = @intCast((-theta) & 0xFFF);
    const s = std.mem.readInt(i16, main_body[off_base + idx * 4 ..][0..2], .little);
    const c = std.mem.readInt(i16, main_body[off_base + idx * 4 + 2 ..][0..2], .little);
    return .{ .s = -s, .c = c };
}

pub fn rotMatrix(main_body: []const u8, angles: [3]i32) [9]i32 {
    const sc0 = sinCosLookup(main_body, angles[0]);
    const sc1 = sinCosLookup(main_body, angles[1]);
    const sc2 = sinCosLookup(main_body, angles[2]);
    const t3 = sc0.s;
    const t0 = sc0.c;
    const t6 = sc1.s;
    const t1 = sc1.c;
    const t4 = -t6;
    const t5 = sc2.s;
    const t2 = sc2.c;
    var m: [9]i32 = undefined;
    m[2] = t6;
    m[5] = (-(t1 * t3)) >> 12;
    m[8] = (t1 * t0) >> 12;
    m[0] = (t2 * t1) >> 12;
    m[1] = (-(t5 * t1)) >> 12;
    const t8 = (t2 * t4) >> 12;
    m[3] = ((t5 * t0) >> 12) - ((t8 * t3) >> 12);
    m[6] = ((t5 * t3) >> 12) + ((t8 * t0) >> 12);
    const t8b = (t5 * t4) >> 12;
    m[4] = ((t2 * t0) >> 12) + ((t8b * t3) >> 12);
    m[7] = ((t2 * t3) >> 12) - ((t8b * t0) >> 12);
    return m;
}

pub fn scaleMatrix(m: [9]i32, d: [3]i32) [9]i32 {
    var out: [9]i32 = undefined;
    for (0..3) |i| {
        for (0..3) |j| {
            out[i * 3 + j] = (m[i * 3 + j] * d[j]) >> 12;
        }
    }
    return out;
}

pub fn transformPoint(main_body: []const u8, point: [3]i32, angles: [3]i32, scale: [3]i32, translation: [3]i32) [3]i32 {
    const r = scaleMatrix(rotMatrix(main_body, angles), scale);
    var out: [3]i32 = undefined;
    for (0..3) |i| {
        const sum: i64 = @as(i64, r[3 * i + 0]) * @as(i64, point[0]) +
            @as(i64, r[3 * i + 1]) * @as(i64, point[1]) +
            @as(i64, r[3 * i + 2]) * @as(i64, point[2]);
        const v: i32 = @intCast(((@as(i64, translation[i]) << 12) + sum) >> 12);
        out[i] = shortClamp(v);
    }
    return out;
}

pub fn cameraTransition(a: [12]i32, b: [12]i32, n: i32, dur: i32) [12]i32 {
    var out: [12]i32 = undefined;
    for (0..12) |i| {
        if (n >= dur) {
            out[i] = b[i];
        } else {
            const x = @as(i64, a[i]) << 12;
            const d = truncDiv64(@as(i64, b[i] - a[i]) << 12, @as(i64, dur)) * @as(i64, n);
            out[i] = @intCast((x + d) >> 12);
        }
    }
    return out;
}

pub fn camBlockToArr(t: assets.CameraTarget) [12]i32 {
    return .{
        t.focus[0],       t.focus[1],       t.focus[2],
        t.angles[0],      t.angles[1],      t.angles[2],
        t.translation[0], t.translation[1], t.translation[2],
        t.scale[0],       t.scale[1],       t.scale[2],
    };
}

pub fn cameraAt(main_body: []const u8, cameras: []const assets.CameraEvent, u: usize) [12]i32 {
    var start: [12]i32 = undefined;
    for (0..12) |i| {
        start[i] = signedWord(main_body, base_cam_block_va + @as(u32, @intCast(i * 4))) >> 12;
    }
    var has_prev = false;
    var prev_target: [12]i32 = undefined;
    var prev_at: i32 = 0;
    var prev_updates: i32 = 0;
    const ui: i32 = @intCast(u);
    for (cameras) |ev| {
        if (ui < @as(i32, ev.at)) break;
        const targ = camBlockToArr(ev.target);
        if (has_prev) {
            start = cameraTransition(start, prev_target, @as(i32, ev.at) - prev_at, prev_updates);
        }
        prev_target = targ;
        prev_at = @intCast(ev.at);
        prev_updates = @intCast(ev.updates);
        has_prev = true;
    }
    if (!has_prev) return start;
    return cameraTransition(start, prev_target, ui - prev_at + 1, prev_updates);
}

pub fn checkHash(image: source.Image, start: u32, stop: u32, expected_hex: []const u8) !void {
    const slice = image.body[start - image.base .. stop - image.base];
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(slice, &digest, .{});
    const hex = std.fmt.bytesToHex(digest, .lower);
    if (!std.mem.eql(u8, &hex, expected_hex)) return error.SpellSourceHashMismatch;
}

pub fn checkWord(image: source.Image, pc: u32, expected: u32) !void {
    if ((try image.word(pc)) != expected) return error.SpellSourceWordMismatch;
}

pub fn clipPiece(sec: spell_resources.Section, anim_idx: usize, age_in: usize, mapping: []const usize, pieces: []const []const u16, loop: bool) !?u16 {
    _ = pieces;
    const frames = sec.animations[anim_idx].frames;
    var total: usize = 0;
    for (frames) |f| total += f.ticks;
    var age = age_in;
    if (loop) {
        if (total == 0) return null;
        age %= total;
    } else if (age >= total) {
        return null;
    }
    for (frames) |f| {
        if (age < f.ticks) return @intCast(mapping[f.piece]);
        age -= f.ticks;
    }
    return error.InvalidAnimationDuration;
}

pub fn animTotalTicks(sec: spell_resources.Section, anim_idx: usize) usize {
    var total: usize = 0;
    for (sec.animations[anim_idx].frames) |f| total += f.ticks;
    return total;
}

pub fn animationTrack(
    arena: std.mem.Allocator,
    sec: spell_resources.Section,
    anim_idx: usize,
    mapping: []const usize,
    pieces: []const []const u16,
    size: i32,
) ![]assets.CompactSample {
    _ = pieces;
    const total = animTotalTicks(sec, anim_idx);
    const frames = sec.animations[anim_idx].frames;
    const out = try arena.alloc(assets.CompactSample, total);
    out[0] = .{ .piece = null };
    for (1..total) |age| {
        var rem = age;
        var chosen = frames[frames.len - 1];
        for (frames) |f| {
            if (rem < f.ticks) {
                chosen = f;
                break;
            }
            rem -= f.ticks;
        }
        out[age] = .{
            .piece = @intCast(mapping[chosen.piece]),
            .size = size,
        };
    }
    return out;
}

pub fn sourceCameras(arena: std.mem.Allocator, main_body: []const u8, facts: source.SourceFacts, unresolved: []const u16) ![]assets.CameraEvent {
    var out = try arena.alloc(assets.CameraEvent, facts.camera_schedule.len);
    var ui: usize = 0;
    for (facts.camera_schedule, 0..) |c, i| {
        const at: u16 = if (c.at) |v| @intCast(v) else blk: {
            if (ui >= unresolved.len) return error.UnresolvedCameraTrigger;
            const v = unresolved[ui];
            ui += 1;
            break :blk v;
        };
        out[i] = .{
            .at = at,
            .updates = @intCast(c.updates),
            .target = assets.cameraTarget(try battle_unites.readInterpretedCameraBlock(main_body, c.block)),
        };
    }
    if (ui != unresolved.len) return error.UnusedCameraTiming;
    return out;
}

pub const RawReactionTrack = struct {
    offsets: []const [2]i16,
    flash_frames: []const ?u8,
    release: u16,
};

pub fn reactionTrack(arena: std.mem.Allocator, main_body: []const u8, address: u32) !RawReactionTrack {
    var cursor = address;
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

pub fn fogReaction(arena: std.mem.Allocator, main_body: []const u8) !assets.SpellReaction {
    var cursor: u32 = 0x8016F1CC;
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
                .start = 223,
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

pub fn supportReaction(arena: std.mem.Allocator, main_body: []const u8, start: u16, duration: usize) !assets.SpellReaction {
    var cursor: u32 = 0x8016F234;
    var offsets: std.ArrayList([2]i16) = .empty;
    var colors: std.ArrayList(assets.ReactionTint) = .empty;
    var flashes: std.ArrayList(?u8) = .empty;
    var white = false;
    var color = assets.ReactionTint{ 128, 128, 128 };
    var animation: u8 = 1;

    for (0..32) |_| {
        const op = readI16(main_body, cursor);
        if (op == 0) {
            const rel: u16 = @intCast(offsets.items.len - 1);
            var out_offs: std.ArrayList([2]i16) = .empty;
            var out_cols: std.ArrayList(assets.ReactionTint) = .empty;
            var out_fl: std.ArrayList(?u8) = .empty;
            try out_offs.appendSlice(arena, offsets.items[1..]);
            try out_cols.appendSlice(arena, colors.items[1..]);
            try out_fl.appendSlice(arena, flashes.items[1..]);
            while (out_offs.items.len < duration - start) {
                try out_offs.append(arena, .{ 0, 0 });
                try out_cols.append(arena, .{ 128, 128, 128 });
                try out_fl.append(arena, null);
            }
            return .{
                .start = start,
                .release = rel,
                .animation = animation,
                .offsets = try out_offs.toOwnedSlice(arena),
                .tints = try out_cols.toOwnedSlice(arena),
                .flash_frames = try out_fl.toOwnedSlice(arena),
            };
        }
        const length: usize = actor_script.op_len_hw[@intCast(op)] orelse return error.UnsupportedSupportOp;
        if (op == 4) {
            animation = @intCast(readI16(main_body, cursor + 2));
        } else if (op == 3) {
            const cnt: usize = @intCast(readI16(main_body, cursor + 2));
            for (0..cnt) |_| {
                try offsets.append(arena, .{ 0, 0 });
                try colors.append(arena, color);
                try flashes.append(arena, if (white) 3 else null);
            }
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

pub fn supportRestarts(arena: std.mem.Allocator, main_body: []const u8, start: u16, duration: usize, restarts: []const usize) !assets.SpellReaction {
    const r = try supportReaction(arena, main_body, start, duration);
    const base = try supportReaction(arena, main_body, 0, duration);
    const offs = try arena.dupe([2]i16, r.offsets);
    const tints = try arena.dupe(assets.ReactionTint, r.tints);
    const flashes = try arena.dupe(?u8, r.flash_frames);
    for (0..duration - start) |i| {
        const u = @as(usize, start) + i;
        var lat: usize = restarts[0];
        for (restarts) |at| if (at <= u) {
            lat = at;
        };
        const age = u - lat;
        offs[i] = base.offsets[age];
        tints[i] = base.tints[age];
        flashes[i] = base.flash_frames[age];
    }
    return .{
        .start = r.start,
        .release = @intCast(restarts[restarts.len - 1] + base.release.? - start),
        .animation = r.animation,
        .offsets = offs,
        .tints = tints,
        .flash_frames = flashes,
    };
}

pub fn buildRestartedReaction(
    arena: std.mem.Allocator,
    main_body: []const u8,
    addr: u32,
    start: u16,
    restarts: []const usize,
    with_active: bool,
    use_release_stop: bool,
) !assets.SpellReaction {
    const base = try reactionTrack(arena, main_body, addr);
    const last = restarts[restarts.len - 1];
    const stop = last + if (use_release_stop) @as(usize, base.release) else base.offsets.len;
    const len = stop - start;
    const offs = try arena.alloc([2]i16, len);
    const flashes = try arena.alloc(?u8, len);
    const active = if (with_active) try arena.alloc(bool, len) else try arena.alloc(bool, 0);
    for (start..stop) |u| {
        const idx = u - start;
        var lat = restarts[0];
        for (restarts) |at| if (at <= u) {
            lat = at;
        };
        const age = u - lat;
        const on = age < base.offsets.len;
        offs[idx] = if (on) base.offsets[age] else .{ 0, 0 };
        flashes[idx] = if (on) base.flash_frames[age] else null;
        if (with_active) active[idx] = on;
    }
    return .{
        .start = start,
        .release = @intCast(last + base.release - start),
        .offsets = offs,
        .flash_frames = flashes,
        .active_samples = active,
    };
}

// =========================================================================
// Shared warp/soul math helpers (`spell_scene_warp.py` & `spell_scene_soul.py`)
// =========================================================================

pub const RingGeometry = struct {
    center: [3]i32,
    uv: [3][]const [3]i32,
    destination: [3][]const [3]i32,
};

pub fn ringVertices(
    arena: std.mem.Allocator,
    main_body: []const u8,
    segments: usize,
    radii: [3]i32,
    scale: i32,
    origin: [3]i32,
    angles: [3]i32,
    twist: i32,
) !RingGeometry {
    const seg_i: i32 = @intCast(segments);
    const step: i32 = @divFloor(4096, seg_i);
    const uv_radii = [3]i32{ truncDiv(radii[2], 3), truncDiv(2 * radii[2], 3), radii[2] };
    var uv: [3][]const [3]i32 = undefined;
    var dest: [3][]const [3]i32 = undefined;
    const sc = [3]i32{ scale, scale, scale };
    for (0..3) |layer| {
        const uv_ring = try arena.alloc([3]i32, segments);
        const dst_ring = try arena.alloc([3]i32, segments);
        const li: i32 = @intCast(layer);
        for (0..segments) |i| {
            const ii: i32 = @intCast(i);
            uv_ring[i] = transformPoint(main_body, .{ 0, uv_radii[layer], 0 }, .{ 0, 0, -step * ii }, sc, origin);
            const rotated = [3]i32{ angles[0], angles[1], angles[2] - (2 - li) * twist - step * ii };
            dst_ring[i] = transformPoint(main_body, .{ 0, radii[layer], 0 }, rotated, sc, origin);
        }
        uv[layer] = uv_ring;
        dest[layer] = dst_ring;
    }
    return .{ .center = origin, .uv = uv, .destination = dest };
}

pub fn warpFaces(arena: std.mem.Allocator, segments: usize) ![]assets.WarpFace {
    const out = try arena.alloc(assets.WarpFace, 3 * segments);
    const seg16: u16 = @intCast(segments);
    var k: usize = 0;
    for (0..3) |layer| {
        for (0..segments) |i| {
            const iu: u16 = @intCast(i);
            const next_i: u16 = @intCast((i + 1) % segments);
            if (layer == 0) {
                out[k] = .{ .indices = .{ 0, 1 + iu, 1 + next_i, 0 }, .count = 3 };
            } else {
                const base_prev: u16 = @intCast(1 + (layer - 1) * seg16);
                const base_curr: u16 = @intCast(1 + layer * seg16);
                out[k] = .{ .indices = .{ base_prev + iu, base_prev + next_i, base_curr + iu, base_curr + next_i }, .count = 4 };
            }
            k += 1;
        }
    }
    return out;
}

pub fn flattenRingWarp(arena: std.mem.Allocator, g: RingGeometry, segments: usize) !assets.WarpSample {
    const n = 1 + 3 * segments;
    const src = try arena.alloc([3]i32, n);
    const dst = try arena.alloc([3]i32, n);
    src[0] = g.center;
    dst[0] = g.center;
    var k: usize = 1;
    for (0..3) |l| {
        for (0..segments) |i| {
            src[k] = g.uv[l][i];
            dst[k] = g.destination[l][i];
            k += 1;
        }
    }
    return .{ .source = src, .destination = dst };
}

pub const HemisphereBand = struct { lower: [2]i32, upper: [2]i32 };

pub fn hemisphere(arena: std.mem.Allocator, main_body: []const u8, radius: i32, count: usize) ![]HemisphereBand {
    const out = try arena.alloc(HemisphereBand, count);
    var r: i32 = 0;
    var z: i32 = -radius;
    const ci: i32 = @intCast(count);
    for (0..count) |i| {
        const angle = @divFloor((@as(i32, @intCast(i)) + 1) * 1024, ci);
        const next_r = -truncDiv(radius * effectSine(main_body, angle), 4096);
        const next_z = -truncDiv(radius * effectSine(main_body, angle + 1024), 4096);
        out[i] = .{ .lower = .{ r, z }, .upper = .{ next_r, next_z } };
        r = next_r;
        z = next_z;
    }
    return out;
}

pub fn sqrtQ12(value: i32) i32 {
    if (value == 0) return 0;
    const v: u32 = @intCast(value);
    const bit_len: i32 = 32 - @as(i32, @clz(v));
    const shift: i32 = 8 - (32 - bit_len);
    const exponent: i32 = @divFloor(shift, 2) + @as(i32, @intFromBool(shift < 0));
    var norm: i32 = if (exponent >= 0) @intCast(v >> @as(u5, @intCast(2 * exponent))) else @intCast(v << @as(u5, @intCast(-2 * exponent)));
    var x: i32 = norm + 0x5d50ad;
    var y: i32 = norm - 0x5d50ad;
    _ = &norm;
    const steps = [_]u5{ 1, 2, 3, 4, 4, 5, 6 };
    for (steps) |s| {
        const nx = if (y >= 0) x - (y >> s) else x + (y >> s);
        const ny = if (y >= 0) y - (x >> s) else y + (x >> s);
        x = nx;
        y = ny;
    }
    const e2 = exponent - 6;
    return if (e2 >= 0) x << @as(u5, @intCast(e2)) else x >> @as(u5, @intCast(-e2));
}

pub const LightningClonesOut = struct {
    tracks: std.ArrayList([]const assets.CompactSample),
    bindings: std.ArrayList(assets.SceneObject),
};

pub fn lightningClones(
    arena: std.mem.Allocator,
    pieces: []const []const u16,
    mapping: []const usize,
    phases: []const source.PhaseInfo,
    group0: []const source.ConstructorObject,
    clone_limit: i32,
    clone_turn: i32,
    duration: usize,
    switch_u: usize,
    world_anchor: assets.Anchor,
    world_origin: ?[3]i32,
    world_origin_until: ?u16,
) !LightningClonesOut {
    _ = pieces;
    const end = duration - 1;
    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    var bindings: std.ArrayList(assets.SceneObject) = .empty;
    var mirror_track: []const assets.CompactSample = &.{};

    for (group0, 0..) |row, i| {
        const delay: usize = @intCast(row.delay.?);
        const init8 = row.getInitial(8).?;
        const init20 = row.getInitial(20).?;
        const tint_v: u16 = @intCast(row.getInitial(70).?);
        const tr = try arena.alloc(assets.CompactSample, duration);
        const mir: []assets.CompactSample = if (i == 0) try arena.alloc(assets.CompactSample, duration) else try arena.alloc(assets.CompactSample, 0);
        for (0..duration) |u| {
            const age: i32 = if (u > delay) @intCast(u - delay) else 0;
            const height = @min(clone_limit, (init8 >> 12) + (init20 >> 12) * age);
            const vis = age > 0 and u < end and (i == 0 or height < clone_limit);
            const p1s: i32 = phases[1].start.?;
            const p1u: i32 = phases[1].updates.?;
            const ang_y: i32 = if (i == 0) clone_turn * @as(i32, @min(@max(@as(i32, @intCast(u)) - p1s, 0), p1u)) else 0;
            const p0: u16 = @intCast(mapping[0]);
            tr[u] = .{
                .piece = if (vis and u < switch_u) p0 else null,
                .position = .{ 0, 0, height * 4096 },
                .size = row.size.?,
                .node_angles = .{ 0, ang_y, 1 },
                .tint = .{ tint_v, tint_v, tint_v },
            };
            if (i == 0) {
                mir[u] = .{
                    .piece = if (vis and u >= switch_u) p0 else null,
                    .position = .{ 0, 0, height * 4096 },
                    .size = row.size.?,
                    .node_angles = .{ 0, ang_y, 1 },
                    .tint = .{ tint_v, tint_v, tint_v },
                };
            }
        }
        const tid: u16 = @intCast(tracks.items.len);
        try tracks.append(arena, tr);
        try bindings.append(arena, .{ .anchor = .caster, .track = tid });
        if (i == 0) mirror_track = mir;
    }
    const mtid: u16 = @intCast(tracks.items.len);
    try tracks.append(arena, mirror_track);
    try bindings.append(arena, .{
        .anchor = world_anchor,
        .origin = world_origin,
        .origin_until = world_origin_until,
        .track = mtid,
    });
    return .{ .tracks = tracks, .bindings = bindings };
}

// =========================================================================
// Spell Family 1: Flaming Arrows (`spell_1`)
// =========================================================================

pub fn flamingProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !assets.SceneProgram {
    const checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x800FEE90, .w = 0x28420040 }, .{ .pc = 0x800FEF80, .w = 0x28420060 },
        .{ .pc = 0x800FF0D8, .w = 0x2842004A }, .{ .pc = 0x800FF158, .w = 0x2842003C },
        .{ .pc = 0x800FEFF4, .w = 0x34050020 }, .{ .pc = 0x800FF174, .w = 0x0C0496CA },
    };
    for (checks) |ck| try checkWord(image, ck.pc, ck.w);

    const res = try source.analyze(arena, image, in.initializer);
    const tints = try source.sourceTints(arena, image, in.initializer, 295);
    const caster = try arena.alloc(assets.CompactSample, 295);
    const wash = try arena.alloc([3]u16, 295);
    for (0..295) |u| {
        const ui: i32 = @intCast(u);
        const a: i32 = @min(ui, 64);
        const c: i32 = @min(@max(ui - 234, 0), 60);
        caster[u] = .{
            .piece = if (u > 0 and u < 95) @as(u16, @intCast(in.mapping[0])) else null,
            .position = .{ 0, 0, -70 * 4096 },
            .tint = tints[u],
        };
        wash[u] = if (u < 294) .{
            @intCast(@max(0, (2048 * a - 2184 * c) >> 12)),
            @intCast(@max(0, (4096 * a - 4369 * c) >> 12)),
            @intCast(@max(0, (4096 * a - 4369 * c) >> 12)),
        } else .{ 0, 0, 0 };
    }

    var objects: std.ArrayList(assets.SceneObject) = .empty;
    try objects.append(arena, .{ .anchor = .caster, .track = 0 });
    const ctors = try source.constructors(arena, image, res.facts, .{});
    for (ctors.objects) |row| {
        if (row.animation == 8) {
            try objects.append(arena, .{
                .anchor = .target_lane,
                .track = 1,
                .start = @intCast(161 + row.delay.?),
                .position = .{ row.getInitial(0).?, 0, 0 },
            });
        }
    }
    try objects.append(arena, .{ .anchor = .target, .track = 2, .start = 225, .center_on_target = true });

    const tracks = try arena.alloc([]const assets.CompactSample, 3);
    tracks[0] = caster;
    tracks[1] = try animationTrack(arena, in.section, 8, in.mapping, in.pieces, 4096);
    tracks[2] = try animationTrack(arena, in.section, 7, in.mapping, in.pieces, 8192);

    const raw_react = try reactionTrack(arena, image.body, 0x8016F0D0);
    return .{
        .group = false,
        .impact = 294,
        .duration = 295,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = try objects.toOwnedSlice(arena),
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = .{
            .start = 225,
            .release = raw_react.release,
            .offsets = raw_react.offsets,
            .flash_frames = raw_react.flash_frames,
        },
        .emitter = .{
            .start = 65,
            .stop = 160,
            .count = 20,
            .radius = 100,
            .roots = try assets.squareRoots(arena, image.body, 10000),
            .color = .{ 127, 0, 0 },
        },
    };
}

// =========================================================================
// Spell Family 2: Firestorm (`spell_2`)
// =========================================================================

pub fn firestormProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !assets.SceneProgram {
    const checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x800FF860, .w = 0x28420040 }, .{ .pc = 0x800FF890, .w = 0x28630020 },
        .{ .pc = 0x800FF954, .w = 0x28630040 }, .{ .pc = 0x800FFA30, .w = 0x28420040 },
        .{ .pc = 0x800FFC60, .w = 0x28420070 }, .{ .pc = 0x800FFD40, .w = 0x28420040 },
        .{ .pc = 0x800FFC3C, .w = 0x0C038E08 }, .{ .pc = 0x800FFCBC, .w = 0x0C0496CA },
    };
    for (checks) |ck| try checkWord(image, ck.pc, ck.w);

    const res = try source.analyze(arena, image, in.initializer);
    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    var objects: std.ArrayList(assets.SceneObject) = .empty;
    const tints = try source.sourceTints(arena, image, in.initializer, 435);

    {
        const t = try arena.alloc(assets.CompactSample, 435);
        for (0..435) |u| {
            t[u] = .{
                .piece = if (u > 0 and u < 433) @as(u16, @intCast(in.mapping[0])) else null,
                .position = .{ 0, 0, -70 * 4096 },
                .tint = tints[u],
            };
        }
        try tracks.append(arena, t);
        try objects.append(arena, .{ .anchor = .caster, .track = 0 });
    }

    const pos4 = [4][3]i32{
        .{ 0, 30 * 4096, 0 },
        .{ 0, -30 * 4096, 0 },
        .{ 30 * 4096, 0, 0 },
        .{ -30 * 4096, 0, 0 },
    };
    for (pos4, 0..) |pos, idx| {
        const t = try arena.alloc(assets.CompactSample, 435);
        for (0..435) |u| {
            const n: i32 = @as(i32, @intCast(u)) - 96;
            var ang = [3]i32{ 0, 0, 0 };
            ang[if (idx < 2) 2 else 1] = 64 * n;
            const sc: i32 = 4096 - 64 * n;
            t[u] = .{
                .piece = if (u >= 97 and u < 160) @as(u16, @intCast(in.mapping[30])) else null,
                .position = pos,
                .angles = ang,
                .scale = .{ sc, sc, sc },
            };
        }
        try objects.append(arena, .{ .anchor = .caster, .track = @intCast(tracks.items.len), .origin = .{ 0, 0, -50 } });
        try tracks.append(arena, t);
    }

    {
        const t = try arena.alloc(assets.CompactSample, 435);
        for (0..435) |u| {
            if (u >= 161 and u < 208) {
                const ui: i32 = @intCast(u);
                t[u] = .{
                    .piece = @intCast(in.mapping[1]),
                    .size = 1 + @as(i32, 512) * @as(i32, @min(@max(ui - 160, 0), 16)) - @as(i32, 256) * @max(ui - 176, 0),
                };
            } else {
                t[u] = .{ .piece = null };
            }
        }
        try objects.append(arena, .{ .anchor = .caster, .track = @intCast(tracks.items.len), .origin = .{ 0, 0, -50 } });
        try tracks.append(arena, t);
    }

    {
        const t = try arena.alloc(assets.CompactSample, 435);
        for (0..435) |u| {
            if (u >= 171 and u < 225) {
                const ui: i32 = @intCast(u);
                t[u] = .{
                    .piece = try clipPiece(in.section, 12, u - 170, in.mapping, in.pieces, true),
                    .position = .{ 0, 0, -38400 * (ui - 170) },
                    .size = @min(4096, 1 + 256 * (ui - 160)),
                    .node_angles = .{ 0, 0, 1243 },
                };
            } else {
                t[u] = .{ .piece = null };
            }
        }
        try objects.append(arena, .{ .anchor = .caster, .track = @intCast(tracks.items.len), .origin = .{ 0, 0, -50 } });
        try tracks.append(arena, t);
    }

    {
        const t = try arena.alloc(assets.CompactSample, 435);
        for (0..435) |u| {
            if (u >= 225 and u < 258) {
                const ui: i32 = @intCast(u);
                t[u] = .{
                    .piece = try clipPiece(in.section, 12, u - 170, in.mapping, in.pieces, true),
                    .position = .{ 0, 0, -300 * 4096 + 38400 * (ui - 224) },
                    .size = 8192,
                    .node_angles = .{ 0, 0, -1243 },
                };
            } else {
                t[u] = .{ .piece = null };
            }
        }
        try objects.append(arena, .{ .anchor = .world, .track = @intCast(tracks.items.len), .origin = .{ -128, 0, 0 } });
        try tracks.append(arena, t);
    }

    try objects.append(arena, .{ .anchor = .world, .track = @intCast(tracks.items.len), .origin = .{ -128, 0, 0 }, .start = 258 });
    try tracks.append(arena, try animationTrack(arena, in.section, 6, in.mapping, in.pieces, 8192));

    const arrows = try animationTrack(arena, in.section, 8, in.mapping, in.pieces, 4096);
    for (0..4) |lane| {
        const tid: u16 = @intCast(tracks.items.len);
        const lt = try arena.alloc(assets.CompactSample, arrows.len);
        for (arrows, 0..) |s, ai| {
            lt[ai] = s;
            lt[ai].angles = .{ 0, 0, @as(i32, @intCast(lane)) * 1024 };
        }
        try tracks.append(arena, lt);
        for (0..8) |ring| {
            try objects.append(arena, .{
                .anchor = .world,
                .origin = .{ -128, 0, 0 },
                .track = tid,
                .start = @intCast(277 + 10 * ring),
                .position = .{ @as(i32, @intCast(20 * (ring + 1) * 4096)), 0, 0 },
            });
        }
    }

    try objects.append(arena, .{ .anchor = .each_target, .track = @intCast(tracks.items.len), .start = 337, .center_on_target = true });
    try tracks.append(arena, try animationTrack(arena, in.section, 7, in.mapping, in.pieces, 6144));

    const wash = try arena.alloc([3]u16, 435);
    for (0..435) |u| {
        const ui: i32 = @intCast(u);
        const a: i32 = @min(ui, 64);
        const b: i32 = @min(@max(ui - 369, 0), 64);
        wash[u] = if (u < 433) .{
            @intCast(@max(0, (2048 * a - 2048 * b) >> 12)),
            @intCast(@max(0, (4096 * a - 4096 * b) >> 12)),
            @intCast(@max(0, (4096 * a - 4096 * b) >> 12)),
        } else .{ 0, 0, 0 };
    }

    const focus = try arena.alloc(?[3]i32, 435);
    @memset(focus, null);
    focus[258] = .{ -163, 0, 5 };
    focus[337] = .{ -160, 0, 5 };

    const raw_react = try reactionTrack(arena, image.body, 0x8016F0D0);
    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 369,
        .duration = 434,
        .initial_draws = 0,
        .tracks = try tracks.toOwnedSlice(arena),
        .objects = try objects.toOwnedSlice(arena),
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{306}),
        .focus_samples = focus,
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = .{
            .start = 337,
            .release = raw_react.release,
            .offsets = raw_react.offsets,
            .flash_frames = raw_react.flash_frames,
        },
    };
}

// =========================================================================
// Spell Family 3: Fire (`spell_29` Final Flame, `spell_3` Dancing, `spell_4` Explosion)
// =========================================================================

pub fn finalFlameProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x80101EB0) return null;
    try checkHash(image, 0x80101EB0, 0x80102280, "5df28b336bc696dec5c3f937f23c0fb2708ceaa67d3907b56b0c6ac6e2c6cfa8");
    try checkHash(image, 0x80102280, 0x80102C7C, "acf9438a33795af80d285d2d827f5ffcec82d519267d04be56d82c6d3d9afd91");
    try checkHash(image, 0x8012496C, 0x80124C4C, "4cace412a47800643ea5aa6e2a3ce30589abec04e1fc3b7f79750b3033bd6850");
    try checkHash(image, 0x80124C58, 0x80124F84, "80af4f4bf927fcdbaef074f9a749ce0dbd437f285c60f7052e4e3f61720ae729");
    try checkHash(image, 0x80124530, 0x8012496C, "6f3ff9862131fdaf313daa6b7ad36438cc085bac36bff94b90f7b19b54c6b73e");
    try checkHash(image, 0x801250B8, 0x801251D4, "5fd3b4d2f07aec3742efbe852d11374009b6e7d5e6eee1afb2c19b5c430dfa4b");

    const res = try source.analyze(arena, image, in.initializer);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const duration: usize = 586;
    const field = [3]i32{ signedWord(image.body, 0x8016B814), signedWord(image.body, 0x8016B818), 0 };
    const flight = [3]i32{ field[0] + 150, field[1], -300 };
    const tints = try source.sourceTints(arena, image, in.initializer, duration);

    const caster = try arena.alloc(assets.CompactSample, duration);
    const meteor = try arena.alloc(assets.CompactSample, duration);
    const before = try arena.alloc(assets.CompactSample, duration);
    const after = try arena.alloc(assets.CompactSample, duration);
    const head = try arena.alloc(assets.CompactSample, duration);
    const model = try arena.alloc(assets.CompactSample, duration);
    const dome_samp = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const p12 = try clipPiece(in.section, 12, 0, in.mapping, in.pieces, true);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        caster[u] = .{ .piece = if (u > 0 and u < 98) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 }, .tint = tints[u] };
        meteor[u] = .{ .piece = try clipPiece(in.section, 10, u, in.mapping, in.pieces, true) };
        before[u] = .{ .visible = u < 193, .node_angles = .{ 0, 0, 2049 } };
        after[u] = .{ .visible = u >= 193, .node_angles = .{ 0, 0, 2049 } };
        head[u] = .{ .piece = p12, .size = 0, .node_angles = .{ 0, 0, -1023 } };
        const raw_sc: i32 = if (u >= 193) 1 + @as(i32, 93206) * @as(i32, @min(@max(ui - 212, 0), 181)) else if (u < 64) 1 else 0x1000000;
        const sc: i32 = @min(raw_sc, 0x1000000) >> 12;
        model[u] = .{ .scale = .{ sc, sc, sc }, .size = 0 };
        const dsc: i32 = (1 + @as(i32, 174762) * @as(i32, @max(0, @min(ui - 392, 96)))) >> 12;
        dome_samp[u] = .{ .scale = .{ dsc, dsc, dsc } };
        const rise_u: i32 = @min(ui, 64);
        const fall_u: i32 = @min(@max(ui - 488, 0), 96);
        wash[u] = .{
            @intCast(@max(0, (2048 * rise_u - 1365 * fall_u) >> 12)),
            @intCast(@max(0, (4096 * rise_u - 2730 * fall_u) >> 12)),
            @intCast(@max(0, (4096 * rise_u - 2730 * fall_u) >> 12)),
        };
    }
    const burst = try animationTrack(arena, in.section, 6, in.mapping, in.pieces, 0);
    const flame = try animationTrack(arena, in.section, 13, in.mapping, in.pieces, 0);

    const tracks = try arena.alloc([]const assets.CompactSample, 9);
    tracks[0] = caster;
    tracks[1] = meteor;
    tracks[2] = before;
    tracks[3] = after;
    tracks[4] = head;
    tracks[5] = burst;
    tracks[6] = model;
    tracks[7] = flame;
    tracks[8] = dome_samp;

    var objects: std.ArrayList(assets.SceneObject) = .empty;
    try objects.append(arena, .{ .anchor = .caster, .track = 0 });
    for (0..20) |i| {
        const pi: u8 = @intCast(i);
        try objects.append(arena, .{ .anchor = .caster, .track = 2, .piece_track = 1, .particle_index = pi });
        try objects.append(arena, .{ .anchor = .world, .origin = flight, .track = 3, .piece_track = 1, .particle_index = pi });
    }
    for (0..30) |i| {
        const pi: u8 = @intCast(20 + i);
        const sz_var: assets.Variation = if (i < 29) .{ .draw = @intCast(i), .modulus = 4096, .bias = 8192 } else .{ .draw = 0, .modulus = 1, .bias = 12288 };
        try objects.append(arena, .{ .anchor = .world, .origin = flight, .track = 4, .particle_index = pi, .random_size = sz_var });
        try objects.append(arena, .{ .anchor = .world, .origin = flight, .track = 5, .particle_index = pi, .particle_part = .spark, .random_size = .{ .draw = @intCast(30 + i), .modulus = 4096, .bias = 4096 } });
    }
    for (0..30) |i| {
        try objects.append(arena, .{ .anchor = .world, .origin = field, .track = 6, .piece_track = 7, .particle_index = @intCast(50 + i), .random_size = .{ .draw = @intCast(61 + 2 * i), .modulus = 2048, .bias = 4096 } });
    }

    var meshes = try arena.alloc(assets.SceneMesh, 6);
    var prev_r: i32 = 0;
    var prev_h: i32 = -200;
    for (0..5) |i| {
        const angle = @divFloor(1024 * (@as(i32, @intCast(i)) + 1), 5);
        const rad = -truncDiv(200 * effectSine(image.body, angle), 4096);
        const ht = -truncDiv(200 * effectSine(image.body, angle + 1024), 4096);
        const bh = try arena.alloc(i32, duration);
        @memset(bh, prev_h);
        const hh = try arena.alloc(i32, duration);
        @memset(hh, ht);
        const iu: u16 = @intCast(i);
        meshes[i] = .{
            .kind = .column,
            .anchor = .world,
            .origin = field,
            .track = 8,
            .start = 393,
            .stop = 489,
            .radius = @intCast(@abs(prev_r)),
            .top_radius = @intCast(@abs(rad)),
            .segments = 24,
            .angles = .{ 0, 0, 2048 },
            .outer = .{ 51 * iu, 39 * iu, 32 * iu },
            .inner = .{ 51 * (iu + 1) - 1, 39 * (iu + 1) - 1, 32 * (iu + 1) - 1 },
            .base_heights = bh,
            .heights = hh,
        };
        prev_r = rad;
        prev_h = ht;
    }
    meshes[5] = .{
        .kind = .fan,
        .anchor = .world,
        .origin = field,
        .track = 6,
        .start = 213,
        .stop = 488,
        .radius = 170,
        .segments = 24,
        .inner = .{ 32, 128, 128 },
        .outer = .{ 0, 0, 0 },
        .blend = .subtractive,
        .depth = 379,
    };

    const raw_cams = try sourceCameras(arena, image.body, res.facts, &.{ 129, 393, 393 });
    var cams_list: std.ArrayList(assets.CameraEvent) = .empty;
    for (raw_cams, 0..) |c, i| {
        if (i + 1 == raw_cams.len or raw_cams[i + 1].at != c.at) try cams_list.append(arena, c);
    }

    var sp10: std.ArrayList(u16) = .empty;
    var sp12: std.ArrayList(u16) = .empty;
    for (decoded.objects) |row| {
        if (row.animation == 10) try sp10.append(arena, @intCast(65 + row.delay.?));
        if (row.animation == 12 and sp12.items.len < 29) try sp12.append(arena, @intCast(193 + row.delay.?));
    }

    const starts = [_]usize{ 229, 265, 301, 337, 373, 409, 445, 481 };
    const react = try buildRestartedReaction(arena, image.body, 0x8016F0D0, 229, &starts, true, false);

    const ems = try arena.alloc(assets.Emitter, 4);
    ems[0] = .{
        .kind = .ballistic_sprites,
        .start = 65,
        .stop = 585,
        .count = 20,
        .spawn_at = try sp10.toOwnedSlice(arena),
        .radius = 30,
        .roots = try assets.squareRoots(arena, image.body, 900),
        .height_range = 40,
        .gravity = -341,
        .min_z = -299,
        .color = .{ 127, 127, 127 },
    };
    ems[1] = .{
        .kind = .ballistic_sprites,
        .particle_start = 20,
        .start = 193,
        .stop = 585,
        .count = 29,
        .spawn_at = try sp12.toOwnedSlice(arena),
        .radius = 120,
        .roots = try assets.squareRoots(arena, image.body, 14400),
        .velocity_x = -38400,
        .velocity_z = 76800,
        .landing_z = 300,
        .spark_track = 5,
        .focus_kick = 5,
        .color = .{ 127, 127, 127 },
    };
    ems[2] = .{
        .kind = .cycling_sprites,
        .particle_start = 50,
        .start = 193,
        .stop = 585,
        .spawn_stop = 488,
        .count = 30,
        .radius = 120,
        .roots = try assets.squareRoots(arena, image.body, 14400),
        .scale_track = 6,
        .delay_modulus = 64,
        .delay_stride = 2,
        .initial_delay_draw = 60,
        .delay_bias = 20,
        .life_max = @intCast(flame.len),
        .color = .{ 127, 127, 127 },
    };
    const sp3 = try arena.dupe(u16, &.{373});
    ems[3] = .{
        .kind = .ballistic_sprites,
        .particle_start = 49,
        .start = 373,
        .stop = 585,
        .count = 1,
        .spawn_at = sp3,
        .radius = 2,
        .roots = try assets.squareRoots(arena, image.body, 4),
        .velocity_x = -38400,
        .velocity_z = 76800,
        .landing_z = 300,
        .spark_track = 5,
        .focus_kick = 5,
        .color = .{ 127, 127, 127 },
    };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 584,
        .duration = @intCast(duration),
        .initial_draws = 120,
        .tracks = tracks,
        .objects = try objects.toOwnedSlice(arena),
        .meshes = meshes,
        .cameras = try cams_list.toOwnedSlice(arena),
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitters = ems,
    };
}

pub fn dancingProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !?assets.SceneProgram {
    const res = try source.analyze(arena, image, in.initializer);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var cnt0: usize = 0;
    var cnt8: usize = 0;
    for (decoded.objects) |r| {
        if (r.animation == 0) cnt0 += 1 else if (r.animation == 8) cnt8 += 1;
    }
    if (cnt0 != 1 or cnt8 != 40 or res.facts.phases.len != 6) return null;
    try checkHash(image, 0x80100168, 0x801004F8, "426b185e9d19998c71e8bfad9f6b2ad9d9dda19ac566f409d619db13545cacb1");
    try checkHash(image, 0x801004F8, 0x80100FE4, "01901fc73b1252fea97094e78ebbc4d09bccf5c1cf226def54e977ff4014ea16");

    var end_u: usize = 0;
    for (res.facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const arrow_life = animTotalTicks(in.section, 8);
    const particle_life = animTotalTicks(in.section, 13);
    const burst_life = animTotalTicks(in.section, 6);
    const burst_stop = 193 + ((45 + burst_life - 1) / burst_life) * burst_life - 1;

    const plan = try source.scalarChannels(arena, res.facts, res.analysis, &.{});
    const scl_map = try source.sampleScalarChannels(arena, plan, null, &.{176});
    const scales = scl_map.get(176).?;
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const origin = [3]i32{ signedWord(image.body, 0x8016B814), signedWord(image.body, 0x8016B818), 0 };

    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    var bindings: std.ArrayList(assets.SceneObject) = .empty;

    {
        const t = try arena.alloc(assets.CompactSample, duration);
        for (0..duration) |u| {
            t[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -70 * 4096 }, .tint = tints[u] };
        }
        try bindings.append(arena, .{ .anchor = .caster, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    for (decoded.objects) |row| {
        if (row.animation != 10) continue;
        const t = try arena.alloc(assets.CompactSample, duration);
        const init0 = row.getInitial(0).?;
        const init20 = row.getInitial(20).?;
        const init68 = row.getInitial(68).?;
        for (0..duration) |u| {
            const age: i32 = @max(0, @as(i32, @intCast(u)) - 96);
            t[u] = .{
                .piece = if (u >= 97 and u < 160) try clipPiece(in.section, 10, u - 96, in.mapping, in.pieces, true) else null,
                .position = .{ init0, 0, init20 * age },
                .angles = .{ 0, 0, init68 + 128 * age },
                .node_angles = .{ 0, 0, 2049 },
            };
        }
        try bindings.append(arena, .{ .anchor = .caster, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    for (decoded.objects) |row| {
        if (row.animation != 12) continue;
        const t = try arena.alloc(assets.CompactSample, duration);
        for (0..duration) |u| {
            const age: i32 = @max(0, @as(i32, @intCast(u)) - 160);
            t[u] = .{
                .piece = if (u >= 161 and u < 193) try clipPiece(in.section, 12, u - 160, in.mapping, in.pieces, true) else null,
                .position = .{ 0, 0, -300 * 4096 + 38400 * age },
                .size = 8192,
                .node_angles = .{ 0, 0, -1250 },
            };
        }
        try bindings.append(arena, .{ .anchor = .world, .origin = origin, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    for (decoded.objects) |row| {
        if (row.animation != 6) continue;
        const t = try arena.alloc(assets.CompactSample, duration);
        const init0 = row.getInitial(0).?;
        const init68 = row.getInitial(68).?;
        for (0..duration) |u| {
            t[u] = .{
                .piece = if (u >= 193 and u < burst_stop) try clipPiece(in.section, 6, u - 192, in.mapping, in.pieces, true) else null,
                .position = .{ init0, 0, 0 },
                .angles = .{ 0, 0, init68 },
            };
        }
        try bindings.append(arena, .{ .anchor = .world, .origin = origin, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    var radial_tracks: [10]u16 = undefined;
    var r_seen: usize = 0;
    for (decoded.objects) |row| {
        if (row.animation != 8) continue;
        if (r_seen < 10) {
            const start = 238 + @as(usize, @intCast(row.delay.?));
            const t = try arena.alloc(assets.CompactSample, duration);
            for (0..duration) |u| {
                const last = if (u >= start) start + arrow_life * ((@min(u, 429) - start) / arrow_life) else start;
                const sc = scales[u] >> 12;
                t[u] = .{
                    .piece = if (u >= start and (u + 1 - last) < arrow_life) try clipPiece(in.section, 8, u + 1 - last, in.mapping, in.pieces, false) else null,
                    .scale = .{ sc, sc, sc },
                    .angles = .{ 0, 0, 16 * @as(i32, @intCast(last - 237)) },
                };
            }
            radial_tracks[r_seen] = @intCast(tracks.items.len);
            try tracks.append(arena, t);
            r_seen += 1;
        }
        try bindings.append(arena, .{
            .anchor = .world,
            .origin = origin,
            .track = radial_tracks[row.indices[1]],
            .position = .{ row.getInitial(0).?, 0, 0 },
            .random_angle = .{ .draw = 0, .modulus = 1, .bias = @intCast(row.indices[0] * 1024) },
        });
    }

    for (decoded.objects) |row| {
        if (row.animation != 3) continue;
        const t = try arena.alloc(assets.CompactSample, duration);
        const init0 = row.getInitial(0).?;
        const init68 = row.getInitial(68).?;
        for (0..duration) |u| {
            const ui: i32 = @intCast(u);
            const sc = scales[u] >> 12;
            t[u] = .{
                .piece = if (u >= 193 and u < end_u) try clipPiece(in.section, 3, u - 192, in.mapping, in.pieces, true) else null,
                .position = .{ init0, 0, 0 },
                .scale = .{ sc, sc, sc },
                .angles = .{ 0, 0, init68 + 16 * @as(i32, @min(@max(ui - 237, 0), 192)) },
                .node_angles = .{ 0, 16 * @as(i32, @min(@max(ui - 429, 0), 64)), 1 },
                .size = @min(4096, 1 + 128 * @as(i32, @min(@max(ui - 193, 0), 44))),
            };
        }
        try bindings.append(arena, .{ .anchor = .world, .origin = origin, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    const transform_id: u16 = @intCast(tracks.items.len);
    const tr_sc = try arena.alloc(assets.CompactSample, duration);
    for (0..duration) |u| {
        const sc = scales[u] >> 12;
        tr_sc[u] = .{ .scale = .{ sc, sc, sc }, .size = 0 };
    }
    try tracks.append(arena, tr_sc);

    const anim_id: u16 = @intCast(tracks.items.len);
    try tracks.append(arena, try animationTrack(arena, in.section, 13, in.mapping, in.pieces, 4096));
    for (0..15) |i| {
        try bindings.append(arena, .{
            .anchor = .world,
            .origin = origin,
            .track = transform_id,
            .piece_track = anim_id,
            .particle_index = @intCast(i),
            .random_size = .{ .draw = @intCast(2 * i + 1), .modulus = 2048, .bias = 4096 },
        });
    }

    const starts = [_]usize{ 238, 274, 310, 346, 382, 418 };
    const react = try buildRestartedReaction(arena, image.body, 0x8016F0D0, 238, &starts, true, false);

    const wash = try arena.alloc([3]u16, duration);
    const steps3 = [3]i32{ 2048, 4096, 4096 };
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const factor: i32 = @as(i32, @min(ui, 64)) - @as(i32, @min(@max(ui - 429, 0), 64));
        for (0..3) |c| wash[u][c] = @intCast(@max(0, (steps3[c] * factor) >> 12));
    }

    const focus = try arena.alloc(?[3]i32, duration);
    @memset(focus, null);
    focus[193] = .{ -163, 0, 5 };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = @intCast(end_u),
        .duration = @intCast(duration),
        .initial_draws = 30,
        .tracks = try tracks.toOwnedSlice(arena),
        .objects = try bindings.toOwnedSlice(arena),
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{338}),
        .focus_samples = focus,
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitter = .{
            .kind = .cycling_sprites,
            .start = 238,
            .spawn_stop = 429,
            .stop = @intCast(end_u),
            .count = 15,
            .radius = 150,
            .roots = try assets.squareRoots(arena, image.body, 22500),
            .scale_track = transform_id,
            .delay_modulus = 16,
            .delay_stride = 2,
            .life_max = @intCast(particle_life),
            .color = .{ 127, 127, 127 },
        },
    };
}

pub fn explosionProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x80101158) return null;
    try checkHash(image, 0x80101158, 0x8010149C, "9fdc89f401cc970a8031648da8ed32c35c7e2e8d80bc7132dd62f7f8542cdfec");
    try checkHash(image, 0x8010149C, 0x80101D70, "eb22df0d42b7831d407f37ebf24ec43412fc1588a81579429dbbcdc14d143b3e");
    try checkHash(image, 0x8012496C, 0x80124C4C, "4cace412a47800643ea5aa6e2a3ce30589abec04e1fc3b7f79750b3033bd6850");
    try checkHash(image, 0x80124530, 0x8012496C, "6f3ff9862131fdaf313daa6b7ad36438cc085bac36bff94b90f7b19b54c6b73e");
    try checkHash(image, 0x801250B8, 0x801251D4, "5fd3b4d2f07aec3742efbe852d11374009b6e7d5e6eee1afb2c19b5c430dfa4b");

    const res = try source.analyze(arena, image, in.initializer);
    const duration: usize = 449;
    const origin = [3]i32{ signedWord(image.body, 0x8016B814), signedWord(image.body, 0x8016B818), 0 };
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const model = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    @memset(wash, .{ 0, 0, 0 });
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        caster[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -70 * 4096 }, .tint = tints[u] };
        const sc = @divFloor(@min(0x1000000, @as(i32, 4096) + @as(i32, 174762) * @as(i32, @min(@max(ui - 96, 0), 128))), 4096) + 32 * @as(i32, @min(@max(ui - 320, 0), 64));
        model[u] = .{ .scale = .{ sc, sc, sc }, .noise_scale = true, .size = 0 };
    }
    const tr2 = try animationTrack(arena, in.section, 13, in.mapping, in.pieces, 4096);
    const tr3 = try animationTrack(arena, in.section, 7, in.mapping, in.pieces, 4096);
    const tracks = try arena.alloc([]const assets.CompactSample, 4);
    tracks[0] = caster;
    tracks[1] = model;
    tracks[2] = tr2;
    tracks[3] = tr3;

    var bindings: std.ArrayList(assets.SceneObject) = .empty;
    try bindings.append(arena, .{ .anchor = .caster, .track = 0 });
    for (0..15) |i| {
        try bindings.append(arena, .{ .anchor = .world, .origin = origin, .track = 1, .piece_track = 2, .particle_index = @intCast(i), .random_size = .{ .draw = @intCast(40 + 2 * i + 1), .modulus = 2048, .bias = 4096 } });
    }
    for (0..20) |i| {
        try bindings.append(arena, .{ .anchor = .world, .origin = origin, .track = 1, .piece_track = 3, .particle_index = @intCast(15 + i), .random_size = .{ .draw = @intCast(2 * i + 1), .modulus = 4096, .bias = 4096 } });
    }

    var meshes = try arena.alloc(assets.SceneMesh, 7);
    var prev_r: i32 = 0;
    var prev_h: i32 = -150;
    for (0..6) |index| {
        const angle = @divFloor(1024 * (@as(i32, @intCast(index)) + 1), 6);
        const rad = -truncDiv(150 * effectSine(image.body, angle), 4096);
        const ht = -truncDiv(150 * effectSine(image.body, angle + 1024), 4096);
        const bh = try arena.alloc(i32, duration);
        @memset(bh, prev_h);
        const hh = try arena.alloc(i32, duration);
        @memset(hh, ht);
        const iu: u16 = @intCast(index);
        meshes[index] = .{
            .kind = .column,
            .anchor = .world,
            .origin = origin,
            .track = 1,
            .start = 1,
            .stop = 384,
            .radius = @intCast(@abs(prev_r)),
            .top_radius = @intCast(@abs(rad)),
            .segments = 36,
            .angles = .{ 0, 0, 2048 },
            .blend = .subtractive,
            .outer = .{ 2 * iu, 16 * iu, 16 * iu },
            .inner = .{ 2 * (iu + 1) - 1, 16 * (iu + 1) - 1, 16 * (iu + 1) - 1 },
            .base_heights = bh,
            .heights = hh,
        };
        prev_r = rad;
        prev_h = ht;
    }
    meshes[6] = .{
        .kind = .fan,
        .anchor = .world,
        .origin = origin,
        .track = 1,
        .start = 1,
        .stop = 384,
        .radius = 150,
        .segments = 36,
        .inner = .{ 0, 0, 0 },
        .outer = .{ 255, 255, 255 },
        .depth = 379,
        .blend = .subtractive,
    };

    const restarts = [_]usize{ 257, 293 };
    const react = try buildRestartedReaction(arena, image.body, 0x8016F0D0, 257, &restarts, true, false);

    const ems = try arena.alloc(assets.Emitter, 3);
    ems[0] = .{
        .kind = .cycling_sprites,
        .start = 225,
        .spawn_stop = 320,
        .stop = 448,
        .count = 15,
        .particle_start = 0,
        .radius = 80,
        .roots = try assets.squareRoots(arena, image.body, 6400),
        .scale_track = 1,
        .delay_modulus = 96,
        .delay_stride = 2,
        .initial_delay_draw = 40,
        .life_max = @intCast(tr2.len),
        .repeat_size_range = 4096,
        .repeat_size_min = 4096,
        .color = .{ 127, 127, 127 },
    };
    ems[1] = .{
        .kind = .cycling_sprites,
        .start = 225,
        .spawn_stop = 320,
        .stop = 448,
        .count = 20,
        .particle_start = 15,
        .radius = 80,
        .roots = try assets.squareRoots(arena, image.body, 6400),
        .scale_track = 1,
        .delay_modulus = 72,
        .delay_stride = 2,
        .height_range = 60,
        .life_max = @intCast(tr3.len),
        .focus_kick = 5,
        .focus_on_first = true,
        .color = .{ 127, 127, 127 },
    };
    ems[2] = .{
        .kind = .inward_lines,
        .start = 97,
        .spawn_stop = 223,
        .stop = 448,
        .count = 30,
        .particle_start = 35,
        .radius = 150,
        .roots = try assets.squareRoots(arena, image.body, 22500),
        .model_track = 1,
        .anchor = .world,
        .origin = origin,
        .color = .{ 127, 127, 0 },
    };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 448,
        .duration = @intCast(duration),
        .initial_draws = 70,
        .scale_noise = .{ .start = 225, .stop = 321, .modulus = 80, .bias = -40 },
        .tracks = tracks,
        .objects = try bindings.toOwnedSlice(arena),
        .meshes = meshes,
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{129}),
        .wash = wash,
        .wash_blend = .additive,
        .reaction = react,
        .emitters = ems,
    };
}

// =========================================================================
// Spell Family 4: Scolding (`spell_5`)
// =========================================================================

pub fn scoldingProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !assets.SceneProgram {
    const mat_checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x8014AEA4, .w = 0x3402002C }, .{ .pc = 0x8014AEAC, .w = 0xA0820007 },
        .{ .pc = 0x8014AE20, .w = 0x34420001 }, .{ .pc = 0x8014AE34, .w = 0xA0820007 },
    };
    for (mat_checks) |ck| try checkWord(image, ck.pc, ck.w);

    const res = try source.analyze(arena, image, in.initializer);
    const duration: usize = 258;
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const head = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const p1: u16 = @intCast(in.mapping[in.section.animations[4].frames[0].piece]);

    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        caster[u] = .{ .piece = if (u > 0 and u < 256) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 }, .tint = tints[u] };
        const grow: i32 = @min(@max(ui - 64, 0), 64);
        const flight: i32 = @min(@max(ui - 128, 0), 32);
        const half: i16 = @intCast(@divFloor((6 * 4096 + 2560 * flight) >> 12, 2));
        head[u] = .{
            .piece = p1,
            .visible = u >= 65 and u < 160,
            .position = .{ 0, 50 * 4096, -32 * 4096 },
            .scale = .{ 1 + 64 * grow, 1 + 64 * grow, 4096 },
            .angles = .{ 0, 0, 64 * grow },
            .tint = .{ 128, 128, 128 },
            .quad_offsets = .{
                .{ half, half, 0 },
                .{ half, -half, 0 },
                .{ -half, half, 0 },
                .{ -half, -half, 0 },
            },
        };
        if (u < 256) {
            const c0: u16 = @intCast(@max(0, (@as(i32, 5461) * @as(i32, @min(ui, 64)) - @as(i32, 3413) * @as(i32, @min(@max(ui - 160, 0), 96))) >> 12));
            const c2: u16 = @intCast(@max(0, (@as(i32, 4369) * @as(i32, @min(ui, 64)) - @as(i32, 2730) * @as(i32, @min(@max(ui - 160, 0), 96))) >> 12));
            wash[u] = .{ c0, c0, c2 };
        } else {
            wash[u] = .{ 0, 0, 0 };
        }
    }

    var objs: std.ArrayList(assets.SceneObject) = .empty;
    try objs.append(arena, .{ .anchor = .caster, .track = 0 });
    var st_i: usize = 0;
    while (st_i < 90) : (st_i += 2) {
        try objs.append(arena, .{
            .anchor = .caster,
            .track = 1,
            .start = @intCast(st_i),
            .flight = .{ .start = 129, .updates = 32, .target_height_q12 = 2048 },
            .blend = .additive,
        });
    }

    const tracks = try arena.alloc([]const assets.CompactSample, 2);
    tracks[0] = caster;
    tracks[1] = head;
    var react = try fogReaction(arena, image.body);
    react.start = 160;

    return .{
        .group = false,
        .impact = 256,
        .duration = 257,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = try objs.toOwnedSlice(arena),
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{97}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .center_after_reaction = false,
    };
}

// =========================================================================
// Spell Family 5: Sound (`spell_6` Yell, `spell_7` Scream)
// =========================================================================

pub fn pulseEvents(arena: std.mem.Allocator, delays: []const usize, start: usize, updates: usize, life: usize, repeat_idle: bool) ![]assets.PulseSpawn {
    var counters = try arena.alloc(usize, delays.len);
    @memcpy(counters, delays);
    var enabled = try arena.alloc(bool, delays.len);
    @memset(enabled, false);
    var events: std.ArrayList(assets.PulseSpawn) = .empty;

    for (1..updates) |elapsed| {
        for (0..counters.len) |idx| {
            if (counters[idx] == elapsed) {
                try events.append(arena, .{ .at = @intCast(start + elapsed), .index = @intCast(idx) });
                counters[idx] = life;
                enabled[idx] = true;
            }
        }
        if (repeat_idle) {
            for (0..enabled.len) |idx| {
                if (!enabled[idx] and counters[idx] == 0) {
                    try events.append(arena, .{ .at = @intCast(start + elapsed), .index = @intCast(idx) });
                    counters[idx] = life;
                    enabled[idx] = true;
                }
            }
        }
        for (0..enabled.len) |idx| {
            if (enabled[idx]) {
                counters[idx] -= 1;
                if (counters[idx] == 0) enabled[idx] = false;
            }
        }
    }
    return events.toOwnedSlice(arena);
}

pub fn soundProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !?assets.SceneProgram {
    const res = try source.analyze(arena, image, in.initializer);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var pulse_list: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |o| {
        if (o.animation == 4) try pulse_list.append(arena, o);
    }
    const is_group = in.native == 7;
    if (pulse_list.items.len != (if (is_group) @as(usize, 20) else 5)) return null;
    if (res.facts.phases.len != 6) return null;

    const scale_field: i32 = if (is_group) 280 else 220;
    const root = source.Value{ .global_addr = res.facts.state_global };
    const g_node = try source.member(arena, try source.member(arena, root, 4), 24);
    const nested = [_]source.NestedSpec{
        .{ .dest = try source.member(arena, root, scale_field), .key = scale_field, .initial = 4096, .bits = 32 },
        .{ .dest = try source.member(arena, g_node, 20), .key = 131092, .initial = 1, .bits = 32 },
        .{ .dest = try source.member(arena, g_node, 28), .key = 131100, .initial = 1, .bits = 16 },
    };
    const plan = try source.scalarChannels(arena, res.facts, res.analysis, &nested);
    const glyph_map = try source.sampleScalarChannels(arena, plan, null, &.{ 131092, 131100 });
    const g_scale_samps = glyph_map.get(131092).?;
    const g_ang_samps = glyph_map.get(131100).?;

    const col_motion = try source.columnMotion(arena, image, res.facts);
    const col_bind = col_motion.columns[0];
    const col_keys = col_bind.keys;
    const req_col_keys = [_]i32{
        col_keys[@backingInt(source.ColumnParam.enabled)],
        col_keys[@backingInt(source.ColumnParam.scale_x)],
        col_keys[@backingInt(source.ColumnParam.scale_y)],
        col_keys[@backingInt(source.ColumnParam.scale_z)],
        col_keys[@backingInt(source.ColumnParam.lower_height)],
        col_keys[@backingInt(source.ColumnParam.upper_height)],
    };
    const col_vals = try source.sampleScalarChannels(arena, col_motion.plan, null, &req_col_keys);

    const life: usize = @intCast((try image.word(if (is_group) 0x80104F10 else 0x8010433C)) & 0xFFFF);
    const height_r: i32 = @intCast((try image.word(if (is_group) 0x80104EC4 else 0x801042F4)) & 0xFFFF);
    const radius: u16 = @intCast((try image.word(if (is_group) 0x80104F00 else 0x8010432C)) & 0xFFFF);

    var end_u: usize = 0;
    for (res.facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const split: usize = @intCast(res.facts.phases[4].start.? + 1);
    const stop_u: usize = @intCast(res.facts.phases[5].start.?);
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const cameras = try sourceCameras(arena, image.body, res.facts, &.{});

    const anim_id: usize = if (is_group) 2 else 1;
    const g_piece_idx = in.section.animations[anim_id].frames[0].piece;
    const g_piece = in.section.pieces[g_piece_idx];
    const g_en = g_piece.entries[0];
    const gx: i32 = @as(i32, g_en.bytes[0]) - @as(i32, g_piece.header[4]);
    const gy: i32 = @as(i32, g_en.bytes[1]) - @as(i32, g_piece.header[5]);
    const gw: i32 = @as(i32, g_en.bytes[4]) + 1;
    const gh: i32 = @as(i32, g_en.bytes[5]) + 1;

    const glyph_samples = try arena.alloc(?assets.ScreenSample, duration);
    const split_samples = try arena.alloc(?assets.ScreenSample, duration);
    var last_quad: [4][2]i16 = undefined;

    for (0..duration) |u| {
        if (u > 96 and u < split) {
            const b = cameraAt(image.body, cameras, u);
            const scale = truncDiv(truncDiv(b[9] << 10, b[8]) * g_scale_samps[u], 4096);
            const r = scaleMatrix(rotMatrix(image.body, .{ 0, 0, g_ang_samps[u] }), .{ scale, scale, scale });
            const corners = [4][2]i32{
                .{ gx, gy },
                .{ gx + gw, gy },
                .{ gx, gy + gh },
                .{ gx + gw, gy + gh },
            };
            var q: [4][2]i16 = undefined;
            for (corners, 0..) |pt, ci| {
                q[ci] = .{
                    @intCast(160 + ((r[0] * pt[0] + r[1] * pt[1]) >> 12)),
                    @intCast(120 + ((r[3] * pt[0] + r[4] * pt[1]) >> 12)),
                };
            }
            last_quad = q;
            const vs = try arena.alloc([4][2]i16, 1);
            vs[0] = q;
            glyph_samples[u] = .{ .vertices = vs, .tint = 127 };
        } else {
            glyph_samples[u] = null;
        }
        if (u >= split and u <= stop_u) {
            const halves = try arena.alloc([4][2]i16, 2);
            const shift: i16 = @intCast(@as(i32, @intCast(u - split + 1)));
            for (0..2) |half| {
                var q = last_quad;
                const edges = [2][2]usize{ .{ 0, 1 }, .{ 2, 3 } };
                for (edges) |ed| {
                    const width: i16 = @intCast(truncDiv(@as(i32, last_quad[ed[1]][0]) - @as(i32, last_quad[ed[0]][0]), 2));
                    q[ed[0]][0] = last_quad[ed[0]][0] + @as(i16, @intCast(half)) * width;
                    q[ed[1]][0] = q[ed[0]][0] + width;
                }
                const s: i16 = (if (half == 0) @as(i16, -6) else 6) * shift;
                for (&q) |*v| v[0] += s;
                halves[half] = q;
            }
            split_samples[u] = .{ .vertices = halves, .tint = 127 };
        } else {
            split_samples[u] = null;
        }
    }

    const caster = try arena.alloc(assets.CompactSample, duration);
    const col_tr = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    @memset(wash, .{ 0, 0, 0 });
    const swash_cols = try arena.alloc(?[3]u16, duration);
    const en_v = col_vals.get(col_keys[@backingInt(source.ColumnParam.enabled)]).?;
    const sx_v = col_vals.get(col_keys[@backingInt(source.ColumnParam.scale_x)]).?;
    const sy_v = col_vals.get(col_keys[@backingInt(source.ColumnParam.scale_y)]).?;
    const sz_v = col_vals.get(col_keys[@backingInt(source.ColumnParam.scale_z)]).?;
    for (0..duration) |u| {
        caster[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 }, .size = 4096, .tint = tints[u] };
        col_tr[u] = .{ .visible = en_v[u] != 0, .scale = .{ sx_v[u], sy_v[u], sz_v[u] } };
        swash_cols[u] = if (u > 0 and u < end_u) blk: {
            const c: u16 = @intCast(@min(u, 64) / 2);
            break :blk .{ c, c, c };
        } else null;
    }

    const pulse_piece_idx = in.section.animations[4].frames[0].piece;
    const pulse_tr = try arena.alloc(assets.CompactSample, 1);
    pulse_tr[0] = .{ .piece = @intCast(in.mapping[pulse_piece_idx]) };

    const tracks = try arena.alloc([]const assets.CompactSample, 3);
    tracks[0] = caster;
    tracks[1] = col_tr;
    tracks[2] = pulse_tr;

    const world_orig: ?[3]i32 = if (is_group) .{ signedWord(image.body, 0x8016B80C), signedWord(image.body, 0x8016B810), 0 } else null;
    const anchor: assets.Anchor = if (is_group) .world else .target;

    var objects = try arena.alloc(assets.SceneObject, 1 + pulse_list.items.len);
    objects[0] = .{ .anchor = .caster, .track = 0 };
    for (0..pulse_list.items.len) |i| {
        objects[1 + i] = .{ .anchor = anchor, .origin = world_orig, .track = 2, .particle_index = @intCast(i), .particle_part = .pulse };
    }

    const meshes = try arena.alloc(assets.SceneMesh, 1);
    meshes[0] = .{
        .kind = .column,
        .anchor = anchor,
        .origin = world_orig,
        .track = 1,
        .start = 1,
        .stop = @intCast(end_u),
        .radius = col_bind.column.lower_radius,
        .segments = col_bind.column.segments,
        .inner = col_bind.column.upper_color,
        .outer = col_bind.column.lower_color,
        .base_heights = col_vals.get(col_keys[@backingInt(source.ColumnParam.lower_height)]).?,
        .heights = col_vals.get(col_keys[@backingInt(source.ColumnParam.upper_height)]).?,
    };

    const sws = try arena.alloc(assets.ScreenWash, 1);
    sws[0] = .{ .depth = 6, .blend = .additive, .colors = swash_cols };

    const delays = try arena.alloc(usize, pulse_list.items.len);
    for (pulse_list.items, 0..) |po, i| delays[i] = @intCast(po.delay.?);
    const evs = try pulseEvents(arena, delays, @intCast(res.facts.phases[3].start.?), @intCast(res.facts.phases[3].updates.?), life, false);

    const split_e = in.sound_split.?;
    const s_layers = try arena.alloc(assets.ScreenLayer, 2);
    s_layers[0] = .{ .entries = try arena.dupe(u16, &.{split_e[0]}), .samples = glyph_samples, .copies = 1, .blend = .@"opaque" };
    s_layers[1] = .{ .entries = try arena.dupe(u16, &.{ split_e[1], split_e[2] }), .samples = split_samples, .copies = 1, .blend = .@"opaque" };

    const react: assets.SpellReaction = if (is_group)
        try supportReaction(arena, image.body, 177, duration)
    else blk: {
        const zoffs = try arena.alloc([2]i16, duration - 177);
        @memset(zoffs, .{ 0, 0 });
        break :blk .{ .start = 177, .animation = 0, .offsets = zoffs };
    };

    return .{
        .group = is_group,
        .impact = @intCast(end_u),
        .duration = @intCast(duration),
        .initial_draws = 0,
        .center_after_reaction = false,
        .tracks = tracks,
        .objects = objects,
        .cameras = cameras,
        .meshes = meshes,
        .wash = wash,
        .wash_blend = .additive,
        .screen_washes = sws,
        .reaction = react,
        .emitter = .{
            .kind = .scheduled_pulses,
            .start = 177,
            .stop = @intCast(end_u),
            .count = @intCast(pulse_list.items.len),
            .radius = radius,
            .roots = try assets.squareRoots(arena, image.body, @as(usize, radius) * @as(usize, radius)),
            .color = .{ 127, 127, 127 },
            .height_range = height_r,
            .pulse_spawns = evs,
            .pulse_life = @intCast(life),
            .pulse_fade_at = 32,
            .pulse_grow = 512,
            .pulse_shrink = 256,
        },
        .screen_layers = s_layers,
    };
}

pub fn charmProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !assets.SceneProgram {
    try checkHash(image, 0x801050B4, 0x801052F8, "5d6e82abe355a3f6dbb179e64f48237f56eafae2f8c2bb603887b68381071d49");
    try checkHash(image, 0x801052F8, 0x80105858, "0d746aa5de8a6c2c337b18e60fbc3654f4149377a1ca2d3953cedf3a2e91aac0");
    const res = try source.analyze(arena, image, in.initializer);
    const duration: usize = 225;
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const glyph = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        caster[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 }, .tint = tints[u] };
        const n: i32 = 1 + @as(i32, 64) * @as(i32, @min(@max(ui - 96, 0), 64));
        glyph[u] = .{ .piece = if (u >= 97 and u < 224) @as(u16, @intCast(in.mapping[4])) else null, .size = n, .node_angles = .{ 0, 0, n } };
        const w: u16 = if (u <= 160) @intCast(@divFloor(@as(i32, @min(u, 64)), 2)) else @intCast(@max(0, (255 * 4096 - 16320 * (ui - 160)) >> 12));
        wash[u] = .{ w, w, w };
    }
    const raw_page = in.charm_raw_page.?;
    const levels = try arena.alloc(u16, raw_page.len);
    const lower_present = try arena.alloc(bool, raw_page.len);
    for (raw_page, 0..) |val, i| {
        levels[i] = if (val >= 16) 2 else if (val != 0) 1 else 0;
        lower_present[i] = (val & 15) != 0;
    }
    const view_cells = try arena.alloc(u16, 4096);
    const view_upper = try arena.alloc(bool, 4096);
    for (0..64) |y| {
        for (0..64) |x| {
            view_cells[y * 64 + x] = @intCast((64 + y) * 128 + x / 2);
            view_upper[y * 64 + x] = (x % 2) != 0;
        }
    }
    const tracks = try arena.alloc([]const assets.CompactSample, 2);
    tracks[0] = caster;
    tracks[1] = glyph;
    const objects = try arena.alloc(assets.SceneObject, 2);
    objects[0] = .{ .anchor = .caster, .track = 0 };
    objects[1] = .{ .anchor = .screen, .track = 1, .screen_depth = 6, .blend = .@"opaque" };
    var react = try fogReaction(arena, image.body);
    react.start = 176;
    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 224,
        .duration = 225,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = objects,
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .additive,
        .reaction = react,
        .erosion = .{
            .entry = in.charm_entry_id.?,
            .start = 161,
            .stop = 225,
            .budget = 160,
            .minimum_weight = 160,
            .levels = levels,
            .lower_present = lower_present,
            .view_cells = view_cells,
            .view_upper = view_upper,
            .colors = in.charm_rgba.?,
        },
    };
}

// =========================================================================
// Spell Family 6: Fog of Deception (`spell_10`)
// =========================================================================

pub fn fogProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !assets.SceneProgram {
    const checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x801063D0, .w = 0x28630040 }, .{ .pc = 0x80106420, .w = 0x28630020 },
        .{ .pc = 0x8010649C, .w = 0x28420020 }, .{ .pc = 0x80106584, .w = 0x1C400088 },
        .{ .pc = 0x80106630, .w = 0x0C038E08 }, .{ .pc = 0x80106674, .w = 0xA6420036 },
        .{ .pc = 0x80122D38, .w = 0x34050001 }, .{ .pc = 0x80122E68, .w = 0x2A820040 },
        .{ .pc = 0x80122E78, .w = 0x2AE21404 },
    };
    for (checks) |ck| try checkWord(image, ck.pc, ck.w);

    const res = try source.analyze(arena, image, in.initializer);
    const duration: usize = 320;
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const a: i32 = @min(ui, 64);
        const b: i32 = @min(@max(ui - 64, 0), 32);
        caster[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -70 * 4096 }, .size = 1 + 64 * a + 128 * b, .tint = tints[u] };
        const w: u16 = if (u < 318) @intCast(@as(i32, @min(@max(ui - 96, 0), 32)) - @as(i32, @min(@max(ui - 286, 0), 32))) else 0;
        wash[u] = .{ w, w, w };
    }

    const row_entries = try arena.dupe(u16, &in.wave_rows.?);
    const layer_cfgs = [2]struct { start: usize, stop: usize, period: usize }{
        .{ .start = 161, .stop = 254, .period = 200 },
        .{ .start = 129, .stop = 286, .period = 300 },
    };
    const layers = try arena.alloc(assets.ScreenLayer, 2);
    for (layer_cfgs, 0..) |lc, li| {
        const samps = try arena.alloc(?assets.ScreenSample, duration);
        for (0..duration) |u| {
            if (u < lc.start or u >= lc.stop) {
                samps[u] = null;
                continue;
            }
            const ui: i32 = @intCast(u);
            const amplitude: i32 = if (lc.period == 200) (@as(i32, @min(ui - 160, 32)) - @as(i32, @min(@max(ui - 222, 0), 32))) else 100;
            const cut: i32 = if (lc.period == 200) 222 else 254;
            const intensity: u8 = @intCast((@as(i32, 7168) * (@as(i32, @min(ui - @as(i32, @intCast(lc.start)) + 1, 32)) - @as(i32, @min(@max(ui - cut, 0), 32)))) >> 12);
            const phase: i32 = @intCast((u - lc.start + 1) % lc.period);
            const verts = try arena.alloc([4][2]i16, 64);
            for (0..64) |r| {
                const ri: i32 = @intCast(r);
                const top = (effectSine(image.body, @divFloor((4 * ri + phase) << 12, @as(i32, @intCast(lc.period)))) * amplitude) >> 12;
                const bot = (effectSine(image.body, @divFloor((4 * ri + phase + 3) << 12, @as(i32, @intCast(lc.period)))) * amplitude) >> 12;
                verts[r] = .{
                    .{ @intCast(top - 2 * amplitude), @intCast(ri * 4) },
                    .{ @intCast(top + 320 + 2 * amplitude), @intCast(ri * 4) },
                    .{ @intCast(bot - 2 * amplitude), @intCast(ri * 4 + 4) },
                    .{ @intCast(bot + 320 + 2 * amplitude), @intCast(ri * 4 + 4) },
                };
            }
            samps[u] = .{ .vertices = verts, .tint = intensity };
        }
        layers[li] = .{ .entries = row_entries, .samples = samps, .copies = 2 };
    }

    const tracks = try arena.alloc([]const assets.CompactSample, 1);
    tracks[0] = caster;
    const objects = try arena.alloc(assets.SceneObject, 1);
    objects[0] = .{ .anchor = .caster, .track = 0 };
    return .{
        .group = true,
        .impact = 223,
        .duration = 319,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = objects,
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = try fogReaction(arena, image.body),
        .screen_layers = layers,
    };
}

// =========================================================================
// Spell Family 7: Earthquake (`spell_24`)
// =========================================================================

pub fn earthquakeProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x801116F8) return null;
    try checkHash(image, 0x801116F8, 0x80111994, "15267d04d9d826baca0955e7a39c93a168735a2e3850cc521f4d517a44aa8ac0");
    try checkHash(image, 0x80111994, 0x80111FAC, "99865993b67a77c03685a59f3a580c8cad7c6f4f186383c9a2f40a99b5939ba9");

    const res = try source.analyze(arena, image, in.initializer);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const duration: usize = 321;
    const origin = [3]i32{ signedWord(image.body, 0x8016B80C), signedWord(image.body, 0x8016B810), 0 };
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const rock = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const r_piece = try clipPiece(in.section, 1, 0, in.mapping, in.pieces, true);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const m: i32 = @min(ui, 64);
        caster[u] = .{ .piece = if (u > 0 and u < 97) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -70 * 4096 }, .size = 1 + 64 * m, .node_angles = .{ 0, 0, 1 + 64 * m }, .tint = tints[u] };
        rock[u] = .{ .piece = r_piece, .size = 0, .node_angles = .{ 0, 0, 0 } };
        const w: u16 = @intCast(m - @as(i32, @min(@max(ui - 256, 0), 64)));
        wash[u] = .{ w, w, w };
    }
    const burst = try animationTrack(arena, in.section, 2, in.mapping, in.pieces, 0);
    var bindings: std.ArrayList(assets.SceneObject) = .empty;
    try bindings.append(arena, .{ .anchor = .caster, .track = 0 });
    for (0..20) |i| {
        const pi: u8 = @intCast(i);
        try bindings.append(arena, .{
            .anchor = .world,
            .origin = origin,
            .track = 1,
            .particle_index = pi,
            .blend = .@"opaque",
            .random_size = .{ .draw = @intCast(4 * i), .modulus = 4096, .bias = 2048 },
            .random_node_angles = .{
                .{ .draw = @intCast(4 * i + 1), .modulus = 341 },
                .{ .draw = @intCast(4 * i + 2), .modulus = 341 },
                .{ .draw = @intCast(4 * i + 3), .modulus = 4096 },
            },
        });
        try bindings.append(arena, .{
            .anchor = .world,
            .origin = origin,
            .track = 2,
            .particle_index = pi,
            .particle_part = .spark,
            .random_size = .{ .draw = @intCast(80 + i), .modulus = 4096, .bias = 2048 },
        });
    }

    var sp_at = try arena.alloc(u16, 20);
    var sp_i: usize = 0;
    var vx: i32 = 0;
    for (decoded.objects) |row| {
        if (row.animation == 1) {
            if (sp_i == 0) vx = row.getInitial(12).?;
            sp_at[sp_i] = @intCast(129 + row.delay.?);
            sp_i += 1;
        }
    }

    const tracks = try arena.alloc([]const assets.CompactSample, 3);
    tracks[0] = caster;
    tracks[1] = rock;
    tracks[2] = burst;
    var react = try fogReaction(arena, image.body);
    react.start = 159;

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 257,
        .duration = 321,
        .initial_draws = 100,
        .tracks = tracks,
        .objects = try bindings.toOwnedSlice(arena),
        .meshes = &.{},
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{}),
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitter = .{
            .kind = .bouncing_sprites,
            .start = 129,
            .stop = 320,
            .count = 20,
            .radius = 100,
            .roots = try assets.squareRoots(arena, image.body, 10000),
            .spawn_at = sp_at,
            .min_z = -400,
            .velocity_x = vx,
            .gravity = 4096,
            .bounce_divisor = 2,
            .min_x = -500,
            .spin_modulus = 256,
            .focus_stride = 2,
            .focus_kick = 5,
            .spark_track = 2,
            .color = .{ 127, 127, 127 },
        },
    };
}

// =========================================================================
// Spell Family 8: Voice of Earth (`spell_22`)
// =========================================================================

pub fn voiceProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x80112AB4) return null;
    try checkHash(image, 0x80112AB4, 0x80112CA8, "5f2e9856610a5c881d4477338941c38c8c40f3bbb2b7c978e4d658bf1cda088a");
    try checkHash(image, 0x80112CA8, 0x801136F4, "5873c26389fcf351566ae84507b472a99da9c4be728bbe11065519585fa089e3");

    const res = try source.analyze(arena, image, in.initializer);
    const cameras = try sourceCameras(arena, image.body, res.facts, &.{});
    const cam_focus = cameras[cameras.len - 1].target.focus;
    const len: usize = 323;
    const caster = try arena.alloc(assets.CompactSample, len);
    const disc = try arena.alloc(assets.CompactSample, len);
    const focus = try arena.alloc(?[3]i32, len);
    const wash = try arena.alloc([3]u16, len);
    const warp_samps = try arena.alloc(?assets.WarpSample, len);
    const size_delta = try arena.alloc(i32, len);
    const origin = [3]i32{ -120, 0, 0 };

    for (0..len) |u| {
        const ui: i32 = @intCast(u);
        const n: i32 = @min(@max(ui - 128, 0), 64);
        const m49: i32 = @min(n, 49);
        const phase_scale: i32 = 1 + m49 * 349525 - @max(n - 49, 0) * 1048576;
        const root_scale = if (u >= 192) 1 else phase_scale;
        var ring_scale = root_scale;
        if (u >= 257) {
            const k: i32 = @min(ui - 256, 64);
            ring_scale += 524288 * (@as(i32, @min(k, 16)) - @as(i32, @min(@max(k - 16, 0), 16)));
        }
        var radii = [3]i32{ 120, 152, 184 };
        if (u >= 193) {
            const cnt: i32 = @min(ui - 192, 64);
            radii = .{
                40 + truncDiv(20 * effectSine(image.body, cnt * 64), 4096),
                80 + truncDiv(20 * effectSine(image.body, (cnt + 32) * 64), 4096),
                120,
            };
            if (u >= 257) {
                const change = 2 * (@as(i32, @min(ui - 256, 16)) - @as(i32, @min(@max(ui - 272, 0), 16)));
                radii[1] += change;
                radii[2] += change;
            }
        }
        const actor_scale = 4096 - @as(i32, 85) * @as(i32, @min(@max(ui - 144, 0), 48)) + @as(i32, 85) * @as(i32, @min(@max(ui - 256, 0), 49));
        const shake_age: i32 = @min(@max(ui - 128, 0), 191);
        const shake_delta = 682 * @as(i32, @min(n, 49)) - 512 * @as(i32, @min(@max(ui - 256, 0), 64));
        const active = u >= 129 and u < 320;
        const m64: i32 = @min(ui, 64);
        const ct: u16 = @intCast((2 * m64 - 4 * @as(i32, @min(@max(ui - 64, 0), 32))) & 255);
        caster[u] = .{
            .piece = if (u > 0 and u < 97) @as(u16, @intCast(in.mapping[0])) else null,
            .position = .{ 0, 0, -70 * 4096 },
            .size = 1 + 64 * m64,
            .node_angles = .{ 0, 0, 1 + 64 * m64 },
            .tint = .{ ct, ct, ct },
        };
        const rsc = ring_scale >> 12;
        disc[u] = .{ .piece = null, .scale = .{ rsc, rsc, rsc } };
        focus[u] = if (active and @mod(shake_age, 2) == 0)
            .{ cam_focus[0], cam_focus[1], cam_focus[2] + (shake_delta >> 12) }
        else
            null;
        const w: u16 = @intCast(m64 - @as(i32, @min(@max(ui - 256, 0), 64)));
        wash[u] = .{ w, w, w };
        size_delta[u] = actor_scale - 4096;
        if (!active) {
            warp_samps[u] = null;
        } else {
            const wsc = if (u >= 129 and u <= 192) phase_scale >> 12 else 4096;
            const rg = try ringVertices(arena, image.body, 24, radii, wsc, origin, .{ 0, 0, 0 }, 0);
            warp_samps[u] = try flattenRingWarp(arena, rg, 24);
        }
    }

    const r_offsets = try arena.alloc([2]i16, 32);
    const r_flashes = try arena.alloc(?u8, 32);
    @memset(r_flashes, 3);
    for (0..29) |i| {
        const src_idx = i + 1;
        const mod15 = src_idx % 15;
        const vx: i16 = if (mod15 < 5) -5 else if (mod15 < 10) 0 else 5;
        r_offsets[i] = .{ vx, 0 };
    }
    for (29..32) |i| r_offsets[i] = .{ 0, 0 };

    const tracks = try arena.alloc([]const assets.CompactSample, 2);
    tracks[0] = caster;
    tracks[1] = disc;
    const objects = try arena.alloc(assets.SceneObject, 1);
    objects[0] = .{ .anchor = .caster, .track = 0 };
    const meshes = try arena.alloc(assets.SceneMesh, 1);
    meshes[0] = .{
        .kind = .fan,
        .anchor = .world,
        .origin = origin,
        .track = 1,
        .start = 129,
        .stop = 320,
        .radius = 120,
        .segments = 24,
        .angles = .{ 0, 0, 1024 },
        .inner = .{ 255, 255, 255 },
        .outer = .{ 255, 255, 255 },
        .depth = 380,
        .blend = .subtractive,
    };
    const warps = try arena.alloc(assets.BackgroundWarp, 1);
    warps[0] = .{ .depth = 380, .samples = warp_samps, .faces = try warpFaces(arena, 24) };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 320,
        .duration = 322,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = objects,
        .cameras = cameras,
        .focus_samples = focus,
        .meshes = meshes,
        .background_warps = warps,
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = .{
            .start = 273,
            .release = 32,
            .animation = 1,
            .offsets = r_offsets,
            .flash_frames = r_flashes,
        },
        .actor_motion = .{
            .start = 145,
            .returning = 273,
            .updates = 32,
            .destination = .{ -120, 0, 0 },
            .velocity = .{ 0, 0, -16384 },
            .return_velocity = .{ 0, 0, -32768 },
            .size_delta = size_delta,
            .exclude_airborne = true,
            .exclude_protected = true,
        },
    };
}

// =========================================================================
// Spell Family 9: Judgment (`spell_28`)
// =========================================================================

pub fn judgmentProgram(arena: std.mem.Allocator, image: source.Image, in: SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x80116660) return null;
    try checkHash(image, 0x80116660, 0x80116B7C, "aef516f43435a512a4324152ac6a5b78d784b0b31e12bddfe37bd940eb45dc25");
    try checkHash(image, 0x80116B7C, 0x80117870, "4c767eab0b5c58944d6239c5d447928af1fd2ce8d7a72364fe3ba12675f3b779");

    const res = try source.analyze(arena, image, in.initializer);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const duration: usize = 505;
    const end_u: usize = 504;
    const scales = try arena.alloc(i32, duration);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        scales[u] = 1 + 64 * (@as(i32, @min(@max(ui - 96, 0), 64)) + @as(i32, @min(@max(ui - 384, 0), 60)));
    }

    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    var bindings: std.ArrayList(assets.SceneObject) = .empty;

    {
        const t = try arena.alloc(assets.CompactSample, duration);
        const p0 = try clipPiece(in.section, 0, 0, in.mapping, in.pieces, true);
        for (0..duration) |u| {
            if (u > 0 and u < 96) {
                const ui: i32 = @intCast(u);
                const c: u16 = @intCast(@as(i32, 127) - 2 * @as(i32, @min(@max(ui - 64, 0), 32)));
                t[u] = .{
                    .piece = p0,
                    .position = .{ 0, 0, -80 * 4096 + @as(i32, 6400) * @as(i32, @min(@max(ui - 64, 0), 32)) },
                    .node_angles = .{ @as(i32, 1024) - 16 * @as(i32, @min(ui, 64)), 0, 1 },
                    .size = @as(i32, 4096) - @as(i32, 128) * @as(i32, @min(@max(ui - 64, 0), 32)),
                    .tint = .{ c, c, c },
                };
            } else {
                t[u] = .{ .piece = null };
            }
        }
        try bindings.append(arena, .{ .anchor = .caster, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    const anims4 = [_]usize{ 9, 11, 12, 10 };
    for (anims4, 0..) |anim, i| {
        const t = try arena.alloc(assets.CompactSample, duration);
        const p = try clipPiece(in.section, anim, 0, in.mapping, in.pieces, true);
        const ii: i32 = @intCast(i);
        for (0..duration) |u| {
            if (u < 161 or u >= 444) {
                t[u] = .{ .piece = null };
                continue;
            }
            const ui: i32 = @intCast(u);
            const z = if (u < 225) -160 * 4096 + @as(i32, 6400) * @as(i32, @min(@max(ui - 160, 0), 64)) else -60 * 4096 + 50 * effectSine(image.body, 32 * (ui - 224));
            const color: u16 = @intCast(((@as(i32, 8128) * @as(i32, @min(@max(ui - 160, 0), 64))) >> 12) & 255);
            t[u] = .{
                .piece = p,
                .position = .{ 120 * 4096, 0, z },
                .scale = .{ scales[u], scales[u], 4096 },
                .angles = .{ 0, 0, 1024 * ii + 16 * @as(i32, @min(@max(ui - 160, 0), 64)) },
                .tint = .{ color, color, color },
            };
        }
        try bindings.append(arena, .{ .anchor = .target, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    const bolt = try clipPiece(in.aux6_section, 9, 0, in.aux6_mapping, in.pieces, true);
    const trail_track: u16 = @intCast(tracks.items.len);
    const tt = try arena.alloc(assets.CompactSample, 16);
    @memset(tt, .{ .piece = bolt, .size = 8192, .node_angles = .{ 0, 512, 1 } });
    try tracks.append(arena, tt);
    for (decoded.objects) |row| {
        if (row.indices.len >= 2) {
            try bindings.append(arena, .{
                .anchor = .target,
                .track = trail_track,
                .particle_index = @intCast(row.indices[0]),
                .trail_index = @intCast(row.indices[1]),
            });
        }
    }

    const p1 = try clipPiece(in.section, 1, 0, in.mapping, in.pieces, true);
    for (0..4) |i| {
        const t = try arena.alloc(assets.CompactSample, duration);
        const ii: i32 = @intCast(i);
        for (0..duration) |u| {
            if (u >= 225 and u < 444) {
                const ui: i32 = @intCast(u);
                t[u] = .{
                    .piece = p1,
                    .position = .{ 110 * 4096, 0, -80 * 4096 + 50 * effectSine(image.body, 32 * @max(0, ui - 224)) },
                    .scale = .{ scales[u], scales[u], 4096 },
                    .angles = .{ 0, 0, 1024 * (ii + 1) },
                    .size = @min(4096, 1 + 256 * @max(0, ui - 224)),
                };
            } else {
                t[u] = .{ .piece = null };
            }
        }
        try bindings.append(arena, .{ .anchor = .target, .track = @intCast(tracks.items.len) });
        try tracks.append(arena, t);
    }

    const flare: u16 = @intCast(tracks.items.len);
    const fl_t = try animationTrack(arena, in.section, 2, in.mapping, in.pieces, 0);
    try tracks.append(arena, fl_t);
    for (0..4) |i| {
        try bindings.append(arena, .{ .anchor = .target, .track = flare, .particle_index = @intCast(i), .particle_part = .spark, .random_size = .{ .draw = @intCast(2 * i + 1), .modulus = 4096, .bias = 2048 } });
    }
    const transform_t: u16 = @intCast(tracks.items.len);
    const ts = try arena.alloc(assets.CompactSample, duration);
    @memset(ts, .{ .size = 0 });
    try tracks.append(arena, ts);
    for (4..15) |i| {
        try bindings.append(arena, .{ .anchor = .target, .track = transform_t, .piece_track = flare, .particle_index = @intCast(i), .random_size = .{ .draw = @intCast(2 * i + 1), .modulus = 4096, .bias = 2048 } });
    }

    const col_specs = try source.columnConstructors(arena, image, res.facts);
    const mesh_track: u16 = @intCast(tracks.items.len);
    const mt = try arena.alloc(assets.CompactSample, duration);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        mt[u] = .{
            .scale = .{ scales[u], scales[u], scales[u] },
            .angles = .{ 0, 0, -16 * (@as(i32, @min(@max(ui - 96, 0), 128)) + @as(i32, @min(@max(ui - 384, 0), 60))) },
        };
    }
    try tracks.append(arena, mt);

    var meshes: std.ArrayList(assets.SceneMesh) = .empty;
    const heights0 = try arena.alloc(i32, duration);
    @memset(heights0, 0);
    const bheights = try arena.alloc(i32, duration);
    for (0..duration) |u| bheights[u] = -5 - 4 * @as(i32, @min(@max(@as(i32, @intCast(u)) - 160, 0), 64));

    for (col_specs) |col| {
        try meshes.append(arena, .{
            .kind = .column,
            .anchor = .target,
            .track = mesh_track,
            .start = 97,
            .stop = 444,
            .radius = col.lower_radius,
            .segments = col.segments,
            .angles = col.angles,
            .animated_angles = true,
            .blend = std.meta.stringToEnum(assets.Blend, col.blend).?,
            .inner = col.upper_color,
            .outer = col.lower_color,
            .heights = heights0,
            .base_heights = bheights,
        });
    }

    const fan_track: u16 = @intCast(tracks.items.len);
    const ft = try arena.alloc(assets.CompactSample, duration);
    for (0..duration) |u| ft[u] = .{ .scale = .{ scales[u], scales[u], scales[u] } };
    try tracks.append(arena, ft);
    try meshes.append(arena, .{
        .kind = .fan,
        .anchor = .target,
        .track = fan_track,
        .start = 1,
        .stop = 444,
        .radius = 100,
        .segments = 32,
        .inner = .{ 0, 0, 0 },
        .outer = .{ 144, 144, 144 },
        .depth = 380,
    });

    const j_restarts = [_]usize{ 303, 318, 333, 348, 363, 378, 393 };
    const react = try buildRestartedReaction(arena, image.body, 0x8016F1CC, 303, &j_restarts, false, false);

    const wash = try arena.alloc([3]u16, duration);
    for (0..duration) |u| {
        const w: u16 = if (u < end_u) @intCast((@as(i32, 4369) * @as(i32, @min(@max(@as(i32, @intCast(u)) - 96, 0), 64))) >> 12) else 0;
        wash[u] = .{ w, w, w };
    }
    const ems = try arena.alloc(assets.Emitter, 2);
    ems[0] = .{
        .kind = .falling_trails,
        .start = 289,
        .spawn_stop = 384,
        .stop = @intCast(end_u),
        .particle_start = 0,
        .count = 4,
        .radius = 50,
        .roots = try assets.squareRoots(arena, image.body, 2500),
        .spawn_at = try arena.dupe(u16, &.{ 289, 295, 301, 307 }),
        .min_z = -300,
        .velocity_z = 20 * 4096,
        .trail_count = 10,
        .spark_track = flare,
        .focus_kick = 5,
        .color = .{ 127, 127, 127 },
    };
    ems[1] = .{
        .kind = .cycling_sprites,
        .start = 289,
        .spawn_stop = 384,
        .stop = @intCast(end_u),
        .particle_start = 4,
        .count = 11,
        .radius = 70,
        .roots = try assets.squareRoots(arena, image.body, 4900),
        .height_range = 100,
        .focus_kick = 5,
        .scale_track = transform_t,
        .delay_modulus = 48,
        .delay_stride = 2,
        .initial_delay_draw = 8,
        .life_max = @intCast(fl_t.len),
        .color = .{ 127, 127, 127 },
    };

    return .{
        .group = false,
        .impact = @intCast(end_u),
        .duration = @intCast(duration),
        .initial_draws = 30,
        .center_after_reaction = false,
        .tracks = try tracks.toOwnedSlice(arena),
        .objects = try bindings.toOwnedSlice(arena),
        .cameras = try sourceCameras(arena, image.body, res.facts, &.{444}),
        .meshes = try meshes.toOwnedSlice(arena),
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitters = ems,
    };
}
