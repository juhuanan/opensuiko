//! Water spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const fx = @import("scene_tools.zig");

// =========================================================================
// Healing Orbits + Drops/Water/Rain (`spell_9`, `spell_11`, `spell_12`)
// =========================================================================

pub fn healingOrbitsProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const init_a = try spell.initializerAnalysis(.full);
    const icalls = try init_a.collectEvents(arena, .call);
    var gfx_pcs: [4]struct { pc: u32, anim: i32 } = undefined;
    var ng: usize = 0;
    var fan_site: ?u32 = null;
    var fan_args: [4]source.Value = undefined;
    var n_fan: usize = 0;
    var col_site: ?u32 = null;
    var n_col: usize = 0;
    var shape_args: [4]source.Value = undefined;
    var n_shape: usize = 0;
    var wash_site: ?u32 = null;
    var wash_mode: i32 = 0;

    for (icalls) |cl| {
        const tgt = cl.event.call.target;
        if (tgt == 0x801233B4) {
            if (ng < 4) gfx_pcs[ng] = .{ .pc = cl.pc, .anim = cl.event.call.args[1].int_lit };
            ng += 1;
        } else if (tgt == 0x8011D548) {
            fan_site = cl.pc;
            fan_args = cl.event.call.args;
            n_fan += 1;
        } else if (tgt == 0x801208A0) {
            col_site = cl.pc;
            n_col += 1;
        } else if (tgt == 0x80120888) {
            shape_args = cl.event.call.args;
            n_shape += 1;
        } else if (tgt == 0x8011CF4C and (cl.event.call.args[0].int_lit == 1 or cl.event.call.args[0].int_lit == 2)) {
            wash_site = cl.pc;
            wash_mode = cl.event.call.args[0].int_lit;
        }
    }
    const is_std = ng == 2 and gfx_pcs[0].anim == 0 and gfx_pcs[1].anim == 3;
    const rainfall = ng == 3 and gfx_pcs[0].anim == 0 and gfx_pcs[1].anim == 8 and gfx_pcs[2].anim == 3;
    if (n_fan != 1 or n_col != 1 or (!is_std and !rainfall)) return null;

    const res = try spell.analyze();
    const facts = res.facts;
    const analysis = res.analysis;
    const root = source.Value{ .global_addr = facts.state_global };
    const ctor = gfx_pcs[ng - 1].pc;
    const d1 = try source.constructors(arena, image, facts, .{ .party_count = 1 });
    const d2 = try source.constructors(arena, image, facts, .{ .party_count = 2 });
    var c1: usize = 0;
    for (d1.objects) |o| if (o.site == ctor) {
        c1 += 1;
    };
    var c2: usize = 0;
    for (d2.objects) |o| if (o.site == ctor) {
        c2 += 1;
    };
    const per_party = c2 == 2 * c1;
    const count = c1 * if (per_party) @as(usize, 6) else 1;

    const orb_p = try source.orbitRandomParameters(image, init_a, ctor);
    var scale_offs: [3]?i32 = .{ null, null, null };
    for (try analysis.collectEvents(arena, .call)) |cl| {
        if (cl.event.call.target == 0x801207B4) {
            if (source.field(cl.event.call.args[0], root)) |f0| {
                if (source.field(cl.event.call.args[1], root)) |f1| {
                    if (source.field(cl.event.call.args[2], root)) |f2| {
                        scale_offs = .{ f0, f1, f2 };
                        break;
                    }
                }
            }
        }
    }

    const ist = try init_a.collectEvents(arena, .store);
    var owners: std.ArrayList(source.Value) = .empty;
    try owners.append(arena, root);
    for (ist) |st| if (source.Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);

    const wash_handle = source.Value{ .call = .{ .target = 0x8011CF4C, .pc = wash_site.? } };
    var wash_off: i32 = 0;
    var col_owner_off: i32 = 0;
    const col_handle = source.Value{ .call = .{ .target = 0x801208A0, .pc = col_site.? } };
    for (ist) |st| {
        if (source.Value.eql(st.event.store.value, wash_handle)) {
            for (owners.items) |own| if (source.field(st.event.store.dest, own)) |o| {
                wash_off = o;
            };
        }
        if (source.Value.eql(st.event.store.value, col_handle)) {
            for (owners.items) |own| if (source.field(st.event.store.dest, own)) |o| {
                col_owner_off = o;
            };
        }
    }

    const wash_node = try source.member(arena, root, wash_off);
    const caster_sz = try source.member(arena, try source.member(arena, try source.member(arena, root, 0), 24), 20);
    const height_v = try source.member(arena, try source.member(arena, root, col_owner_off), 44);
    var wch: [3]source.Value = undefined;
    for ([3]i32{ 72, 76, 80 }, 0..) |wo, wi| wch[wi] = try source.member(arena, wash_node, wo);

    var pdeltas = try arena.alloc(struct { csz: i32, h: i32, w: [3]i32 }, facts.phases.len);
    var impact_phase: usize = 0;
    for (facts.phases, res.scopes, 0..) |ph, scope, pi| {
        const scoped = try scope.forward(arena);
        pdeltas[pi] = .{
            .csz = try source.fieldIncrement(arena, scoped, caster_sz, &.{}),
            .h = try source.fieldIncrement(arena, scoped, height_v, &.{}),
            .w = .{
                try source.fieldIncrement(arena, scoped, wch[0], &wch),
                try source.fieldIncrement(arena, scoped, wch[1], &wch),
                try source.fieldIncrement(arena, scoped, wch[2], &wch),
            },
        };
        for (try scoped.collectEvents(arena, .call)) |cl| {
            if (cl.event.call.target == 0x800E1654) impact_phase = ph.index;
        }
    }

    var rotation: i32 = 0;
    var rot_visible = false;
    var pc = analysis.start;
    while (pc < analysis.end) : (pc += 4) {
        const w = try image.word(pc);
        if ((w >> 26) != 41 or (w & 0xFFFF) != 68) continue;
        const rt = (w >> 16) & 31;
        const base_r = (w >> 21) & 31;
        var prior_pc = pc - 4;
        const limit_pc = if (pc > analysis.start + 28) pc - 28 else analysis.start;
        while (prior_pc >= limit_pc) : (prior_pc -= 4) {
            const pr = try image.word(prior_pc);
            if ((pr >> 26) == 9 and ((pr >> 16) & 31) == rt and ((pr >> 21) & 31) == rt) {
                var at = if (pc > analysis.start + 128) pc - 128 else analysis.start;
                while (at < pc - 8) : (at += 4) {
                    const ld = try image.word(at);
                    const br = try image.word(at + 8);
                    if ((ld >> 26) == 35 and ((ld >> 21) & 31) == base_r and (ld & 0xFFFF) == 28 and (br >> 26) == 4 and ((br >> 21) & 31) == ((ld >> 16) & 31) and ((br >> 16) & 31) == 0) {
                        if (@as(i64, at) + 12 + @as(i64, source.sx16(br) << 2) > @as(i64, pc)) rot_visible = true;
                    }
                }
                rotation = source.sx16(pr);
                break;
            }
            if (prior_pc == limit_pc) break;
        }
    }

    var local_x: i32 = 0;
    const ctor_handle = source.Value{ .call = .{ .target = 0x801233B4, .pc = ctor } };
    const lx_dest = try source.member(arena, ctor_handle, 0);
    for (ist) |st| if (source.Value.eql(st.event.store.dest, lx_dest) and st.event.store.value == .int_lit) {
        local_x = st.event.store.value.int_lit;
    };

    var end_u: usize = 0;
    for (facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const vis_phase: usize = if (rainfall) 3 else 2;
    const visible: usize = @intCast(facts.phases[vis_phase].start.?);
    const impact: u16 = @intCast(facts.phases[impact_phase].start.? + facts.phases[impact_phase].updates.?);

    const tints = try source.sourceTints(spell, duration);
    const scales = try source.sourceScales(spell, duration, scale_offs);
    var size: i32 = try source.stackConstant(arena, init_a, gfx_pcs[0].pc, 20);
    var height: i32 = shape_args[3].int_lit;
    var screen = [3]i32{ 0, 0, 0 };

    const caster = try arena.alloc(assets.CompactSample, duration);
    const target = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const heights = try arena.alloc(i32, duration);
    const c_off_limit: usize = @intCast(facts.phases[2].start.?);

    for (0..duration) |u| {
        if (u > 0) {
            const ui: i32 = @intCast(u);
            var pidx: usize = 0;
            for (facts.phases) |p| if (ui > p.start.? and ui <= p.start.? + p.updates.?) {
                pidx = p.index;
                break;
            };
            const d = pdeltas[pidx];
            size += d.csz;
            height += d.h;
            for (0..3) |k| screen[k] += d.w[k];
        }
        caster[u] = .{
            .piece = if (u > 0 and u < c_off_limit) @as(u16, @intCast(in.mapping[0])) else null,
            .position = .{ 0, 0, -70 * 4096 },
            .size = size,
            .tint = tints[u],
        };
        const age: usize = if (u > visible) u - visible else 0;
        const rot_u: i32 = @intCast(if (rot_visible) age else u);
        target[u] = .{
            .piece = if (u > visible and u < end_u) try fx.clipPiece(in.section, 3, age, in.mapping, in.pieces, true) else null,
            .scale = scales[u],
            .angles = .{ 0, 0, rotation * rot_u },
            .size = 0,
            .tint = tints[u],
        };
        wash[u] = if (u < end_u) .{
            @intCast(@max(0, screen[0] >> 12)),
            @intCast(@max(0, screen[1] >> 12)),
            @intCast(@max(0, screen[2] >> 12)),
        } else .{ 0, 0, 0 };
        heights[u] = height;
    }

    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    try tracks.append(arena, caster);
    try tracks.append(arena, target);
    var objects: std.ArrayList(assets.SceneObject) = .empty;
    try objects.append(arena, .{ .anchor = .caster, .track = 0 });
    for (0..count) |i| {
        try objects.append(arena, .{
            .anchor = if (per_party) .party_member else .target,
            .member_index = if (per_party) @intCast(i / c1) else null,
            .track = 1,
            .position = .{ local_x, 0, 0 },
            .random_z = .{ .draw = @intCast(3 * i + 1), .modulus = @intCast(orb_p.height_range), .multiplier = -4096 },
            .random_angle = .{ .draw = @intCast(3 * i + 2), .modulus = @intCast(orb_p.angle_mod), .bias = orb_p.angle_bias },
            .random_size = .{ .draw = @intCast(3 * i), .modulus = @intCast(orb_p.size_mod), .bias = orb_p.size_bias },
        });
    }

    const radius = fan_args[2].int_lit;
    const top_radius = shape_args[1].int_lit;
    const anchor: assets.Anchor = if (per_party) .world else .target;
    const origin: ?[3]i32 = if (per_party) .{ fx.signedWord(image.body, 0x8016B80C), fx.signedWord(image.body, 0x8016B810), 0 } else null;
    const f_in = [3]u16{
        @intCast(try source.stackConstant(arena, init_a, fan_site.?, 32)),
        @intCast(try source.stackConstant(arena, init_a, fan_site.?, 36)),
        @intCast(try source.stackConstant(arena, init_a, fan_site.?, 40)),
    };
    const f_out = [3]u16{
        @intCast(try source.stackConstant(arena, init_a, fan_site.?, 44)),
        @intCast(try source.stackConstant(arena, init_a, fan_site.?, 48)),
        @intCast(try source.stackConstant(arena, init_a, fan_site.?, 52)),
    };
    const c_in = [3]u16{
        @intCast(try source.stackConstant(arena, init_a, col_site.?, 28)),
        @intCast(try source.stackConstant(arena, init_a, col_site.?, 32)),
        @intCast(try source.stackConstant(arena, init_a, col_site.?, 36)),
    };
    const c_out = [3]u16{
        @intCast(try source.stackConstant(arena, init_a, col_site.?, 40)),
        @intCast(try source.stackConstant(arena, init_a, col_site.?, 44)),
        @intCast(try source.stackConstant(arena, init_a, col_site.?, 48)),
    };

    var meshes = try arena.alloc(assets.SceneMesh, 2);
    const m_start: u16 = if (rainfall) @intCast(facts.phases[vis_phase].start.? + 1) else 1;
    const m_stop: u16 = if (rainfall) @intCast(facts.phases[4].start.? + facts.phases[4].updates.?) else @intCast(end_u);
    meshes[0] = .{
        .kind = .fan,
        .anchor = anchor,
        .origin = origin,
        .track = 1,
        .start = m_start,
        .stop = m_stop,
        .radius = radius,
        .segments = @intCast(fan_args[0].int_lit),
        .inner = f_in,
        .outer = f_out,
        .depth = @intCast(fan_args[3].int_lit),
    };
    meshes[1] = .{
        .kind = .column,
        .anchor = anchor,
        .origin = origin,
        .track = 1,
        .start = m_start,
        .stop = m_stop,
        .radius = radius,
        .top_radius = if (top_radius != radius) top_radius else null,
        .segments = @intCast(fan_args[0].int_lit),
        .inner = c_in,
        .outer = c_out,
        .heights = heights,
    };

    var emitter_opt: ?assets.Emitter = null;
    if (rainfall) {
        const rain_checks = [_]struct { pc: u32, w: u32 }{
            .{ .pc = 0x80107C60, .w = 0x1840000D }, .{ .pc = 0x80107C70, .w = 0xAC62001C },
            .{ .pc = 0x80107C94, .w = 0xAD000060 }, .{ .pc = 0x80107CD0, .w = 0x0C049093 },
            .{ .pc = 0x80107D04, .w = 0x0C048E38 }, .{ .pc = 0x801238FC, .w = 0x10400018 },
            .{ .pc = 0x80123910, .w = 0x14400004 }, .{ .pc = 0x80123940, .w = 0x10400006 },
            .{ .pc = 0x8012395C, .w = 0xAE20001C },
        };
        for (rain_checks) |ck| try fx.checkWord(image, ck.pc, ck.w);
        var line_pc: u32 = 0;
        var line_col: [3]u16 = .{ 127, 127, 127 };
        for (icalls) |cl| if (cl.event.call.target == 0x80123A5C) {
            line_pc = cl.pc;
            line_col = .{ @intCast(cl.event.call.args[0].int_lit), @intCast(cl.event.call.args[1].int_lit), @intCast(cl.event.call.args[2].int_lit) };
            break;
        };
        var f_radius: usize = 0;
        for (try analysis.collectEvents(arena, .call)) |cl| {
            if (cl.event.call.target == 0x80123E2C) f_radius = @intCast(cl.event.call.args[1].int_lit);
        }
        var rain_cnt: usize = 0;
        for (try init_a.collectEvents(arena, .branch)) |br| {
            if (br.event.branch.taken <= line_pc and line_pc <= br.pc) {
                rain_cnt = (try source.countedLoop(arena, try spell.initializerAnalysis(.cut_backedges), br.event.branch.taken, br.event.branch.not_taken, br.event.branch.op, 6)).count;
                break;
            }
        }
        const spl_tr = try fx.animationTrack(arena, in.section, 8, in.mapping, in.pieces, 4096);
        const na0 = source.sx16(try image.word(0x801073D0));
        const na2 = 1 + source.sx16(try image.word(0x801073E8));
        for (spl_tr) |*row| row.node_angles = .{ na0, 0, na2 };
        const tid: u16 = @intCast(tracks.items.len);
        try tracks.append(arena, spl_tr);
        const f_orig = [3]i32{ fx.signedWord(image.body, 0x8016B80C), fx.signedWord(image.body, 0x8016B810), 0 };
        for (0..rain_cnt) |i| try objects.append(arena, .{ .anchor = .world, .origin = f_orig, .track = tid, .particle_index = @intCast(i) });

        const mw1 = try image.word(0x80123EEC);
        const mw2 = try image.word(0x80123EF0);
        const min_z = @as(i32, @bitCast(((mw1 & 0xFFFF) << 16) | (mw2 & 0xFFFF))) >> 12;
        emitter_opt = .{
            .kind = .falling_lines,
            .start = @intCast(facts.phases[2].start.? + 1),
            .spawn_stop = @intCast(facts.phases[4].start.? + facts.phases[4].updates.? - 1),
            .stop = @intCast(end_u),
            .count = @intCast(rain_cnt),
            .radius = @intCast(f_radius),

            .color = line_col,
            .origin = f_orig,
            .min_z = min_z,
            .trail_min = @intCast((try image.word(0x80123F90)) & 0xFFFF),
            .trail_range = @intCast((try image.word(0x80123F34)) & 0xFFFF),
            .velocity_z = @intCast(((try image.word(0x80123FE0)) & 0xFFFF) << 12),
            .speed_range = @intCast((try image.word(0x80123FA8)) & 0xFFFF),
            .splash_track = tid,
        };
    }

    const react: ?assets.SpellReaction = if (rainfall)
        try reactions.supportReaction(arena, image.body, @intCast(facts.phases[4].start.? + 1), duration)
    else if (per_party)
        try reactions.supportReaction(arena, image.body, impact, duration)
    else
        null;

    return .{
        .group = per_party,
        .initial_draws_per_party = if (per_party) @intCast(c1 * 3) else null,
        .impact = impact,
        .duration = @intCast(duration),
        .initial_draws = if (per_party) 0 else @intCast(count * 3),
        .tracks = try tracks.toOwnedSlice(arena),
        .objects = try objects.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image.body, facts, &.{}),
        .meshes = meshes,
        .wash = wash,
        .wash_blend = if (wash_mode == 1) .additive else .subtractive,
        .reaction = react,
        .emitter = emitter_opt,
    };
}

// =========================================================================
// Spell Family 6: Fog of Deception (`spell_10`)
// =========================================================================

pub fn fogProgram(spell: *source.SpellSource, in: fx.SpellInput) !assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x801063D0, .w = 0x28630040 }, .{ .pc = 0x80106420, .w = 0x28630020 },
        .{ .pc = 0x8010649C, .w = 0x28420020 }, .{ .pc = 0x80106584, .w = 0x1C400088 },
        .{ .pc = 0x80106630, .w = 0x0C038E08 }, .{ .pc = 0x80106674, .w = 0xA6420036 },
        .{ .pc = 0x80122D38, .w = 0x34050001 }, .{ .pc = 0x80122E68, .w = 0x2A820040 },
        .{ .pc = 0x80122E78, .w = 0x2AE21404 },
    };
    for (checks) |ck| try fx.checkWord(image, ck.pc, ck.w);

    const res = try spell.analyze();
    const duration: usize = 320;
    const tints = try source.sourceTints(spell, duration);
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
                const top = (fx.effectSine(image.body, @divFloor((4 * ri + phase) << 12, @as(i32, @intCast(lc.period)))) * amplitude) >> 12;
                const bot = (fx.effectSine(image.body, @divFloor((4 * ri + phase + 3) << 12, @as(i32, @intCast(lc.period)))) * amplitude) >> 12;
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
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = (try reactions.fogTrack(arena, image.body)).at(223),
        .screen_layers = layers,
    };
}
