//! Wind spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const fx = @import("scene_tools.zig");

// =========================================================================
// Wind family (`spell_13..16`, `spell_31`)
// =========================================================================

const WindStripRow = struct { segments: u8, amplitude: i32, width: i32, height: i32 };

fn stripEdges(arena: std.mem.Allocator, amplitude: i32, width: i32, height: i32, segments: u8) ![][2][3]i32 {
    const out = try arena.alloc([2][3]i32, @as(usize, segments) + 1);
    const seg_i: i32 = @intCast(segments);
    const step = @divFloor(8192, seg_i);
    for (0..@as(usize, segments) + 1) |idx| {
        const t = 4096 - @as(i32, @intCast(idx)) * step;
        const parab = fx.truncDiv(t * t, 4096) - 4096;
        const outer = amplitude + fx.truncDiv(amplitude * parab, 4096);
        const inner = if (idx == 0) outer else amplitude + fx.truncDiv(width * parab, 4096);
        const y = fx.truncDiv(height * t, 4096);
        out[idx] = .{ .{ outer, y, 0 }, .{ inner, y, 0 } };
    }
    return out;
}

fn windRows(arena: std.mem.Allocator, image: source.Image, facts: source.SourceFacts) ![]WindStripRow {
    const dec = try source.constructors(arena, image, facts, .{ .constructor = 0x80125958 });
    var out = try arena.alloc(WindStripRow, dec.objects.len);
    for (dec.objects, 0..) |row, i| {
        out[i] = .{
            .segments = @intCast(row.arguments[0].int_lit),
            .amplitude = row.getInitial(68).? >> 12,
            .width = row.getInitial(72).? >> 12,
            .height = row.getInitial(76).? >> 12,
        };
    }
    return out;
}

pub fn stormAndShreddingProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const init_a = try spell.initializerAnalysis(.cut_backedges);
    var has_strip = false;
    var n_gfx: usize = 0;
    for (try init_a.collectEvents(arena, .call)) |cl| {
        if (cl.event.call.target == 0x80125958) has_strip = true else if (cl.event.call.target == 0x801233B4) n_gfx += 1;
    }
    if (!has_strip or n_gfx != 1) return null;

    const res = try spell.analyze();
    const rows = try windRows(arena, image, res.facts);
    var end_u: usize = 0;
    for (res.facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;

    if (rows.len == 6) {
        const origin = [3]i32{ fx.signedWord(image.body, 0x8016B80C), fx.signedWord(image.body, 0x8016B810), -60 };
        const delta: i32 = (fx.signedWord(image.body, 0x8016B814) - origin[0]) * 4096;
        const amp0: i32 = @bitCast((((try image.word(0x8010AA3C)) & 0xFFFF) << 16) | ((try image.word(0x8010AA44)) & 0xFFFF));
        const rw0: i32 = @bitCast((((try image.word(0x8010AA4C)) & 0xFFFF) << 16) | ((try image.word(0x8010AA50)) & 0xFFFF));

        const caster = try arena.alloc(assets.CompactSample, duration);
        var tracks = try arena.alloc([]const assets.CompactSample, 1 + rows.len);
        var samples = try arena.alloc([]assets.CompactSample, rows.len);
        var edges = try arena.alloc([][][2][3]i32, rows.len);
        for (0..rows.len) |i| {
            samples[i] = try arena.alloc(assets.CompactSample, duration);
            edges[i] = try arena.alloc([][2][3]i32, if (i == 0) duration else 1);
        }
        var history: [6]?[3]i32 = @splat(null);
        var running = false;
        var clock: i32 = 0;
        const colors = try arena.alloc(?[3]u16, duration);
        const wash = try arena.alloc([3]u16, duration);
        @memset(wash, .{ 0, 0, 0 });

        for (0..duration) |u| {
            const ui: i32 = @intCast(u);
            var tint: i32 = if (u > 96) @as(i32, 128) - 2 * @as(i32, @min(ui - 96, 64)) else 2 * @as(i32, @min(ui, 64)) - 4 * @as(i32, @min(@max(ui - 64, 0), 32));
            const t_u: u16 = @intCast(tint & 255);
            const f: i32 = @min(@max(ui - 64, 0), 32);
            caster[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 - 400 * @divFloor(f * (f + 1), 2) }, .tint = .{ t_u, t_u, t_u } };
            _ = &tint;

            if (u == 97) history[0] = .{ 0, 0, 0 };
            if (u == 161) running = true;
            if (running) {
                clock += 1;
                if (clock >= 36) {
                    history = @splat(null);
                    running = false;
                }
                var hi: usize = 5;
                while (hi > 0) : (hi -= 1) history[hi] = history[hi - 1];
                if (history[0] != null and running) history[0].?[0] = fx.truncDiv((clock + 1) * delta, 8);
            }
            for (rows, 0..) |row, i| {
                const col3: [3]u16 = if (i == 0 and u >= 97) .{
                    @intCast(@as(i32, 128) - 2 * @as(i32, @min(@max(ui - 96, 0), 64))),
                    @intCast(@as(i32, 128) - @as(i32, @min(@max(ui - 96, 0), 64))),
                    128,
                } else .{ 0, @intCast(4 * (16 - i)), @intCast(8 * (16 - i)) };
                samples[i][u] = .{ .visible = history[i] != null and u < end_u, .position = history[i] orelse .{ 0, 0, 0 }, .tint = col3 };
                if (i == 0 or u == 0) {
                    const am = if (i == 0 and u >= 97) amp0 >> 12 else row.amplitude;
                    const wd = if (i == 0 and u >= 97) (rw0 >> 12) - 2 * @as(i32, @min(@max(ui - 96, 0), 64)) else row.width;
                    edges[i][u] = try stripEdges(arena, am, wd, row.height, row.segments);
                }
            }
            colors[u] = if (u > 0 and u < end_u) blk: {
                const cw: u16 = @intCast(@max(0, (@as(i32, 4096) * @as(i32, @min(ui, 64)) - @as(i32, 4681) * @as(i32, @min(@max(ui - 224, 0), 56))) >> 12));
                break :blk .{ cw, cw, cw };
            } else null;
        }
        tracks[0] = caster;
        for (0..rows.len) |i| tracks[1 + i] = samples[i];
        var meshes = try arena.alloc(assets.SceneMesh, rows.len);
        for (rows, 0..) |row, i| {
            meshes[i] = .{ .kind = .strip, .anchor = .world, .origin = origin, .track = @intCast(i + 1), .start = 97, .stop = @intCast(end_u), .radius = row.amplitude, .segments = row.segments, .inner = .{ 0, 0, 0 }, .outer = .{ 0, 0, 0 }, .strip_edges = edges[i] };
        }
        const objs = try arena.alloc(assets.SceneObject, 1);
        objs[0] = .{ .anchor = .caster, .track = 0 };
        const sws = try arena.alloc(assets.ScreenWash, 1);
        sws[0] = .{ .depth = 7, .blend = .subtractive, .colors = colors };
        return .{
            .group = true,
            .impact = 224,
            .duration = @intCast(duration),
            .initial_draws = 0,
            .center_after_reaction = false,
            .tracks = tracks,
            .objects = objs,
            .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
            .meshes = meshes,
            .wash = wash,
            .wash_blend = .additive,
            .screen_washes = sws,
            .reaction = try reactions.windReaction(arena, image.body, 171),
        };
    } else if (rows.len == 16) {
        const tints = try source.sourceTints(spell, duration);
        const caster = try arena.alloc(assets.CompactSample, duration);
        var tracks = try arena.alloc([]const assets.CompactSample, 1 + rows.len);
        var samples = try arena.alloc([]assets.CompactSample, rows.len);
        var edges = try arena.alloc([][][2][3]i32, rows.len);
        for (0..rows.len) |i| {
            samples[i] = try arena.alloc(assets.CompactSample, duration);
            edges[i] = try arena.alloc([][2][3]i32, if (i < 2) duration else 1);
        }
        const Hist = struct { pos: [3]i32, tw: [3]i32 };
        var history: [16]?Hist = @splat(null);
        var running = false;
        var clock: i32 = 0;
        const colors = try arena.alloc(?[3]u16, duration);
        const wash = try arena.alloc([3]u16, duration);
        @memset(wash, .{ 0, 0, 0 });

        for (0..duration) |u| {
            const ui: i32 = @intCast(u);
            const f: i32 = @min(@max(ui - 64, 0), 32);
            caster[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 - 400 * @divFloor(f * (f + 1), 2) }, .tint = tints[u] };
            if (u == 97) {
                history[0] = .{ .pos = .{ 0, 0, 0 }, .tw = .{ 0, 0, 0 } };
                history[1] = .{ .pos = .{ 0, 0, 0 }, .tw = .{ 0, 0, 0 } };
            }
            if (u == 145) running = true;
            if (running) {
                clock += 1;
                if (clock >= 48) {
                    history = @splat(null);
                    running = false;
                }
                var hi: usize = 15;
                while (hi > 1) : (hi -= 1) history[hi] = history[hi - 2];
                if (running) {
                    for (0..2) |i| if (history[i] != null) {
                        const sgn: i32 = if (i == 0) -1 else 1;
                        history[i] = .{
                            .pos = .{ 0, sgn * 60 * fx.effectSine(image.body, clock * 128), 30 * fx.effectSine(image.body, clock * 64) },
                            .tw = .{ 256 * (clock + 1), 256 * (clock + 1), 0 },
                        };
                    };
                }
            }
            for (rows, 0..) |row, i| {
                const st = history[i] orelse Hist{ .pos = .{ 0, 0, 0 }, .tw = .{ 0, 0, 0 } };
                samples[i][u] = .{ .visible = history[i] != null and u < end_u, .tint = .{ 0, 64, 127 }, .position = st.pos, .target_weight = st.tw };
                if (i < 2 or u == 0) {
                    const am = if (i < 2 and u >= 97) 80 else row.amplitude;
                    const wd = if (i < 2 and u >= 97) @as(i32, 78) - @as(i32, @min(@max(ui - 96, 0), 48)) else row.width;
                    edges[i][u] = try stripEdges(arena, am, wd, row.height, row.segments);
                }
            }
            colors[u] = if (u > 0 and u < end_u) blk: {
                const cw: u16 = @intCast(@max(0, (@as(i32, 4096) * @as(i32, @min(ui, 64)) - @as(i32, 4681) * @as(i32, @min(@max(ui - 208, 0), 56))) >> 12));
                break :blk .{ cw, cw, cw };
            } else null;
        }
        tracks[0] = caster;
        for (0..rows.len) |i| tracks[1 + i] = samples[i];
        var meshes = try arena.alloc(assets.SceneMesh, rows.len);
        for (rows, 0..) |row, i| {
            meshes[i] = .{ .kind = .strip, .anchor = .caster, .origin = .{ 0, 0, -60 }, .track = @intCast(i + 1), .start = 97, .stop = @intCast(end_u), .radius = row.amplitude, .segments = row.segments, .inner = .{ 0, 0, 0 }, .outer = .{ 0, 0, 0 }, .strip_edges = edges[i] };
        }
        const objs = try arena.alloc(assets.SceneObject, 1);
        objs[0] = .{ .anchor = .caster, .track = 0 };
        const sws = try arena.alloc(assets.ScreenWash, 1);
        sws[0] = .{ .depth = 7, .blend = .subtractive, .colors = colors };
        return .{
            .group = false,
            .impact = 208,
            .duration = @intCast(duration),
            .initial_draws = 0,
            .center_after_reaction = false,
            .tracks = tracks,
            .objects = objs,
            .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
            .meshes = meshes,
            .wash = wash,
            .wash_blend = .additive,
            .screen_washes = sws,
            .reaction = try reactions.windReaction(arena, image.body, 163),
        };
    }
    return null;
}

pub fn healingTrailProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const init_a = try spell.initializerAnalysis(.cut_backedges);
    var gfxs: [3]i32 = undefined;
    var ng: usize = 0;
    for (try init_a.collectEvents(arena, .call)) |cl| if (cl.event.call.target == 0x801233B4) {
        if (ng < 3) gfxs[ng] = cl.event.call.args[1].int_lit;
        ng += 1;
    };
    if (ng != 2 or gfxs[0] != 0 or gfxs[1] != 1) return null;

    const res = try spell.analyze();
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var n1: usize = 0;
    for (decoded.objects) |o| if (o.animation == 1) {
        n1 += 1;
    };
    if (n1 != 30 or res.facts.phases.len != 4) return null;

    const col_plan = try source.columnMotion(spell);
    const cb = col_plan.columns[0];
    const req_ck = [_]i32{
        cb.keys[@backingInt(source.ColumnParam.lower_height)],
        cb.keys[@backingInt(source.ColumnParam.scale_x)],
        cb.keys[@backingInt(source.ColumnParam.scale_y)],
        cb.keys[@backingInt(source.ColumnParam.scale_z)],
    };
    const mot = try source.sampleScalarChannels(arena, col_plan.plan, null, &req_ck);
    const splan = try spell.scalarPlan();
    const scalars = try source.sampleScalarChannels(arena, splan, null, &.{ 168, 172, 176 });

    var end_u: usize = 0;
    for (res.facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const tints = try source.sourceTints(spell, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    var p_tracks = try arena.alloc([]assets.CompactSample, 30);
    for (0..30) |i| p_tracks[i] = try arena.alloc(assets.CompactSample, duration);

    const State = struct { pos: [3]i32, sc: [3]i32, ang: [3]i32 };
    var history: [30]State = @splat(.{ .pos = .{ 0, 0, 0 }, .sc = .{ 4096, 4096, 4096 }, .ang = .{ 0, 0, 0 } });
    const frame_p: u16 = @intCast(in.mapping[in.section.animations[1].frames[0].piece]);
    const s168 = scalars.get(168).?;
    const s172 = scalars.get(172).?;
    const s176 = scalars.get(176).?;

    const col_tr = try arena.alloc(assets.CompactSample, duration);
    const csx = mot.get(req_ck[1]).?;
    const csy = mot.get(req_ck[2]).?;
    const csz = mot.get(req_ck[3]).?;
    const colors = try arena.alloc(?[3]u16, duration);
    const wash = try arena.alloc([3]u16, duration);
    @memset(wash, .{ 0, 0, 0 });

    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const age: i32 = @min(@max(ui - 64, 0), 64);
        caster[u] = .{ .piece = if (u > 0 and u < 128) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 - 200 * @divFloor(age * (age + 1), 2) }, .tint = tints[u] };
        if (u == 65) history = @splat(.{ .pos = .{ 100 * 4096, 0, -300 * 4096 }, .sc = .{ 4096, 4096, 4096 }, .ang = .{ 0, 0, 0 } });
        var head = history[0];
        head.sc = .{ s168[u] >> 12, s172[u] >> 12, s176[u] >> 12 };
        if (u >= 65 and u <= 224) head.ang = .{ 0, 0, 144 * (ui - 64) };
        var hi: usize = 29;
        while (hi > 0) : (hi -= 1) history[hi] = if (hi == 1) head else history[hi - 1];
        history[0] = head;
        for (history, 0..) |st, i| {
            const tv: u16 = @intCast(((29 - i) * 127) / 29);
            p_tracks[i][u] = .{
                .piece = if (u >= 65 and u < 224) frame_p else null,
                .size = @min(2048, 1 + 128 * @max(ui - 64, 0)),
                .tint = .{ tv, tv, tv },
                .position = st.pos,
                .scale = st.sc,
                .angles = st.ang,
            };
        }
        col_tr[u] = .{ .scale = .{ csx[u], csy[u], csz[u] } };
        colors[u] = if (u > 0 and u < end_u) blk: {
            const cw: u16 = @intCast(@max(0, (@as(i32, 4096) * @as(i32, @min(ui, 64)) - @as(i32, 4096) * @as(i32, @min(@max(ui - 160, 0), 64))) >> 12));
            break :blk .{ cw, cw, cw };
        } else null;
    }

    var tracks = try arena.alloc([]const assets.CompactSample, 32);
    tracks[0] = caster;
    for (0..30) |i| tracks[1 + i] = p_tracks[i];
    tracks[31] = col_tr;

    var objs = try arena.alloc(assets.SceneObject, 31);
    objs[0] = .{ .anchor = .caster, .track = 0 };
    for (0..30) |i| objs[1 + i] = .{ .anchor = .target, .track = @intCast(i + 1) };

    const uh = try arena.alloc(i32, duration);
    @memset(uh, cb.column.upper_height);
    const meshes = try arena.alloc(assets.SceneMesh, 1);
    meshes[0] = .{ .kind = .column, .anchor = .target, .track = 31, .start = 129, .stop = @intCast(end_u), .radius = cb.column.lower_radius, .segments = cb.column.segments, .inner = cb.column.upper_color, .outer = cb.column.lower_color, .base_heights = mot.get(req_ck[0]).?, .heights = uh };

    const sws = try arena.alloc(assets.ScreenWash, 1);
    sws[0] = .{ .depth = 7, .blend = .subtractive, .colors = colors };

    return .{
        .group = false,
        .impact = @intCast(end_u),
        .duration = @intCast(duration),
        .initial_draws = 0,
        .center_after_reaction = false,
        .tracks = tracks,
        .objects = objs,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = meshes,
        .wash = wash,
        .wash_blend = .additive,
        .screen_washes = sws,
        .reaction = try reactions.supportReaction(arena, image.body, 193, duration),
    };
}

pub fn sleepProgram(spell: *source.SpellSource, in: fx.SpellInput) !assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    try fx.checkHash(image, 0x80108B80, 0x80109358, "6e0e0f11429b116737e1d492594460dcc2a40aa5b025427a0be8b5f33879a361");
    try fx.checkHash(image, 0x80123054, 0x8012325C, "58a13fa99dbcfd38a2ec6432213121a6a1ec23e8e420f75f9607f50d952b7cbe");
    try fx.checkHash(image, 0x80122AAC, 0x80122EB0, "ccb3723d1fba461b4572f27feaa4c6d0f5c661fe0d69483c414b84d1c9e35094");

    const res = try spell.analyze();
    const duration: usize = 417;
    const tints = try source.sourceTints(spell, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const sprites = try arena.alloc(assets.CompactSample, duration);
    const anim = try arena.alloc(assets.CompactSample, duration);
    const wave = try arena.alloc(?assets.ScreenSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    @memset(wash, .{ 0, 0, 0 });

    var xy: i32 = 1;
    var z: i32 = 1;
    var vel: i32 = 0;
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const age: i32 = @min(@max(ui - 64, 0), 64);
        caster[u] = .{ .piece = if (u > 0 and u < 128) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 - 400 * @divFloor(age * (age + 1), 2) }, .tint = tints[u] };
        if (u == 129) vel = 524288;
        if (u >= 129 and u <= 192) {
            xy += 131072;
            vel -= 8192;
            z += vel;
        } else if (u >= 193 and u <= 256) {
            xy += 131072;
            vel += 8192;
            z -= vel;
        } else if (u >= 257 and u <= 352) {
            vel += 8192;
            z += vel;
        }
        if (u == 256) {
            z = 1;
            vel = 0;
        }
        sprites[u] = .{ .scale = .{ xy >> 12, xy >> 12, z >> 12 }, .angles = .{ 0, 0, 32 * @as(i32, @min(@max(ui - 256, 0), 96)) }, .size = 0, .node_angles = .{ 0, 0, 0 }, .tint = .{ 127, 127, 127 } };
        anim[u] = .{ .piece = try fx.clipPiece(in.section, 4, u, in.mapping, in.pieces, true) };
        if (u < 129 or u >= 352) {
            wave[u] = null;
            continue;
        }
        const phase: i32 = @intCast((u - 128) % 200);
        const verts = try arena.alloc([4][2]i16, 64);
        for (0..64) |r| {
            const ri: i32 = @intCast(r);
            const a = (fx.effectSine(image.body, @divFloor((4 * ri + phase) << 12, 200)) * 50) >> 12;
            const b = (fx.effectSine(image.body, @divFloor((4 * ri + phase + 3) << 12, 200)) * 50) >> 12;
            verts[r] = .{
                .{ @intCast(a - 100), @intCast(ri * 4) },
                .{ @intCast(a + 420), @intCast(ri * 4) },
                .{ @intCast(b - 100), @intCast(ri * 4 + 4) },
                .{ @intCast(b + 420), @intCast(ri * 4 + 4) },
            };
        }
        const rise: i32 = @min(ui - 128, 64);
        const fall: i32 = @min(@max(ui - 256, 0), 96);
        const r0: u16 = @intCast(@max(0, (6144 * rise - 4096 * fall) >> 12));
        const r1: u16 = @intCast(@max(0, (4096 * rise - 2730 * fall) >> 12));
        wave[u] = .{ .vertices = verts, .tint = 0, .rgb = .{ r0, r1, r1 } };
    }

    const r_off = try arena.alloc([2]i16, 168);
    @memset(r_off, .{ 0, 0 });
    const r_tints = try arena.alloc(assets.ReactionTint, 168);
    @memset(r_tints[0..2], .{ 128, 128, 128 });
    @memset(r_tints[2..166], .{ 128, 64, 64 });
    @memset(r_tints[166..168], .{ 128, 128, 128 });
    const r_fl = try arena.alloc(?u8, 168);
    @memset(r_fl[0..2], null);
    @memset(r_fl[2..166], 3);
    @memset(r_fl[166..168], null);
    const r_act = try arena.alloc(bool, 168);
    @memset(r_act[0..167], true);
    r_act[167] = false;

    const origin = [3]i32{ fx.signedWord(image.body, 0x8016B814), fx.signedWord(image.body, 0x8016B818), 0 };
    var objs = try arena.alloc(assets.SceneObject, 51);
    objs[0] = .{ .anchor = .caster, .track = 0 };
    for (0..50) |i| {
        objs[1 + i] = .{
            .anchor = .world,
            .origin = origin,
            .track = 1,
            .piece_track = 2,
            .particle_index = @intCast(i),
            .random_size = .{ .draw = @intCast(2 * i), .modulus = 4096, .bias = 1365 },
            .random_node_angle = .{ .draw = @intCast(2 * i + 1), .modulus = 4096 },
        };
    }

    const tracks = try arena.alloc([]const assets.CompactSample, 3);
    tracks[0] = caster;
    tracks[1] = sprites;
    tracks[2] = anim;
    const s_layers = try arena.alloc(assets.ScreenLayer, 1);
    s_layers[0] = .{ .entries = try arena.dupe(u16, &in.wave_rows.?), .samples = wave, .copies = 2 };

    return .{
        .group = true,
        .impact = 361,
        .duration = 417,
        .initial_draws = 100,
        .center_after_reaction = false,
        .tracks = tracks,
        .objects = objs,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .additive,
        .reaction = .{ .start = 193, .release = 168, .animation = 1, .offsets = r_off, .tints = r_tints, .flash_frames = r_fl, .active_samples = r_act },
        .screen_layers = s_layers,
        .emitter = .{
            .kind = .spherical_sprites,
            .start = 129,
            .stop = 352,
            .count = 50,
            .radius = 200,

            .scale_track = 1,
            .life_max = 180,
            .color = .{ 127, 127, 127 },
        },
    };
}

pub fn shiningProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x8010B06C) return null;
    try fx.checkHash(image, 0x8010B06C, 0x8010B404, "83943da5e9271fb4d0facbe043a5eab09363d54dcc1178f98cc1b1134dd8d640");
    try fx.checkHash(image, 0x8010B404, 0x8010BFD8, "a6e87e91c750716bf1e20f803897e48c97249e5db73c64cb05547c8b4a7fc9a3");

    const res = try spell.analyze();
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const cols = try source.columnConstructors(arena, image, res.facts);
    const duration: usize = 385;
    const party = [3]i32{ 128, 0, 0 };
    const enemy = [3]i32{ -128, 0, 0 };
    const tints = try source.sourceTints(spell, duration);

    const caster = try arena.alloc(assets.CompactSample, duration);
    const model = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const drift = try arena.alloc(assets.CompactSample, duration);
    const streak = try arena.alloc(assets.CompactSample, duration);
    const h0 = try arena.alloc(i32, duration);
    @memset(h0, 0);
    const bh200 = try arena.alloc(i32, duration);
    @memset(bh200, -200);

    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const f: i32 = @min(@max(ui - 64, 0), 32);
        caster[u] = .{ .piece = if (u > 0 and u < 96) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 - 400 * @divFloor(f * (f + 1), 2) }, .tint = tints[u] };
        drift[u] = .{ .piece = try fx.clipPiece(in.section, 4, u, in.mapping, in.pieces, true), .size = 0, .node_angles = .{ 0, 0, 0 } };
        streak[u] = .{ .piece = try fx.clipPiece(in.section, 2, u, in.mapping, in.pieces, true), .size = 0, .node_angles = .{ 0, 0, 32 * ui } };
        const sc: i32 = (1 + @as(i32, 262144) * (@as(i32, @min(@max(ui - 96, 0), 64)) - @as(i32, @min(@max(ui - 320, 0), 64)))) >> 12;
        model[u] = .{ .scale = .{ sc, sc, 4096 } };
        const w: u16 = @intCast(@max(0, (@as(i32, 2048) * (@as(i32, @min(ui, 64)) - @as(i32, @min(@max(ui - 256, 0), 64)))) >> 12));
        wash[u] = .{ w, w, w };
    }

    const orbit = try arena.alloc(assets.CompactSample, 121);
    const p3 = try fx.clipPiece(in.section, 3, 0, in.mapping, in.pieces, true);
    for (0..121) |age| {
        const ai: i32 = @intCast(age);
        orbit[age] = .{ .piece = p3, .size = 2048, .angles = .{ 0, 0, 96 * ai }, .node_angles = .{ 0, 0, 1 + 64 * ai } };
    }
    const pulse = try arena.alloc(assets.CompactSample, 1);
    pulse[0] = .{ .piece = try fx.clipPiece(in.section, 1, 0, in.mapping, in.pieces, true) };

    const tracks = try arena.alloc([]const assets.CompactSample, 6);
    tracks[0] = caster;
    tracks[1] = orbit;
    tracks[2] = pulse;
    tracks[3] = drift;
    tracks[4] = streak;
    tracks[5] = model;

    var bindings: std.ArrayList(assets.SceneObject) = .empty;
    try bindings.append(arena, .{ .anchor = .caster, .track = 0 });
    for (0..20) |i| try bindings.append(arena, .{ .anchor = .world, .origin = enemy, .track = 1, .particle_index = @intCast(i) });
    for (0..20) |i| try bindings.append(arena, .{ .anchor = .world, .origin = party, .track = 2, .particle_index = @intCast(20 + i), .particle_part = .pulse });
    for (0..50) |i| try bindings.append(arena, .{
        .anchor = .world,
        .origin = enemy,
        .track = if (i < 30) 3 else 4,
        .particle_index = @intCast(40 + i),
        .random_size = .{ .draw = @intCast(20 + 2 * i), .modulus = if (i < 30) 4096 else 2048, .bias = 1365 },
        .random_node_angle = .{ .draw = @intCast(21 + 2 * i), .modulus = 4096 },
    });

    const meshes = try arena.alloc(assets.SceneMesh, 2);
    for (cols, [2][3]i32{ party, enemy }, 0..) |col, orig, i| {
        meshes[i] = .{ .kind = .column, .anchor = .world, .origin = orig, .track = 5, .start = 97, .stop = 384, .radius = col.lower_radius, .top_radius = col.upper_radius, .segments = col.segments, .blend = std.meta.stringToEnum(assets.Blend, col.blend).?, .inner = col.upper_color, .outer = col.lower_color, .heights = h0, .base_heights = bh200 };
    }

    const restarts = [_]usize{ 161, 197, 233, 269, 305 };
    const react = try reactions.buildRestartedReaction(arena, image.body, 0x8016F1CC, 161, &restarts, .{ .active_samples = true });
    const ally = try reactions.supportRestarts(arena, image.body, 161, null, &restarts);

    var g1_delays: std.ArrayList(usize) = .empty;
    var g3_spawn: std.ArrayList(u16) = .empty;
    for (decoded.objects) |r| {
        if (r.animation == 1) try g1_delays.append(arena, @intCast(r.delay.?));
        if (r.animation == 3) try g3_spawn.append(arena, @intCast(161 + r.delay.?));
    }
    const pulses = try fx.pulseEvents(arena, g1_delays.items, 160, 160, 48, true);

    const ems = try arena.alloc(assets.Emitter, 3);
    ems[0] = .{ .kind = .orbiting_sprites, .start = 161, .spawn_stop = 199, .stop = 320, .count = 20, .particle_start = 0, .radius = 50, .height_range = 200, .life_max = 120, .spawn_at = try g3_spawn.toOwnedSlice(arena), .color = .{ 127, 127, 127 } };
    ems[1] = .{ .kind = .scheduled_pulses, .start = 161, .stop = 384, .count = 20, .particle_start = 20, .radius = 50, .height_range = 200, .pulse_spawns = pulses, .pulse_life = 48, .pulse_fade_at = 32, .pulse_grow = 512, .pulse_shrink = 256, .color = .{ 127, 127, 127 } };
    ems[2] = .{ .kind = .drifting_sprites, .start = 97, .spawn_stop = 319, .stop = 384, .count = 50, .particle_start = 40, .radius = 300, .height_range = 80, .spawn_height_min = 160, .velocity_min = 7680, .velocity_range = 1024, .life_max = 180, .color = .{ 127, 127, 127 } };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 384,
        .duration = 385,
        .initial_draws = 120,
        .tracks = tracks,
        .objects = try bindings.toOwnedSlice(arena),
        .meshes = meshes,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{64}),
        .wash = wash,
        .wash_blend = .additive,
        .reaction = react,
        .party_reaction = ally,
        .emitters = ems,
    };
}
