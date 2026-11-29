//! Remaining Phase 2C-3 choreography generators (support/orbits/columns,
//! lightning/thunder, wind/shining/sleep, and soul beams/black shadow/hell) +
//! top-level `compileSpell` dispatcher across all 33 BATTLE.BIN spells.
//!
//! Python reference oracles:
//!   kit/tools/export_spell_scenes.py
//!   kit/tools/spell_scene_{support,columns,lightning,wind,soul}.py
const std = @import("std");
const actor_script = @import("actor_script.zig");
const assets = @import("battle_spell_assets.zig");
const fx = @import("battle_spell_scenes_fx.zig");
const source = @import("battle_spell_source.zig");

// =========================================================================
// Banded Support (`spell_23` Copper Flesh, `spell_30` Mother Ocean)
// =========================================================================

fn findFieldOffset(root: source.Value, val: source.Value) ?i32 {
    return source.field(val, root);
}

fn containsVal(hay: source.Value, needle: source.Value) bool {
    if (source.Value.eql(hay, needle)) return true;
    return switch (hay) {
        .op => |o| containsVal(o.a, needle) or containsVal(o.b, needle),
        .member => |m| containsVal(m.base, needle),
        .read => |r| containsVal(r.dest, needle),
        else => false,
    };
}

fn supportDelta(arena: std.mem.Allocator, scoped: source.Analysis, dest: source.Value, aliases: []const source.Value) !i32 {
    const stores = try scoped.collectEvents(arena, .store);
    var found: ?i32 = null;
    for (stores) |st| {
        const s = st.event.store;
        if (!source.Value.eql(s.dest, dest)) continue;
        if (s.value == .op and s.value.op.kind == .add and s.value.op.b == .int_lit) {
            var ok = source.Value.eql(s.value.op.a, dest);
            for (aliases) |al| if (source.Value.eql(s.value.op.a, al)) {
                ok = true;
                break;
            };
            if (!ok) continue;
            const c = s.value.op.b.int_lit;
            if (found != null and found.? != c) return error.ConditionalSupportRecurrence;
            found = c;
        }
    }
    return found orelse 0;
}

fn slotFromInit(arena: std.mem.Allocator, init_a: source.Analysis, root: source.Value, handle: source.Value) !i32 {
    const stores = try init_a.collectEvents(arena, .store);
    var owners: std.ArrayList(source.Value) = .empty;
    try owners.append(arena, root);
    for (stores) |st| if (source.Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
    var found: ?i32 = null;
    for (stores) |st| {
        if (!source.Value.eql(st.event.store.value, handle)) continue;
        for (owners.items) |own| {
            if (source.field(st.event.store.dest, own)) |sl| {
                found = sl;
            }
        }
    }
    for (owners.items) |own| {
        if (source.field(handle, own)) |sl| found = sl;
    }
    return found orelse error.UnresolvedSupportHelperBinding;
}

fn replaceAlias(arena: std.mem.Allocator, v: source.Value, aliases: []const source.Value, root: source.Value) !source.Value {
    for (aliases) |al| if (source.Value.eql(v, al)) return root;
    return switch (v) {
        .member => |m| try source.member(arena, try replaceAlias(arena, m.base, aliases, root), m.offset),
        else => v,
    };
}

pub fn bandedSupportProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer });
    const icalls = try init_a.collectEvents(arena, .call);
    var graphics: [8]struct { pc: u32, anim: i32 } = undefined;
    var ng: usize = 0;
    var band_site: ?u32 = null;
    var band_args: [4]source.Value = undefined;
    var n_band: usize = 0;
    var fan_site: ?u32 = null;
    var fan_args: [4]source.Value = undefined;
    var n_fan: usize = 0;
    var wash_site: ?u32 = null;
    var wash_mode: i32 = 0;
    var n_wash: usize = 0;

    for (icalls) |cl| {
        const tgt = cl.event.call.target;
        if (tgt == 0x801233B4) {
            if (ng < 8) graphics[ng] = .{ .pc = cl.pc, .anim = cl.event.call.args[1].int_lit };
            ng += 1;
        } else if (tgt == 0x80121C1C) {
            band_site = cl.pc;
            band_args = cl.event.call.args;
            n_band += 1;
        } else if (tgt == 0x8011D548) {
            fan_site = cl.pc;
            fan_args = cl.event.call.args;
            n_fan += 1;
        } else if (tgt == 0x8011CF4C) {
            wash_site = cl.pc;
            wash_mode = cl.event.call.args[0].int_lit;
            n_wash += 1;
        }
    }
    if (ng != 2 or graphics[0].anim != 0 or (graphics[1].anim != 3 and graphics[1].anim != 6) or n_band != 1 or n_fan != 1 or n_wash != 1) {
        return null;
    }

    const res = try source.analyze(arena, image, in.initializer);
    const facts = res.facts;
    const analysis = res.analysis;
    const root = source.Value{ .global_addr = facts.state_global };
    const first = try source.Analysis.init(arena, image, .{ .start = in.initializer, .cut_backedges = true });
    const f_branches = try first.collectEvents(arena, .branch);
    var count: usize = 0;
    for (f_branches) |br| {
        if (br.event.branch.taken <= band_site.? and band_site.? <= br.pc) {
            const clp = try source.countedLoop(arena, first, br.event.branch.taken, br.event.branch.not_taken, br.event.branch.op, 6);
            count = clp.count;
            break;
        }
    }

    var opening_off: ?i32 = null;
    for (analysis.before, 0..) |mstate, slot_i| {
        const st = mstate orelse continue;
        const pc = analysis.start + @as(u32, @intCast(slot_i * 4));
        const w = try image.word(pc);
        if ((w >> 26) == 0 and (w & 63) == 26) {
            const rt = st[(w >> 16) & 31];
            if (rt == .int_lit and rt.int_lit == @as(i32, @intCast(count))) {
                if (findFieldOffset(root, st[(w >> 21) & 31])) |fo| opening_off = fo;
            }
        }
    }

    var draw_sites: std.ArrayList(u32) = .empty;
    for (try analysis.collectEvents(arena, .call)) |cl| {
        if (cl.event.call.target == 0x80121ED8) try draw_sites.append(arena, cl.pc);
    }
    var scale_off: ?i32 = null;
    for (try analysis.collectEvents(arena, .store)) |st| {
        var w = try image.word(st.pc);
        if ((w >> 26) != 43) w = try image.word(st.pc + 4);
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
            if (findFieldOffset(root, val.op.a)) |fo| scale_off = fo;
        }
    }

    const dec1 = try source.constructors(arena, image, facts, .{ .party_count = 1 });
    const dec2 = try source.constructors(arena, image, facts, .{ .party_count = 2 });
    const per_party_count: usize = blk: {
        var c1: usize = 0;
        for (dec1.objects) |o| if (o.animation == graphics[1].anim) {
            c1 += 1;
        };
        break :blk c1;
    };
    const per_party = blk: {
        var c2: usize = 0;
        for (dec2.objects) |o| if (o.animation == graphics[1].anim) {
            c2 += 1;
        };
        break :blk c2 == 2 * per_party_count;
    };
    const decoded = try source.constructors(arena, image, facts, .{});
    var caster_row: source.ConstructorObject = undefined;
    var parts_list: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |o| {
        if (o.animation == 0) caster_row = o else if (o.animation == graphics[1].anim) try parts_list.append(arena, o);
    }

    const first_stores = try first.collectEvents(arena, .store);
    const band_handle = source.Value{ .call = .{ .target = 0x80121C1C, .pc = band_site.? } };
    var band_slot: i32 = 0;
    for (first_stores) |st| {
        if (source.Value.eql(st.event.store.value, band_handle) and st.event.store.dest == .member) {
            band_slot = try slotFromInit(arena, init_a, root, st.event.store.dest.member.base);
            break;
        }
    }
    const band_en = try source.member(arena, try source.member(arena, try source.member(arena, root, band_slot), 0), 0);
    const caster_en = try source.member(arena, try source.member(arena, root, caster_row.slot.?), 28);
    const fan_slot = try slotFromInit(arena, init_a, root, .{ .call = .{ .target = 0x8011D548, .pc = fan_site.? } });
    const fan_en = try source.member(arena, try source.member(arena, root, fan_slot), 64);
    const wash_slot = try slotFromInit(arena, init_a, root, .{ .call = .{ .target = 0x8011CF4C, .pc = wash_site.? } });
    const node = try source.member(arena, try source.member(arena, root, caster_row.slot.?), 24);

    var aliases: std.ArrayList(source.Value) = .empty;
    for (first_stores) |st| if (source.Value.eql(st.event.store.dest, root)) try aliases.append(arena, st.event.store.value);
    const part_handle = source.Value{ .call = .{ .target = 0x801233B4, .pc = graphics[1].pc } };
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

    var barriers = try arena.alloc(u32, facts.cases.len);
    for (facts.cases, 0..) |c, ci| barriers[ci] = c.entry;
    var wash_fields: [3]source.Value = undefined;
    for ([3]i32{ 72, 76, 80 }, 0..) |wo, wi| {
        wash_fields[wi] = try source.member(arena, try source.member(arena, root, wash_slot), wo);
    }

    for (facts.phases, 0..) |phase, pi| {
        const entry = facts.entryForPhase(phase.index).?;
        var b_sub: std.ArrayList(u32) = .empty;
        for (barriers) |b| if (b != entry) try b_sub.append(arena, b);
        const scoped = try source.Analysis.init(arena, image, .{
            .start = analysis.start,
            .end = analysis.end,
            .indirect = try analysis.indirectEdges(arena),
            .entry = entry,
            .initial = analysis.before[analysis.slotOf(entry).?],
            .barriers = b_sub.items,
            .cut_backedges = true,
        });
        const a24 = try supportDelta(arena, scoped, try source.member(arena, node, 24), &.{});
        const a26 = try supportDelta(arena, scoped, try source.member(arena, node, 26), &.{});
        const a28 = try supportDelta(arena, scoped, try source.member(arena, node, 28), &.{});
        var sstep = try supportDelta(arena, scoped, try source.member(arena, node, 20), &.{});
        const sc_stores = try scoped.collectEvents(arena, .store);
        if (sstep == 0) {
            const dst20 = try source.member(arena, node, 20);
            const dep28 = try source.member(arena, node, 28);
            for (sc_stores) |st| {
                if (source.Value.eql(st.event.store.dest, dst20) and containsVal(st.event.store.value, dep28)) {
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
            try stack.append(arena, entry);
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
            const w = try image.word(pc);
            if ((w >> 26) == 0 and (w & 63) == 26 and source.Value.eql(st[(w >> 21) & 31], clk_v)) {
                const div_v = st[(w >> 16) & 31];
                if (div_v == .int_lit and div_v.int_lit > 1) period = div_v.int_lit;
            }
        }

        const gv = try supportDelta(arena, scoped, try source.member(arena, part_node, 20), &.{});
        if (gv != 0) growth = gv;
        const rv = try supportDelta(arena, scoped, try source.member(arena, part_val, 8), &.{});
        if (rv != 0) rise = rv;

        for (try scoped.collectEvents(arena, .branch)) |br| {
            const pnode20 = try source.member(arena, part_node, 20);
            const pred = br.event.branch.a;
            if (pred == .op and pred.op.kind == .lt and pred.op.b == .int_lit and containsVal(pred, pnode20)) {
                limit_v = pred.op.b.int_lit - 1;
            }
        }
    }

    var end_u: usize = 0;
    for (facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const plan = try source.scalarChannels(arena, facts, analysis, &.{});
    const sc_vals = try source.sampleScalarChannels(arena, plan, @intCast(end_u), &.{ scale_off.?, opening_off.? });
    const scales = sc_vals.get(scale_off.?).?;
    const openings = sc_vals.get(opening_off.?).?;
    const tints = try source.sourceTints(arena, image, in.initializer, duration);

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
    const world_orig: ?[3]i32 = if (per_party) .{ fx.signedWord(image.body, 0x8016B80C), fx.signedWord(image.body, 0x8016B810), 0 } else null;
    const fan_stop: u16 = if (fan_off) |fo| @intCast(facts.phases[fo].start.? + facts.phases[fo].updates.?) else @intCast(end_u);
    const fan_start: u16 = if (per_party) 1 else @intCast(facts.phases[band_on].start.? + 1);
    const band_start: u16 = @intCast(facts.phases[band_on].start.? + 1);
    const band_stop: u16 = @intCast(facts.phases[band_off].start.? + facts.phases[band_off].updates.?);
    const fan_r = fan_args[2].int_lit;
    const fan_seg: u8 = @intCast(fan_args[0].int_lit);
    const fan_d: u16 = @intCast(fan_args[3].int_lit);
    const b_radius = try source.stackConstant(arena, first, band_site.?, 24);
    const b_blend: assets.Blend = if (band_args[1].int_lit == 1) .additive else .subtractive;
    const b_seg: u8 = @intCast(band_args[0].int_lit);
    const b_in = [3]u16{
        @intCast(try source.stackConstant(arena, first, band_site.?, 28)),
        @intCast(try source.stackConstant(arena, first, band_site.?, 32)),
        @intCast(try source.stackConstant(arena, first, band_site.?, 36)),
    };
    const b_out = [3]u16{
        @intCast(try source.stackConstant(arena, first, band_site.?, 40)),
        @intCast(try source.stackConstant(arena, first, band_site.?, 44)),
        @intCast(try source.stackConstant(arena, first, band_site.?, 48)),
    };
    const f_in = [3]u16{
        @intCast(try source.stackConstant(arena, first, fan_site.?, 32)),
        @intCast(try source.stackConstant(arena, first, fan_site.?, 36)),
        @intCast(try source.stackConstant(arena, first, fan_site.?, 40)),
    };
    const f_out = [3]u16{
        @intCast(try source.stackConstant(arena, first, fan_site.?, 44)),
        @intCast(try source.stackConstant(arena, first, fan_site.?, 48)),
        @intCast(try source.stackConstant(arena, first, fan_site.?, 52)),
    };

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
        const orb_p = try source.orbitRandomParameters(image, init_a, graphics[1].pc);
        const local_x = parts_list.items[0].getInitial(0).?;
        var rotation: i32 = 0;
        const loop_a = try source.Analysis.init(arena, image, .{ .start = analysis.start, .end = analysis.end, .indirect = try analysis.indirectEdges(arena), .cut_backedges = true });
        for (try loop_a.collectEvents(arena, .store)) |st| {
            var w = try image.word(st.pc);
            if ((w >> 26) != 41) w = try image.word(st.pc + 4);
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
                .piece = if (u > vis_u and u < stop_u) try fx.clipPiece(in.section, anim, u - vis_u, in.mapping, in.pieces, true) else null,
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
        react = try fx.supportReaction(arena, image.body, @intCast(vis_u + 1), duration);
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
                    .piece = try fx.clipPiece(in.section, @intCast(row.animation.?), age, in.mapping, in.pieces, row.looping.? != 0),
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
        react = try fx.supportRestarts(arena, image.body, impact, duration, restarts.items);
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
        .cameras = try fx.sourceCameras(arena, image.body, facts, &.{}),
        .meshes = meshes,
        .wash = wash,
        .wash_blend = if (wash_mode == 1) .additive else .subtractive,
        .reaction = react,
    };
}

// =========================================================================
// Healing Orbits + Drops/Water/Rain (`spell_9`, `spell_11`, `spell_12`)
// =========================================================================

pub fn healingOrbitsProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer });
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

    const res = try source.analyze(arena, image, in.initializer);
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
    var barriers = try arena.alloc(u32, facts.cases.len);
    for (facts.cases, 0..) |c, ci| barriers[ci] = c.entry;
    for (facts.phases, 0..) |ph, pi| {
        const entry = facts.entryForPhase(ph.index).?;
        var b_sub: std.ArrayList(u32) = .empty;
        for (barriers) |b| if (b != entry) try b_sub.append(arena, b);
        const scoped = try source.Analysis.init(arena, image, .{
            .start = analysis.start,
            .end = analysis.end,
            .indirect = try analysis.indirectEdges(arena),
            .entry = entry,
            .initial = analysis.before[analysis.slotOf(entry).?],
            .barriers = b_sub.items,
            .cut_backedges = true,
        });
        pdeltas[pi] = .{
            .csz = try supportDelta(arena, scoped, caster_sz, &.{}),
            .h = try supportDelta(arena, scoped, height_v, &.{}),
            .w = .{
                try supportDelta(arena, scoped, wch[0], &wch),
                try supportDelta(arena, scoped, wch[1], &wch),
                try supportDelta(arena, scoped, wch[2], &wch),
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

    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const scales = try source.sourceScales(arena, image, in.initializer, duration, scale_offs);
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
                rain_cnt = (try source.countedLoop(arena, try source.Analysis.init(arena, image, .{ .start = in.initializer, .cut_backedges = true }), br.event.branch.taken, br.event.branch.not_taken, br.event.branch.op, 6)).count;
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
            .roots = try assets.squareRoots(arena, image.body, f_radius * f_radius),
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
        try fx.supportReaction(arena, image.body, @intCast(facts.phases[4].start.? + 1), duration)
    else if (per_party)
        try fx.supportReaction(arena, image.body, impact, duration)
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
// Scheduled Columns (`spell_33`) & Rising Column (`spell_21`)
// =========================================================================

pub fn scheduledColumnsProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer });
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

    const res = try source.analyze(arena, image, in.initializer);
    const phases = res.facts.phases;
    var end_u: usize = 0;
    for (phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const start_u: usize = @intCast(phases[3].start.? + 1);
    const p4s: usize = @intCast(phases[4].start.?);
    const impact: u16 = @intCast(p4s + 1);

    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const scale_tr = try source.sourceScales(arena, image, in.initializer, duration, null);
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
        .reaction = try fx.supportRestarts(arena, image.body, @intCast(start_u), duration, restarts.items),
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
            .roots = try assets.squareRoots(arena, image.body, @as(usize, radius) * @as(usize, radius)),
            .color = .{ 127, 127, 127 },
        },
    };
}

pub fn risingColumnProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer });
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

    const res = try source.analyze(arena, image, in.initializer);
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

    const tints = try source.sourceTints(arena, image, in.initializer, duration);
    const scales = try source.sourceScales(arena, image, in.initializer, duration, null);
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
        .reaction = try fx.supportRestarts(arena, image.body, impact, duration, restarts.items),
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
            .roots = try assets.squareRoots(arena, image.body, @as(usize, radius) * @as(usize, radius)),
            .color = .{ 127, 127, 127 },
        },
    };
}

// =========================================================================
// Lightning (`spell_17, 18, 19, 20`) & Thunder God (`spell_32`)
// =========================================================================

pub fn thunderProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x8010F440) return null;
    try fx.checkHash(image, 0x8010F440, 0x8010F8DC, "8b68c0ffb6e3dd7c5376c5bb97e31f3c96e1b5cd142f464163ae0a82eb11c68e");
    try fx.checkHash(image, 0x8010F8DC, 0x80110308, "26368a0891a5e244c6e8940fa3dfc1bc7097316c5523dd89547017d7a0689ecd");

    const res = try source.analyze(arena, image, in.initializer);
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

    var clo = try fx.lightningClones(arena, in.pieces, in.mapping, res.facts.phases, g0.items, -70, 16, duration, 129, .world, origin, null);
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
    const react = try fx.buildRestartedReaction(arena, image.body, 0x8016F150, 357, &starts, true, true);

    const ems = try arena.alloc(assets.Emitter, 2);
    ems[0] = .{
        .kind = .lightning_bolts,
        .start = 177,
        .stop = @intCast(end_u),
        .count = 8,
        .spawn_at = spawn_at,
        .flight_stop = @intCast(end_u),
        .radius = 2,
        .roots = try assets.squareRoots(arena, image.body, 4),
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
        .roots = try assets.squareRoots(arena, image.body, 6400),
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

pub fn lightningProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer, .cut_backedges = true });
    const icalls = try init_a.collectEvents(arena, .call);
    var gfxs: [5]i32 = undefined;
    var ng: usize = 0;
    for (icalls) |cl| if (cl.event.call.target == 0x801233B4) {
        if (ng < 5) gfxs[ng] = cl.event.call.args[1].int_lit;
        ng += 1;
    };
    if (ng != 4 or gfxs[0] != 0 or gfxs[1] != 9 or gfxs[2] != 10 or gfxs[3] != 2) return null;

    const res = try source.analyze(arena, image, in.initializer);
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

    var barriers = try arena.alloc(u32, res.facts.cases.len);
    for (res.facts.cases, 0..) |c, ci| barriers[ci] = c.entry;
    var flight_phase: usize = 0;
    var impact_phase: usize = 0;
    var target_phase: usize = 0;
    var strike_phase: usize = 0;
    for (res.facts.phases) |ph| {
        const entry = res.facts.entryForPhase(ph.index).?;
        var b_sub: std.ArrayList(u32) = .empty;
        for (barriers) |b| if (b != entry) try b_sub.append(arena, b);
        const scoped = try source.Analysis.init(arena, image, .{
            .start = res.analysis.start,
            .end = res.analysis.end,
            .indirect = try res.analysis.indirectEdges(arena),
            .entry = entry,
            .initial = res.analysis.before[res.analysis.slotOf(entry).?],
            .barriers = b_sub.items,
            .cut_backedges = true,
        });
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

    var clo = try fx.lightningClones(arena, in.pieces, in.mapping, phases, g0.items, clone_limit, clone_turn, duration, switch_u, w_anch, w_orig, w_until);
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

    const r_raw = try fx.reactionTrack(arena, image.body, resp_addr);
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
        .reaction = .{ .start = r_start, .release = r_raw.release, .offsets = r_raw.offsets, .flash_frames = r_raw.flash_frames },
        .emitter = .{
            .kind = .lightning_bolts,
            .start = min_sp,
            .stop = @intCast(end_u),
            .count = @intCast(spawn_at.len),
            .spawn_at = spawn_at,
            .flight_stop = if (repeating) @intCast(end_u) else impact,
            .radius = @intCast(l_radius),
            .roots = try assets.squareRoots(arena, image.body, l_radius * l_radius),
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

pub fn arrangedLightningProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer, .cut_backedges = true });
    var gfxs: [7]i32 = undefined;
    var ng: usize = 0;
    var wash_pc: u32 = 0;
    for (try init_a.collectEvents(arena, .call)) |cl| {
        if (cl.event.call.target == 0x801233B4) {
            if (ng < 7) gfxs[ng] = cl.event.call.args[1].int_lit;
            ng += 1;
        } else if (cl.event.call.target == 0x8011CF4C) wash_pc = cl.pc;
    }
    if (ng != 7 or gfxs[0] != 0 or gfxs[1] != 9 or gfxs[2] != 7 or gfxs[3] != 10 or gfxs[4] != 8 or gfxs[5] != 2 or gfxs[6] != 1) return null;

    const res = try source.analyze(arena, image, in.initializer);
    const phases = res.facts.phases;
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var g0: std.ArrayList(source.ConstructorObject) = .empty;
    var g9: std.ArrayList(source.ConstructorObject) = .empty;
    var g7: std.ArrayList(source.ConstructorObject) = .empty;
    for (decoded.objects) |o| {
        if (o.animation == 0) try g0.append(arena, o) else if (o.animation == 9) try g9.append(arena, o) else if (o.animation == 7) try g7.append(arena, o);
    }

    const root = source.Value{ .global_addr = res.facts.state_global };
    const wash_slot = try slotFromInit(arena, init_a, root, .{ .call = .{ .target = 0x8011CF4C, .pc = wash_pc } });
    const w80 = try source.member(arena, try source.member(arena, root, wash_slot), 80);
    var barriers = try arena.alloc(u32, res.facts.cases.len);
    for (res.facts.cases, 0..) |c, ci| barriers[ci] = c.entry;
    var wsteps = try arena.alloc(i32, phases.len);
    for (phases, 0..) |ph, pi| {
        const entry = res.facts.entryForPhase(ph.index).?;
        var b_sub: std.ArrayList(u32) = .empty;
        for (barriers) |b| if (b != entry) try b_sub.append(arena, b);
        const scoped = try source.Analysis.init(arena, image, .{
            .start = res.analysis.start,
            .end = res.analysis.end,
            .indirect = try res.analysis.indirectEdges(arena),
            .entry = entry,
            .initial = res.analysis.before[res.analysis.slotOf(entry).?],
            .barriers = b_sub.items,
            .cut_backedges = true,
        });
        wsteps[pi] = try supportDelta(arena, scoped, w80, &.{});
    }

    var end_u: usize = 0;
    for (phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const switch_u: usize = @intCast(phases[2].start.? + 1);
    const impact: u16 = @intCast(phases[phases.len - 1].start.? + 1);
    const clone_limit = source.sx16(try image.word(0x8010E118));
    const clone_turn = source.sx16(try image.word(0x8010DDC4));

    var clo = try fx.lightningClones(arena, in.pieces, in.mapping, phases, g0.items, clone_limit, clone_turn, duration, switch_u, .target, null, null);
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
    var spark_id: u16 = 0;
    var pulse_id: u16 = 0;

    for (heads.items, 0..) |row, idx| {
        const big = idx >= g9.items.len;
        const sp: u16 = @intCast(phases[if (big) 3 else 2].start.? + 1 + row.delay.?);
        spawn_at[idx] = sp;
        if (sp < min_sp) min_sp = sp;
        fixed_pos[idx] = .{ row.getInitial(0) orelse 0, row.getInitial(4) orelse 0, row.getInitial(8) orelse 0 };
        const ang68 = row.getInitial(68).?;
        const items3 = [_]struct { p: assets.ParticlePart, a: usize }{
            .{ .p = .primary, .a = @intCast(row.animation.?) },
            .{ .p = .spark, .a = if (big) 8 else 10 },
            .{ .p = .pulse, .a = if (big) 1 else 2 },
        };
        for (items3) |it3| {
            const tid: u16 = @intCast(clo.tracks.items.len);
            if (it3.p != .pulse) {
                const tr = try arena.alloc(assets.CompactSample, duration);
                for (0..duration) |u| tr[u] = .{ .piece = try fx.clipPiece(in.section, it3.a, u, in.mapping, in.pieces, true), .angles = .{ 0, 0, ang68 } };
                try clo.tracks.append(arena, tr);
            } else {
                const tr = try arena.alloc(assets.CompactSample, 1);
                tr[0] = .{ .piece = try fx.clipPiece(in.section, it3.a, 0, in.mapping, in.pieces, true), .angles = .{ 0, 0, ang68 } };
                try clo.tracks.append(arena, tr);
            }
            try clo.bindings.append(arena, .{ .anchor = .target, .track = tid, .particle_index = @intCast(idx), .particle_part = it3.p });
            if (it3.p == .spark) spark_id = tid;
            if (it3.p == .pulse) pulse_id = tid;
        }
    }

    var unres: std.ArrayList(source.FlashCamResolve) = .empty;
    for (res.facts.camera_schedule) |c| {
        if (c.at == null) try unres.append(arena, .{ .site = c.site, .updates_at = .empty });
    }
    _ = try source.screenFlashes(arena, image, in.initializer, unres.items);
    var cams: std.ArrayList(assets.CameraEvent) = .empty;
    for (res.facts.camera_schedule) |c| {
        const t_obj = try @import("battle_unites.zig").readInterpretedCameraBlock(image.body, c.block);
        if (c.at) |v| {
            try cams.append(arena, .{ .at = @intCast(v), .updates = @intCast(c.updates), .target = assets.cameraTarget(t_obj) });
        } else {
            for (unres.items) |ur| if (ur.site == c.site) {
                for (ur.updates_at.items) |at| try cams.append(arena, .{ .at = @intCast(at), .updates = @intCast(c.updates), .target = assets.cameraTarget(t_obj) });
            };
        }
    }

    const r_raw = try fx.reactionTrack(arena, image.body, 0x8016F150);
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
        .reaction = .{
            .start = @intCast(phases[3].start.? + @as(i32, @intCast((try image.word(0x8010DF7C)) & 0xFFFF))),
            .release = r_raw.release,
            .offsets = r_raw.offsets,
            .flash_frames = r_raw.flash_frames,
        },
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
            .roots = try assets.squareRoots(arena, image.body, 4),
            .min_z = heads.items[0].getInitial(8).? >> 12,
            .velocity_z = heads.items[0].getInitial(20).?,
            .color = .{ 127, 127, 127 },
            .spark_track = spark_id,
            .pulse_track = pulse_id,
            .spark_life_min = @intCast((try image.word(0x8010E178)) & 0xFFFF),
            .spark_life_range = 0,
            .pulse_life = @intCast((try image.word(0x8010E178)) & 0xFFFF),
            .pulse_fade_at = @intCast(((try image.word(0x80120814)) & 0xFFFF) - 1),
            .pulse_grow = source.sx16(try image.word(0x80120830)),
            .pulse_shrink = -source.sx16(try image.word(0x80120844)),
        },
    };
}

pub fn contractingLightningProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer, .cut_backedges = true });
    var gfxs: [7]i32 = undefined;
    var ng: usize = 0;
    for (try init_a.collectEvents(arena, .call)) |cl| if (cl.event.call.target == 0x801233B4) {
        if (ng < 7) gfxs[ng] = cl.event.call.args[1].int_lit;
        ng += 1;
    };
    if (ng != 6 or gfxs[0] != 0 or gfxs[1] != 9 or gfxs[2] != 9 or gfxs[3] != 8 or gfxs[4] != 3 or gfxs[5] != 2) return null;

    const res = try source.analyze(arena, image, in.initializer);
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

    const col_motion = try source.columnMotion(arena, image, res.facts);
    var hkeys = try arena.alloc(i32, col_motion.columns.len);
    for (col_motion.columns, 0..) |cb, i| hkeys[i] = cb.keys[@backingInt(source.ColumnParam.lower_height)];
    const hsamples = try source.sampleScalarChannels(arena, col_motion.plan, null, hkeys);

    const scale_field: i32 = @intCast((try image.word(0x8010F1DC)) & 0xFFFF);
    const splan = try source.scalarChannels(arena, res.facts, res.analysis, &.{});
    const scales = (try source.sampleScalarChannels(arena, splan, null, &.{scale_field})).get(scale_field).?;

    var clo = try fx.lightningClones(arena, in.pieces, in.mapping, phases, g0.items, source.sx16(try image.word(0x8010EFB4)), source.sx16(try image.word(0x8010EB20)), duration, duration, .target, null, null);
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
    for (g9.items, 0..) |row, index| {
        const sp: u16 = @intCast(phases[2].start.? + 1 + row.delay.?);
        spawn_at[index] = sp;
        if (sp < min_sp) min_sp = sp;
        fixed_pos[index] = .{ row.getInitial(0) orelse 0, row.getInitial(4) orelse 0, row.getInitial(8) orelse 0 };
        const ang68 = row.getInitial(68).?;
        const p3 = [_]struct { p: assets.ParticlePart, a: usize }{
            .{ .p = .primary, .a = @intCast(row.animation.?) },
            .{ .p = .spark, .a = 3 },
            .{ .p = .pulse, .a = 2 },
        };
        for (p3) |it3| {
            const tid: u16 = @intCast(clo.tracks.items.len);
            if (it3.p != .pulse) {
                const tr = try arena.alloc(assets.CompactSample, duration);
                for (0..duration) |u| tr[u] = .{ .piece = try fx.clipPiece(in.section, it3.a, u, in.mapping, in.pieces, true), .angles = .{ 0, 0, ang68 } };
                try clo.tracks.append(arena, tr);
            } else {
                const tr = try arena.alloc(assets.CompactSample, 1);
                tr[0] = .{ .piece = try fx.clipPiece(in.section, it3.a, 0, in.mapping, in.pieces, true), .angles = .{ 0, 0, ang68 } };
                try clo.tracks.append(arena, tr);
            }
            if (it3.p == .spark) {
                const sp_tid: u16 = @intCast(clo.tracks.items.len);
                const str = try arena.alloc(assets.CompactSample, duration);
                for (0..duration) |u| {
                    const sc = scales[u] >> 12;
                    str[u] = .{ .scale = .{ sc, sc, 4096 }, .size = sc, .angles = .{ 0, 0, ang68 } };
                }
                try clo.tracks.append(arena, str);
                try clo.bindings.append(arena, .{ .anchor = .target, .track = sp_tid, .piece_track = tid, .particle_index = @intCast(index), .particle_part = .spark });
            } else {
                try clo.bindings.append(arena, .{ .anchor = .target, .track = tid, .particle_index = @intCast(index), .particle_part = it3.p });
            }
        }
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
    const react = try fx.buildRestartedReaction(arena, image.body, 0x8016F150, @intCast(restarts.items[0]), restarts.items, true, false);
    const st_track_id = clo.bindings.items[8].track;
    const pl_track_id = clo.bindings.items[9].track;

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
            .roots = try assets.squareRoots(arena, image.body, 4),
            .min_z = g9.items[0].getInitial(8).? >> 12,
            .velocity_z = g9.items[0].getInitial(20).?,
            .color = .{ 127, 127, 127 },
            .spark_track = st_track_id,
            .pulse_track = pl_track_id,
            .spark_life_min = @intCast((try image.word(0x8010F0B4)) & 0xFFFF),
            .spark_life_range = 0,
            .pulse_life = @intCast((try image.word(0x8010F0FC)) & 0xFFFF),
            .pulse_fade_at = @intCast(((try image.word(0x80120814)) & 0xFFFF) - 1),
            .pulse_grow = source.sx16(try image.word(0x80120830)),
            .pulse_shrink = -source.sx16(try image.word(0x80120844)),
        },
    };
}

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

fn windReaction(arena: std.mem.Allocator, main_body: []const u8, start: u16) !assets.SpellReaction {
    var cursor: u32 = 0x8016F088;
    var offset = [2]i16{ 0, 0 };
    var color = assets.ReactionTint{ 128, 128, 128 };
    var white = false;
    var offsets: std.ArrayList([2]i16) = .empty;
    var tints: std.ArrayList(assets.ReactionTint) = .empty;
    var flashes: std.ArrayList(?u8) = .empty;
    for (0..32) |_| {
        const op = fx.readI16(main_body, cursor);
        if (op == 0) {
            const rel: u16 = @intCast(offsets.items.len - 1);
            return .{
                .start = start,
                .release = rel,
                .animation = 1,
                .offsets = try arena.dupe([2]i16, offsets.items[1..]),
                .tints = try arena.dupe(assets.ReactionTint, tints.items[1..]),
                .flash_frames = try arena.dupe(?u8, flashes.items[1..]),
            };
        }
        const length: usize = actor_script.op_len_hw[@intCast(op)] orelse return error.UnsupportedWindReactionOp;
        if (op == 3) {
            const cnt: usize = @intCast(fx.readI16(main_body, cursor + 2));
            for (0..cnt) |_| {
                try offsets.append(arena, offset);
                try tints.append(arena, color);
                try flashes.append(arena, if (white) 3 else null);
            }
        } else if (op == 25) {
            offset = .{ fx.readI16(main_body, cursor + 4), fx.readI16(main_body, cursor + 6) };
        } else if (op == 41) {
            color = .{
                @intCast(fx.readI16(main_body, cursor + 2)),
                @intCast(fx.readI16(main_body, cursor + 4)),
                @intCast(fx.readI16(main_body, cursor + 6)),
            };
        } else if (op == 38) {
            white = true;
        } else if (op == 39) {
            white = false;
        }
        cursor += @intCast(length * 2);
    }
    return error.UnterminatedWindReaction;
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

pub fn stormAndShreddingProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer, .cut_backedges = true });
    var has_strip = false;
    var n_gfx: usize = 0;
    for (try init_a.collectEvents(arena, .call)) |cl| {
        if (cl.event.call.target == 0x80125958) has_strip = true else if (cl.event.call.target == 0x801233B4) n_gfx += 1;
    }
    if (!has_strip or n_gfx != 1) return null;

    const res = try source.analyze(arena, image, in.initializer);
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
            .reaction = try windReaction(arena, image.body, 171),
        };
    } else if (rows.len == 16) {
        const tints = try source.sourceTints(arena, image, in.initializer, duration);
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
            .reaction = try windReaction(arena, image.body, 163),
        };
    }
    return null;
}

pub fn healingTrailProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    const init_a = try source.Analysis.init(arena, image, .{ .start = in.initializer, .cut_backedges = true });
    var gfxs: [3]i32 = undefined;
    var ng: usize = 0;
    for (try init_a.collectEvents(arena, .call)) |cl| if (cl.event.call.target == 0x801233B4) {
        if (ng < 3) gfxs[ng] = cl.event.call.args[1].int_lit;
        ng += 1;
    };
    if (ng != 2 or gfxs[0] != 0 or gfxs[1] != 1) return null;

    const res = try source.analyze(arena, image, in.initializer);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    var n1: usize = 0;
    for (decoded.objects) |o| if (o.animation == 1) {
        n1 += 1;
    };
    if (n1 != 30 or res.facts.phases.len != 4) return null;

    const col_plan = try source.columnMotion(arena, image, res.facts);
    const cb = col_plan.columns[0];
    const req_ck = [_]i32{
        cb.keys[@backingInt(source.ColumnParam.lower_height)],
        cb.keys[@backingInt(source.ColumnParam.scale_x)],
        cb.keys[@backingInt(source.ColumnParam.scale_y)],
        cb.keys[@backingInt(source.ColumnParam.scale_z)],
    };
    const mot = try source.sampleScalarChannels(arena, col_plan.plan, null, &req_ck);
    const splan = try source.scalarChannels(arena, res.facts, res.analysis, &.{});
    const scalars = try source.sampleScalarChannels(arena, splan, null, &.{ 168, 172, 176 });

    var end_u: usize = 0;
    for (res.facts.phases) |p| end_u += @intCast(p.updates.?);
    const duration = end_u + 1;
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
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
        .reaction = try fx.supportReaction(arena, image.body, 193, duration),
    };
}

pub fn sleepProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !assets.SceneProgram {
    try fx.checkHash(image, 0x80108B80, 0x80109358, "6e0e0f11429b116737e1d492594460dcc2a40aa5b025427a0be8b5f33879a361");
    try fx.checkHash(image, 0x80123054, 0x8012325C, "58a13fa99dbcfd38a2ec6432213121a6a1ec23e8e420f75f9607f50d952b7cbe");
    try fx.checkHash(image, 0x80122AAC, 0x80122EB0, "ccb3723d1fba461b4572f27feaa4c6d0f5c661fe0d69483c414b84d1c9e35094");

    const res = try source.analyze(arena, image, in.initializer);
    const duration: usize = 417;
    const tints = try source.sourceTints(arena, image, in.initializer, duration);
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
            .roots = try assets.squareRoots(arena, image.body, 40000),
            .scale_track = 1,
            .life_max = 180,
            .color = .{ 127, 127, 127 },
        },
    };
}

pub fn shiningProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x8010B06C) return null;
    try fx.checkHash(image, 0x8010B06C, 0x8010B404, "83943da5e9271fb4d0facbe043a5eab09363d54dcc1178f98cc1b1134dd8d640");
    try fx.checkHash(image, 0x8010B404, 0x8010BFD8, "a6e87e91c750716bf1e20f803897e48c97249e5db73c64cb05547c8b4a7fc9a3");

    const res = try source.analyze(arena, image, in.initializer);
    const decoded = try source.constructors(arena, image, res.facts, .{});
    const cols = try source.columnConstructors(arena, image, res.facts);
    const duration: usize = 385;
    const party = [3]i32{ 128, 0, 0 };
    const enemy = [3]i32{ -128, 0, 0 };
    const tints = try source.sourceTints(arena, image, in.initializer, duration);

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
    const react = try fx.buildRestartedReaction(arena, image.body, 0x8016F1CC, 161, &restarts, true, false);
    const ally_base = try fx.supportReaction(arena, image.body, 0, 1);
    var ally = try fx.supportRestarts(arena, image.body, 161, duration, &restarts);
    const ally_len = 305 + ally_base.offsets.len - 161;
    ally.offsets = ally.offsets[0..ally_len];
    ally.tints = ally.tints[0..ally_len];
    ally.flash_frames = ally.flash_frames[0..ally_len];

    var g1_delays: std.ArrayList(usize) = .empty;
    var g3_spawn: std.ArrayList(u16) = .empty;
    for (decoded.objects) |r| {
        if (r.animation == 1) try g1_delays.append(arena, @intCast(r.delay.?));
        if (r.animation == 3) try g3_spawn.append(arena, @intCast(161 + r.delay.?));
    }
    const pulses = try fx.pulseEvents(arena, g1_delays.items, 160, 160, 48, true);

    const ems = try arena.alloc(assets.Emitter, 3);
    ems[0] = .{ .kind = .orbiting_sprites, .start = 161, .spawn_stop = 199, .stop = 320, .count = 20, .particle_start = 0, .radius = 50, .roots = try assets.squareRoots(arena, image.body, 2500), .height_range = 200, .life_max = 120, .spawn_at = try g3_spawn.toOwnedSlice(arena), .color = .{ 127, 127, 127 } };
    ems[1] = .{ .kind = .scheduled_pulses, .start = 161, .stop = 384, .count = 20, .particle_start = 20, .radius = 50, .roots = try assets.squareRoots(arena, image.body, 2500), .height_range = 200, .pulse_spawns = pulses, .pulse_life = 48, .pulse_fade_at = 32, .pulse_grow = 512, .pulse_shrink = 256, .color = .{ 127, 127, 127 } };
    ems[2] = .{ .kind = .drifting_sprites, .start = 97, .spawn_stop = 319, .stop = 384, .count = 50, .particle_start = 40, .radius = 300, .roots = try assets.squareRoots(arena, image.body, 90000), .height_range = 80, .spawn_height_min = 160, .velocity_min = 7680, .velocity_range = 1024, .life_max = 180, .color = .{ 127, 127, 127 } };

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

// =========================================================================
// Soul family (`spell_25` Deadly Fingertips, `spell_26` Black Shadow, `spell_27` Hell)
// =========================================================================

pub fn deadlyProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x80113A90) return null;
    const res = try source.analyze(arena, image, in.initializer);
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
    const raw_react = try fx.reactionTrack(arena, image.body, 0x8016F1CC);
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
        .reaction = .{ .start = 246, .release = raw_react.release, .offsets = raw_react.offsets, .flash_frames = raw_react.flash_frames },
        .background_warps = warps,
        .emitter = .{
            .kind = .rising_lines,
            .anchor = .target,
            .start = 97,
            .spawn_stop = 305,
            .stop = 366,
            .count = 30,
            .radius = 100,
            .roots = try assets.squareRoots(arena, image.body, 10000),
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

pub fn shadowProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x801148D4) return null;
    const res = try source.analyze(arena, image, in.initializer);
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

    const base_r = try fx.reactionTrack(arena, image.body, 0x8016F1CC);
    const d_offs = try arena.alloc([2]i16, base_r.offsets.len * 2);
    @memcpy(d_offs[0..base_r.offsets.len], base_r.offsets);
    @memcpy(d_offs[base_r.offsets.len..], base_r.offsets);
    const d_fl = try arena.alloc(?u8, base_r.flash_frames.len * 2);
    @memcpy(d_fl[0..base_r.flash_frames.len], base_r.flash_frames);
    @memcpy(d_fl[base_r.flash_frames.len..], base_r.flash_frames);

    const sf_raw = try source.screenFlashes(arena, image, in.initializer, null);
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
            .roots = try assets.squareRoots(arena, image.body, 40000),
            .scale_track = 1,
            .point_initial_scales = pscales,
            .color = .{ 255, 255, 255 },
        },
    };
}

pub fn hellProgram(arena: std.mem.Allocator, image: source.Image, in: fx.SpellInput) !?assets.SceneProgram {
    if (in.initializer != 0x8011567C) return null;
    const res = try source.analyze(arena, image, in.initializer);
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
            .roots = try assets.squareRoots(arena, image.body, 32400),
            .scale_track = 1,
            .point_initial_scales = pscales,
            .color = .{ 255, 255, 255 },
        },
    };
}

// =========================================================================
// Top-level dispatcher (`export_spell_scenes.py:750-780`)
// =========================================================================

pub fn buildSpellProgram(arena: std.mem.Allocator, main_body: []const u8, in: fx.SpellInput) !?assets.SceneProgram {
    const image = source.Image{ .body = main_body };
    var prog_opt: ?assets.SceneProgram = null;

    if (in.native == 29) prog_opt = try fx.finalFlameProgram(arena, image, in);
    if (prog_opt == null and in.native == 32) prog_opt = try thunderProgram(arena, image, in);
    if (prog_opt == null and in.native == 24) prog_opt = try fx.earthquakeProgram(arena, image, in);
    if (prog_opt == null and in.native == 4) prog_opt = try fx.explosionProgram(arena, image, in);
    if (prog_opt == null and in.native == 3) prog_opt = try fx.dancingProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try healingOrbitsProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try risingColumnProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try scheduledColumnsProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try bandedSupportProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try lightningProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try arrangedLightningProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try contractingLightningProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try stormAndShreddingProgram(arena, image, in);
    if (prog_opt == null) prog_opt = try healingTrailProgram(arena, image, in);

    if (in.native == 8) prog_opt = try fx.charmProgram(arena, image, in);
    if (in.native == 5) prog_opt = try fx.scoldingProgram(arena, image, in);
    if (in.native == 22) prog_opt = try fx.voiceProgram(arena, image, in);
    if (in.native == 25) prog_opt = try deadlyProgram(arena, image, in);
    if (in.native == 26) prog_opt = try shadowProgram(arena, image, in);
    if (in.native == 27) prog_opt = try hellProgram(arena, image, in);
    if (in.native == 31) prog_opt = try shiningProgram(arena, image, in);
    if (in.native == 28) prog_opt = try fx.judgmentProgram(arena, image, in);
    if (prog_opt == null and in.native == 13) prog_opt = try sleepProgram(arena, image, in);
    if (prog_opt == null) {
        if (in.native == 10) prog_opt = try fx.fogProgram(arena, image, in) else if (in.native == 1) prog_opt = try fx.flamingProgram(arena, image, in) else if (in.native == 2) prog_opt = try fx.firestormProgram(arena, image, in);
    }
    if (in.native == 6 or in.native == 7) prog_opt = try fx.soundProgram(arena, image, in);

    if (prog_opt) |*prog| {
        if (in.native != 26 and in.native != 27) {
            const flashes = try source.screenFlashes(arena, image, in.initializer, null);
            if (flashes.len > 0) {
                var sws: std.ArrayList(assets.ScreenWash) = .empty;
                try sws.appendSlice(arena, prog.screen_washes);
                for (flashes) |fl| try sws.append(arena, .{ .depth = fl.depth, .blend = std.meta.stringToEnum(assets.Blend, fl.blend).?, .colors = fl.colors });
                prog.screen_washes = try sws.toOwnedSlice(arena);
            }
        }
    }
    return prog_opt;
}

test "sqrtQ12 matches fixed-point expectations" {
    try std.testing.expectEqual(@as(i32, 0), fx.sqrtQ12(0));
    try std.testing.expect(fx.sqrtQ12(4096) > 4000 and fx.sqrtQ12(4096) < 4200);
}
