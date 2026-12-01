//! Soul Eater spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const fx = @import("scene_tools.zig");

// =========================================================================
// Soul family (`spell_25` Deadly Fingertips, `spell_26` Black Shadow, `spell_27` Hell)
// =========================================================================

pub fn deadlyProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x80113A90) return null;
    const res = try spell.analyze();
    const len: usize = 368;
    const duration: u16 = 367;

    const caster = try arena.alloc(assets.CompactSample, len);
    const t_scale = try arena.alloc(assets.CompactSample, len);
    const t_line = try arena.alloc(assets.CompactSample, len);
    const t_sub = try arena.alloc(assets.CompactSample, len);
    const t_pulse = try arena.alloc(assets.CompactSample, len);
    var t_echoes: [3][]assets.CompactSample = undefined;
    for (0..3) |i| t_echoes[i] = try arena.alloc(assets.CompactSample, len);
    const bheights = try arena.alloc(i32, len);
    const heights0 = try arena.alloc(i32, len);
    @memset(heights0, 0);
    const p_shapes = try arena.alloc(assets.ColumnShape, len);
    const geoms = try arena.alloc(?assets.WarpSample, len);
    const wash = try arena.alloc([3]u16, len);
    @memset(wash, .{ 0, 0, 0 });

    var root: i32 = 1;
    var pulse_on = false;
    var pulse_size: i32 = 4096;
    var pulse_life: i32 = 60;
    var pulse_color: i32 = 127 * 4096;
    var echoes = [3]i32{ 4096, 4096, 4096 };
    var echo_on = [3]bool{ false, false, false };
    var angle: i32 = 0;

    for (0..len) |u| {
        const ui: i32 = @intCast(u);
        if ((u >= 97 and u <= 176) or (u >= 247 and u <= 306)) root += 64;
        if (u >= 237 and u <= 246) root -= 32;
        if (u == 186) {
            echoes[0] = root;
            echo_on[0] = true;
        } else if (u == 211) {
            echoes[1] = root;
            echo_on[1] = true;
        } else if (u == 236) {
            echoes[2] = root;
            echo_on[2] = true;
        }
        if (u == 246) pulse_on = false;
        const common = u > 0 and u < 366;
        var tint: u16 = 0;
        if (common) {
            if (u >= 97 and u < 236) angle += 32;
            if (u >= 97 and !pulse_on) {
                pulse_on = true;
                pulse_size = root;
                pulse_life = 60;
                pulse_color = 127 * 4096;
            }
            if (pulse_on) {
                tint = @intCast((@as(u32, @bitCast(pulse_color)) >> 12) & 255);
                pulse_life -= 1;
                pulse_color -= 8669;
                pulse_size += 128;
                if (pulse_life < 0) pulse_on = false;
            }
            for (0..3) |i| {
                if (echoes[i] < 32) echo_on[i] = false else echoes[i] -= 128;
            }
        }
        const c_tint: u16 = @intCast(@as(i32, 127) - 2 * @as(i32, @min(@max(ui - 64, 0), 32)));
        caster[u] = .{
            .piece = if (u > 0 and u < 96) try fx.clipPiece(in.section, 0, u - 1, in.mapping, in.pieces, true) else null,
            .position = .{ 0, 0, -80 * 4096 + @as(i32, 6400) * @as(i32, @min(@max(ui - 64, 0), 32)) },
            .node_angles = .{ @as(i32, 1024) - 16 * @as(i32, @min(ui, 64)), 0, 1 },
            .size = @as(i32, 4096) - @as(i32, 128) * @as(i32, @min(@max(ui - 64, 0), 32)),
            .tint = .{ c_tint, c_tint, c_tint },
        };
        t_scale[u] = .{ .scale = .{ root, root, root } };
        t_line[u] = .{ .scale = .{ root, root, 4096 } };
        t_sub[u] = .{ .scale = .{ root, root, root }, .angles = .{ 0, 0, angle }, .visible = (u >= 97 and u < 236) };
        t_pulse[u] = .{ .scale = .{ pulse_size, pulse_size, pulse_size }, .visible = common and pulse_on };
        for (0..3) |i| t_echoes[i][u] = .{ .scale = .{ echoes[i], echoes[i], echoes[i] }, .visible = common and echo_on[i] };
        bheights[u] = -300 + 5 * @as(i32, @min(@max(ui - 176, 0), 60));
        p_shapes[u] = .{ .radius = 100, .top_radius = 100, .base_height = -5, .height = 0, .inner = .{ tint, tint, tint }, .outer = .{ 0, 0, 0 } };
        geoms[u] = if (u >= 97 and u < 306) blk: {
            const g = try fx.ringVertices(arena, image.body, 48, .{ 100, 130, 160 }, root, .{ 0, 0, 0 }, .{ 0, 0, 0 }, 0);
            break :blk try fx.flattenRingWarp(arena, g, 48);
        } else null;
    }

    const tracks = try arena.alloc([]const assets.CompactSample, 8);
    tracks[0] = caster;
    tracks[1] = t_scale;
    tracks[2] = t_line;
    tracks[3] = t_sub;
    tracks[4] = t_pulse;
    tracks[5] = t_echoes[0];
    tracks[6] = t_echoes[1];
    tracks[7] = t_echoes[2];

    var meshes = try arena.alloc(assets.SceneMesh, 6);
    meshes[0] = .{ .kind = .column, .anchor = .target, .track = 3, .start = 97, .stop = 236, .radius = 100, .top_radius = 100, .segments = 10, .animated_angles = true, .segment_gap = 200, .inner = .{ 80, 80, 16 }, .outer = .{ 0, 0, 0 }, .blend = .subtractive, .heights = heights0, .base_heights = bheights };
    meshes[1] = .{ .kind = .column, .anchor = .target, .track = 4, .start = 97, .stop = 366, .radius = 100, .segments = 48, .inner = .{ 127, 127, 127 }, .outer = .{ 0, 0, 0 }, .shape_samples = p_shapes };
    meshes[2] = .{ .kind = .fan, .anchor = .target, .track = 1, .start = 97, .stop = 306, .radius = 100, .segments = 48, .angles = .{ 0, 0, 1024 }, .inner = .{ 0, 0, 0 }, .outer = .{ 255, 255, 255 }, .blend = .subtractive, .depth = 380 };
    for (0..3) |i| meshes[3 + i] = .{ .kind = .fan, .anchor = .target, .track = @intCast(5 + i), .start = 186, .stop = 306, .radius = 100, .segments = 48, .angles = .{ 0, 0, 1024 }, .inner = .{ 16, 16, 16 }, .outer = .{ 32, 32, 32 }, .depth = 379 };

    const objs = try arena.alloc(assets.SceneObject, 1);
    objs[0] = .{ .anchor = .caster, .track = 0 };
    const raw_react = try reactions.reactionTrack(arena, image.body, 0x8016F1CC);
    const warps = try arena.alloc(assets.BackgroundWarp, 1);
    warps[0] = .{ .anchor = .target, .depth = 380, .samples = geoms, .faces = try fx.warpFaces(arena, 48) };

    return .{
        .group = false,
        .center_after_reaction = false,
        .impact = 306,
        .duration = duration,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = objs,
        .meshes = meshes,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{306}),
        .wash = wash,
        .wash_blend = .additive,
        .reaction = raw_react.at(246),
        .background_warps = warps,
        .emitter = .{
            .kind = .rising_lines,
            .anchor = .target,
            .start = 97,
            .spawn_stop = 305,
            .stop = 366,
            .count = 30,
            .radius = 100,

            .scale_track = 2,
            .min_z = -300,
            .trail_min = 10,
            .trail_range = 50,
            .velocity_z = -20480,
            .speed_range = 5,
            .life_max = 70,
            .color = .{ 64, 96, 144 },
        },
    };
}

pub fn shadowProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x801148D4) return null;
    const res = try spell.analyze();
    const len: usize = 312;
    const duration: u16 = 311;
    const origin = [3]i32{ -128, 0, 0 };

    const caster = try arena.alloc(assets.CompactSample, len);
    const main_tr = try arena.alloc(assets.CompactSample, len);
    const sub_tr = try arena.alloc(assets.CompactSample, len);
    const geoms = try arena.alloc(?assets.WarpSample, len);
    const wash = try arena.alloc([3]u16, len);
    @memset(wash, .{ 0, 0, 0 });

    var root: i32 = 4096;
    for (0..len) |u| {
        const ui: i32 = @intCast(u);
        if ((u >= 97 and u <= 176) or (u >= 187 and u <= 250)) root += 104857;
        if (u >= 177 and u <= 186) root -= 104857;
        const sc = root >> 12;
        const ct: u16 = @intCast(@as(i32, 127) - 2 * @as(i32, @min(@max(ui - 64, 0), 32)));
        caster[u] = .{
            .piece = if (u > 0 and u < 96) try fx.clipPiece(in.section, 0, u - 1, in.mapping, in.pieces, true) else null,
            .position = .{ 0, 0, -80 * 4096 + @as(i32, 6400) * @as(i32, @min(@max(ui - 64, 0), 32)) },
            .node_angles = .{ @as(i32, 1024) - 16 * @as(i32, @min(ui, 64)), 0, 1 },
            .size = @as(i32, 4096) - @as(i32, 128) * @as(i32, @min(@max(ui - 64, 0), 32)),
            .tint = .{ ct, ct, ct },
        };
        const mvis = u >= 97 and u < 250;
        main_tr[u] = .{ .scale = .{ sc, sc, sc }, .visible = mvis };
        sub_tr[u] = .{ .visible = (u >= 97 and u < 128), .angles = .{ 0, 0, @as(i32, 96) * @as(i32, @min(@max(ui - 96, 0), 31)) } };
        geoms[u] = if (mvis) blk: {
            const g = try fx.ringVertices(arena, image.body, 36, .{ 200, 230, 260 }, sc, origin, .{ 0, 0, 0 }, 0);
            break :blk try fx.flattenRingWarp(arena, g, 36);
        } else null;
    }

    const tracks = try arena.alloc([]const assets.CompactSample, 3);
    tracks[0] = caster;
    tracks[1] = main_tr;
    tracks[2] = sub_tr;

    const bands = try fx.hemisphere(arena, image.body, 200, 6);
    var meshes = try arena.alloc(assets.SceneMesh, 8);
    for (bands, 0..) |b, i| {
        const ss = try arena.alloc(assets.ColumnShape, len);
        const iu: u16 = @intCast(i);
        @memset(ss, .{
            .radius = -b.lower[0],
            .top_radius = -b.upper[0],
            .base_height = b.lower[1],
            .height = b.upper[1],
            .inner = .{ 21 * (iu + 1) - 1, 21 * (iu + 1) - 1, 21 * (iu + 1) - 1 },
            .outer = .{ 21 * iu, 21 * iu, 21 * iu },
        });
        meshes[i] = .{ .kind = .column, .anchor = .world, .origin = origin, .track = 1, .start = 97, .stop = 250, .radius = 1, .segments = 36, .angles = .{ 0, 0, 2048 }, .inner = .{ 0, 0, 0 }, .outer = .{ 0, 0, 0 }, .blend = .subtractive, .shape_samples = ss };
    }
    const sub_ss = try arena.alloc(assets.ColumnShape, len);
    @memset(sub_ss, .{ .radius = 800, .top_radius = 0, .base_height = 0, .height = 0, .inner = .{ 80, 80, 80 }, .outer = .{ 32, 32, 32 } });
    meshes[6] = .{ .kind = .column, .anchor = .world, .origin = origin, .track = 2, .start = 97, .stop = 128, .radius = 800, .segments = 10, .segment_gap = 330, .animated_angles = true, .inner = .{ 80, 80, 80 }, .outer = .{ 32, 32, 32 }, .shape_samples = sub_ss, .blend = .subtractive, .depth = 1 };
    meshes[7] = .{ .kind = .fan, .anchor = .world, .origin = origin, .track = 1, .start = 97, .stop = 250, .radius = 205, .segments = 36, .angles = .{ 0, 0, 1024 }, .inner = .{ 0, 0, 0 }, .outer = .{ 127, 127, 127 }, .depth = 380, .blend = .subtractive };

    const base_r = try reactions.reactionTrack(arena, image.body, 0x8016F1CC);
    const d_offs = try arena.alloc([2]i16, base_r.offsets.len * 2);
    @memcpy(d_offs[0..base_r.offsets.len], base_r.offsets);
    @memcpy(d_offs[base_r.offsets.len..], base_r.offsets);
    const d_fl = try arena.alloc(?u8, base_r.flash_frames.len * 2);
    @memcpy(d_fl[0..base_r.flash_frames.len], base_r.flash_frames);
    @memcpy(d_fl[base_r.flash_frames.len..], base_r.flash_frames);

    const sf_raw = try source.screenFlashes(spell, null);
    const sws = try arena.alloc(assets.ScreenWash, sf_raw.len);
    for (sf_raw, 0..) |sw, i| sws[i] = .{ .depth = sw.depth, .blend = std.meta.stringToEnum(assets.Blend, sw.blend).?, .colors = sw.colors };

    const warps = try arena.alloc(assets.BackgroundWarp, 1);
    warps[0] = .{ .samples = geoms, .faces = try fx.warpFaces(arena, 36), .depth = 380 };
    const pscales = try arena.alloc(i32, 40);
    @memset(pscales, 4096);
    const objs = try arena.alloc(assets.SceneObject, 1);
    objs[0] = .{ .anchor = .caster, .track = 0 };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 310,
        .duration = duration,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = objs,
        .meshes = meshes,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{250}),
        .wash = wash,
        .wash_blend = .additive,
        .screen_washes = sws,
        .reaction = .{ .start = 187, .release = 32 + base_r.release, .offsets = d_offs, .flash_frames = d_fl },
        .background_warps = warps,
        .emitter = .{
            .kind = .inward_points,
            .anchor = .world,
            .origin = origin,
            .start = 97,
            .spawn_stop = 176,
            .stop = 310,
            .count = 40,
            .radius = 200,

            .scale_track = 1,
            .point_initial_scales = pscales,
            .color = .{ 255, 255, 255 },
        },
    };
}

pub fn hellProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x8011567C) return null;
    const res = try spell.analyze();
    const len: usize = 498;
    const duration: u16 = 497;
    const origin = [3]i32{ -178, 0, 0 };

    var root: i32 = 4096;
    const velocity: i32 = 131072;
    var radii = [3]i32{ 180, 210, 240 };
    var twist: i32 = 0;

    const r_scale = try arena.alloc(i32, len);
    const r_sub_vis = try arena.alloc(bool, len);
    const r_sub_ang = try arena.alloc(i32, len);
    const geoms = try arena.alloc(?assets.WarpSample, len);
    const caster = try arena.alloc(assets.CompactSample, len);
    const t1 = try arena.alloc(assets.CompactSample, len);
    const t2 = try arena.alloc(assets.CompactSample, len);
    const wash = try arena.alloc([3]u16, len);
    @memset(wash, .{ 0, 0, 0 });
    const flash = try arena.alloc(?[3]u16, len);

    for (0..len) |u| {
        const ui: i32 = @intCast(u);
        if (u >= 97 and u <= 224) {
            root += velocity;
            if ((root >> 12) > 4096) root = (root & 4095) | (4096 << 12);
        }
        if (u >= 225 and u <= 316) {
            radii[0] = @max(radii[0] - 2, 60);
            radii[1] = @max(radii[1] - 2, 120);
            radii[2] = @max(radii[2] - 2, 180);
        }
        if (u == 317) radii = .{ 60, 120, 180 };
        if (u >= 317 and u <= 436) {
            twist += 8;
            if ((436 - u) % 2 == 0 and radii[1] > 0) {
                radii[1] -= 1;
                radii[0] = @divFloor(radii[1], 2);
            }
        }
        const sc = root >> 12;
        r_scale[u] = sc;
        r_sub_vis[u] = u >= 97 and u < 146;
        r_sub_ang[u] = @as(i32, 96) * @as(i32, @min(@max(ui - 96, 0), 49));
        const ct: u16 = @intCast(@as(i32, 127) - 2 * @as(i32, @min(@max(ui - 64, 0), 32)));
        caster[u] = .{
            .piece = if (u > 0 and u < 96) try fx.clipPiece(in.section, 0, u - 1, in.mapping, in.pieces, true) else null,
            .position = .{ 0, 0, -80 * 4096 + @as(i32, 6400) * @as(i32, @min(@max(ui - 64, 0), 32)) },
            .node_angles = .{ @as(i32, 1024) - 16 * @as(i32, @min(ui, 64)), 0, 1 },
            .size = @as(i32, 4096) - @as(i32, 128) * @as(i32, @min(@max(ui - 64, 0), 32)),
            .tint = .{ ct, ct, ct },
        };
        t1[u] = .{ .scale = .{ sc, sc, sc } };
        t2[u] = .{ .visible = r_sub_vis[u], .angles = .{ 0, 0, r_sub_ang[u] } };
        geoms[u] = if (u >= 97 and u < 436) blk: {
            const g = try fx.ringVertices(arena, image.body, 36, radii, sc, origin, .{ 0, 0, 0 }, twist);
            break :blk try fx.flattenRingWarp(arena, g, 36);
        } else null;
        flash[u] = if (u < 377 or u == 497) null else blk: {
            const c: u16 = @intCast(((@as(i32, @min(ui - 376, 60)) - @as(i32, @min(@max(ui - 436, 0), 60))) * @as(i32, 17408)) >> 12);
            break :blk .{ c, c, c };
        };
    }

    const bands = try fx.hemisphere(arena, image.body, 180, 6);
    var col_len: usize = 0;
    for (bands) |b| col_len += @intCast(@max(1, @divFloor((b.upper[1] - b.lower[1]) + 1, 2)));
    const CollapseState = struct { en: bool, first: usize, shapes: [6]assets.ColumnShape };
    var collapse = try arena.alloc(CollapseState, col_len + 1);
    var cur: [6]fx.HemisphereBand = undefined;
    @memcpy(&cur, bands);
    var c_idx: usize = 0;
    var rem: i32 = 0;
    for (0..col_len + 1) |age| {
        var act = true;
        if (age > 0) {
            cur[c_idx].lower[1] += 2;
            if (cur[c_idx].lower[1] >= cur[c_idx].upper[1]) {
                c_idx += 1;
                rem = 0;
            }
            act = c_idx < 6;
            if (act) {
                const ini = bands[c_idx];
                const diff_r: i32 = @intCast(@abs(ini.upper[0] - ini.lower[0]));
                const diff_y: i32 = @intCast(@abs(ini.upper[1] - ini.lower[1]));
                const stp = @divFloor(diff_r << 12, diff_y);
                rem += stp;
                const whole = rem >> 12;
                if (whole > 0) {
                    cur[c_idx].lower[0] -= whole * 2;
                    rem &= 4095;
                }
            }
        }
        const inten: u16 = @intCast(@max(@as(i32, 6), (144 * 4096 - 6144 * @as(i32, @intCast(age))) >> 12));
        var shs: [6]assets.ColumnShape = undefined;
        for (0..6) |i| {
            const iu: u16 = @intCast(i);
            const i_lo: u16 = (inten / 6) * iu;
            const i_hi: u16 = (inten / 6) * (iu + 1) - 1;
            shs[i] = .{ .radius = @intCast(@abs(cur[i].lower[0])), .top_radius = @intCast(@abs(cur[i].upper[0])), .base_height = cur[i].lower[1], .height = cur[i].upper[1], .inner = .{ i_hi, i_hi, i_hi }, .outer = .{ i_lo, i_lo, i_lo } };
        }
        collapse[age] = .{ .en = act, .first = c_idx, .shapes = shs };
    }

    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    try tracks.append(arena, caster);
    try tracks.append(arena, t1);
    try tracks.append(arena, t2);
    var meshes: std.ArrayList(assets.SceneMesh) = .empty;
    for (bands, 0..) |b, i| {
        const samps = try arena.alloc(assets.CompactSample, len);
        const shapes = try arena.alloc(assets.ColumnShape, len);
        const iu: u16 = @intCast(i);
        for (0..len) |u| {
            const c = collapse[@min(@max(if (u > 224) u - 224 else 0, 0), col_len)];
            samps[u] = .{ .scale = .{ r_scale[u], r_scale[u], r_scale[u] }, .visible = (u > 0 and u < 315) and (u <= 224 or (c.en and i >= c.first)) };
            shapes[u] = if (u >= 225) c.shapes[i] else .{ .radius = -b.lower[0], .top_radius = -b.upper[0], .base_height = b.lower[1], .height = b.upper[1], .inner = .{ 24 * (iu + 1) - 1, 24 * (iu + 1) - 1, 24 * (iu + 1) - 1 }, .outer = .{ 24 * iu, 24 * iu, 24 * iu } };
        }
        const tid: u16 = @intCast(tracks.items.len);
        try tracks.append(arena, samps);
        try meshes.append(arena, .{ .kind = .column, .anchor = .world, .origin = origin, .track = tid, .start = 1, .stop = 316, .radius = 1, .segments = 36, .angles = .{ 0, 0, 2048 }, .inner = .{ 0, 0, 0 }, .outer = .{ 0, 0, 0 }, .blend = .subtractive, .shape_samples = shapes });
    }

    const p_samps = try arena.alloc(assets.CompactSample, len);
    const p_shapes = try arena.alloc(assets.ColumnShape, len);
    @memset(p_samps, .{ .visible = false, .scale = .{ 4096, 4096, 4096 } });
    @memset(p_shapes, .{ .radius = 5, .top_radius = 0, .base_height = -180, .height = -180, .inner = .{ 127, 127, 127 }, .outer = .{ 0, 0, 0 } });
    for ([2]usize{ 97, 188 }) |pstart| {
        var h_v: i32 = -180;
        var rad: i32 = 0;
        var psc: i32 = 4096;
        for (0..91) |age| {
            const root_s = r_scale[pstart + age];
            if (h_v < 0) {
                h_v += 4;
                rad = fx.truncDiv(fx.sqrtQ12((180 * 180 - h_v * h_v) << 12), 4096);
                psc = root_s;
            } else psc += 128;
            const tt: u16 = @intCast((@as(u32, @bitCast(127 * 4096 - 5779 * @as(i32, @intCast(age)))) >> 12) & 255);
            p_samps[pstart + age] = .{ .visible = age < 90, .scale = .{ psc, psc, psc } };
            p_shapes[pstart + age] = .{ .radius = rad + 11, .top_radius = rad + 1, .base_height = h_v, .height = h_v, .inner = .{ tt, tt, tt }, .outer = .{ 0, 0, 0 } };
        }
    }
    const ptr_id: u16 = @intCast(tracks.items.len);
    try tracks.append(arena, p_samps);

    const sub_ss = try arena.alloc(assets.ColumnShape, len);
    @memset(sub_ss, .{ .radius = 800, .top_radius = 0, .base_height = 0, .height = 0, .inner = .{ 80, 80, 80 }, .outer = .{ 32, 32, 32 } });
    try meshes.append(arena, .{ .kind = .column, .anchor = .world, .origin = origin, .track = 2, .start = 97, .stop = 146, .radius = 800, .segments = 10, .segment_gap = 330, .animated_angles = true, .inner = .{ 80, 80, 80 }, .outer = .{ 32, 32, 32 }, .blend = .subtractive, .depth = 1, .shape_samples = sub_ss });
    try meshes.append(arena, .{ .kind = .column, .anchor = .world, .origin = origin, .track = ptr_id, .start = 97, .stop = 316, .radius = 1, .segments = 36, .inner = .{ 127, 127, 127 }, .outer = .{ 0, 0, 0 }, .shape_samples = p_shapes });
    for ([2]struct { st: u16, sp: u16, d: u16 }{ .{ .st = 97, .sp = 225, .d = 378 }, .{ .st = 225, .sp = 436, .d = 5 } }) |fd| {
        try meshes.append(arena, .{ .kind = .fan, .anchor = .world, .origin = origin, .track = 1, .start = fd.st, .stop = fd.sp, .radius = 180, .segments = 36, .angles = .{ 0, 0, 1024 }, .inner = .{ 0, 0, 0 }, .outer = .{ 160, 160, 160 }, .depth = fd.d, .blend = .subtractive });
    }

    const faces = try fx.warpFaces(arena, 36);
    var warps = try arena.alloc(assets.BackgroundWarp, 2);
    for ([2]struct { st: usize, sp: usize, d: i32 }{ .{ .st = 97, .sp = 317, .d = 379 }, .{ .st = 317, .sp = 436, .d = 6 } }, 0..) |wc, wi| {
        const ws = try arena.alloc(?assets.WarpSample, len);
        for (0..len) |u| ws[u] = if (u >= wc.st and u < wc.sp) geoms[u] else null;
        warps[wi] = .{ .samples = ws, .faces = faces, .depth = wc.d };
    }
    const sws = try arena.alloc(assets.ScreenWash, 1);
    sws[0] = .{ .depth = 0, .blend = .additive, .colors = flash };
    const pscales = try arena.alloc(i32, 40);
    @memset(pscales, 4096);
    const objs = try arena.alloc(assets.SceneObject, 1);
    objs[0] = .{ .anchor = .caster, .track = 0 };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 436,
        .duration = duration,
        .initial_draws = 0,
        .tracks = try tracks.toOwnedSlice(arena),
        .objects = objs,
        .meshes = try meshes.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .wash = wash,
        .wash_blend = .additive,
        .screen_washes = sws,
        .background_warps = warps,
        .emitter = .{
            .kind = .inward_points,
            .anchor = .world,
            .origin = origin,
            .start = 97,
            .spawn_stop = 224,
            .stop = 496,
            .count = 40,
            .radius = 180,

            .scale_track = 1,
            .point_initial_scales = pscales,
            .color = .{ 255, 255, 255 },
        },
    };
}

// =========================================================================
// Spell Family 9: Judgment (`spell_28`)
// =========================================================================

pub fn judgmentProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x80116660) return null;
    try fx.checkHash(image, 0x80116660, 0x80116B7C, "aef516f43435a512a4324152ac6a5b78d784b0b31e12bddfe37bd940eb45dc25");
    try fx.checkHash(image, 0x80116B7C, 0x80117870, "4c767eab0b5c58944d6239c5d447928af1fd2ce8d7a72364fe3ba12675f3b779");

    const res = try spell.analyze();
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
        const p0 = try fx.clipPiece(in.section, 0, 0, in.mapping, in.pieces, true);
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
        const p = try fx.clipPiece(in.section, anim, 0, in.mapping, in.pieces, true);
        const ii: i32 = @intCast(i);
        for (0..duration) |u| {
            if (u < 161 or u >= 444) {
                t[u] = .{ .piece = null };
                continue;
            }
            const ui: i32 = @intCast(u);
            const z = if (u < 225) -160 * 4096 + @as(i32, 6400) * @as(i32, @min(@max(ui - 160, 0), 64)) else -60 * 4096 + 50 * fx.effectSine(image.body, 32 * (ui - 224));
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

    const bolt = try fx.clipPiece(in.aux6_section, 9, 0, in.aux6_mapping, in.pieces, true);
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

    const p1 = try fx.clipPiece(in.section, 1, 0, in.mapping, in.pieces, true);
    for (0..4) |i| {
        const t = try arena.alloc(assets.CompactSample, duration);
        const ii: i32 = @intCast(i);
        for (0..duration) |u| {
            if (u >= 225 and u < 444) {
                const ui: i32 = @intCast(u);
                t[u] = .{
                    .piece = p1,
                    .position = .{ 110 * 4096, 0, -80 * 4096 + 50 * fx.effectSine(image.body, 32 * @max(0, ui - 224)) },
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
    const fl_t = try fx.animationTrack(arena, in.section, 2, in.mapping, in.pieces, 0);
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
    const react = try reactions.buildRestartedReaction(arena, image.body, 0x8016F1CC, 303, &j_restarts, .{});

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
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{444}),
        .meshes = try meshes.toOwnedSlice(arena),
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitters = ems,
    };
}
