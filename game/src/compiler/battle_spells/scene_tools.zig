//! Shared spell animation, camera and geometry calculations.
const std = @import("std");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const items = @import("../items.zig");
const battle_unites = @import("../battle_unites.zig");
const ps1 = @import("../ps1_release.zig");
const spell_resources = @import("../spell_resources.zig");

pub const main_base = items.main_base;
pub const sin_cos_table_va: u32 = 0x801725BC;
pub const base_cam_block_va: u32 = 0x8016B878;

pub const SpellHelper = enum(u32) {
    graphics = 0x801233B4,
    fan = 0x8011D548,
    column = 0x801208A0,
    band = 0x80121C1C,
    strip = 0x80125958,
    wash = 0x8011CF4C,
};

pub const HelperCalls = struct {
    records: []const source.RecordItem,
    helper: SpellHelper,

    pub fn next(self: *HelperCalls) ?*const source.RecordItem {
        while (self.records.len != 0) {
            const record = &self.records[0];
            self.records = self.records[1..];
            if (record.event.call.target == @backingInt(self.helper)) return record;
        }
        return null;
    }

    pub fn first(self: HelperCalls) ?*const source.RecordItem {
        var calls = self;
        return calls.next();
    }

    pub fn only(self: HelperCalls) ?*const source.RecordItem {
        var calls = self;
        const record = calls.next() orelse return null;
        return if (calls.next() == null) record else null;
    }
};

pub fn callsTo(records: []const source.RecordItem, helper: SpellHelper) HelperCalls {
    return .{ .records = records, .helper = helper };
}

pub fn hasAnimations(records: []const source.RecordItem, animations: []const i32) bool {
    var calls = callsTo(records, .graphics);
    for (animations) |animation| {
        const record = calls.next() orelse return false;
        if (record.event.call.args[1] != .int_lit or record.event.call.args[1].int_lit != animation) return false;
    }
    return calls.next() == null;
}

pub fn stackColor(arena: std.mem.Allocator, analysis: source.Analysis, site: u32, offset: i32) ![3]u16 {
    var color: [3]u16 = undefined;
    for (&color, 0..) |*channel, index| {
        channel.* = @intCast(try source.stackConstant(arena, analysis, site, offset + 4 * @as(i32, @intCast(index))));
    }
    return color;
}

pub const SpellInput = struct {
    native: u8, // 1..33
    initializer: u32,
    section_id: usize,
    section: spell_resources.Section,
    mapping: []const usize,
    wave_rows: ?[64]u16 = null,
    sound_split: ?[3]u16 = null,
    charm_entry_id: ?u16 = null,
    charm_rgba: ?[][4]u16 = null,
    charm_raw_page: ?[]const u8 = null,
    aux6_section: spell_resources.Section,
    aux6_mapping: []const usize,

    pub fn clipPiece(self: SpellInput, animation: usize, age: usize, loop: bool) !?u16 {
        return sectionPiece(self.section, animation, age, self.mapping, loop);
    }

    pub fn casterTrack(self: SpellInput, spell: *source.SpellSource, duration: usize, hide_at: usize, z: i32) ![]assets.CompactSample {
        const tints = try source.sourceTints(spell, duration);
        const samples = try spell.arena.alloc(assets.CompactSample, duration);
        for (samples, 0..) |*sample, tick| sample.* = .{
            .piece = if (tick > 0 and tick < hide_at) @intCast(self.mapping[0]) else null,
            .position = .{ 0, 0, z * 4096 },
            .tint = tints[tick],
        };
        return samples;
    }

    pub fn animationTrack(self: SpellInput, arena: std.mem.Allocator, animation: usize, size: i32) ![]assets.CompactSample {
        const samples = try arena.alloc(assets.CompactSample, animTotalTicks(self.section, animation));
        if (samples.len == 0) return error.InvalidAnimationDuration;
        var start: usize = 0;
        for (self.section.animations[animation].frames) |frame| {
            const end = start + frame.ticks;
            // The first update has no visible piece.
            if (end > @max(1, start)) @memset(samples[@max(1, start)..end], .{ .piece = @intCast(self.mapping[frame.piece]), .size = size });
            start = end;
        }
        samples[0] = .{ .piece = null };
        return samples;
    }
};

fn bodyAndLayout(src: anytype) struct { body: []const u8, layout: ps1.MainLayout } {
    return if (@TypeOf(src) == source.Image)
        .{ .body = src.body, .layout = src.layout }
    else
        .{ .body = src, .layout = .reference };
}

pub fn signedWord(src: anytype, addr: u32) i32 {
    const info = bodyAndLayout(src);
    const off: usize = @intCast(info.layout.data(addr) - main_base);
    return std.mem.readInt(i32, info.body[off..][0..4], .little);
}

pub fn truncDiv(value: i32, divisor: i32) i32 {
    return @divTrunc(value, divisor);
}

pub fn shortClamp(v: i32) i32 {
    const u: u16 = @truncate(@as(u32, @bitCast(v)));
    const s: i16 = @bitCast(u);
    return s;
}

pub fn effectSine(src: anytype, angle: i32) i32 {
    const info = bodyAndLayout(src);
    return battle_unites.effectSineForLayout(info.body, angle, info.layout);
}

pub fn sinCosLookup(src: anytype, theta: i32) struct { s: i32, c: i32 } {
    const info = bodyAndLayout(src);
    const off_base: usize = @intCast(info.layout.sin_cos_table - main_base);
    if (theta >= 0) {
        const idx: usize = @intCast(theta & 0xFFF);
        const s = std.mem.readInt(i16, info.body[off_base + idx * 4 ..][0..2], .little);
        const c = std.mem.readInt(i16, info.body[off_base + idx * 4 + 2 ..][0..2], .little);
        return .{ .s = s, .c = c };
    }
    const idx: usize = @intCast((-theta) & 0xFFF);
    const s = std.mem.readInt(i16, info.body[off_base + idx * 4 ..][0..2], .little);
    const c = std.mem.readInt(i16, info.body[off_base + idx * 4 + 2 ..][0..2], .little);
    return .{ .s = -s, .c = c };
}

pub fn rotMatrix(src: anytype, angles: [3]i32) [9]i32 {
    const sc0 = sinCosLookup(src, angles[0]);
    const sc1 = sinCosLookup(src, angles[1]);
    const sc2 = sinCosLookup(src, angles[2]);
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

pub fn transformPoint(src: anytype, point: [3]i32, angles: [3]i32, scale: [3]i32, translation: [3]i32) [3]i32 {
    const r = scaleMatrix(rotMatrix(src, angles), scale);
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

pub fn checkWord(image: source.Image, pc: u32, expected: u32) !void {
    if (!(try image.matchesWord(pc, expected))) return error.SpellSourceWordMismatch;
}

pub fn sectionPiece(sec: spell_resources.Section, anim_idx: usize, age_in: usize, mapping: []const usize, loop: bool) !?u16 {
    const frames = sec.animations[anim_idx].frames;
    const total = animTotalTicks(sec, anim_idx);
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

pub fn sourceCameras(arena: std.mem.Allocator, src: anytype, facts: source.SourceFacts, unresolved: []const u16) ![]assets.CameraEvent {
    const info = bodyAndLayout(src);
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
            .target = cameraTarget(try battle_unites.readInterpretedCameraBlock(info.body, if (info.layout.id == .japan_1_1) c.block else info.layout.data(c.block))),
        };
    }
    if (ui != unresolved.len) return error.UnusedCameraTiming;
    return out;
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
    src: anytype,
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
            uv_ring[i] = transformPoint(src, .{ 0, uv_radii[layer], 0 }, .{ 0, 0, -step * ii }, sc, origin);
            const rotated = [3]i32{ angles[0], angles[1], angles[2] - (2 - li) * twist - step * ii };
            dst_ring[i] = transformPoint(src, .{ 0, radii[layer], 0 }, rotated, sc, origin);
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

pub fn hemisphere(arena: std.mem.Allocator, src: anytype, radius: i32, count: usize) ![]HemisphereBand {
    const out = try arena.alloc(HemisphereBand, count);
    var r: i32 = 0;
    var z: i32 = -radius;
    const ci: i32 = @intCast(count);
    for (0..count) |i| {
        const angle = @divFloor((@as(i32, @intCast(i)) + 1) * 1024, ci);
        const next_r = -truncDiv(radius * effectSine(src, angle), 4096);
        const next_z = -truncDiv(radius * effectSine(src, angle + 1024), 4096);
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

pub fn cameraTarget(target: battle_unites.CameraTarget) assets.CameraTarget {
    return .{ .focus = target.focus, .angles = target.angles, .translation = target.translation, .scale = target.scale };
}
