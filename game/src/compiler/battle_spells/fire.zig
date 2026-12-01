//! Fire spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const fx = @import("scene_tools.zig");

// =========================================================================
// Spell Family 1: Flaming Arrows (`spell_1`)
// =========================================================================

pub fn flamingProgram(spell: *source.SpellSource, in: fx.SpellInput) !assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x800FEE90, .w = 0x28420040 }, .{ .pc = 0x800FEF80, .w = 0x28420060 },
        .{ .pc = 0x800FF0D8, .w = 0x2842004A }, .{ .pc = 0x800FF158, .w = 0x2842003C },
        .{ .pc = 0x800FEFF4, .w = 0x34050020 }, .{ .pc = 0x800FF174, .w = 0x0C0496CA },
    };
    for (checks) |ck| try fx.checkWord(image, ck.pc, ck.w);

    const res = try spell.analyze();
    const tints = try source.sourceTints(spell, 295);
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
    tracks[1] = try fx.animationTrack(arena, in.section, 8, in.mapping, in.pieces, 4096);
    tracks[2] = try fx.animationTrack(arena, in.section, 7, in.mapping, in.pieces, 8192);

    const raw_react = try reactions.reactionTrack(arena, image.body, 0x8016F0D0);
    return .{
        .group = false,
        .impact = 294,
        .duration = 295,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = try objects.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = raw_react.at(225),
        .emitter = .{
            .start = 65,
            .stop = 160,
            .count = 20,
            .radius = 100,

            .color = .{ 127, 0, 0 },
        },
    };
}

// =========================================================================
// Spell Family 2: Firestorm (`spell_2`)
// =========================================================================

pub fn firestormProgram(spell: *source.SpellSource, in: fx.SpellInput) !assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x800FF860, .w = 0x28420040 }, .{ .pc = 0x800FF890, .w = 0x28630020 },
        .{ .pc = 0x800FF954, .w = 0x28630040 }, .{ .pc = 0x800FFA30, .w = 0x28420040 },
        .{ .pc = 0x800FFC60, .w = 0x28420070 }, .{ .pc = 0x800FFD40, .w = 0x28420040 },
        .{ .pc = 0x800FFC3C, .w = 0x0C038E08 }, .{ .pc = 0x800FFCBC, .w = 0x0C0496CA },
    };
    for (checks) |ck| try fx.checkWord(image, ck.pc, ck.w);

    const res = try spell.analyze();
    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    var objects: std.ArrayList(assets.SceneObject) = .empty;
    const tints = try source.sourceTints(spell, 435);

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
                    .piece = try fx.clipPiece(in.section, 12, u - 170, in.mapping, in.pieces, true),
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
                    .piece = try fx.clipPiece(in.section, 12, u - 170, in.mapping, in.pieces, true),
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
    try tracks.append(arena, try fx.animationTrack(arena, in.section, 6, in.mapping, in.pieces, 8192));

    const arrows = try fx.animationTrack(arena, in.section, 8, in.mapping, in.pieces, 4096);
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
    try tracks.append(arena, try fx.animationTrack(arena, in.section, 7, in.mapping, in.pieces, 6144));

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

    const raw_react = try reactions.reactionTrack(arena, image.body, 0x8016F0D0);
    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 369,
        .duration = 434,
        .initial_draws = 0,
        .tracks = try tracks.toOwnedSlice(arena),
        .objects = try objects.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{306}),
        .focus_samples = focus,
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = raw_react.at(337),
    };
}

// =========================================================================
// Spell Family 3: Fire (`spell_29` Final Flame, `spell_3` Dancing, `spell_4` Explosion)
// =========================================================================

pub fn finalFlameProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x80101EB0) return null;
    try fx.checkHash(image, 0x80101EB0, 0x80102280, "5df28b336bc696dec5c3f937f23c0fb2708ceaa67d3907b56b0c6ac6e2c6cfa8");
    try fx.checkHash(image, 0x80102280, 0x80102C7C, "acf9438a33795af80d285d2d827f5ffcec82d519267d04be56d82c6d3d9afd91");
    try fx.checkHash(image, 0x8012496C, 0x80124C4C, "4cace412a47800643ea5aa6e2a3ce30589abec04e1fc3b7f79750b3033bd6850");
    try fx.checkHash(image, 0x80124C58, 0x80124F84, "80af4f4bf927fcdbaef074f9a749ce0dbd437f285c60f7052e4e3f61720ae729");
    try fx.checkHash(image, 0x80124530, 0x8012496C, "6f3ff9862131fdaf313daa6b7ad36438cc085bac36bff94b90f7b19b54c6b73e");
    try fx.checkHash(image, 0x801250B8, 0x801251D4, "5fd3b4d2f07aec3742efbe852d11374009b6e7d5e6eee1afb2c19b5c430dfa4b");

    const res = try spell.analyze();
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const duration: usize = 586;
    const field = [3]i32{ fx.signedWord(image.body, 0x8016B814), fx.signedWord(image.body, 0x8016B818), 0 };
    const flight = [3]i32{ field[0] + 150, field[1], -300 };
    const tints = try source.sourceTints(spell, duration);

    const caster = try arena.alloc(assets.CompactSample, duration);
    const meteor = try arena.alloc(assets.CompactSample, duration);
    const before = try arena.alloc(assets.CompactSample, duration);
    const after = try arena.alloc(assets.CompactSample, duration);
    const head = try arena.alloc(assets.CompactSample, duration);
    const model = try arena.alloc(assets.CompactSample, duration);
    const dome_samp = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const p12 = try fx.clipPiece(in.section, 12, 0, in.mapping, in.pieces, true);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        caster[u] = .{ .piece = if (u > 0 and u < 98) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -60 * 4096 }, .tint = tints[u] };
        meteor[u] = .{ .piece = try fx.clipPiece(in.section, 10, u, in.mapping, in.pieces, true) };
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
    const burst = try fx.animationTrack(arena, in.section, 6, in.mapping, in.pieces, 0);
    const flame = try fx.animationTrack(arena, in.section, 13, in.mapping, in.pieces, 0);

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
        const rad = -fx.truncDiv(200 * fx.effectSine(image.body, angle), 4096);
        const ht = -fx.truncDiv(200 * fx.effectSine(image.body, angle + 1024), 4096);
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

    const raw_cams = try fx.sourceCameras(arena, image.body, res.facts, &.{ 129, 393, 393 });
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
    const react = try reactions.buildRestartedReaction(arena, image.body, 0x8016F0D0, 229, &starts, .{ .active_samples = true });

    const ems = try arena.alloc(assets.Emitter, 4);
    ems[0] = .{
        .kind = .ballistic_sprites,
        .start = 65,
        .stop = 585,
        .count = 20,
        .spawn_at = try sp10.toOwnedSlice(arena),
        .radius = 30,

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

pub fn dancingProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const res = try spell.analyze();
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var cnt0: usize = 0;
    var cnt8: usize = 0;
    for (decoded.objects) |r| {
        if (r.animation == 0) cnt0 += 1 else if (r.animation == 8) cnt8 += 1;
    }
    if (cnt0 != 1 or cnt8 != 40 or res.facts.phases.len != 6) return null;
    try fx.checkHash(image, 0x80100168, 0x801004F8, "426b185e9d19998c71e8bfad9f6b2ad9d9dda19ac566f409d619db13545cacb1");
    try fx.checkHash(image, 0x801004F8, 0x80100FE4, "01901fc73b1252fea97094e78ebbc4d09bccf5c1cf226def54e977ff4014ea16");

    var end_u: usize = 0;
    for (res.facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const arrow_life = fx.animTotalTicks(in.section, 8);
    const particle_life = fx.animTotalTicks(in.section, 13);
    const burst_life = fx.animTotalTicks(in.section, 6);
    const burst_stop = 193 + ((45 + burst_life - 1) / burst_life) * burst_life - 1;

    const plan = try spell.scalarPlan();
    const scl_map = try source.sampleScalarChannels(arena, plan, null, &.{176});
    const scales = scl_map.get(176).?;
    const tints = try source.sourceTints(spell, duration);
    const origin = [3]i32{ fx.signedWord(image.body, 0x8016B814), fx.signedWord(image.body, 0x8016B818), 0 };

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
                .piece = if (u >= 97 and u < 160) try fx.clipPiece(in.section, 10, u - 96, in.mapping, in.pieces, true) else null,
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
                .piece = if (u >= 161 and u < 193) try fx.clipPiece(in.section, 12, u - 160, in.mapping, in.pieces, true) else null,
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
                .piece = if (u >= 193 and u < burst_stop) try fx.clipPiece(in.section, 6, u - 192, in.mapping, in.pieces, true) else null,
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
                    .piece = if (u >= start and (u + 1 - last) < arrow_life) try fx.clipPiece(in.section, 8, u + 1 - last, in.mapping, in.pieces, false) else null,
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
                .piece = if (u >= 193 and u < end_u) try fx.clipPiece(in.section, 3, u - 192, in.mapping, in.pieces, true) else null,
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
    try tracks.append(arena, try fx.animationTrack(arena, in.section, 13, in.mapping, in.pieces, 4096));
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
    const react = try reactions.buildRestartedReaction(arena, image.body, 0x8016F0D0, 238, &starts, .{ .active_samples = true });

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
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{338}),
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

            .scale_track = transform_id,
            .delay_modulus = 16,
            .delay_stride = 2,
            .life_max = @intCast(particle_life),
            .color = .{ 127, 127, 127 },
        },
    };
}

pub fn explosionProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x80101158) return null;
    try fx.checkHash(image, 0x80101158, 0x8010149C, "9fdc89f401cc970a8031648da8ed32c35c7e2e8d80bc7132dd62f7f8542cdfec");
    try fx.checkHash(image, 0x8010149C, 0x80101D70, "eb22df0d42b7831d407f37ebf24ec43412fc1588a81579429dbbcdc14d143b3e");
    try fx.checkHash(image, 0x8012496C, 0x80124C4C, "4cace412a47800643ea5aa6e2a3ce30589abec04e1fc3b7f79750b3033bd6850");
    try fx.checkHash(image, 0x80124530, 0x8012496C, "6f3ff9862131fdaf313daa6b7ad36438cc085bac36bff94b90f7b19b54c6b73e");
    try fx.checkHash(image, 0x801250B8, 0x801251D4, "5fd3b4d2f07aec3742efbe852d11374009b6e7d5e6eee1afb2c19b5c430dfa4b");

    const res = try spell.analyze();
    const duration: usize = 449;
    const origin = [3]i32{ fx.signedWord(image.body, 0x8016B814), fx.signedWord(image.body, 0x8016B818), 0 };
    const tints = try source.sourceTints(spell, duration);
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
    const tr2 = try fx.animationTrack(arena, in.section, 13, in.mapping, in.pieces, 4096);
    const tr3 = try fx.animationTrack(arena, in.section, 7, in.mapping, in.pieces, 4096);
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
        const rad = -fx.truncDiv(150 * fx.effectSine(image.body, angle), 4096);
        const ht = -fx.truncDiv(150 * fx.effectSine(image.body, angle + 1024), 4096);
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
    const react = try reactions.buildRestartedReaction(arena, image.body, 0x8016F0D0, 257, &restarts, .{ .active_samples = true });

    const ems = try arena.alloc(assets.Emitter, 3);
    ems[0] = .{
        .kind = .cycling_sprites,
        .start = 225,
        .spawn_stop = 320,
        .stop = 448,
        .count = 15,
        .particle_start = 0,
        .radius = 80,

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
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{129}),
        .wash = wash,
        .wash_blend = .additive,
        .reaction = react,
        .emitters = ems,
    };
}
