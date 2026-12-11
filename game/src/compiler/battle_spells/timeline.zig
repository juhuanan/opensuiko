//! Spell updater dispatch, phase scopes, clocks, timeline, and initial-state extraction.
const std = @import("std");
const mips = @import("mips.zig");
const text = @import("../text.zig");

const Image = mips.Image;
const Value = mips.Value;
const member = mips.member;
const field = mips.field;
const operation = mips.operation;
const containsValue = mips.containsValue;
const containsGlobalRootRange = mips.containsGlobalRootRange;
const IndirectEdges = mips.IndirectEdges;
const AnalysisOpts = mips.AnalysisOpts;
const Analysis = mips.Analysis;

pub const graphic_ctor: u32 = 0x801233B4;
pub const column_ctor: u32 = 0x801208A0;
pub const column_setter: u32 = 0x80120888;
pub const flash_ctor: u32 = 0x8011D154;

fn installedCallback(arena: std.mem.Allocator, analysis: Analysis) !u32 {
    const stores = try analysis.collectEvents(arena, .store);
    var choice: ?u32 = null;
    for (stores) |item| {
        const st = item.event.store;
        if (st.dest == .member and st.dest.member.offset == 20 and st.dest.member.base == .global_addr and st.dest.member.base.global_addr == 0x8017BE3C) {
            if (st.value == .int_lit) {
                const ptr: u32 = @bitCast(st.value.int_lit);
                if (ptr >= analysis.end and ptr < analysis.end + 0x2000) {
                    if (choice) |prev| {
                        if (prev != ptr) return error.UnresolvedCallbackInstallation;
                    } else choice = ptr;
                }
            }
        }
    }
    return choice orelse error.UnresolvedCallbackInstallation;
}

pub const CameraCall = struct {
    site: u32,
    block: u32,
    updates: i32,
    phase: usize = 0,
    clock: ?i32 = null,
    at: ?i32 = null,
    blocker: ?[]const u8 = null,
};

pub const PhaseInfo = struct {
    index: usize,
    start: ?i32,
    updates: ?i32,
    clock_initial: ?i32,
    completion_site: ?u32,
    clock_delta: ?i32 = null,
    blocker: ?[]const u8,
};

pub const CaseEntry = struct { index: usize, entry: u32 };

pub const SourceFacts = struct {
    initializer: u32,
    preparation: []const u32,
    updater: u32,
    state_global: u32,
    phase_offset: i32,
    clock_offset: i32,
    cases: []const CaseEntry,
    cameras: []const CameraCall,
    phases: []const PhaseInfo,
    camera_schedule: []const CameraCall,
};

const DispatchResult = struct {
    analysis: Analysis,
    root: u32,
    phase_offset: i32,
    clock_offset: i32,
    cases: []const CaseEntry,
};

fn findBound(v: Value, phase_val: Value, out: *std.ArrayList(i32), arena: std.mem.Allocator) !void {
    if (v == .op and (v.op.kind == .lt or v.op.kind == .ult)) {
        if (Value.eql(v.op.b, phase_val) and v.op.a == .int_lit) try out.append(arena, v.op.a.int_lit + 1);
        if (Value.eql(v.op.a, phase_val) and v.op.b == .int_lit) try out.append(arena, v.op.b.int_lit);
    }
    switch (v) {
        .op => |o| {
            try findBound(o.a, phase_val, out, arena);
            try findBound(o.b, phase_val, out, arena);
        },
        .member => |m| try findBound(m.base, phase_val, out, arena),
        .read => |r| try findBound(r.dest, phase_val, out, arena),
        else => {},
    }
}

fn findTableAddr(v: Value, shl_phase: Value) ?u32 {
    if (v == .op and v.op.kind == .add and v.op.a == .int_lit and Value.eql(v.op.b, shl_phase)) {
        return @bitCast(v.op.a.int_lit);
    }
    if (v == .member and Value.eql(v.member.base, shl_phase)) {
        return @bitCast(v.member.offset);
    }
    return switch (v) {
        .op => |o| findTableAddr(o.a, shl_phase) orelse findTableAddr(o.b, shl_phase),
        .member => |m| findTableAddr(m.base, shl_phase),
        .read => |r| findTableAddr(r.dest, shl_phase),
        else => null,
    };
}

fn dispatch(arena: std.mem.Allocator, image: Image, updater: u32) !DispatchResult {
    var analysis = try Analysis.init(arena, image, .{ .start = updater });
    const branches = try analysis.collectEvents(arena, .branch);
    var phase_val: ?Value = null;
    var root_addr: u32 = 0;
    for (branches) |item| {
        const br = item.event.branch;
        if (containsGlobalRootRange(br.a, 0x80179F00, 0x8017A100)) |m| {
            phase_val = try member(arena, m.base, m.offset);
            root_addr = m.base.global_addr;
            break;
        }
        if (containsGlobalRootRange(br.b, 0x80179F00, 0x8017A100)) |m| {
            phase_val = try member(arena, m.base, m.offset);
            root_addr = m.base.global_addr;
            break;
        }
    }
    const pval = phase_val orelse return error.NoPhaseSelector;
    const root_val = Value{ .global_addr = root_addr };
    const shl_phase = try operation(arena, .shl, pval, .{ .int_lit = 2 });

    var cases: std.ArrayList(CaseEntry) = .empty;
    const indirects = try analysis.collectEvents(arena, .indirect);
    for (indirects) |item| {
        const tv = findTableAddr(item.event.indirect, shl_phase) orelse continue;
        var bounds: std.ArrayList(i32) = .empty;
        for (branches) |bitem| {
            if (bitem.pc >= item.pc) break;
            try findBound(bitem.event.branch.a, pval, &bounds, arena);
        }
        if (bounds.items.len == 0) return error.UnresolvedPhaseTableBound;
        var min_b = bounds.items[0];
        for (bounds.items[1..]) |bv| min_b = @min(min_b, bv);
        // Spanish 0.8 bumped the defense-up spell phase bound from 4 to 5,
        // exposing the NUL sentinel slot after the 5-entry jump table.
        while (text.active_pal_translation == .spanish and min_b > 1 and
            (image.codeWord(tv + @as(u32, @intCast(4 * (min_b - 1)))) catch 0) == 0)
        {
            min_b -= 1;
        }
        if (min_b < 1 or min_b > 16) return error.UnresolvedPhaseTableBound;
        const targets = try arena.alloc(u32, @intCast(min_b));
        for (0..@intCast(min_b)) |i| {
            const addr = image.normalizeAddr(try image.codeWord(tv + @as(u32, @intCast(4 * i))));
            targets[i] = addr;
            try cases.append(arena, .{ .index = i, .entry = addr });
        }
        const ind_arr = try arena.alloc(IndirectEdges, 1);
        ind_arr[0] = .{ .pc = item.pc, .targets = targets };
        analysis = try Analysis.init(arena, image, .{ .start = updater, .indirect = ind_arr });
        break;
    }

    if (cases.items.len == 0) {
        var bmap: [16]?u32 = @splat(null);
        var bcount: usize = 0;
        for (branches) |item| {
            const br = item.event.branch;
            if (br.op != 4) continue;
            if (Value.eql(br.a, pval) and br.b == .int_lit and br.b.int_lit >= 0 and br.b.int_lit < 16) {
                const idx: usize = @intCast(br.b.int_lit);
                if (bmap[idx] == null) bcount += 1;
                bmap[idx] = br.taken;
            } else if (Value.eql(br.b, pval) and br.a == .int_lit and br.a.int_lit >= 0 and br.a.int_lit < 16) {
                const idx: usize = @intCast(br.a.int_lit);
                if (bmap[idx] == null) bcount += 1;
                bmap[idx] = br.taken;
            }
        }
        if (bcount < 2) return error.UnresolvedBinaryPhaseDispatch;
        for (0..bcount) |i| {
            const entry = bmap[i] orelse return error.UnresolvedBinaryPhaseDispatch;
            try cases.append(arena, .{ .index = i, .entry = entry });
        }
    }

    const stores = try analysis.collectEvents(arena, .store);
    var inc_counts = std.AutoHashMap(i32, usize).init(arena);
    for (stores) |item| {
        const st = item.event.store;
        const off = field(st.dest, root_val) orelse continue;
        if (!Value.eql(st.dest, pval) and st.value == .op and st.value.op.kind == .add and Value.eql(st.value.op.a, st.dest) and st.value.op.b == .int_lit) {
            const d = st.value.op.b.int_lit;
            if (d == -1 or d == 1) {
                const cur = inc_counts.get(off) orelse 0;
                try inc_counts.put(off, cur + 1);
            }
        }
    }
    var best_off: ?i32 = null;
    var best_cnt: usize = 0;
    var it = inc_counts.iterator();
    while (it.next()) |e| {
        if (e.value_ptr.* > best_cnt or (e.value_ptr.* == best_cnt and (best_off == null or e.key_ptr.* < best_off.?))) {
            best_cnt = e.value_ptr.*;
            best_off = e.key_ptr.*;
        }
    }
    const clock_offset = best_off orelse return error.PhaseClockUnresolved;
    return .{
        .analysis = analysis,
        .root = root_addr,
        .phase_offset = pval.member.offset,
        .clock_offset = clock_offset,
        .cases = try cases.toOwnedSlice(arena),
    };
}

pub const AnalyzeOut = struct {
    facts: SourceFacts,
    analysis: Analysis,
    scopes: []const PhaseScope,
    clocks: []const PhaseClock,
};

pub fn analyzeUpdater(arena: std.mem.Allocator, image: Image, initializer: u32, init_ana: Analysis) !AnalyzeOut {
    var updater = try installedCallback(arena, init_ana);
    var prep: std.ArrayList(u32) = .empty;
    var disp: ?DispatchResult = null;
    for (0..3) |_| {
        if (dispatch(arena, image, updater)) |ok| {
            disp = ok;
            break;
        } else |_| {
            const setup = try Analysis.init(arena, image, .{ .start = updater });
            const next_cb = try installedCallback(arena, setup);
            try prep.append(arena, updater);
            updater = next_cb;
        }
    }
    const d = disp orelse return error.TooManyPreparationCallbacks;
    var cameras: std.ArrayList(CameraCall) = .empty;
    const calls = try d.analysis.collectEvents(arena, .call);
    for (calls) |item| {
        const cl = item.event.call;
        if (cl.target == 0x800F6110) {
            if (cl.args[0] != .int_lit or cl.args[1] != .int_lit) return error.UnresolvedCameraOperands;
            try cameras.append(arena, .{
                .site = item.pc,
                .block = @bitCast(cl.args[0].int_lit),
                .updates = cl.args[1].int_lit,
            });
        }
    }
    var facts = SourceFacts{
        .initializer = initializer,
        .preparation = try prep.toOwnedSlice(arena),
        .updater = updater,
        .state_global = d.root,
        .phase_offset = d.phase_offset,
        .clock_offset = d.clock_offset,
        .cases = d.cases,
        .cameras = try cameras.toOwnedSlice(arena),
        .phases = &.{},
        .camera_schedule = &.{},
    };
    const scopes = try phaseScopes(arena, facts.cases, d.analysis);
    const clocks = try phaseClocks(arena, facts, scopes);
    facts.phases = try timeline(arena, facts, d.analysis.image, scopes, clocks);
    facts.camera_schedule = try cameraSchedule(arena, facts, d.analysis.image, scopes);
    return .{ .facts = facts, .analysis = d.analysis, .scopes = scopes, .clocks = clocks };
}

const Gate = struct { site: u32, op: u8, predicate: Value, other: Value, advance_on_branch: bool };
const Delta = struct { pc: u32, val: i32 };
const ResetConst = struct { pc: u32, val: i32 };
const PhaseClock = struct {
    index: usize,
    entry: u32,
    gates: []const Gate,
    resets: []const ResetConst,
    deltas: []const Delta,
    anchors: []const u32,
};

const PhaseScope = struct {
    options: AnalysisOpts,
    analysis: Analysis,

    pub fn forward(self: PhaseScope, arena: std.mem.Allocator) !Analysis {
        var options = self.options;
        options.cut_backedges = true;
        return Analysis.init(arena, self.analysis.image, options);
    }
};

fn phaseScopes(arena: std.mem.Allocator, cases: []const CaseEntry, updater: Analysis) ![]const PhaseScope {
    const indirect = try updater.indirectEdges(arena);
    const scopes = try arena.alloc(PhaseScope, cases.len);
    for (cases, scopes) |phase, *scope| {
        var barriers: std.ArrayList(u32) = .empty;
        for (cases) |other| {
            if (other.entry != phase.entry) try barriers.append(arena, other.entry);
        }
        const slot = updater.slotOf(phase.entry) orelse return error.MissingCaseEntry;
        const options = AnalysisOpts{
            .start = updater.start,
            .end = updater.end,
            .entry = phase.entry,
            .initial = updater.before[slot],
            .indirect = indirect,
            .barriers = barriers.items,
        };
        scope.* = .{ .options = options, .analysis = try Analysis.init(arena, updater.image, options) };
    }
    return scopes;
}

fn phaseClocks(arena: std.mem.Allocator, facts: SourceFacts, scopes: []const PhaseScope) ![]PhaseClock {
    const root = Value{ .global_addr = facts.state_global };
    const clock = try member(arena, root, facts.clock_offset);
    const phase = try member(arena, root, facts.phase_offset);
    const ctx_cb = try member(arena, .{ .global_addr = 0x8017BE3C }, 20);

    var result = try arena.alloc(PhaseClock, facts.cases.len);
    for (facts.cases, scopes, 0..) |case_item, scope, ci| {
        const entry = case_item.entry;
        const scoped = scope.analysis;
        const reg_seen = try scoped.reachable(arena, entry, null);

        var anchors: std.ArrayList(u32) = .empty;
        const stores = try scoped.collectEvents(arena, .store);
        for (stores) |item| {
            const sidx = scoped.slotOf(item.pc) orelse continue;
            if (!reg_seen[sidx]) continue;
            const st = item.event.store;
            if (Value.eql(st.dest, phase) and st.value != .none and !Value.eql(st.value, phase)) {
                try anchors.append(arena, item.pc);
            } else if (Value.eql(st.dest, ctx_cb) and st.value == .int_lit) {
                try anchors.append(arena, item.pc);
            }
        }

        var gates: std.ArrayList(Gate) = .empty;
        const branches = try scoped.collectEvents(arena, .branch);
        for (branches) |item| {
            const sidx = scoped.slotOf(item.pc) orelse continue;
            if (!reg_seen[sidx]) continue;
            const br = item.event.branch;
            var yes_adv = false;
            var no_adv = false;
            for (anchors.items) |anc| {
                if (try scoped.reaches(arena, br.taken, anc, null)) yes_adv = true;
                if (try scoped.reaches(arena, br.not_taken, anc, null)) no_adv = true;
            }
            if (yes_adv == no_adv) continue;
            if (containsValue(br.a, clock)) {
                try gates.append(arena, .{
                    .site = item.pc,
                    .op = br.op,
                    .predicate = br.a,
                    .other = br.b,
                    .advance_on_branch = yes_adv,
                });
            }
        }

        var constants: std.ArrayList(ResetConst) = .empty;
        var deltas: std.ArrayList(Delta) = .empty;
        for (stores) |item| {
            const sidx = scoped.slotOf(item.pc) orelse continue;
            if (!reg_seen[sidx]) continue;
            const st = item.event.store;
            if (!Value.eql(st.dest, clock)) continue;
            if (st.value == .int_lit) {
                var hits_anchor = false;
                for (anchors.items) |anc| {
                    if (try scoped.reaches(arena, item.pc, anc, null)) {
                        hits_anchor = true;
                        break;
                    }
                }
                if (hits_anchor) try constants.append(arena, .{ .pc = item.pc, .val = st.value.int_lit });
            }
            if (st.value == .op and st.value.op.kind == .add and Value.eql(st.value.op.a, clock) and st.value.op.b == .int_lit) {
                try deltas.append(arena, .{ .pc = item.pc, .val = st.value.op.b.int_lit });
            }
        }

        result[ci] = .{
            .index = case_item.index,
            .entry = entry,
            .gates = try gates.toOwnedSlice(arena),
            .resets = try constants.toOwnedSlice(arena),
            .deltas = try deltas.toOwnedSlice(arena),
            .anchors = try anchors.toOwnedSlice(arena),
        };
    }
    return result;
}

pub fn timeline(arena: std.mem.Allocator, facts: SourceFacts, image: Image, scopes: []const PhaseScope, clocks: []const PhaseClock) ![]PhaseInfo {
    const root = Value{ .global_addr = facts.state_global };
    const clock = try member(arena, root, facts.clock_offset);
    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);
    var init_val: ?i32 = null;

    var init_entries: std.ArrayList(u32) = .empty;
    try init_entries.append(arena, facts.initializer);
    try init_entries.appendSlice(arena, facts.preparation);
    for (init_entries.items) |ep| {
        const init_a = try Analysis.init(arena, image, .{ .start = ep });
        const stores = try init_a.collectEvents(arena, .store);
        for (stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
        for (stores) |st| {
            for (owners.items) |own| {
                const m = try member(arena, own, facts.clock_offset);
                if (Value.eql(st.event.store.dest, m) and st.event.store.value == .int_lit) {
                    init_val = st.event.store.value.int_lit;
                }
            }
        }
    }

    var out = try arena.alloc(PhaseInfo, clocks.len);
    var elapsed: ?i32 = 0;
    for (clocks, scopes, 0..) |ph, scope, pi| {
        const scoped = scope.analysis;

        const Cand = struct { updates: i32, finish: i32, site: u32 };
        var cands: std.ArrayList(Cand) = .empty;
        for (ph.gates) |gate| {
            var limit: ?i32 = null;
            if (gate.predicate == .op and (gate.predicate.op.kind == .lt or gate.predicate.op.kind == .ult) and gate.predicate.op.b == .int_lit and gate.other == .int_lit and gate.other.int_lit == 0) {
                const lim = gate.predicate.op.b.int_lit;
                if (lim >= 1 and lim <= 4096 and (gate.op == 4) == gate.advance_on_branch) limit = lim;
            } else if (gate.op == 7 and !gate.advance_on_branch) {
                limit = 0;
            }
            const lim = limit orelse continue;
            var bypass = false;
            for (ph.anchors) |anc| {
                if (anc != gate.site and try scoped.reaches(arena, ph.entry, anc, gate.site)) {
                    bypass = true;
                    break;
                }
            }
            if (bypass) continue;

            var before_deltas: std.ArrayList(Delta) = .empty;
            for (ph.deltas) |dl| {
                if (try scoped.reaches(arena, ph.entry, dl.pc, null) and try scoped.reaches(arena, dl.pc, gate.site, null)) {
                    try before_deltas.append(arena, dl);
                }
            }
            if (before_deltas.items.len != 1) continue;
            const dl = before_deltas.items[0];
            if (dl.pc != gate.site and try scoped.reaches(arena, ph.entry, gate.site, dl.pc)) continue;
            if ((dl.val != -1 and dl.val != 1) or (lim == 0 and dl.val != -1) or (lim > 0 and dl.val != 1)) continue;
            if (init_val) |iv| {
                const upd = if (dl.val == 1) lim - iv else iv;
                if (upd >= 1 and upd <= 4096) try cands.append(arena, .{ .updates = upd, .finish = lim, .site = gate.site });
            }
        }

        var uniq_upd: ?i32 = null;
        var uniq_fin: ?i32 = null;
        var uniq_site: ?u32 = null;
        var multi = false;
        for (cands.items) |cd| {
            if (uniq_upd == null) {
                uniq_upd = cd.updates;
                uniq_fin = cd.finish;
                uniq_site = cd.site;
            } else if (uniq_upd.? != cd.updates or uniq_fin.? != cd.finish) {
                multi = true;
                break;
            }
        }

        var updates: ?i32 = null;
        var finish: ?i32 = null;
        var comp_site: ?u32 = null;
        var blocker: ?[]const u8 = null;
        if (uniq_upd != null and !multi) {
            updates = uniq_upd;
            finish = uniq_fin;
            comp_site = uniq_site;
        } else {
            var exits: std.ArrayList(u32) = .empty;
            for (scoped.before, 0..) |mb, si| {
                if (mb != null) {
                    const pc = scoped.start + @as(u32, @intCast(si * 4));
                    if (try image.codeWord(pc) == 0x03E00008) try exits.append(arena, pc);
                }
            }
            var anchors2: std.ArrayList(u32) = .empty;
            try anchors2.appendSlice(arena, ph.anchors);
            const calls = try scoped.collectEvents(arena, .call);
            for (calls) |cl| {
                if (cl.event.call.target == 0x800C2DC0 and Value.eql(cl.event.call.args[0], root)) {
                    try anchors2.append(arena, cl.pc);
                }
            }
            var uncond: ?u32 = null;
            if (exits.items.len > 0) {
                for (anchors2.items) |anc| {
                    var blocks_all = true;
                    for (exits.items) |ex| {
                        if (try scoped.reaches(arena, ph.entry, ex, anc)) {
                            blocks_all = false;
                            break;
                        }
                    }
                    if (blocks_all) {
                        uncond = anc;
                        break;
                    }
                }
            }
            if (ph.deltas.len == 0 and uncond != null) {
                updates = 1;
                finish = init_val;
            } else {
                blocker = "phase_clock_depends_on_object_or_unresolved_control";
            }
        }

        // clock_delta
        var dset_val: ?i32 = null;
        var dset_multi = false;
        for (ph.deltas) |dl| {
            if (dset_val == null) dset_val = dl.val else if (dset_val.? != dl.val) dset_multi = true;
        }
        const clock_delta: ?i32 = if (ph.deltas.len == 0) 0 else if (!dset_multi) dset_val else null;

        _ = clock;
        out[pi] = .{
            .index = ph.index,
            .start = elapsed,
            .updates = updates,
            .clock_initial = init_val,
            .completion_site = comp_site,
            .clock_delta = clock_delta,
            .blocker = blocker,
        };
        if (elapsed != null and updates != null) elapsed = elapsed.? + updates.? else elapsed = null;
        if (ph.resets.len == 0) {
            init_val = finish;
        } else {
            var rv: ?i32 = ph.resets[0].val;
            for (ph.resets[1..]) |r| {
                if (r.val != rv.?) {
                    rv = null;
                    break;
                }
            }
            init_val = rv;
        }
    }
    return out;
}

pub fn initialValues(arena: std.mem.Allocator, facts: SourceFacts, image: Image) !std.AutoHashMap(i32, ?i32) {
    const root = Value{ .global_addr = facts.state_global };
    var values = std.AutoHashMap(i32, ?i32).init(arena);
    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);

    var entries: std.ArrayList(u32) = .empty;
    try entries.append(arena, facts.initializer);
    try entries.appendSlice(arena, facts.preparation);
    for (entries.items) |ep| {
        const init_a = try Analysis.init(arena, image, .{ .start = ep });
        const stores = try init_a.collectEvents(arena, .store);
        for (stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
        for (stores) |st| {
            for (owners.items) |own| {
                if (field(st.event.store.dest, own)) |off| {
                    try values.put(off, if (st.event.store.value == .int_lit) st.event.store.value.int_lit else null);
                }
            }
        }
    }
    return values;
}

fn exitValues(arena: std.mem.Allocator, scoped: Analysis, root: Value, phase_offset: i32, out_vals: *std.AutoHashMap(i32, ?i32)) !void {
    const phase_m = try member(arena, root, phase_offset);
    var anchors = std.AutoHashMap(u32, void).init(arena);
    const stores_raw = try scoped.collectEvents(arena, .store);
    const StoreRec = struct { pc: u32, off: i32, val: Value };
    var stores: std.ArrayList(StoreRec) = .empty;
    for (stores_raw) |st| {
        if (Value.eql(st.event.store.dest, phase_m)) try anchors.put(st.pc, {});
        if (field(st.event.store.dest, root)) |off| {
            try stores.append(arena, .{ .pc = st.pc, .off = off, .val = st.event.store.value });
        }
    }
    if (anchors.count() == 0) return;

    const walkStop = struct {
        fn run(a: std.mem.Allocator, sc: Analysis, start_pc: u32, anc: *const std.AutoHashMap(u32, void)) ![]bool {
            const seen = try a.alloc(bool, sc.before.len);
            @memset(seen, false);
            var st: std.ArrayList(u32) = .empty;
            try st.append(a, start_pc);
            while (st.items.len > 0) {
                const pc = st.pop().?;
                const si = sc.slotOf(pc) orelse continue;
                if (seen[si]) continue;
                seen[si] = true;
                if (!anc.contains(pc)) {
                    for (sc.edges[si]) |nx| try st.append(a, nx);
                }
            }
            return seen;
        }
    }.run;

    for (stores.items) |s| {
        if (s.val != .int_lit) continue;
        var bypass = false;
        const reach_no_s = try scoped.reachable(arena, scoped.entry, s.pc);
        var ait = anchors.keyIterator();
        while (ait.next()) |ak| {
            if (ak.* != s.pc) {
                if (scoped.slotOf(ak.*)) |ai| if (reach_no_s[ai]) {
                    bypass = true;
                    break;
                };
            }
        }
        if (bypass) continue;
        const after_s = try walkStop(arena, scoped, s.pc, &anchors);
        var overwritten = false;
        for (stores.items) |other| {
            if (other.pc == s.pc or other.off != s.off) continue;
            if (other.val == .int_lit and other.val.int_lit == s.val.int_lit) continue;
            const osi = scoped.slotOf(other.pc) orelse continue;
            if (!after_s[osi]) continue;
            const reach_o = try walkStop(arena, scoped, other.pc, &anchors);
            var ait2 = anchors.keyIterator();
            while (ait2.next()) |ak2| {
                if (scoped.slotOf(ak2.*)) |ai2| if (reach_o[ai2]) {
                    overwritten = true;
                    break;
                };
            }
            if (overwritten) break;
        }
        if (!overwritten) try out_vals.put(s.off, s.val.int_lit);
    }
}

fn cameraSchedule(arena: std.mem.Allocator, facts: SourceFacts, image: Image, scopes: []const PhaseScope) ![]CameraCall {
    const root = Value{ .global_addr = facts.state_global };
    var values = try initialValues(arena, facts, image);

    var out: std.ArrayList(CameraCall) = .empty;
    for (facts.phases, scopes) |phase, scope| {
        const scoped = scope.analysis;
        const branches = try scoped.collectEvents(arena, .branch);
        const stores = try scoped.collectEvents(arena, .store);

        for (facts.cameras) |cam| {
            const site = cam.site;
            const site_slot = scoped.slotOf(site) orelse continue;
            if (scoped.before[site_slot] == null) continue;

            const reach_site = try scoped.reachable(arena, site, null);
            var equal_clocks: std.ArrayList(i32) = .empty;
            var first_flags: std.ArrayList(i32) = .empty;

            for (branches) |bitem| {
                const br = bitem.event.branch;
                const on_yes = try scoped.reaches(arena, br.taken, site, null);
                const on_no = try scoped.reaches(arena, br.not_taken, site, null);
                if (on_yes == on_no) continue;
                if (!try scoped.reaches(arena, bitem.pc, site, null)) continue;
                if (br.op != 4 and br.op != 5) continue;
                var lhs = br.a;
                var rhs = br.b;
                if (lhs == .int_lit) {
                    const tmp = lhs;
                    lhs = rhs;
                    rhs = tmp;
                }
                const off = field(lhs, root) orelse continue;
                if (rhs != .int_lit) continue;
                const val = rhs.int_lit;
                const eq = (br.op == 4) == on_yes;
                if (off == facts.clock_offset and eq) try equal_clocks.append(arena, val);
                if (off != facts.clock_offset and ((val == 1) == eq) and !((val == 0) == eq)) {
                    const flag = try member(arena, root, off);
                    if (values.get(off)) |mv| if (mv != null and mv.? == 1) {
                        for (stores) |st| {
                            if (Value.eql(st.event.store.dest, flag) and st.event.store.value == .int_lit and st.event.store.value.int_lit == 0) {
                                if (scoped.slotOf(st.pc)) |ss| if (reach_site[ss]) {
                                    try first_flags.append(arena, off);
                                    break;
                                };
                            }
                        }
                    };
                }
            }

            var at: ?i32 = null;
            var clock_val: ?i32 = null;
            if (phase.start) |pst| {
                if (equal_clocks.items.len > 0 and phase.clock_initial != null) {
                    var uniq: ?i32 = equal_clocks.items[0];
                    for (equal_clocks.items[1..]) |ec| if (ec != uniq.?) {
                        uniq = null;
                        break;
                    };
                    if (uniq) |uv| {
                        clock_val = uv;
                        if (uv == phase.clock_initial.?) at = pst + 1;
                    }
                } else if (first_flags.items.len > 0) {
                    at = pst + 1;
                }
            }
            try out.append(arena, .{
                .site = site,
                .block = cam.block,
                .updates = cam.updates,
                .phase = phase.index,
                .clock = clock_val,
                .at = at,
                .blocker = if (at != null) null else "camera_trigger_needs_scalar_or_object_progress",
            });
        }
        try exitValues(arena, scoped, root, facts.phase_offset, &values);
    }
    return out.toOwnedSlice(arena);
}
