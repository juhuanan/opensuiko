//! Earth spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const fx = @import("scene_tools.zig");

// =========================================================================
// Scheduled Columns (`spell_33`) & Rising Column (`spell_21`)
// =========================================================================

pub fn scheduledColumnsProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const init_a = try spell.initializerAnalysis(.full);
    const icalls = try init_a.collectEvents(arena, .call);
    var anims: [4]i32 = undefined;
    var ng: usize = 0;
    var has_fan = false;
    var has_col = false;
    for (icalls) |cl| {
        if (cl.event.call.target == 0x801233B4) {
            if (ng < 4) anims[ng] = cl.event.call.args[1].int_lit;
            ng += 1;
        } else if (cl.event.call.target == 0x8011D548) has_fan = true else if (cl.event.call.target == 0x801208A0) has_col = true;
    }
    if (ng != 2 or anims[0] != 0 or anims[1] != 4 or !has_fan or !has_col) return null;

    const res = try spell.analyze();
    const phases = res.facts.phases;
    var end_u: usize = 0;
    for (phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const start_u: usize = @intCast(phases[3].start.? + 1);
    const p4s: usize = @intCast(phases[4].start.?);
    const impact: u16 = @intCast(p4s + 1);

    const tints = try source.sourceTints(spell, duration);
    const scale_tr = try source.sourceScales(spell, duration, null);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const shared = try arena.alloc(assets.CompactSample, duration);
    const fan = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const clocks = try arena.alloc(i32, duration);
    var col_trs: [5][]assets.CompactSample = undefined;
    for (0..5) |i| col_trs[i] = try arena.alloc(assets.CompactSample, duration);

    var enabled = [5]bool{ false, false, false, false, false };
    var delays = [5]i32{ 0, 16, 32, 48, 64 };
    var c_scales = [5][3]i32{ .{ 1, 1, 1 }, .{ 1, 1, 1 }, .{ 1, 1, 1 }, .{ 1, 1, 1 }, .{ 1, 1, 1 } };
    const p0s: usize = @intCast(phases[0].start.?);
    const p0u: usize = @intCast(phases[0].updates.?);
    const p2s: usize = @intCast(phases[2].start.?);
    const p3s: usize = @intCast(phases[3].start.?);

    for (0..duration) |u| {
        const n0: i32 = @intCast(@min(if (u > p0s) u - p0s else 0, p0u));
        const n4: i32 = @intCast(@min(if (u > p4s) u - p4s else 0, @as(usize, @intCast(phases[4].updates.?))));
        const sz = scale_tr[u][0];
        if (u >= start_u and u <= p4s) {
            const clk: i32 = @intCast(u - start_u);
            for (0..5) |i| if (delays[i] == clk) {
                delays[i] = 0;
                enabled[i] = true;
                c_scales[i] = .{ 1, 1, 1 };
            };
            for (0..5) |i| if (delays[i] == 0 and !enabled[i]) {
                enabled[i] = true;
                c_scales[i] = .{ 1, 1, 1 };
            };
        }
        for (0..5) |i| {
            if (enabled[i] and u < end_u) {
                c_scales[i][0] = @min(c_scales[i][0] + 128, sz);
                c_scales[i][1] = @min(c_scales[i][1] + 128, sz);
                if (c_scales[i][0] == sz) {
                    c_scales[i][2] += 64;
                    if (c_scales[i][2] > 4096) enabled[i] = false;
                }
            }
            col_trs[i][u] = .{ .scale = c_scales[i], .visible = enabled[i] and u < end_u };
        }
        caster[u] = .{ .piece = if (u > 0 and u < p2s) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -70 * 4096 }, .size = 1 + 64 * n0, .node_angles = .{ 0, 0, 1 + 64 * n0 }, .tint = tints[u] };
        shared[u] = .{ .piece = @intCast(in.mapping[2]), .scale = scale_tr[u] };
        fan[u] = .{ .scale = .{ sz, sz, sz } };
        const wv: u16 = if (u < end_u) @intCast(n0 - n4) else 0;
        wash[u] = .{ wv, wv, wv };
        clocks[u] = if (u >= start_u and u < p4s) @intCast(u - p3s) else if (u >= p4s) @intCast(u - p4s) else 0;
    }

    const origin = [3]i32{ fx.signedWord(image.body, 0x8016B80C), fx.signedWord(image.body, 0x8016B810), 0 };
    const h300 = try arena.alloc(i32, duration);
    @memset(h300, -300);
    var meshes = try arena.alloc(assets.SceneMesh, 6);
    meshes[0] = .{ .kind = .fan, .anchor = .world, .origin = origin, .track = 2, .start = @intCast(p2s + 1), .stop = @intCast(end_u), .radius = 120, .segments = 32, .inner = .{ 0, 0, 0 }, .outer = .{ 127, 127, 127 }, .depth = 379 };
    for (0..5) |i| {
        meshes[1 + i] = .{ .kind = .column, .anchor = .world, .origin = origin, .track = @intCast(3 + i), .start = @intCast(start_u), .stop = @intCast(end_u), .radius = 120, .top_radius = 150, .segments = 32, .inner = .{ 64, 64, 0 }, .outer = .{ 144, 144, 0 }, .heights = h300, .base_heights = h300 };
    }

    const decoded = try source.constructors(arena, image, res.facts, .{});
    var cnt: usize = 0;
    for (decoded.objects) |o| if (o.animation == 4) {
        cnt += 1;
    };
    const radius: u16 = @intCast((try image.word(0x801127D4)) & 0xFFFF);

    const tracks = try arena.alloc([]const assets.CompactSample, 8);
    tracks[0] = caster;
    tracks[1] = shared;
    tracks[2] = fan;
    for (0..5) |i| tracks[3 + i] = col_trs[i];

    var objects = try arena.alloc(assets.SceneObject, 1 + cnt);
    objects[0] = .{ .anchor = .caster, .track = 0 };
    for (0..cnt) |i| objects[1 + i] = .{ .anchor = .world, .origin = origin, .track = 1, .particle_index = @intCast(i) };

    var restarts: std.ArrayList(usize) = .empty;
    var r = start_u;
    while (r < p4s) : (r += 32) try restarts.append(arena, r);

    const vz_w = (try image.word(0x80112194)) & 0xFFFF;
    return .{
        .group = true,
        .impact = impact,
        .duration = @intCast(duration),
        .initial_draws = @intCast(cnt),
        .center_after_reaction = false,
        .tracks = tracks,
        .objects = objects,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = meshes,
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = try reactions.supportRestarts(arena, image.body, @intCast(start_u), duration, restarts.items),
        .emitter = .{
            .kind = .scheduled_sprites,
            .start = @intCast(start_u),
            .spawn_stop = @intCast(p4s + 32),
            .stop = @intCast(end_u),
            .scale_track = 1,
            .count = @intCast(cnt),
            .radius = radius,
            .repeat_radius = @intCast((try image.word(0x80112820)) & 0xFFFF),
            .delay_modulus = @intCast((try image.word(0x801120B0)) & 0xFFFF),
            .spawn_clock = clocks,
            .velocity_z = @bitCast(@as(u32, 0xFFFF0000) | vz_w),
            .life_max = 1,
            .min_z = source.sx16(try image.word(0x8011286C)),

            .color = .{ 127, 127, 127 },
        },
    };
}

pub fn risingColumnProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const init_a = try spell.initializerAnalysis(.full);
    const icalls = try init_a.collectEvents(arena, .call);
    var anims: [4]i32 = undefined;
    var ng: usize = 0;
    var has_col = false;
    for (icalls) |cl| {
        if (cl.event.call.target == 0x801233B4) {
            if (ng < 4) anims[ng] = cl.event.call.args[1].int_lit;
            ng += 1;
        } else if (cl.event.call.target == 0x801208A0) has_col = true;
    }
    if (ng != 3 or anims[0] != 0 or anims[1] != 3 or anims[2] != 6 or !has_col) return null;

    const res = try spell.analyze();
    const phases = res.facts.phases;
    var end_u: usize = 0;
    for (phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const p3s: usize = @intCast(phases[3].start.?);
    const impact: u16 = @intCast(p3s + 1);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var cnt: usize = 0;
    for (decoded.objects) |o| if (o.animation == 3) {
        cnt += 1;
    };
    const radius: u16 = @intCast((try image.word(0x80110AA4)) & 0xFFFF);

    const tints = try source.sourceTints(spell, duration);
    const scales = try source.sourceScales(spell, duration, null);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const shared = try arena.alloc(assets.CompactSample, duration);
    const glyph = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const heights = try arena.alloc(i32, duration);
    const p0s: usize = @intCast(phases[0].start.?);
    const p0u: usize = @intCast(phases[0].updates.?);
    const p2s: usize = @intCast(phases[2].start.?);
    const p3u: usize = @intCast(phases[3].updates.?);
    const p4s: usize = @intCast(phases[4].start.?);
    const p4u: usize = @intCast(phases[4].updates.?);

    for (0..duration) |u| {
        const n0: i32 = @intCast(@min(if (u > p0s) u - p0s else 0, p0u));
        const n3: i32 = @intCast(@min(if (u > p3s) u - p3s else 0, p3u));
        const n4: i32 = @intCast(@min(if (u > p4s) u - p4s else 0, p4u));
        caster[u] = .{ .piece = if (u > 0 and u < p2s) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -70 * 4096 }, .size = 1 + 64 * n0, .node_angles = .{ 0, 0, 1 + 64 * n0 }, .tint = tints[u] };
        shared[u] = .{ .piece = @intCast(in.mapping[8]), .scale = scales[u] };
        glyph[u] = .{ .piece = if (u > 0 and u < end_u) try fx.clipPiece(in.section, 6, u, in.mapping, in.pieces, true) else null, .position = .{ 0, 0, -60 * 4096 }, .size = scales[u][0] };
        heights[u] = -5 - 2 * n3;
        const wv: u16 = if (u < end_u) @intCast(n0 - n4) else 0;
        wash[u] = .{ wv, wv, wv };
    }

    var restarts: std.ArrayList(usize) = .empty;
    try restarts.append(arena, impact);
    var step_r: usize = 34;
    while (step_r < p3u) : (step_r += 34) try restarts.append(arena, p3s + step_r);

    const tracks = try arena.alloc([]const assets.CompactSample, 3);
    tracks[0] = caster;
    tracks[1] = shared;
    tracks[2] = glyph;

    var objects = try arena.alloc(assets.SceneObject, 2 + cnt);
    objects[0] = .{ .anchor = .caster, .track = 0 };
    objects[1] = .{ .anchor = .target, .track = 2 };
    for (0..cnt) |i| objects[2 + i] = .{ .anchor = .target, .track = 1, .particle_index = @intCast(i) };

    const meshes = try arena.alloc(assets.SceneMesh, 1);
    meshes[0] = .{ .kind = .column, .anchor = .target, .track = 1, .start = 1, .stop = @intCast(end_u), .radius = radius, .segments = 32, .inner = .{ 0, 0, 0 }, .outer = .{ 80, 80, 80 }, .heights = heights };

    return .{
        .group = false,
        .impact = impact,
        .duration = @intCast(duration),
        .initial_draws = 0,
        .center_after_reaction = false,
        .tracks = tracks,
        .objects = objects,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = meshes,
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = try reactions.supportRestarts(arena, image.body, impact, duration, restarts.items),
        .emitter = .{
            .kind = .rising_sprites,
            .start = impact,
            .spawn_stop = @intCast(p4s),
            .stop = @intCast(end_u),
            .scale_track = 1,
            .count = @intCast(cnt),
            .radius = radius,
            .velocity_z = source.sx16(try image.word(0x80110A78)),
            .life_max = @intCast((try image.word(0x80110AB8)) & 0xFFFF),
            .min_z = source.sx16(try image.word(0x80110B2C)),

            .color = .{ 127, 127, 127 },
        },
    };
}

// =========================================================================
// Spell Family 7: Earthquake (`spell_24`)
// =========================================================================

pub fn earthquakeProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x801116F8) return null;
    try fx.checkHash(image, 0x801116F8, 0x80111994, "15267d04d9d826baca0955e7a39c93a168735a2e3850cc521f4d517a44aa8ac0");
    try fx.checkHash(image, 0x80111994, 0x80111FAC, "99865993b67a77c03685a59f3a580c8cad7c6f4f186383c9a2f40a99b5939ba9");

    const res = try spell.analyze();
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const duration: usize = 321;
    const origin = [3]i32{ fx.signedWord(image.body, 0x8016B80C), fx.signedWord(image.body, 0x8016B810), 0 };
    const tints = try source.sourceTints(spell, duration);
    const caster = try arena.alloc(assets.CompactSample, duration);
    const rock = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const r_piece = try fx.clipPiece(in.section, 1, 0, in.mapping, in.pieces, true);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const m: i32 = @min(ui, 64);
        caster[u] = .{ .piece = if (u > 0 and u < 97) @as(u16, @intCast(in.mapping[0])) else null, .position = .{ 0, 0, -70 * 4096 }, .size = 1 + 64 * m, .node_angles = .{ 0, 0, 1 + 64 * m }, .tint = tints[u] };
        rock[u] = .{ .piece = r_piece, .size = 0, .node_angles = .{ 0, 0, 0 } };
        const w: u16 = @intCast(m - @as(i32, @min(@max(ui - 256, 0), 64)));
        wash[u] = .{ w, w, w };
    }
    const burst = try fx.animationTrack(arena, in.section, 2, in.mapping, in.pieces, 0);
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
    const react = (try reactions.fogTrack(arena, image.body)).at(159);

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 257,
        .duration = 321,
        .initial_draws = 100,
        .tracks = tracks,
        .objects = try bindings.toOwnedSlice(arena),
        .meshes = &.{},
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitter = .{
            .kind = .bouncing_sprites,
            .start = 129,
            .stop = 320,
            .count = 20,
            .radius = 100,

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

pub fn voiceProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x80112AB4) return null;
    try fx.checkHash(image, 0x80112AB4, 0x80112CA8, "5f2e9856610a5c881d4477338941c38c8c40f3bbb2b7c978e4d658bf1cda088a");
    try fx.checkHash(image, 0x80112CA8, 0x801136F4, "5873c26389fcf351566ae84507b472a99da9c4be728bbe11065519585fa089e3");

    const res = try spell.analyze();
    const cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{});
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
                40 + fx.truncDiv(20 * fx.effectSine(image.body, cnt * 64), 4096),
                80 + fx.truncDiv(20 * fx.effectSine(image.body, (cnt + 32) * 64), 4096),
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
            const rg = try fx.ringVertices(arena, image.body, 24, radii, wsc, origin, .{ 0, 0, 0 }, 0);
            warp_samps[u] = try fx.flattenRingWarp(arena, rg, 24);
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
    warps[0] = .{ .depth = 380, .samples = warp_samps, .faces = try fx.warpFaces(arena, 24) };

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
