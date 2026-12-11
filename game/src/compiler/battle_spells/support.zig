//! Support spell choreography.
const std = @import("std");
const reactions = @import("../battle_spell_reactions.zig");
const assets = @import("packet.zig");
const source = @import("../battle_spell_source.zig");
const fx = @import("scene_tools.zig");

// =========================================================================
// Banded Support (`spell_23` Copper Flesh, `spell_30` Mother Ocean)
// =========================================================================

fn replaceAlias(arena: std.mem.Allocator, v: source.Value, aliases: []const source.Value, root: source.Value) !source.Value {
    for (aliases) |al| if (source.Value.eql(v, al)) return root;
    return switch (v) {
        .member => |m| try source.member(arena, try replaceAlias(arena, m.base, aliases, root), m.offset),
        else => v,
    };
}

fn reciprocalDivisor(image: source.Image, end: u32, pc: u32, mult_val: source.Value) !?i32 {
    if (mult_val != .int_lit) return null;
    const mult_const: u64 = @as(u32, @bitCast(mult_val.int_lit));
    if (mult_const < 0x10000000) return null;
    var k: u32 = 4;
    while (k <= 24 and pc + k < end) : (k += 4) {
        const mw = try image.codeWord(pc + k);
        if ((mw >> 26) == 0 and (mw & 63) == 16) { // mfhi
            var reg = (mw >> 11) & 31;
            var sh: u6 = 0;
            var j: u32 = 4;
            while (j <= 12 and pc + k + j < end) : (j += 4) {
                const nw = try image.codeWord(pc + k + j);
                if ((nw >> 26) == 0 and (nw & 63) == 33 and (((nw >> 21) & 31) == reg or ((nw >> 16) & 31) == reg)) {
                    reg = (nw >> 11) & 31;
                } else if ((nw >> 26) == 0 and (nw & 63) == 3 and ((nw >> 16) & 31) == reg) {
                    sh = @intCast((nw >> 6) & 31);
                    break;
                }
            }
            const q = ((@as(u64, 1) << (32 + sh)) + mult_const / 2) / mult_const;
            if (q > 1 and q < 512) return @intCast(q);
            return null;
        }
    }
    return null;
}

pub fn bandedSupportProgram(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const arena = spell.arena;
    const image = spell.image;
    const init_a = try spell.initializerAnalysis(.full);
    const icalls = try init_a.collectEvents(arena, .call);
    var graphics = fx.callsTo(icalls, .graphics);
    const caster_call = graphics.next() orelse return null;
    const particle = graphics.only() orelse return null;
    const particle_animation = particle.event.call.args[1];
    if (caster_call.event.call.args[1] != .int_lit or caster_call.event.call.args[1].int_lit != 0 or
        particle_animation != .int_lit or (particle_animation.int_lit != 3 and particle_animation.int_lit != 6)) return null;
    const band = fx.callsTo(icalls, .band).only() orelse return null;
    const fan = fx.callsTo(icalls, .fan).only() orelse return null;
    const wash_call = fx.callsTo(icalls, .wash).only() orelse return null;

    const res = try spell.analyze();
    const facts = res.facts;
    const analysis = res.analysis;
    const root = source.Value{ .global_addr = facts.state_global };
    const first = try spell.initializerAnalysis(.cut_backedges);
    const f_branches = try first.collectEvents(arena, .branch);
    var count: usize = 0;
    for (f_branches) |br| {
        if (br.event.branch.taken <= band.pc and band.pc <= br.pc) {
            const clp = try source.countedLoop(arena, first, br.event.branch.taken, br.event.branch.not_taken, br.event.branch.op, 6);
            count = clp.count;
            break;
        }
    }

    var opening_off: ?i32 = null;
    for (analysis.before, 0..) |mstate, slot_i| {
        const st = mstate orelse continue;
        const pc = analysis.start + @as(u32, @intCast(slot_i * 4));
        const w = try image.codeWord(pc);
        if ((w >> 26) == 0 and (w & 63) == 26) {
            const rt = st[(w >> 16) & 31];
            if (rt == .int_lit and rt.int_lit == @as(i32, @intCast(count))) {
                if (source.field(st[(w >> 21) & 31], root)) |fo| opening_off = fo;
            }
        } else if (opening_off == null and (w >> 26) == 0 and (w & 63) == 24) {
            if (try reciprocalDivisor(image, analysis.end, pc, st[(w >> 16) & 31])) |q| {
                if (q == @as(i32, @intCast(count))) {
                    if (source.field(st[(w >> 21) & 31], root)) |fo| opening_off = fo;
                }
            } else if (try reciprocalDivisor(image, analysis.end, pc, st[(w >> 21) & 31])) |q| {
                if (q == @as(i32, @intCast(count))) {
                    if (source.field(st[(w >> 16) & 31], root)) |fo| opening_off = fo;
                }
            }
        }
    }

    var draw_sites: std.ArrayList(u32) = .empty;
    for (try analysis.collectEvents(arena, .call)) |cl| {
        if (cl.event.call.target == 0x80121ED8) try draw_sites.append(arena, cl.pc);
    }
    var scale_off: ?i32 = null;
    for (try analysis.collectEvents(arena, .store)) |st| {
        var w = try image.codeWord(st.pc);
        if ((w >> 26) != 43) w = try image.codeWord(st.pc + 4);
        const sx = source.sx16(w);
        if ((w >> 26) != 43 or (sx != 60 and sx != 64 and sx != 68)) continue;
        var near_draw = false;
        for (draw_sites.items) |at| if (st.pc <= at + 4 and (at + 4) - st.pc <= 32) {
            near_draw = true;
            break;
        };
        if (!near_draw) continue;
        const val = st.event.store.value;
        if (val == .op and val.op.kind == .sar and val.op.b == .int_lit and val.op.b.int_lit == 12) {
            if (source.field(val.op.a, root)) |fo| scale_off = fo;
        }
    }

    const dec1 = try source.constructors(arena, image, facts, .{ .party_count = 1 });
    const dec2 = try source.constructors(arena, image, facts, .{ .party_count = 2 });
    const per_party_count: usize = blk: {
        var c1: usize = 0;
        for (dec1.objects) |o| if (o.animation == particle_animation.int_lit) {
            c1 += 1;
        };
        break :blk c1;
    };
    const per_party = blk: {
        var c2: usize = 0;
        for (dec2.objects) |o| if (o.animation == particle_animation.int_lit) {
            c2 += 1;
        };
        break :blk c2 == 2 * per_party_count;
    };
    const decoded = try source.constructors(arena, image, facts, .{});
    var caster_row: source.ConstructorObject = undefined;
    var parts_list: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |o| {
        if (o.animation == 0) caster_row = o else if (o.animation == particle_animation.int_lit) try parts_list.append(arena, o);
    }

    const first_stores = try first.collectEvents(arena, .store);
    const band_handle = source.Value{ .call = .{ .target = 0x80121C1C, .pc = band.pc } };
    var band_slot: i32 = 0;
    for (first_stores) |st| {
        if (source.Value.eql(st.event.store.value, band_handle) and st.event.store.dest == .member) {
            band_slot = try source.helperSlot(arena, init_a, root, st.event.store.dest.member.base, .last_match);
            break;
        }
    }
    const band_en = try source.member(arena, try source.member(arena, try source.member(arena, root, band_slot), 0), 0);
    const caster_en = try source.member(arena, try source.member(arena, root, caster_row.slot.?), 28);
    const fan_slot = try source.helperSlot(arena, init_a, root, .{ .call = .{ .target = 0x8011D548, .pc = fan.pc } }, .last_match);
    const fan_en = try source.member(arena, try source.member(arena, root, fan_slot), 64);
    const wash_slot = try source.helperSlot(arena, init_a, root, .{ .call = .{ .target = 0x8011CF4C, .pc = wash_call.pc } }, .last_match);
    const node = try source.member(arena, try source.member(arena, root, caster_row.slot.?), 24);

    var aliases: std.ArrayList(source.Value) = .empty;
    for (first_stores) |st| if (source.Value.eql(st.event.store.dest, root)) try aliases.append(arena, st.event.store.value);
    const part_handle = source.Value{ .call = .{ .target = 0x801233B4, .pc = particle.pc } };
    var part_raw: source.Value = undefined;
    for (first_stores) |st| if (source.Value.eql(st.event.store.value, part_handle)) {
        part_raw = st.event.store.dest;
        break;
    };
    const part_val = try replaceAlias(arena, part_raw, aliases.items, root);
    const part_node = try source.member(arena, part_val, 24);
    const part_en = try source.member(arena, part_val, 28);

    const PhaseInfoDelta = struct {
        size: i32,
        angles: [3]i32,
        wash_ch: [3]usize,
        wash_d: [3]i32,
    };
    var pdeltas = try arena.alloc(PhaseInfoDelta, facts.phases.len);
    var band_on: usize = 0;
    var band_off: usize = 0;
    var caster_off: ?usize = null;
    var fan_off: ?usize = null;
    var part_on: usize = 0;
    var part_off: usize = 0;
    var impact_phase: usize = 0;
    var impact_end = false;
    var period: i32 = 1;
    var growth: i32 = 0;
    var rise: i32 = 0;
    var limit_v: i32 = 0;

    var wash_fields: [3]source.Value = undefined;
    for ([3]i32{ 72, 76, 80 }, 0..) |wo, wi| {
        wash_fields[wi] = try source.member(arena, try source.member(arena, root, wash_slot), wo);
    }

    for (facts.phases, res.scopes, 0..) |phase, scope, pi| {
        const scoped = try scope.forward(arena);
        const a24 = try source.fieldIncrement(arena, scoped, try source.member(arena, node, 24), &.{});
        const a26 = try source.fieldIncrement(arena, scoped, try source.member(arena, node, 26), &.{});
        const a28 = try source.fieldIncrement(arena, scoped, try source.member(arena, node, 28), &.{});
        var sstep = try source.fieldIncrement(arena, scoped, try source.member(arena, node, 20), &.{});
        const sc_stores = try scoped.collectEvents(arena, .store);
        if (sstep == 0) {
            const dst20 = try source.member(arena, node, 20);
            const dep28 = try source.member(arena, node, 28);
            for (sc_stores) |st| {
                if (source.Value.eql(st.event.store.dest, dst20) and source.containsValue(st.event.store.value, dep28)) {
                    sstep = a28;
                    break;
                }
            }
        }
        var wch = [3]usize{ 0, 1, 2 };
        var wd = [3]i32{ 0, 0, 0 };
        for (wash_fields, 0..) |wf, wi| {
            for (sc_stores) |st| {
                if (source.Value.eql(st.event.store.dest, wf) and st.event.store.value == .op and st.event.store.value.op.kind == .add and st.event.store.value.op.b == .int_lit) {
                    for (wash_fields, 0..) |wf2, ci| {
                        if (source.Value.eql(st.event.store.value.op.a, wf2)) {
                            wch[wi] = ci;
                            wd[wi] = st.event.store.value.op.b.int_lit;
                        }
                    }
                }
            }
        }
        pdeltas[pi] = .{ .size = sstep, .angles = .{ a24, a26, a28 }, .wash_ch = wch, .wash_d = wd };

        for (sc_stores) |st| {
            const s = st.event.store;
            if (source.Value.eql(s.dest, band_en) and s.value == .int_lit) {
                if (s.value.int_lit == 1) band_on = phase.index else if (s.value.int_lit == 0) band_off = phase.index;
            }
            if (source.Value.eql(s.dest, caster_en) and s.value == .int_lit and s.value.int_lit == 0) {
                caster_off = if (caster_off) |cur| @min(cur, phase.index) else phase.index;
            }
            if (source.Value.eql(s.dest, fan_en) and s.value == .int_lit and s.value.int_lit == 0) {
                fan_off = if (fan_off) |cur| @max(cur, phase.index) else phase.index;
            }
            if (source.Value.eql(s.dest, part_en) and s.value == .int_lit) {
                if (s.value.int_lit == 1) part_on = phase.index else if (s.value.int_lit == 0) part_off = phase.index;
            }
        }

        const sc_calls = try scoped.collectEvents(arena, .call);
        var has_imp = false;
        var imp_pcs: std.ArrayList(u32) = .empty;
        for (sc_calls) |cl| {
            if (cl.event.call.target == 0x800E04DC or cl.event.call.target == 0x800E1654) {
                has_imp = true;
                try imp_pcs.append(arena, cl.pc);
            }
        }
        if (has_imp) {
            impact_phase = phase.index;
            // Reachability from entry stopping at completion_site
            var reach = std.AutoHashMap(u32, void).init(arena);
            var stack: std.ArrayList(u32) = .empty;
            try stack.append(arena, scoped.entry);
            while (stack.items.len > 0) {
                const cur = stack.pop().?;
                if (reach.contains(cur) or cur == phase.completion_site.?) continue;
                try reach.put(cur, {});
                if (scoped.slotOf(cur)) |si| {
                    for (scoped.edges[si]) |nx| try stack.append(arena, nx);
                }
            }
            impact_end = !reach.contains(imp_pcs.items[0]);
        }

        const clk_v = try source.member(arena, root, facts.clock_offset);
        for (scoped.before, 0..) |ms, si| {
            const st = ms orelse continue;
            const pc = scoped.start + @as(u32, @intCast(si * 4));
            const w = try image.codeWord(pc);
            if ((w >> 26) == 0 and (w & 63) == 26 and source.Value.eql(st[(w >> 21) & 31], clk_v)) {
                const div_v = st[(w >> 16) & 31];
                if (div_v == .int_lit and div_v.int_lit > 1) period = div_v.int_lit;
            } else if ((w >> 26) == 0 and (w & 63) == 24) {
                if (source.Value.eql(st[(w >> 21) & 31], clk_v)) {
                    if (try reciprocalDivisor(image, scoped.end, pc, st[(w >> 16) & 31])) |q| period = q;
                } else if (source.Value.eql(st[(w >> 16) & 31], clk_v)) {
                    if (try reciprocalDivisor(image, scoped.end, pc, st[(w >> 21) & 31])) |q| period = q;
                }
            }
        }

        const gv = try source.fieldIncrement(arena, scoped, try source.member(arena, part_node, 20), &.{});
        if (gv != 0) growth = gv;
        const rv = try source.fieldIncrement(arena, scoped, try source.member(arena, part_val, 8), &.{});
        if (rv != 0) rise = rv;

        for (try scoped.collectEvents(arena, .branch)) |br| {
            const pnode20 = try source.member(arena, part_node, 20);
            const pred = br.event.branch.a;
            if (pred == .op and pred.op.kind == .lt and pred.op.b == .int_lit and source.containsValue(pred, pnode20)) {
                limit_v = pred.op.b.int_lit - 1;
            }
        }
    }

    var end_u: usize = 0;
    for (facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const plan = try spell.scalarPlan();
    const sc_vals = try source.sampleScalarChannels(arena, plan, @intCast(end_u), &.{ scale_off.?, opening_off.? });
    const scales = sc_vals.get(scale_off.?).?;
    const openings = sc_vals.get(opening_off.?).?;
    const tints = try source.sourceTints(spell, duration);

    const caster = try arena.alloc(assets.CompactSample, duration);
    const shared = try arena.alloc(assets.CompactSample, duration);
    const wash = try arena.alloc([3]u16, duration);
    const band_open = try arena.alloc([]i32, count);
    const band_spread = try arena.alloc([]i32, count);
    for (0..count) |i| {
        band_open[i] = try arena.alloc(i32, duration);
        band_spread[i] = try arena.alloc(i32, duration);
    }

    var size: i32 = caster_row.size.?;
    var angles = [3]i32{ 0, 0, 1 };
    var screen = [3]i32{ 0, 0, 0 };
    const coff_p = facts.phases[caster_off.?];
    const coff_end = coff_p.start.? + coff_p.updates.?;

    for (0..duration) |u| {
        if (u > 0) {
            const ui: i32 = @intCast(u);
            var pidx: usize = 0;
            for (facts.phases) |p| {
                if (ui > p.start.? and ui <= p.start.? + p.updates.?) {
                    pidx = p.index;
                    break;
                }
            }
            const d = pdeltas[pidx];
            size += d.size;
            for (0..3) |k| angles[k] += d.angles[k];
            var nxt_s: [3]i32 = undefined;
            for (0..3) |k| nxt_s[k] = screen[d.wash_ch[k]] + d.wash_d[k];
            screen = nxt_s;
        }
        const sc = scales[u] >> 12;
        caster[u] = .{
            .piece = if (u > 0 and @as(i32, @intCast(u)) < coff_end) @as(u16, @intCast(in.mapping[0])) else null,
            .position = .{ 0, 0, -70 * 4096 },
            .size = size,
            .node_angles = angles,
            .tint = tints[u],
        };
        shared[u] = .{ .scale = .{ sc, sc, sc } };

        const width = fx.truncDiv(openings[u], @intCast(count)) >> 12;
        var current = openings[u];
        for (0..count - 1) |i| {
            const ang = (current >> 12) - width;
            current = (current & 4095) | (ang << 12);
            band_open[i][u] = ang;
            band_spread[i][u] = width;
        }
        band_open[count - 1][u] = 0;
        band_spread[count - 1][u] = band_open[count - 2][u];

        wash[u] = if (u < end_u) .{
            @intCast(@max(0, screen[0] >> 12)),
            @intCast(@max(0, screen[1] >> 12)),
            @intCast(@max(0, screen[2] >> 12)),
        } else .{ 0, 0, 0 };
    }

    const anchor: assets.Anchor = if (per_party) .world else .target;
    const world_orig: ?[3]i32 = if (per_party) .{ fx.signedWord(image, 0x8016B80C), fx.signedWord(image, 0x8016B810), 0 } else null;
    const fan_stop: u16 = if (fan_off) |fo| @intCast(facts.phases[fo].start.? + facts.phases[fo].updates.?) else @intCast(end_u);
    const fan_start: u16 = if (per_party) 1 else @intCast(facts.phases[band_on].start.? + 1);
    const band_start: u16 = @intCast(facts.phases[band_on].start.? + 1);
    const band_stop: u16 = @intCast(facts.phases[band_off].start.? + facts.phases[band_off].updates.?);
    const fan_r = fan.event.call.args[2].int_lit;
    const fan_seg: u8 = @intCast(fan.event.call.args[0].int_lit);
    const fan_d: u16 = @intCast(fan.event.call.args[3].int_lit);
    const b_radius = try source.stackConstant(arena, first, band.pc, 24);
    const b_blend: assets.Blend = if (band.event.call.args[1].int_lit == 1) .additive else .subtractive;
    const b_seg: u8 = @intCast(band.event.call.args[0].int_lit);
    const b_in = try fx.stackColor(arena, first, band.pc, 28);
    const b_out = try fx.stackColor(arena, first, band.pc, 40);
    const f_in = try fx.stackColor(arena, first, fan.pc, 32);
    const f_out = try fx.stackColor(arena, first, fan.pc, 44);

    var meshes = try arena.alloc(assets.SceneMesh, 1 + count);
    meshes[0] = .{
        .kind = .fan,
        .anchor = anchor,
        .origin = world_orig,
        .track = 1,
        .start = fan_start,
        .stop = fan_stop,
        .radius = fan_r,
        .segments = fan_seg,
        .inner = f_in,
        .outer = f_out,
        .depth = fan_d,
    };
    for (0..count) |i| {
        meshes[1 + i] = .{
            .kind = .band,
            .anchor = anchor,
            .origin = world_orig,
            .track = 1,
            .start = band_start,
            .stop = band_stop,
            .radius = b_radius,
            .segments = b_seg,
            .inner = b_in,
            .outer = b_out,
            .blend = b_blend,
            .opening = band_open[i],
            .spread = band_spread[i],
        };
    }

    const imp_p = facts.phases[impact_phase];
    const impact: u16 = @intCast(imp_p.start.? + if (impact_end) imp_p.updates.? else 1);

    var tracks: std.ArrayList([]const assets.CompactSample) = .empty;
    try tracks.append(arena, caster);
    try tracks.append(arena, shared);
    var bindings: std.ArrayList(assets.SceneObject) = .empty;
    try bindings.append(arena, .{ .anchor = .caster, .track = 0 });

    var react: assets.SpellReaction = undefined;
    if (per_party) {
        const orb_p = try source.orbitRandomParameters(image, init_a, particle.pc);
        const local_x = parts_list.items[0].getInitial(0).?;
        var rotation: i32 = 0;
        const loop_a = try source.Analysis.init(arena, image, .{ .start = analysis.start, .end = analysis.end, .indirect = try analysis.indirectEdges(arena), .cut_backedges = true });
        for (try loop_a.collectEvents(arena, .store)) |st| {
            var w = try image.codeWord(st.pc);
            if ((w >> 26) != 41) w = try image.codeWord(st.pc + 4);
            if ((w >> 26) == 41 and source.sx16(w) == 68) {
                if (st.event.store.value == .op and st.event.store.value.op.kind == .add and st.event.store.value.op.b == .int_lit) {
                    rotation = st.event.store.value.op.b.int_lit;
                }
            }
        }
        const vis_u: usize = @intCast(facts.phases[part_on].start.?);
        const stop_u: usize = @intCast(facts.phases[part_off].start.? + facts.phases[part_off].updates.?);
        const anim = @as(usize, @intCast(parts_list.items[0].animation.?));
        const t2 = try arena.alloc(assets.CompactSample, duration);
        for (0..duration) |u| {
            const sc = scales[u] >> 12;
            t2[u] = .{
                .piece = if (u > vis_u and u < stop_u) try in.clipPiece(anim, u - vis_u, true) else null,
                .scale = .{ sc, sc, sc },
                .angles = .{ 0, 0, rotation * @as(i32, @intCast(u)) },
                .size = 0,
                .tint = tints[u],
            };
        }
        try tracks.append(arena, t2);
        for (0..per_party_count * 6) |i| {
            try bindings.append(arena, .{
                .anchor = .party_member,
                .member_index = @intCast(i / per_party_count),
                .track = 2,
                .position = .{ local_x, 0, 0 },
                .random_z = .{ .draw = @intCast(3 * i + 1), .modulus = @intCast(orb_p.height_range), .multiplier = -4096 },
                .random_angle = .{ .draw = @intCast(3 * i + 2), .modulus = @intCast(orb_p.angle_mod), .bias = orb_p.angle_bias },
                .random_size = .{ .draw = @intCast(3 * i), .modulus = @intCast(orb_p.size_mod), .bias = orb_p.size_bias },
            });
        }
        react = try reactions.supportReaction(arena, image, @intCast(vis_u + 1), duration);
    } else {
        for (parts_list.items) |row| {
            var tr = try arena.alloc(assets.CompactSample, duration);
            var nsz = row.size.?;
            var pos = [3]i32{ row.getInitial(0) orelse 0, row.getInitial(4) orelse 0, row.getInitial(8) orelse 0 };
            tr[0] = .{ .piece = null };
            var filled: usize = 1;
            for (1..duration) |age| {
                nsz += growth;
                if (nsz > limit_v) {
                    nsz = limit_v;
                    pos[2] += rise;
                    if (pos[2] > 0) break;
                }
                tr[age] = .{
                    .piece = try in.clipPiece(@intCast(row.animation.?), age, row.looping.? != 0),
                    .size = nsz,
                    .position = pos,
                };
                filled += 1;
            }
            const tid: u16 = @intCast(tracks.items.len);
            try tracks.append(arena, tr[0..filled]);
            try bindings.append(arena, .{
                .anchor = .target,
                .track = tid,
                .start = @intCast(@as(i32, impact) + row.delay.?),
            });
        }
        const imp_end_u: usize = @intCast(imp_p.start.? + imp_p.updates.?);
        var restarts: std.ArrayList(usize) = .empty;
        var ru: usize = impact;
        const per_u: usize = @intCast(period);
        while (ru < imp_end_u) : (ru += per_u) try restarts.append(arena, ru);
        react = try reactions.supportRestarts(arena, image, impact, duration, restarts.items);
    }

    return .{
        .group = per_party,
        .initial_draws_per_party = if (per_party) @intCast(per_party_count * 3) else null,
        .impact = impact,
        .duration = @intCast(duration),
        .initial_draws = 0,
        .center_after_reaction = false,
        .tracks = try tracks.toOwnedSlice(arena),
        .objects = try bindings.toOwnedSlice(arena),
        .cameras = try fx.sourceCameras(arena, image, facts, &.{}),
        .meshes = meshes,
        .wash = wash,
        .wash_blend = if (wash_call.event.call.args[0].int_lit == 1) .additive else .subtractive,
        .reaction = react,
    };
}
