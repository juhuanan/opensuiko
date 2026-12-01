//! Scalar channels, tint/scale bindings, dominated constants, and counted loops for spells.
const std = @import("std");
const mips = @import("mips.zig");
const timeline_mod = @import("timeline.zig");

const graphic_ctor = timeline_mod.graphic_ctor;
const Image = mips.Image;
const sx16 = mips.sx16;
const OpKind = mips.OpKind;
const Value = mips.Value;
const evalIntOp = mips.evalIntOp;
const member = mips.member;
const field = mips.field;
const NestedSpec = mips.NestedSpec;
const RecordItem = mips.RecordItem;
const Analysis = mips.Analysis;
const PhaseInfo = timeline_mod.PhaseInfo;
const SourceFacts = timeline_mod.SourceFacts;
const AnalyzeOut = timeline_mod.AnalyzeOut;
const analyzeUpdater = timeline_mod.analyzeUpdater;
const initialValues = timeline_mod.initialValues;
const timeline = timeline_mod.timeline;

/// The initializer and its updater are shared by family recognition, camera,
/// tint and scale extraction. Each spell owns its results in the export arena.
pub const SpellSource = struct {
    arena: std.mem.Allocator,
    image: Image,
    initializer: u32,
    full_initializer: ?Analysis = null,
    forward_initializer: ?Analysis = null,
    analyzed: ?AnalyzeOut = null,
    scalar_plan: ?ScalarPlan = null,

    pub fn initializerAnalysis(self: *SpellSource, mode: enum { full, cut_backedges }) !Analysis {
        const cached = switch (mode) {
            .full => &self.full_initializer,
            .cut_backedges => &self.forward_initializer,
        };
        if (cached.* == null) cached.* = try Analysis.init(self.arena, self.image, .{
            .start = self.initializer,
            .cut_backedges = mode == .cut_backedges,
        });
        return cached.*.?;
    }

    pub fn analyze(self: *SpellSource) !AnalyzeOut {
        if (self.analyzed == null) {
            self.analyzed = try analyzeUpdater(self.arena, self.image, self.initializer, try self.initializerAnalysis(.full));
        }
        return self.analyzed.?;
    }

    pub fn scalarPlan(self: *SpellSource) !ScalarPlan {
        if (self.scalar_plan == null) {
            const res = try self.analyze();
            self.scalar_plan = try scalarChannels(self.arena, res, &.{});
        }
        return self.scalar_plan.?;
    }
};

pub const ScalarExpr = union(enum) {
    int_lit: i32,
    value_ref: i32,
    cast: struct { kind: enum { s8, s16, u8, u16 }, inner: *const ScalarExpr },
    op: struct { kind: OpKind, a: *const ScalarExpr, b: *const ScalarExpr },

    pub fn eval(self: *const ScalarExpr, values: *const std.AutoHashMap(i32, i32)) i32 {
        return switch (self.*) {
            .int_lit => |v| v,
            .value_ref => |k| values.get(k).?,
            .cast => |c| blk: {
                const raw = c.inner.eval(values);
                const bits: u5 = switch (c.kind) {
                    .s8, .u8 => 8,
                    .s16, .u16 => 16,
                };
                const mask: u32 = (@as(u32, 1) << bits) - 1;
                const v: u32 = @as(u32, @bitCast(raw)) & mask;
                if (c.kind == .s8 or c.kind == .s16) {
                    const sign_bit: u32 = @as(u32, 1) << (bits - 1);
                    if ((v & sign_bit) != 0) break :blk @as(i32, @bitCast(v)) - @as(i32, @intCast(mask + 1));
                }
                break :blk @intCast(v);
            },
            .op => |o| evalIntOp(o.kind, o.a.eval(values), o.b.eval(values)),
        };
    }

    pub fn collectRefs(self: *const ScalarExpr, arena: std.mem.Allocator, out: *std.AutoHashMap(i32, void)) !void {
        switch (self.*) {
            .int_lit => {},
            .value_ref => |k| try out.put(k, {}),
            .cast => |c| try c.inner.collectRefs(arena, out),
            .op => |o| {
                try o.a.collectRefs(arena, out);
                try o.b.collectRefs(arena, out);
            },
        }
    }
};

pub const ScalarGuard = struct {
    op: u8,
    left: *const ScalarExpr,
    right: *const ScalarExpr,
    wanted: bool,

    pub fn check(self: ScalarGuard, values: *const std.AutoHashMap(i32, i32)) !bool {
        const a = self.left.eval(values);
        const b = self.right.eval(values);
        const res = switch (self.op) {
            1 => if (b != 0) a >= 0 else a < 0,
            4 => a == b,
            5 => a != b,
            6 => a <= 0,
            7 => a > 0,
            else => return error.UnsupportedScalarGuard,
        };
        return res == self.wanted;
    }
};

pub const ScalarAction = struct {
    site: u32,
    value: *const ScalarExpr,
    guards: []const ScalarGuard,
    bits: u8,
};

pub const ScalarChannel = struct {
    key: i32,
    initial: i32,
    phases: [][]const ScalarAction,
};

pub const ScalarPlan = struct {
    clock: i32,
    phase: i32,
    timeline: []const PhaseInfo,
    channels: std.AutoHashMap(i32, ScalarChannel),
    blocked: std.AutoHashMap(i32, []const u8),
};

fn keyOfValue(v: Value, root: Value, nested: []const NestedSpec) ?i32 {
    if (field(v, root)) |off| return off;
    for (nested) |nf| if (Value.eql(v, nf.dest)) return nf.key;
    return null;
}

fn storeBits(image: Image, pc: u32, ev_bits: ?u8) !u8 {
    if (ev_bits) |b| return b;
    var w = try image.word(pc);
    var op: u8 = @intCast(w >> 26);
    if (op != 40 and op != 41 and op != 43) {
        w = try image.word(pc + 4);
        op = @intCast(w >> 26);
    }
    return switch (op) {
        40 => 8,
        41 => 16,
        43 => 32,
        else => error.UnresolvedStoreWidth,
    };
}

fn lowerScalarExpr(
    arena: std.mem.Allocator,
    v: Value,
    root: Value,
    nested: []const NestedSpec,
    offsets: *const std.AutoHashMap(i32, void),
    stores: []const RecordItem,
    scoped: Analysis,
    entry: u32,
    visiting: *const std.AutoHashMap(u32, void),
) !*const ScalarExpr {
    if (v == .int_lit) {
        const p = try arena.create(ScalarExpr);
        p.* = .{ .int_lit = v.int_lit };
        return p;
    }
    if (v == .none or v == .stack or v == .global_addr or v == .call) return error.UnknownSourceValue;
    if (keyOfValue(v, root, nested)) |off| {
        if (!offsets.contains(off)) return error.UninitializedOrPointerField;
        const p = try arena.create(ScalarExpr);
        p.* = .{ .value_ref = off };
        return p;
    }
    if (v == .read) {
        const r = v.read;
        const off = keyOfValue(r.dest, root, nested) orelse return error.UninitializedOrPointerField;
        if (!offsets.contains(off)) return error.UninitializedOrPointerField;

        var writers: std.ArrayList(RecordItem) = .empty;
        for (stores) |st| {
            if (st.pc != r.pc and Value.eql(st.event.store.dest, r.dest)) {
                if (try scoped.reaches(arena, st.pc, r.pc, null)) {
                    if (visiting.contains(st.pc)) return error.CyclicScalarDefinition;
                    try writers.append(arena, st);
                }
            }
        }
        if (writers.items.len > 0) {
            var latest: ?RecordItem = null;
            var latest_count: usize = 0;
            for (writers.items) |cand| {
                // Dominating check: r.pc not reachable from entry avoiding cand.pc
                if (try scoped.reaches(arena, entry, r.pc, cand.pc)) continue;
                // Latest check: cand.pc reachable from all other writers
                var is_latest = true;
                for (writers.items) |other| {
                    if (other.pc != cand.pc and !(try scoped.reaches(arena, other.pc, cand.pc, null))) {
                        is_latest = false;
                        break;
                    }
                }
                if (is_latest) {
                    latest = cand;
                    latest_count += 1;
                }
            }
            if (latest_count != 1) return error.ConditionalMemoryJoin;
            const chosen = latest.?;
            var next_vis = try visiting.clone();
            try next_vis.put(chosen.pc, {});
            const inner = try lowerScalarExpr(arena, chosen.event.store.value, root, nested, offsets, stores, scoped, entry, &next_vis);
            if (r.op == 35) return inner;
            const p = try arena.create(ScalarExpr);
            p.* = .{ .cast = .{
                .kind = switch (r.op) {
                    32 => .s8,
                    33 => .s16,
                    36 => .u8,
                    37 => .u16,
                    else => return error.UnsupportedLoadOp,
                },
                .inner = inner,
            } };
            return p;
        }
        const inner = try arena.create(ScalarExpr);
        inner.* = .{ .value_ref = off };
        if (r.op == 35) return inner;
        const p = try arena.create(ScalarExpr);
        p.* = .{ .cast = .{
            .kind = switch (r.op) {
                32 => .s8,
                33 => .s16,
                36 => .u8,
                37 => .u16,
                else => return error.UnsupportedLoadOp,
            },
            .inner = inner,
        } };
        return p;
    }
    if (v == .op) {
        const p = try arena.create(ScalarExpr);
        p.* = .{ .op = .{
            .kind = v.op.kind,
            .a = try lowerScalarExpr(arena, v.op.a, root, nested, offsets, stores, scoped, entry, visiting),
            .b = try lowerScalarExpr(arena, v.op.b, root, nested, offsets, stores, scoped, entry, visiting),
        } };
        return p;
    }
    return error.UnsupportedSourceExpression;
}

pub fn scalarChannels(arena: std.mem.Allocator, result: AnalyzeOut, nested: []const NestedSpec) !ScalarPlan {
    const facts = result.facts;
    const analysis = result.analysis;
    const root = Value{ .global_addr = facts.state_global };
    var initial = try initialValues(arena, facts, analysis.image);
    for (nested) |nf| try initial.put(nf.key, nf.initial);

    var offsets = std.AutoHashMap(i32, void).init(arena);
    var init_it = initial.iterator();
    while (init_it.next()) |it| {
        if (it.value_ptr.* != null) try offsets.put(it.key_ptr.*, {});
    }
    try offsets.put(facts.clock_offset, {});
    try offsets.put(facts.phase_offset, {});

    var channels = std.AutoHashMap(i32, ScalarChannel).init(arena);
    var blocked = std.AutoHashMap(i32, []const u8).init(arena);
    var deps = std.AutoHashMap(i32, std.AutoHashMap(i32, void)).init(arena);
    var widths = std.AutoHashMap(i32, u8).init(arena); // 0xFF sentinel for multiple widths
    for (nested) |nf| try widths.put(nf.key, nf.bits);

    var init_entries: std.ArrayList(u32) = .empty;
    try init_entries.append(arena, facts.initializer);
    try init_entries.appendSlice(arena, facts.preparation);
    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);
    for (init_entries.items) |ep| {
        const init_a = try Analysis.init(arena, analysis.image, .{ .start = ep });
        const init_stores = try init_a.collectEvents(arena, .store);
        for (init_stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
        for (init_stores) |st| {
            for (owners.items) |own| {
                if (field(st.event.store.dest, own)) |off| {
                    const bits = try storeBits(analysis.image, st.pc, st.event.store.bits);
                    if (widths.get(off)) |prev| {
                        if (prev != bits) try widths.put(off, 0xFF);
                    } else try widths.put(off, bits);
                }
            }
        }
    }

    var off_it = initial.iterator();
    while (off_it.next()) |it| {
        const k = it.key_ptr.*;
        if (it.value_ptr.*) |iv| {
            if (k != facts.clock_offset and k != facts.phase_offset) {
                try channels.put(k, .{
                    .key = k,
                    .initial = iv,
                    .phases = try arena.alloc([]const ScalarAction, facts.phases.len),
                });
                try deps.put(k, std.AutoHashMap(i32, void).init(arena));
            }
        }
    }

    var scalar_offs_list: std.ArrayList(i32) = .empty;
    var oit = offsets.keyIterator();
    while (oit.next()) |ok| try scalar_offs_list.append(arena, ok.*);
    const scalar_offs = try scalar_offs_list.toOwnedSlice(arena);

    for (result.scopes, 0..) |scope, pi| {
        var options = scope.options;
        options.scalar_root = root;
        options.scalar_offsets = scalar_offs;
        options.scalar_fields = nested;
        const scoped = try Analysis.init(arena, analysis.image, options);
        const entry = scoped.entry;

        const all_stores = try scoped.collectEvents(arena, .store);
        var sc_stores: std.ArrayList(RecordItem) = .empty;
        for (all_stores) |st| {
            if (keyOfValue(st.event.store.dest, root, nested)) |k| {
                try sc_stores.append(arena, st);
                const bits = try storeBits(scoped.image, st.pc, st.event.store.bits);
                if (widths.get(k)) |prev| {
                    if (prev != bits) try widths.put(k, 0xFF);
                } else try widths.put(k, bits);
            }
        }
        const branches = try scoped.collectEvents(arena, .branch);

        var chan_it = channels.iterator();
        while (chan_it.next()) |entry_kv| {
            const offset = entry_kv.key_ptr.*;
            var ops: std.ArrayList(ScalarAction) = .empty;
            for (sc_stores.items) |st| {
                if (keyOfValue(st.event.store.dest, root, nested).? != offset) continue;
                const st_slot = scoped.slotOf(st.pc).?;
                var self_loop = false;
                for (scoped.edges[st_slot]) |nxt| {
                    if (try scoped.reaches(arena, nxt, st.pc, null)) {
                        self_loop = true;
                        break;
                    }
                }
                if (self_loop) {
                    try blocked.put(offset, "loop_carried_scalar");
                    continue;
                }

                var guards: std.ArrayList(ScalarGuard) = .empty;
                var guard_err = false;
                for (branches) |br_item| {
                    if (br_item.pc == st.pc or try scoped.reaches(arena, entry, st.pc, br_item.pc)) continue;
                    const br = br_item.event.branch;
                    const on_yes = try scoped.reaches(arena, br.taken, st.pc, null);
                    const on_no = try scoped.reaches(arena, br.not_taken, st.pc, null);
                    if (on_yes == on_no) continue;
                    var empty_vis = std.AutoHashMap(u32, void).init(arena);
                    const left_e = lowerScalarExpr(arena, br.a, root, nested, &offsets, sc_stores.items, scoped, entry, &empty_vis) catch {
                        guard_err = true;
                        break;
                    };
                    const right_e = if (br.op == 1) blk: {
                        const rt: i32 = @intCast((try scoped.image.word(br_item.pc) >> 16) & 31);
                        if (rt != 0 and rt != 1) {
                            guard_err = true;
                            break;
                        }
                        const p = try arena.create(ScalarExpr);
                        p.* = .{ .int_lit = rt };
                        break :blk p;
                    } else (lowerScalarExpr(arena, br.b, root, nested, &offsets, sc_stores.items, scoped, entry, &empty_vis) catch {
                        guard_err = true;
                        break;
                    });
                    try guards.append(arena, .{ .op = br.op, .left = left_e, .right = right_e, .wanted = on_yes });
                }
                if (guard_err) {
                    try blocked.put(offset, "guard_lower_error");
                    continue;
                }
                var empty_vis2 = std.AutoHashMap(u32, void).init(arena);
                const val_e = lowerScalarExpr(arena, st.event.store.value, root, nested, &offsets, sc_stores.items, scoped, entry, &empty_vis2) catch {
                    try blocked.put(offset, "value_lower_error");
                    continue;
                };
                const bits = try storeBits(scoped.image, st.pc, st.event.store.bits);
                const g_slice = try guards.toOwnedSlice(arena);
                try ops.append(arena, .{ .site = st.pc, .value = val_e, .guards = g_slice, .bits = bits });

                const dmap = deps.getPtr(offset).?;
                try val_e.collectRefs(arena, dmap);
                for (g_slice) |g| {
                    try g.left.collectRefs(arena, dmap);
                    try g.right.collectRefs(arena, dmap);
                }
            }
            entry_kv.value_ptr.phases[pi] = try ops.toOwnedSlice(arena);
        }
    }

    // Overlap / multi-width check
    var chan_keys: std.ArrayList(i32) = .empty;
    var ckit = channels.keyIterator();
    while (ckit.next()) |ck| try chan_keys.append(arena, ck.*);
    for (chan_keys.items) |off| {
        const w = widths.get(off) orelse 32;
        if (w == 0xFF) {
            try blocked.put(off, "overlapping_scalar_storage");
            continue;
        }
        const bytes: i32 = @divExact(w, 8);
        for (chan_keys.items) |other| {
            if (other == off) continue;
            const ow = widths.get(other) orelse 32;
            const obytes: i32 = if (ow == 0xFF) 4 else @divExact(ow, 8);
            if (off < other + obytes and other < off + bytes) {
                try blocked.put(off, "overlapping_scalar_storage");
                break;
            }
        }
    }

    // Dependency propagation
    var changed = true;
    while (changed) {
        changed = false;
        var dit = deps.iterator();
        while (dit.next()) |de| {
            const off = de.key_ptr.*;
            if (blocked.contains(off)) continue;
            var rit = de.value_ptr.keyIterator();
            while (rit.next()) |req| {
                const r = req.*;
                if (r == facts.clock_offset or r == facts.phase_offset) continue;
                if (!channels.contains(r) or blocked.contains(r)) {
                    try blocked.put(off, "unresolved_scalar_dependency");
                    changed = true;
                    break;
                }
            }
        }
    }

    var bit = blocked.keyIterator();
    while (bit.next()) |bk| _ = channels.remove(bk.*);

    return .{
        .clock = facts.clock_offset,
        .phase = facts.phase_offset,
        .timeline = facts.phases,
        .channels = channels,
        .blocked = blocked,
    };
}

pub fn sampleScalarChannels(
    arena: std.mem.Allocator,
    plan: ScalarPlan,
    duration_opt: ?i32,
    req_fields: ?[]const i32,
) !std.AutoHashMap(i32, []i32) {
    var active = std.AutoHashMap(i32, void).init(arena);
    if (req_fields) |rf| {
        var pend: std.ArrayList(i32) = .empty;
        for (rf) |k| {
            try active.put(k, {});
            try pend.append(arena, k);
        }
        while (pend.items.len > 0) {
            const k = pend.pop().?;
            const ch = plan.channels.get(k) orelse return error.UnresolvedScalarChannel;
            for (ch.phases) |acts| {
                for (acts) |act| {
                    var refs = std.AutoHashMap(i32, void).init(arena);
                    try act.value.collectRefs(arena, &refs);
                    for (act.guards) |g| {
                        try g.left.collectRefs(arena, &refs);
                        try g.right.collectRefs(arena, &refs);
                    }
                    var rit = refs.keyIterator();
                    while (rit.next()) |rk| {
                        if (rk.* != plan.clock and rk.* != plan.phase and !active.contains(rk.*)) {
                            try active.put(rk.*, {});
                            try pend.append(arena, rk.*);
                        }
                    }
                }
            }
        }
    } else {
        var ckit = plan.channels.keyIterator();
        while (ckit.next()) |ck| try active.put(ck.*, {});
    }

    var values = std.AutoHashMap(i32, i32).init(arena);
    var lists = std.AutoHashMap(i32, std.ArrayList(i32)).init(arena);
    var ait = active.keyIterator();
    while (ait.next()) |ak| {
        const ch = plan.channels.get(ak.*).?;
        try values.put(ak.*, ch.initial);
        var l: std.ArrayList(i32) = .empty;
        try l.append(arena, ch.initial);
        try lists.put(ak.*, l);
    }

    var elapsed: i32 = 0;
    for (plan.timeline, 0..) |ph, pi| {
        var count: i32 = undefined;
        if (ph.updates) |u| {
            count = u;
        } else {
            const dur = duration_opt orelse break;
            var has_future = false;
            var ait2 = active.keyIterator();
            while (ait2.next()) |ak| {
                const ch = plan.channels.get(ak.*).?;
                for (pi..plan.timeline.len) |rj| {
                    if (ch.phases[rj].len > 0) {
                        has_future = true;
                        break;
                    }
                }
                if (has_future) break;
            }
            if (has_future) break;
            count = dur - elapsed;
        }
        const ci = ph.clock_initial orelse break;
        const cd = ph.clock_delta orelse break;
        if (duration_opt) |dur| count = @min(count, dur - elapsed);
        var age: i32 = 0;
        while (age < count) : (age += 1) {
            var before = try values.clone();
            try before.put(plan.clock, ci + cd * age);
            try before.put(plan.phase, @intCast(ph.index));

            var ait3 = active.keyIterator();
            while (ait3.next()) |ak| {
                const off = ak.*;
                const ch = plan.channels.get(off).?;
                for (ch.phases[ph.index]) |act| {
                    var ok = true;
                    for (act.guards) |g| {
                        if (!(try g.check(&before))) {
                            ok = false;
                            break;
                        }
                    }
                    if (ok) {
                        const raw_v = act.value.eval(&before);
                        const masked: i32 = switch (act.bits) {
                            8 => @intCast(@as(u32, @bitCast(raw_v)) & 0xFF),
                            16 => @intCast(@as(u32, @bitCast(raw_v)) & 0xFFFF),
                            else => raw_v,
                        };
                        try values.put(off, masked);
                    }
                }
            }
            var vit = values.iterator();
            while (vit.next()) |ve| {
                try lists.getPtr(ve.key_ptr.*).?.append(arena, ve.value_ptr.*);
            }
            elapsed += 1;
        }
        if (duration_opt) |dur| if (elapsed >= dur) break;
    }

    var out = std.AutoHashMap(i32, []i32).init(arena);
    var lit = lists.iterator();
    while (lit.next()) |le| try out.put(le.key_ptr.*, try le.value_ptr.toOwnedSlice(arena));
    return out;
}

pub const TintBinding = struct { slot: i32, field_offset: i32, constructor: u32 };

pub fn casterTintBinding(arena: std.mem.Allocator, facts: SourceFacts, analysis: Analysis) !?TintBinding {
    const root = Value{ .global_addr = facts.state_global };
    const CandKey = struct { slot: i32, offset: i32 };
    var candidates = std.AutoHashMap(CandKey, u8).init(arena);
    const stores = try analysis.collectEvents(arena, .store);
    for (stores) |st| {
        const dest = st.event.store.dest;
        const val = st.event.store.value;
        if (dest != .member) continue;
        const off = dest.member.offset;
        if (off != 70 and off != 71 and off != 72) continue;
        const slot = field(dest.member.base, root) orelse continue;
        if (val != .op or (val.op.kind != .shr and val.op.kind != .sar) or val.op.b != .int_lit or val.op.b.int_lit != 12) continue;
        const foff = field(val.op.a, root) orelse continue;
        const mask: u8 = candidates.get(.{ .slot = slot, .offset = foff }) orelse 0;
        try candidates.put(.{ .slot = slot, .offset = foff }, mask | (@as(u8, 1) << @intCast(off - 70)));
    }

    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);
    var ctors: std.ArrayList(struct { slot: i32, pc: u32 }) = .empty;
    var entries: std.ArrayList(u32) = .empty;
    try entries.append(arena, facts.initializer);
    try entries.appendSlice(arena, facts.preparation);
    for (entries.items) |ep| {
        const init_a = try Analysis.init(arena, analysis.image, .{ .start = ep });
        const init_stores = try init_a.collectEvents(arena, .store);
        for (init_stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
        const init_calls = try init_a.collectEvents(arena, .call);
        for (init_calls) |cl| {
            if (cl.event.call.target != graphic_ctor or cl.event.call.args[1] != .int_lit or cl.event.call.args[1].int_lit != 0) continue;
            const handle = Value{ .call = .{ .target = cl.event.call.target, .pc = cl.pc } };
            for (init_stores) |st| {
                if (!Value.eql(st.event.store.value, handle)) continue;
                for (owners.items) |own| {
                    if (field(st.event.store.dest, own)) |sl| try ctors.append(arena, .{ .slot = sl, .pc = cl.pc });
                }
            }
        }
    }

    var found: ?TintBinding = null;
    var cit = candidates.iterator();
    while (cit.next()) |ce| {
        if (ce.value_ptr.* != 7) continue;
        for (ctors.items) |c| {
            if (c.slot == ce.key_ptr.slot) {
                if (found != null) return null;
                found = .{ .slot = c.slot, .field_offset = ce.key_ptr.offset, .constructor = c.pc };
            }
        }
    }
    return found;
}

pub fn spriteScaleBinding(arena: std.mem.Allocator, facts: SourceFacts, analysis: Analysis) !?[3]?i32 {
    const root = Value{ .global_addr = facts.state_global };
    const BaseKey = union(enum) { val: Value, matrix: struct { call_pc: u32, reg: u8 } };
    var vectors: std.ArrayList([3]?i32) = .empty;
    const calls = try analysis.collectEvents(arena, .call);
    for (calls) |cl| {
        if (cl.event.call.target == 0x801207B4) {
            var fs: [3]?i32 = .{ null, null, null };
            var all_ok = true;
            for (0..3) |i| {
                fs[i] = field(cl.event.call.args[i], root);
                if (fs[i] == null) all_ok = false;
            }
            if (all_ok) try vectors.append(arena, fs);
        }
    }

    var bindings: std.ArrayList(struct { base: BaseKey, axes: [3]?i32 }) = .empty;
    const stores = try analysis.collectEvents(arena, .store);
    for (stores) |st| {
        var site = st.pc;
        var w = try analysis.image.word(site);
        var op = w >> 26;
        if (op != 40 and op != 41 and op != 43) {
            site = st.pc + 4;
            w = try analysis.image.word(site);
            op = w >> 26;
        }
        const imm = sx16(w);
        if (op != 43 or (imm != 52 and imm != 56 and imm != 60)) continue;
        const axis_idx: usize = @intCast(@divExact(imm - 52, 4));
        const val = st.event.store.value;
        if (val != .op or (val.op.kind != .shr and val.op.kind != .sar) or val.op.b != .int_lit or val.op.b.int_lit != 12) continue;
        const foff = field(val.op.a, root) orelse continue;

        const base_key: BaseKey = if (st.event.store.dest == .none) blk: {
            var call_pc: ?u32 = null;
            for (calls) |cl| {
                if (cl.event.call.target == 0x801238E0 and cl.pc + 4 >= site and cl.pc + 4 - site <= 32) {
                    call_pc = cl.pc;
                    break;
                }
            }
            const cpc = call_pc orelse continue;
            break :blk .{ .matrix = .{ .call_pc = cpc, .reg = @intCast((w >> 21) & 31) } };
        } else .{ .val = st.event.store.dest.member.base };

        var found_idx: ?usize = null;
        for (bindings.items, 0..) |b, bi| {
            const match = switch (base_key) {
                .val => |v| b.base == .val and Value.eql(b.base.val, v),
                .matrix => |m| b.base == .matrix and b.base.matrix.call_pc == m.call_pc and b.base.matrix.reg == m.reg,
            };
            if (match) {
                found_idx = bi;
                break;
            }
        }
        if (found_idx) |fi| {
            bindings.items[fi].axes[axis_idx] = foff;
        } else {
            var arr: [3]?i32 = .{ null, null, null };
            arr[axis_idx] = foff;
            try bindings.append(arena, .{ .base = base_key, .axes = arr });
        }
    }

    var uniq: std.ArrayList([3]?i32) = .empty;
    for (bindings.items) |b| {
        if (b.axes[0] != null and b.axes[1] != null) try uniq.append(arena, b.axes);
    }
    for (vectors.items) |vf| try uniq.append(arena, vf);

    var dedup: std.ArrayList([3]?i32) = .empty;
    for (uniq.items) |u| {
        var dup = false;
        for (dedup.items) |d| if (std.meta.eql(u, d)) {
            dup = true;
            break;
        };
        if (!dup) try dedup.append(arena, u);
    }
    return if (dedup.items.len == 1) dedup.items[0] else null;
}

pub fn dominatedConstant(arena: std.mem.Allocator, analysis: Analysis, dest: Value, before_pc: u32) !i32 {
    const stores = try analysis.collectEvents(arena, .store);
    const Cand = struct { pc: u32, val: Value };
    var all: std.ArrayList(Cand) = .empty;
    for (stores) |st| {
        if (Value.eql(st.event.store.dest, dest) and try analysis.reaches(arena, st.pc, before_pc, null)) {
            try all.append(arena, .{ .pc = st.pc, .val = st.event.store.value });
        }
    }
    var i: usize = all.items.len;
    while (i > 0) {
        i -= 1;
        const cand = all.items[i];
        if (cand.val != .int_lit) continue;
        if (try analysis.reaches(arena, analysis.entry, before_pc, cand.pc)) continue;
        var clobbered = false;
        for (all.items) |other| {
            if (other.pc != cand.pc and (other.val != .int_lit or other.val.int_lit != cand.val.int_lit)) {
                if (try analysis.reaches(arena, cand.pc, other.pc, null) and try analysis.reaches(arena, other.pc, before_pc, null)) {
                    clobbered = true;
                    break;
                }
            }
        }
        if (!clobbered) return cand.val.int_lit;
    }
    return error.UnresolvedConstructorConstant;
}

pub fn stackConstant(arena: std.mem.Allocator, analysis: Analysis, site: u32, offset: i32) !i32 {
    const sslot = analysis.slotOf(site) orelse return error.MissingSite;
    const sp = analysis.before[sslot].?[29];
    return dominatedConstant(arena, analysis, try member(arena, sp, offset), site);
}

// =========================================================================
// Constructor-loop lowering (`spell_scene_objects.py`)
// =========================================================================

pub fn destinationReg(w: u32) ?u5 {
    const op = w >> 26;
    if ((op >= 8 and op <= 15) or op == 32 or op == 33 or op == 35 or op == 36 or op == 37) {
        return @truncate(w >> 16);
    }
    const fun = w & 63;
    if (op == 0 and fun != 8 and fun != 9 and fun != 12 and fun != 13 and fun != 17 and fun != 19 and fun != 24 and fun != 25 and fun != 26 and fun != 27 and fun != 48) {
        return @truncate(w >> 11);
    }
    return null;
}

pub fn diffValues(after: Value, before: Value) ?i32 {
    if (Value.eql(after, before)) return 0;
    if (after == .int_lit and before == .int_lit) return after.int_lit -% before.int_lit;
    if (after == .op and after.op.kind == .add and Value.eql(after.op.a, before) and after.op.b == .int_lit) {
        return after.op.b.int_lit;
    }
    return null;
}

fn evalLoopBoundValue(arena: std.mem.Allocator, v: Value, party_count: i32) !?i32 {
    if (v == .int_lit) return v.int_lit;
    if (v == .member and v.member.offset == 28 and v.member.base == .global_addr and v.member.base.global_addr == 0x8017BE3C) {
        return party_count;
    }
    if (v == .op and (v.op.kind == .add or v.op.kind == .sub or v.op.kind == .shl)) {
        const a = (try evalLoopBoundValue(arena, v.op.a, party_count)) orelse return null;
        const b = (try evalLoopBoundValue(arena, v.op.b, party_count)) orelse return null;
        return evalIntOp(v.op.kind, a, b);
    }
    return null;
}

pub const LoopInfo = struct { head: u32, tail: u32, count: usize, counter: u5, step: i32 };

pub fn countedLoop(arena: std.mem.Allocator, first: Analysis, taken: u32, not_taken: u32, op: u8, party_count: i32) !LoopInfo {
    const head = taken;
    if (not_taken < 8 or (op != 5 and op != 6) or head > not_taken - 8) return error.UnsupportedConstructorLoopGuard;
    const tail = not_taken - 8;
    const w = try first.image.word(tail);
    const left: u5 = @truncate(w >> 21);
    const right: u5 = @truncate(w >> 16);
    const tslot = first.slotOf(tail) orelse return error.MissingTail;
    const hslot = first.slotOf(head) orelse return error.MissingHead;

    if (op == 6) {
        const observed = first.before[tslot].?[left];
        const step = diffValues(observed, first.before[hslot].?[left]) orelse return error.UnsupportedConstructorLoopGuard;
        if (right != 0 or observed != .int_lit or observed.int_lit <= 0) return error.UnsupportedConstructorLoopGuard;
        return .{ .head = head, .tail = tail, .count = 1, .counter = left, .step = step };
    }

    var compare_pc: ?u32 = null;
    var counter: u5 = 0;
    var limit_opt: ?i32 = null;
    if (right == 0) {
        var pc = tail;
        while (pc > head) {
            pc -= 4;
            const cw = try first.image.word(pc);
            if (destinationReg(cw) != left) continue;
            const cop = cw >> 26;
            if (cop == 10 or cop == 11) {
                counter = @truncate(cw >> 21);
                limit_opt = sx16(cw);
                compare_pc = pc;
            } else if (cop == 0 and (cw & 63 == 42 or cw & 63 == 43)) {
                counter = @truncate(cw >> 21);
                const cslot = first.slotOf(pc).?;
                limit_opt = try evalLoopBoundValue(arena, first.before[cslot].?[@as(u5, @truncate(cw >> 16))], party_count);
                compare_pc = pc;
            }
            break;
        }
    } else {
        const pairs = [2][2]u5{ .{ left, right }, .{ right, left } };
        var matches: usize = 0;
        for (pairs) |pr| {
            const stp = diffValues(first.after[tslot].?[pr[0]], first.before[hslot].?[pr[0]]) orelse continue;
            if (stp > 0) {
                counter = pr[0];
                const limv = first.before[tslot].?[pr[1]];
                limit_opt = if (limv == .int_lit) limv.int_lit else null;
                compare_pc = tail;
                matches += 1;
            }
        }
        if (matches != 1) compare_pc = null;
    }

    const cpc = compare_pc orelse return error.UnresolvedConstructorLoopCounter;
    const init_v = first.before[hslot].?[counter];
    const obs_v = first.before[first.slotOf(cpc).?].?[counter];
    const step_v = diffValues(first.after[tslot].?[counter], init_v);
    if (init_v != .int_lit or obs_v != .int_lit or step_v == null or limit_opt == null or step_v.? <= 0) {
        return error.UnresolvedConstructorLoopBound;
    }
    const step = step_v.?;
    const lim = limit_opt.?;
    if (cpc == tail and @mod(lim - obs_v.int_lit, step) != 0) return error.NonTerminatingConstructorCounter;
    const count_i = @divFloor(lim - obs_v.int_lit + step - 1, step) + 1;
    if (count_i < 1 or count_i > 128) return error.UnsafeConstructorLoopCount;
    return .{ .head = head, .tail = tail, .count = @intCast(count_i), .counter = counter, .step = step };
}
