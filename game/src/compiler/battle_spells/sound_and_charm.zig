//! Scolding, sound and charm spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const camera = @import("battle_camera_content");
const battle_unites = @import("../battle_unites.zig");
const fx = @import("scene_tools.zig");

// =========================================================================
// Spell Family 4: Scolding (`spell_5`)
// =========================================================================

pub fn scoldingProgram(spell: *source.SpellSource, in: fx.SpellInput) !assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const mat_checks = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x8014AEA4, .w = 0x3402002C }, .{ .pc = 0x8014AEAC, .w = 0xA0820007 },
        .{ .pc = 0x8014AE20, .w = 0x34420001 }, .{ .pc = 0x8014AE34, .w = 0xA0820007 },
    };
    for (mat_checks) |ck| try fx.checkWord(image, ck.pc, ck.w);

    const res = try spell.analyze();
    const duration: usize = 258;
    const tints = try source.sourceTints(spell, duration);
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
    const react = (try reactions.fogTrack(arena, image.body)).at(160);

    return .{
        .group = false,
        .impact = 256,
        .duration = 257,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = try objs.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{97}),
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

pub fn soundProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const res = try spell.analyze();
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
    const plan = try source.scalarChannels(arena, res, &nested);
    const glyph_map = try source.sampleScalarChannels(arena, plan, null, &.{ 131092, 131100 });
    const g_scale_samps = glyph_map.get(131092).?;
    const g_ang_samps = glyph_map.get(131100).?;

    const col_motion = try source.columnMotion(spell);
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
    const tints = try source.sourceTints(spell, duration);
    const cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{});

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
    const initial_camera = fx.cameraTarget(try battle_unites.readInterpretedCameraBlock(image.body, fx.base_cam_block_va));
    var last_quad: [4][2]i16 = undefined;

    for (0..duration) |u| {
        if (u > 96 and u < split) {
            const pose = camera.spellCameraAt(cameras, @intCast(u), initial_camera);
            const scale = fx.truncDiv(fx.truncDiv(pose.scale[0] << 10, pose.translation[2]) * g_scale_samps[u], 4096);
            const r = fx.scaleMatrix(fx.rotMatrix(image.body, .{ 0, 0, g_ang_samps[u] }), .{ scale, scale, scale });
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
                    const width: i16 = @intCast(fx.truncDiv(@as(i32, last_quad[ed[1]][0]) - @as(i32, last_quad[ed[0]][0]), 2));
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

    const world_orig: ?[3]i32 = if (is_group) .{ fx.signedWord(image.body, 0x8016B80C), fx.signedWord(image.body, 0x8016B810), 0 } else null;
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
    const evs = try fx.pulseEvents(arena, delays, @intCast(res.facts.phases[3].start.?), @intCast(res.facts.phases[3].updates.?), life, false);

    const split_e = in.sound_split.?;
    const s_layers = try arena.alloc(assets.ScreenLayer, 2);
    s_layers[0] = .{ .entries = try arena.dupe(u16, &.{split_e[0]}), .samples = glyph_samples, .copies = 1, .blend = .@"opaque" };
    s_layers[1] = .{ .entries = try arena.dupe(u16, &.{ split_e[1], split_e[2] }), .samples = split_samples, .copies = 1, .blend = .@"opaque" };

    const react: assets.SpellReaction = if (is_group)
        try reactions.supportReaction(arena, image.body, 177, duration)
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

pub fn charmProgram(spell: *source.SpellSource, in: fx.SpellInput) !assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    try fx.checkHash(image, 0x801050B4, 0x801052F8, "5d6e82abe355a3f6dbb179e64f48237f56eafae2f8c2bb603887b68381071d49");
    try fx.checkHash(image, 0x801052F8, 0x80105858, "0d746aa5de8a6c2c337b18e60fbc3654f4149377a1ca2d3953cedf3a2e91aac0");
    const res = try spell.analyze();
    const duration: usize = 225;
    const tints = try source.sourceTints(spell, duration);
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
    const react = (try reactions.fogTrack(arena, image.body)).at(176);
    return .{
        .group = true,
        .center_after_reaction = false,
        .impact = 224,
        .duration = 225,
        .initial_draws = 0,
        .tracks = tracks,
        .objects = objects,
        .cameras = try fx.sourceCameras(arena, image.body, res.facts, &.{}),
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
