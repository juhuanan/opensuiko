//! Lightning spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const fx = @import("scene_tools.zig");
const battle_unites = @import("../battle_unites.zig");

const LightningClonesOut = struct {
    tracks: std.ArrayList([]const assets.CompactSample),
    bindings: std.ArrayList(assets.SceneObject),
};

const BoltTracks = struct { spark: u16, pulse: u16 };
const BoltAnimations = struct { spark: usize, pulse: usize, spark_scales: ?[]const i32 = null };

fn appendBoltTracks(
    arena: std.mem.Allocator,
    scene: *LightningClonesOut,
    in: fx.SpellInput,
    head: source.ConstructorObject,
    index: usize,
    duration: usize,
    animations: BoltAnimations,
) !BoltTracks {
    const angles = [3]i32{ 0, 0, head.getInitial(68).? };
    var ids: BoltTracks = undefined;
    inline for ([_]assets.ParticlePart{ .primary, .spark, .pulse }) |part| {
        const animation: usize = switch (part) {
            .primary => @intCast(head.animation.?),
            .spark => animations.spark,
            .pulse => animations.pulse,
        };
        const pieces = try arena.alloc(assets.CompactSample, if (part == .pulse) 1 else duration);
        for (pieces, 0..) |*sample, tick| sample.* = .{
            .piece = try fx.clipPiece(in.section, animation, tick, in.mapping, in.pieces, true),
            .angles = angles,
        };
        var binding = assets.SceneObject{
            .anchor = .target,
            .track = @intCast(scene.tracks.items.len),
            .particle_index = @intCast(index),
            .particle_part = part,
        };
        try scene.tracks.append(arena, pieces);
        if (part == .spark) {
            if (animations.spark_scales) |scales| {
                binding.piece_track = binding.track;
                binding.track = @intCast(scene.tracks.items.len);
                const motion = try arena.alloc(assets.CompactSample, duration);
                for (motion, scales[0..duration]) |*sample, raw_scale| {
                    const scale = raw_scale >> 12;
                    sample.* = .{ .scale = .{ scale, scale, 4096 }, .size = scale, .angles = angles };
                }
                try scene.tracks.append(arena, motion);
            }
            ids.spark = binding.track;
        }
        if (part == .pulse) ids.pulse = binding.track;
        try scene.bindings.append(arena, binding);
    }
    return ids;
}

fn lightningClones(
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
// Lightning (`spell_17, 18, 19, 20`) & Thunder God (`spell_32`)
// =========================================================================

pub fn thunderProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    if (in.initializer != 0x8010F440) return null;
    try fx.checkHash(image, 0x8010F440, 0x8010F8DC, "8b68c0ffb6e3dd7c5376c5bb97e31f3c96e1b5cd142f464163ae0a82eb11c68e");
    try fx.checkHash(image, 0x8010F8DC, 0x80110308, "26368a0891a5e244c6e8940fa3dfc1bc7097316c5523dd89547017d7a0689ecd");

    const res = try spell.analyze();
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const duration: usize = 485;
    const end_u: usize = 484;
    const origin = [3]i32{ fx.signedWord(image.body, 0x8016B814), fx.signedWord(image.body, 0x8016B818), 0 };
    var g0: std.ArrayList(source.ConstructorObject) = .empty;
    var g9: std.ArrayList(source.ConstructorObject) = .empty;
    var g8: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |row| {
        if (row.animation == 0) try g0.append(arena, row) else if (row.animation == 9) try g9.append(arena, row) else if (row.animation == 8) try g8.append(arena, row);
    }

    var clo = try lightningClones(arena, in.pieces, in.mapping, res.facts.phases, g0.items, -70, 16, duration, 129, .world, origin, null);
    const bolt_id: u16 = @intCast(clo.tracks.items.len);
    const bt = try arena.alloc(assets.CompactSample, duration);
    for (0..duration) |u| bt[u] = .{ .piece = try fx.clipPiece(in.section, 9, u, in.mapping, in.pieces, true) };
    try clo.tracks.append(arena, bt);

    const spark_id: u16 = @intCast(clo.tracks.items.len);
    const spt = try arena.alloc(assets.CompactSample, duration);
    @memset(spt, .{ .piece = try fx.clipPiece(in.section, 3, 0, in.mapping, in.pieces, true) });
    try clo.tracks.append(arena, spt);

    const pulse_id: u16 = @intCast(clo.tracks.items.len);
    const pt = try arena.alloc(assets.CompactSample, 1);
    pt[0] = .{ .piece = try fx.clipPiece(in.section, 2, 0, in.mapping, in.pieces, true) };
    try clo.tracks.append(arena, pt);

    const parts3 = [_]struct { n: assets.ParticlePart, src: u16 }{ .{ .n = .primary, .src = bolt_id }, .{ .n = .spark, .src = spark_id }, .{ .n = .pulse, .src = pulse_id } };
    for (0..8) |i| {
        for (parts3) |p3| {
            const tid: u16 = @intCast(clo.tracks.items.len);
            const src_sl = clo.tracks.items[p3.src];
            const copy = try arena.alloc(assets.CompactSample, src_sl.len);
            for (src_sl, 0..) |s, si| {
                copy[si] = s;
                copy[si].angles = .{ 0, 0, @intCast(i * 512) };
            }
            try clo.tracks.append(arena, copy);
            try clo.bindings.append(arena, .{ .anchor = .world, .origin = origin, .track = tid, .particle_index = @intCast(i), .particle_part = p3.n });
        }
    }

    const scale_id: u16 = @intCast(clo.tracks.items.len);
    const sctr = try arena.alloc(assets.CompactSample, duration);
    @memset(sctr, .{});
    try clo.tracks.append(arena, sctr);

    for (0..24) |i| {
        const anim: usize = if (i < 12) 6 else 11;
        const tid: u16 = @intCast(clo.tracks.items.len);
        const raw_a = try fx.animationTrack(arena, in.section, anim, in.mapping, in.pieces, 0);
        for (raw_a) |*r| r.node_angles = .{ 0, 0, 0 };
        try clo.tracks.append(arena, raw_a);
        try clo.bindings.append(arena, .{
            .anchor = .world,
            .origin = origin,
            .track = tid,
            .particle_index = @intCast(8 + i),
            .random_size = .{ .draw = @intCast(4 * i + 1), .modulus = 4096, .bias = 2048 },
            .random_node_angles = .{
                .{ .draw = @intCast(4 * i + 2), .modulus = 2048 },
                null,
                .{ .draw = @intCast(4 * i + 3), .modulus = 2048 },
            },
        });
    }

    for (g8.items) |row| {
        const tid: u16 = @intCast(clo.tracks.items.len);
        const t = try arena.alloc(assets.CompactSample, duration);
        const init68 = row.getInitial(68).?;
        for (0..duration) |u| {
            const ui: i32 = @intCast(u);
            t[u] = .{
                .piece = if (u >= 357 and u < end_u) try fx.clipPiece(in.section, 8, u - 356, in.mapping, in.pieces, true) else null,
                .position = .{ 100 * 4096, 0, 0 },
                .angles = .{ 0, 0, init68 },
                .size = 8192,
                .node_angles = .{ 0, @min(1024, 16 * @max(ui - 420, 0)), 1 },
            };
        }
        try clo.tracks.append(arena, t);
        try clo.bindings.append(arena, .{ .anchor = .world, .origin = origin, .track = tid });
    }

    const wash = try arena.alloc([3]u16, duration);
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const w: u16 = @intCast(@max(0, @as(i32, @min(ui, 64)) - @max(ui - 420, 0)));
        wash[u] = .{ w, w, w };
    }
    const spawn_at = try arena.alloc(u16, 8);
    for (g9.items, 0..) |r, i| spawn_at[i] = @intCast(177 + r.delay.?);

    const starts = [_]usize{ 357, 393 };
    const react = try reactions.buildRestartedReaction(arena, image.body, 0x8016F150, 357, &starts, .{ .active_samples = true, .stop_at = .release });

    const ems = try arena.alloc(assets.Emitter, 2);
    ems[0] = .{
        .kind = .lightning_bolts,
        .start = 177,
        .stop = @intCast(end_u),
        .count = 8,
        .spawn_at = spawn_at,
        .flight_stop = @intCast(end_u),
        .radius = 2,

        .min_z = -300,
        .velocity_z = 25 * 4096,
        .color = .{ 127, 127, 127 },
        .spawn_override = .{ 150 * 4096, 0, -300 * 4096 },
        .spark_velocity_z = -18 * 4096,
        .spark_min_z = -299,
        .spark_track = spark_id,
        .pulse_track = pulse_id,
        .spark_life_min = 64,
        .spark_life_range = 0,
        .pulse_life = 48,
        .pulse_fade_at = 32,
        .pulse_grow = 512,
        .pulse_shrink = 256,
    };
    ems[1] = .{
        .kind = .cycling_sprites,
        .particle_start = 8,
        .start = 357,
        .stop = @intCast(end_u),
        .spawn_stop = 404,
        .count = 24,
        .radius = 80,

        .color = .{ 127, 127, 127 },
        .initial_delays = false,
        .initial_delay_draw = 0,
        .delay_stride = 4,
        .delay_modulus = 64,
        .height_range = 200,
        .life_max = 10,
        .scale_track = scale_id,
    };

    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = @intCast(end_u),
        .duration = @intCast(duration),
        .initial_draws = 96,
        .tracks = try clo.tracks.toOwnedSlice(arena),
        .objects = try clo.bindings.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitters = ems,
    };
}

pub fn recognize(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const init = try spell.initializerAnalysis(.cut_backedges);
    const calls = try init.collectEvents(spell.arena, .call);
    var animations: [7]i32 = undefined;
    var count: usize = 0;
    var wash_site: ?u32 = null;
    for (calls) |item| {
        const call = item.event.call;
        if (call.target == source.graphic_ctor) {
            if (count == animations.len or call.args[1] != .int_lit) return null;
            animations[count] = call.args[1].int_lit;
            count += 1;
        } else if (call.target == 0x8011CF4C) wash_site = item.pc;
    }
    const sequence = animations[0..count];
    if (std.mem.eql(i32, sequence, &.{ 0, 9, 10, 2 })) return lightningProgram(spell, in);
    if (std.mem.eql(i32, sequence, &.{ 0, 9, 7, 10, 8, 2, 1 })) {
        return arrangedLightningProgram(spell, in, init, wash_site orelse return error.UnresolvedSupportHelperBinding);
    }
    if (std.mem.eql(i32, sequence, &.{ 0, 9, 9, 8, 3, 2 })) return contractingLightningProgram(spell, in);
    return null;
}

fn lightningProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const res = try spell.analyze();
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var g0: std.ArrayList(source.ConstructorObject) = .empty;
    var g9: std.ArrayList(source.ConstructorObject) = .empty;
    var g10: std.ArrayList(source.ConstructorObject) = .empty;
    var g2: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |o| {
        switch (o.animation.?) {
            0 => try g0.append(arena, o),
            9 => try g9.append(arena, o),
            10 => try g10.append(arena, o),
            2 => try g2.append(arena, o),
            else => {},
        }
    }
    const count = g9.items.len;
    if (count != 2 and count != 12) return null;
    const repeating = count == 12;

    const root = source.Value{ .global_addr = res.facts.state_global };
    const bolt_d = try source.member(arena, root, g9.items[0].slot.?);
    const pulse_d = try source.member(arena, root, g2.items[0].slot.?);
    const driver = try source.Analysis.init(arena, image, .{ .start = res.analysis.start, .end = res.analysis.end, .indirect = try res.analysis.indirectEdges(arena), .cut_backedges = true });
    const dcalls = try driver.collectEvents(arena, .call);
    const dstores = try driver.collectEvents(arena, .store);

    var spawns: std.ArrayList(struct { pc: u32, args: [4]source.Value }) = .empty;
    var resp_addr: u32 = 0;
    for (dcalls) |cl| {
        if (cl.event.call.target == 0x80122EB4) try spawns.append(arena, .{ .pc = cl.pc, .args = cl.event.call.args });
        if (cl.event.call.target == 0x800E3820 and cl.event.call.args[2] == .int_lit) resp_addr = @bitCast(cl.event.call.args[2].int_lit);
    }

    const stored = struct {
        fn get(sts: []const source.RecordItem, dst: source.Value) i32 {
            for (sts) |st| if (source.Value.eql(st.event.store.dest, dst) and st.event.store.value == .int_lit) return st.event.store.value.int_lit;
            unreachable;
        }
    }.get;

    var flight_phase: usize = 0;
    var impact_phase: usize = 0;
    var target_phase: usize = 0;
    var strike_phase: usize = 0;
    for (res.facts.phases, res.scopes) |ph, scope| {
        const scoped = try scope.forward(arena);
        if (scoped.slotOf(spawns.items[0].pc)) |sl| if (scoped.before[sl] != null) {
            flight_phase = ph.index;
        };
        for (try scoped.collectEvents(arena, .call)) |cl| {
            if (cl.event.call.target == 0x800E1654) impact_phase = ph.index;
            if (cl.event.call.target == 0x80120734) target_phase = ph.index;
        }
        if (repeating) {
            if (scoped.slotOf(spawns.items[spawns.items.len - 1].pc)) |sl| if (scoped.before[sl] != null) {
                strike_phase = ph.index;
            };
        }
    }
    if (repeating) target_phase = flight_phase;

    const phases = res.facts.phases;
    var end_u: usize = 0;
    for (phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const switch_u: usize = @intCast(phases[target_phase].start.? + 1);
    const flight_p = phases[flight_phase];
    const strike: usize = if (repeating) @intCast(phases[strike_phase].start.? + 1) else 0;
    const dmg_p = phases[impact_phase];
    const impact: u16 = @intCast(dmg_p.start.? + if (repeating) 1 else dmg_p.updates.?);
    const clone_limit = source.sx16(try image.word(if (repeating) 0x8010D4A4 else 0x8010C7B0));
    const clone_turn = source.sx16(try image.word(if (repeating) 0x8010CFF0 else 0x8010C52C));
    const w_orig: ?[3]i32 = if (repeating) .{ fx.signedWord(image.body, 0x8016B814), fx.signedWord(image.body, 0x8016B818), 0 } else null;
    const w_anch: assets.Anchor = if (repeating) .world else .target;
    const w_until: ?u16 = if (repeating) @intCast(strike) else null;

    var clo = try lightningClones(arena, in.pieces, in.mapping, phases, g0.items, clone_limit, clone_turn, duration, switch_u, w_anch, w_orig, w_until);
    for ([2]usize{ 9, 10 }) |anim| {
        const t = try arena.alloc(assets.CompactSample, duration);
        for (0..duration) |u| t[u] = .{ .piece = try fx.clipPiece(in.section, anim, u, in.mapping, in.pieces, true) };
        try clo.tracks.append(arena, t);
    }
    const p2_tr = try arena.alloc(assets.CompactSample, 1);
    p2_tr[0] = .{ .piece = @intCast(in.mapping[in.section.animations[2].frames[0].piece]) };
    try clo.tracks.append(arena, p2_tr);

    const head_id: u16 = @intCast(clo.tracks.items.len - 3);
    const spark_id: u16 = @intCast(clo.tracks.items.len - 2);
    const pulse_id: u16 = @intCast(clo.tracks.items.len - 1);
    const prts = [_]struct { n: assets.ParticlePart, id: u16 }{ .{ .n = .primary, .id = head_id }, .{ .n = .spark, .id = spark_id }, .{ .n = .pulse, .id = pulse_id } };
    for (prts) |p| {
        for (0..g9.items.len) |i| {
            try clo.bindings.append(arena, .{
                .anchor = w_anch,
                .origin = w_orig,
                .origin_until = w_until,
                .track = p.id,
                .particle_index = @intCast(i),
                .particle_part = p.n,
                .center_on_target = true,
                .center_y = false,
            });
        }
    }

    const wash = try arena.alloc([3]u16, duration);
    const fade_p = phases[phases.len - 1];
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const w: u16 = if (u < end_u) @intCast(@as(i32, @min(ui, phases[0].updates.?)) - @as(i32, @min(@max(ui - fade_p.start.?, 0), fade_p.updates.?))) else 0;
        wash[u] = .{ w, w, w };
    }

    const spawn_at = try arena.alloc(u16, g9.items.len);
    var min_sp: u16 = std.math.maxInt(u16);
    for (g9.items, 0..) |r, i| {
        const sp: u16 = @intCast(flight_p.start.? + 1 + r.delay.?);
        spawn_at[i] = sp;
        if (sp < min_sp) min_sp = sp;
    }

    const l_radius: usize = @intCast(spawns.items[0].args[1].int_lit);
    const l_height: i32 = spawns.items[0].args[2].int_lit;
    const l_speed: i32 = stored(dstores, try source.member(arena, bolt_d, 20));
    const spark_life_min: u16 = if (repeating) @intCast(stored(dstores, try source.member(arena, try source.member(arena, root, g10.items[0].slot.?), 36))) else @intCast((try image.word(0x8010C8D8)) & 0xFFFF);
    const spark_life_range: u16 = if (repeating) 0 else @as(u16, 1) << @intCast(((try image.word(0x8010C8C4)) >> 6) & 31);
    const f_kick: i32 = @intCast((try image.word(if (repeating) 0x8010D600 else 0x8010C930)) & 0xFFFF);
    const cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{});
    const focus = try arena.alloc(?[3]i32, duration);
    @memset(focus, null);
    const col_age: usize = @intCast(@divFloor(l_height, (l_speed >> 12)) + 1);
    var landings: std.ArrayList(usize) = .empty;
    for (spawn_at) |at| try landings.append(arena, at + col_age - 1);
    if (repeating) {
        for (g9.items, spawn_at) |row, at| {
            if (row.delay.? != 0) continue;
            var ag: usize = at + col_age - 1 + spark_life_min;
            const fl_end: usize = @intCast(flight_p.start.? + flight_p.updates.?);
            while (ag <= fl_end) {
                try landings.append(arena, ag + col_age - 1);
                ag += col_age - 1 + spark_life_min;
            }
        }
        try landings.append(arena, strike);
    }
    for (landings.items) |land| {
        var cam_p: [3]i32 = undefined;
        var ci = cameras.len;
        while (ci > 0) {
            ci -= 1;
            if (cameras[ci].at <= land) {
                cam_p = cameras[ci].target.focus;
                break;
            }
        }
        cam_p[2] += f_kick >> 12;
        focus[land] = cam_p;
    }

    const r_raw = try reactions.reactionTrack(arena, image.body, resp_addr);
    const r_start: u16 = if (repeating) @intCast(strike) else @intCast(flight_p.start.? + source.sx16(try image.word(0x8010C62C)) + 1);

    return .{
        .group = repeating,
        .reaction_center_switch = if (repeating) null else true,
        .impact = impact,
        .duration = @intCast(duration),
        .initial_draws = 0,
        .tracks = try clo.tracks.toOwnedSlice(arena),
        .objects = try clo.bindings.toOwnedSlice(arena),
        .cameras = cameras,
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = r_raw.at(r_start),
        .emitter = .{
            .kind = .lightning_bolts,
            .start = min_sp,
            .stop = @intCast(end_u),
            .count = @intCast(spawn_at.len),
            .spawn_at = spawn_at,
            .flight_stop = if (repeating) @intCast(end_u) else impact,
            .radius = @intCast(l_radius),

            .min_z = -l_height,
            .velocity_z = l_speed,
            .color = .{ 127, 127, 127 },
            .spark_track = spark_id,
            .pulse_track = pulse_id,
            .spark_life_min = spark_life_min,
            .spark_life_range = spark_life_range,
            .pulse_life = @intCast(stored(dstores, try source.member(arena, pulse_d, 36))),
            .pulse_fade_at = @intCast(((try image.word(0x80120814)) & 0xFFFF) - 1),
            .pulse_grow = source.sx16(try image.word(0x80120830)),
            .pulse_shrink = -source.sx16(try image.word(0x80120844)),
            .repeat_until = if (repeating) @intCast(flight_p.start.? + flight_p.updates.?) else null,
            .strike_at = if (repeating) @intCast(strike) else null,
            .strike_radius = if (repeating) @intCast(spawns.items[spawns.items.len - 1].args[1].int_lit) else null,
        },
        .focus_samples = focus,
    };
}

fn arrangedLightningProgram(spell: *source.SpellSource, in: fx.SpellInput, init_a: source.Analysis, wash_pc: u32) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const res = try spell.analyze();
    const phases = res.facts.phases;
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var g0: std.ArrayList(source.ConstructorObject) = .empty;
    var g9: std.ArrayList(source.ConstructorObject) = .empty;
    var g7: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |o| {
        if (o.animation == 0) try g0.append(arena, o) else if (o.animation == 9) try g9.append(arena, o) else if (o.animation == 7) try g7.append(arena, o);
    }

    const root = source.Value{ .global_addr = res.facts.state_global };
    const wash_slot = try source.helperSlot(arena, init_a, root, .{ .call = .{ .target = 0x8011CF4C, .pc = wash_pc } }, .last_match);
    const w80 = try source.member(arena, try source.member(arena, root, wash_slot), 80);
    var wsteps = try arena.alloc(i32, phases.len);
    for (res.scopes, 0..) |scope, pi| {
        const scoped = try scope.forward(arena);
        wsteps[pi] = try source.fieldIncrement(arena, scoped, w80, &.{});
    }

    var end_u: usize = 0;
    for (phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const switch_u: usize = @intCast(phases[2].start.? + 1);
    const impact: u16 = @intCast(phases[phases.len - 1].start.? + 1);
    const clone_limit = source.sx16(try image.word(0x8010E118));
    const clone_turn = source.sx16(try image.word(0x8010DDC4));

    var clo = try lightningClones(arena, in.pieces, in.mapping, phases, g0.items, clone_limit, clone_turn, duration, switch_u, .target, null, null);
    var wash = try arena.alloc([3]u16, duration);
    wash[0] = .{ 0, 0, 0 };
    var wi: usize = 1;
    var level: i32 = 0;
    for (phases) |ph| {
        for (0..@as(usize, @intCast(ph.updates.?))) |_| {
            level += wsteps[ph.index];
            const c: u16 = @intCast(@max(0, level >> 12));
            wash[wi] = .{ c, c, c };
            wi += 1;
        }
    }
    wash[duration - 1] = .{ 0, 0, 0 };

    var heads: std.ArrayList(source.ConstructorObject) = .empty;
    try heads.appendSlice(arena, g9.items);
    try heads.appendSlice(arena, g7.items);
    const spawn_at = try arena.alloc(u16, heads.items.len);
    const fixed_pos = try arena.alloc([3]i32, heads.items.len);
    var min_sp: u16 = std.math.maxInt(u16);
    var last_bolt: ?BoltTracks = null;

    for (heads.items, 0..) |row, idx| {
        const big = idx >= g9.items.len;
        const sp: u16 = @intCast(phases[if (big) 3 else 2].start.? + 1 + row.delay.?);
        spawn_at[idx] = sp;
        if (sp < min_sp) min_sp = sp;
        fixed_pos[idx] = .{ row.getInitial(0) orelse 0, row.getInitial(4) orelse 0, row.getInitial(8) orelse 0 };
        last_bolt = try appendBoltTracks(arena, &clo, in, row, idx, duration, .{
            .spark = if (big) 8 else 10,
            .pulse = if (big) 1 else 2,
        });
    }

    const tracks = last_bolt orelse return error.MissingLightningHead;
    var unres: std.ArrayList(source.FlashCamResolve) = .empty;
    for (res.facts.camera_schedule) |c| {
        if (c.at == null) try unres.append(arena, .{ .site = c.site, .updates_at = .empty });
    }
    _ = try source.screenFlashes(spell, unres.items);
    var cams: std.ArrayList(assets.CameraEvent) = .empty;
    for (res.facts.camera_schedule) |c| {
        const t_obj = try @import("../battle_unites.zig").readInterpretedCameraBlock(image.body, c.block);
        if (c.at) |v| {
            try cams.append(arena, .{ .at = @intCast(v), .updates = @intCast(c.updates), .target = fx.cameraTarget(t_obj) });
        } else {
            for (unres.items) |ur| if (ur.site == c.site) {
                for (ur.updates_at.items) |at| try cams.append(arena, .{ .at = @intCast(at), .updates = @intCast(c.updates), .target = fx.cameraTarget(t_obj) });
            };
        }
    }

    const r_raw = try reactions.reactionTrack(arena, image.body, 0x8016F150);
    return .{
        .group = false,
        .impact = impact,
        .duration = @intCast(duration),
        .initial_draws = 0,
        .tracks = try clo.tracks.toOwnedSlice(arena),
        .objects = try clo.bindings.toOwnedSlice(arena),
        .cameras = try cams.toOwnedSlice(arena),
        .meshes = &.{},
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = r_raw.at(@intCast(phases[3].start.? + @as(i32, @intCast((try image.word(0x8010DF7C)) & 0xFFFF)))),
        .emitter = .{
            .kind = .lightning_bolts,
            .start = min_sp,
            .stop = @intCast(end_u),
            .count = @intCast(heads.items.len),
            .spawn_at = spawn_at,
            .flight_stop = @intCast(end_u),
            .fixed_positions = fixed_pos,
            .target_height = true,
            .persistent_from = @intCast(g9.items.len),
            .spark_turn_at = @intCast(phases[3].start.? + source.sx16(try image.word(0x8010DFA8))),
            .spark_turn_stop = @intCast(phases[3].start.? + phases[3].updates.?),
            .spark_turn_step = source.sx16(try image.word(0x8010DFD8)),
            .spark_turn_limit = @intCast(((try image.word(0x8010DFE8)) & 0xFFFF) - 1),
            .focus_kick = @intCast(((try image.word(0x8010E288)) & 0xFFFF) >> 12),
            .radius = 2,

            .min_z = heads.items[0].getInitial(8).? >> 12,
            .velocity_z = heads.items[0].getInitial(20).?,
            .color = .{ 127, 127, 127 },
            .spark_track = tracks.spark,
            .pulse_track = tracks.pulse,
            .spark_life_min = @intCast((try image.word(0x8010E178)) & 0xFFFF),
            .spark_life_range = 0,
            .pulse_life = @intCast((try image.word(0x8010E178)) & 0xFFFF),
            .pulse_fade_at = @intCast(((try image.word(0x80120814)) & 0xFFFF) - 1),
            .pulse_grow = source.sx16(try image.word(0x80120830)),
            .pulse_shrink = -source.sx16(try image.word(0x80120844)),
        },
    };
}

fn contractingLightningProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const res = try spell.analyze();
    const phases = res.facts.phases;
    var end_u: usize = 0;
    for (phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var g0: std.ArrayList(source.ConstructorObject) = .empty;
    var g9: std.ArrayList(source.ConstructorObject) = .empty;
    var g8: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |o| {
        if (o.animation == 0) try g0.append(arena, o) else if (o.animation == 9) try g9.append(arena, o) else if (o.animation == 8) try g8.append(arena, o);
    }

    const col_motion = try source.columnMotion(spell);
    var hkeys = try arena.alloc(i32, col_motion.columns.len);
    for (col_motion.columns, 0..) |cb, i| hkeys[i] = cb.keys[@backingInt(source.ColumnParam.lower_height)];
    const hsamples = try source.sampleScalarChannels(arena, col_motion.plan, null, hkeys);

    const scale_field: i32 = @intCast((try image.word(0x8010F1DC)) & 0xFFFF);
    const splan = try spell.scalarPlan();
    const scales = (try source.sampleScalarChannels(arena, splan, null, &.{scale_field})).get(scale_field).?;

    var clo = try lightningClones(arena, in.pieces, in.mapping, phases, g0.items, source.sx16(try image.word(0x8010EFB4)), source.sx16(try image.word(0x8010EB20)), duration, duration, .target, null, null);
    const wash = try arena.alloc([3]u16, duration);
    const p0u = phases[0].updates.?;
    const p_last_s = phases[phases.len - 1].start.?;
    for (0..duration) |u| {
        const ui: i32 = @intCast(u);
        const w: u16 = @intCast(@max(0, @as(i32, @min(ui, p0u)) - @max(0, ui - p_last_s)));
        wash[u] = .{ w, w, w };
    }

    const spawn_at = try arena.alloc(u16, g9.items.len);
    const fixed_pos = try arena.alloc([3]i32, g9.items.len);
    var min_sp: u16 = std.math.maxInt(u16);
    var first_bolt: ?BoltTracks = null;
    for (g9.items, 0..) |row, index| {
        const sp: u16 = @intCast(phases[2].start.? + 1 + row.delay.?);
        spawn_at[index] = sp;
        if (sp < min_sp) min_sp = sp;
        fixed_pos[index] = .{ row.getInitial(0) orelse 0, row.getInitial(4) orelse 0, row.getInitial(8) orelse 0 };
        const bolt = try appendBoltTracks(arena, &clo, in, row, index, duration, .{
            .spark = 3,
            .pulse = 2,
            .spark_scales = scales,
        });
        if (index == 0) first_bolt = bolt;
    }

    const aura_off: i32 = @intCast((try image.word(0x8010EE6C)) & 0xFFFF);
    for (g8.items) |row| {
        const st_u = phases[3].start.?;
        const stop_u = st_u + aura_off + 1;
        const pos = [3]i32{ row.getInitial(0) orelse 0, row.getInitial(4) orelse 0, row.getInitial(8) orelse 0 };
        const ang68 = row.getInitial(68).?;
        const sz = row.size.?;
        const anim: usize = @intCast(row.animation.?);
        const tid: u16 = @intCast(clo.tracks.items.len);
        const tr = try arena.alloc(assets.CompactSample, duration);
        for (0..duration) |u| {
            const ui: i32 = @intCast(u);
            tr[u] = .{
                .piece = if (ui > st_u and ui < stop_u) try fx.clipPiece(in.section, anim, @intCast(@max(0, ui - st_u)), in.mapping, in.pieces, true) else null,
                .position = pos,
                .size = sz,
                .angles = .{ 0, 0, ang68 },
            };
        }
        try clo.tracks.append(arena, tr);
        try clo.bindings.append(arena, .{ .anchor = .target, .track = tid });
    }

    const col_starts = [2]i32{ @intCast((try image.word(0x8010EBD8)) & 0xFFFF), @intCast((try image.word(0x8010EC28)) & 0xFFFF) };
    const spark_off: i32 = @intCast((try image.word(0x8010EE24)) & 0xFFFF);
    var meshes = try arena.alloc(assets.SceneMesh, col_motion.columns.len);
    for (col_motion.columns, 0..) |cb, index| {
        const col = cb.column;
        const mtr_id: u16 = @intCast(clo.tracks.items.len);
        const mtr = try arena.alloc(assets.CompactSample, duration);
        for (0..duration) |u| {
            const sc = scales[u] >> 12;
            mtr[u] = .{ .scale = .{ sc, sc, 4096 } };
        }
        try clo.tracks.append(arena, mtr);
        const uh = try arena.alloc(i32, duration);
        @memset(uh, col.upper_height);
        const col_blend = std.meta.stringToEnum(assets.Blend, col.blend).?;
        const blend_s: ?assets.Blend = if (col.semitransparent) (if (col_blend == .additive) null else col_blend) else .@"opaque";
        meshes[index] = .{
            .kind = .column,
            .anchor = .target,
            .track = mtr_id,
            .angles = col.angles,
            .start = @intCast(phases[2].start.? + col_starts[index] + 1),
            .stop = @intCast(phases[3].start.? + spark_off + 1),
            .radius = col.lower_radius,
            .top_radius = if (col.upper_radius != col.lower_radius) col.upper_radius else null,
            .segments = col.segments,
            .blend = blend_s,
            .inner = col.upper_color,
            .outer = col.lower_color,
            .base_heights = hsamples.get(hkeys[index]).?,
            .heights = uh,
        };
    }

    const r_per: usize = @intCast((try image.word(0x8010EDD4)) & 0xFFFF);
    var restarts: std.ArrayList(usize) = .empty;
    var ru: usize = @intCast(phases[3].start.? + 1);
    const p3_end: usize = @intCast(phases[3].start.? + phases[3].updates.? + 1);
    while (ru < p3_end) : (ru += r_per) try restarts.append(arena, ru);
    const react = try reactions.buildRestartedReaction(arena, image.body, 0x8016F150, @intCast(restarts.items[0]), restarts.items, .{ .active_samples = true });
    const tracks = first_bolt orelse return error.MissingLightningHead;

    return .{
        .group = false,
        .impact = @intCast(end_u),
        .duration = @intCast(duration),
        .initial_draws = 0,
        .tracks = try clo.tracks.toOwnedSlice(arena),
        .objects = try clo.bindings.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
        .meshes = meshes,
        .wash = wash,
        .wash_blend = .subtractive,
        .reaction = react,
        .emitter = .{
            .kind = .lightning_bolts,
            .start = min_sp,
            .stop = @intCast(end_u),
            .count = @intCast(g9.items.len),
            .spawn_at = spawn_at,
            .flight_stop = @intCast(phases[2].start.? + @as(i32, @intCast((try image.word(0x8010ECAC)) & 0xFFFF)) + 1),
            .fixed_positions = fixed_pos,
            .target_height = true,
            .contact_holds = true,
            .spark_stop = @intCast(phases[3].start.? + spark_off + 1),
            .persistent_from = 0,
            .radius = 2,

            .min_z = g9.items[0].getInitial(8).? >> 12,
            .velocity_z = g9.items[0].getInitial(20).?,
            .color = .{ 127, 127, 127 },
            .spark_track = tracks.spark,
            .pulse_track = tracks.pulse,
            .spark_life_min = @intCast((try image.word(0x8010F0B4)) & 0xFFFF),
            .spark_life_range = 0,
            .pulse_life = @intCast((try image.word(0x8010F0FC)) & 0xFFFF),
            .pulse_fade_at = @intCast(((try image.word(0x80120814)) & 0xFFFF) - 1),
            .pulse_grow = source.sx16(try image.word(0x80120830)),
            .pulse_shrink = -source.sx16(try image.word(0x80120844)),
        },
    };
}
