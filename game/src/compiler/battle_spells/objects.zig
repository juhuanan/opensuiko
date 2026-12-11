//! Constructor calls, column specifications/motion, source tints/scales, flashes, and orbit extraction.
const std = @import("std");
const mips = @import("mips.zig");
const timeline_mod = @import("timeline.zig");
const scalars_mod = @import("scalars.zig");

const graphic_ctor = timeline_mod.graphic_ctor;
const column_ctor = timeline_mod.column_ctor;
const column_setter = timeline_mod.column_setter;
const flash_ctor = timeline_mod.flash_ctor;
const Image = mips.Image;
const sx16 = mips.sx16;
const Value = mips.Value;
const operation = mips.operation;
const member = mips.member;
const field = mips.field;
const containsValue = mips.containsValue;
const NestedSpec = mips.NestedSpec;
const RecordItem = mips.RecordItem;
const Analysis = mips.Analysis;
const SourceFacts = timeline_mod.SourceFacts;
const SpellSource = scalars_mod.SpellSource;
const ScalarExpr = scalars_mod.ScalarExpr;
const ScalarGuard = scalars_mod.ScalarGuard;
const ScalarPlan = scalars_mod.ScalarPlan;
const scalarChannels = scalars_mod.scalarChannels;
const sampleScalarChannels = scalars_mod.sampleScalarChannels;
const casterTintBinding = scalars_mod.casterTintBinding;
const spriteScaleBinding = scalars_mod.spriteScaleBinding;
const stackConstant = scalars_mod.stackConstant;
const destinationReg = scalars_mod.destinationReg;
const diffValues = scalars_mod.diffValues;
const countedLoop = scalars_mod.countedLoop;

pub const StoreOffset = struct { offset: i32, value: Value };

pub const SetterCall = struct { site: u32, arguments: [5]Value };

pub const ConstructorObject = struct {
    site: u32,
    instance: usize,
    indices: []const usize,
    animation: ?i32,
    delay: ?i32,
    looping: ?i32,
    enabled: ?i32,
    size: ?i32,
    slot: ?i32,
    initial: []const StoreOffset,
    arguments: [4]Value,
    stack: [9]?i32, // offsets 16, 20, ..., 48
    setters: []const SetterCall,

    pub fn getInitial(self: ConstructorObject, off: i32) ?i32 {
        for (self.initial) |item| if (item.offset == off and item.value == .int_lit) return item.value.int_lit;
        return null;
    }
};

pub const ConstructorResult = struct {
    objects: []const ConstructorObject,
    blocked: usize,
};

pub const ConstructorOpts = struct {
    party_count: i32 = 6,
    constructor: u32 = graphic_ctor,
    setters: []const u32 = &.{},
};

pub fn constructors(arena: std.mem.Allocator, image: Image, facts: SourceFacts, opts: ConstructorOpts) !ConstructorResult {
    const root = Value{ .global_addr = facts.state_global };
    var entries: std.ArrayList(u32) = .empty;
    try entries.append(arena, facts.initializer);
    try entries.appendSlice(arena, facts.preparation);

    var rows: std.ArrayList(ConstructorObject) = .empty;
    var blocked_cnt: usize = 0;

    for (entries.items) |entry| {
        const full = try Analysis.init(arena, image, .{ .start = entry });
        const first = try Analysis.init(arena, image, .{ .start = entry, .cut_backedges = true });
        var owners: std.ArrayList(Value) = .empty;
        try owners.append(arena, root);
        for (try first.collectEvents(arena, .store)) |st| {
            if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
        }

        const backedges = blk: {
            var list: std.ArrayList(RecordItem) = .empty;
            for (try full.collectEvents(arena, .branch)) |br| {
                if (br.event.branch.taken <= br.pc) try list.append(arena, br);
            }
            break :blk list;
        };

        const full_calls = try full.collectEvents(arena, .call);
        const first_calls = try first.collectEvents(arena, .call);

        for (first_calls) |citem| {
            if (citem.event.call.target != opts.constructor) continue;
            const site = citem.pc;
            var enc: std.ArrayList(RecordItem) = .empty;
            for (backedges.items) |be| {
                if (be.event.branch.taken <= site and site <= be.pc) try enc.append(arena, be);
            }
            std.mem.sort(RecordItem, enc.items, {}, struct {
                fn less(_: void, a: RecordItem, b: RecordItem) bool {
                    return a.event.branch.taken < b.event.branch.taken;
                }
            }.less);
            if (enc.items.len > 4) {
                blocked_cnt += 1;
                continue;
            }
            var overlap_bad = false;
            if (enc.items.len > 1) {
                for (0..enc.items.len - 1) |k| {
                    const out_b = enc.items[k].event.branch;
                    const in_b = enc.items[k + 1].event.branch;
                    if (!(out_b.taken < in_b.taken and in_b.not_taken <= out_b.not_taken)) overlap_bad = true;
                }
            }
            if (overlap_bad) {
                blocked_cnt += 1;
                continue;
            }

            const SpecState = struct {
                scoped: Analysis,
                contexts: []const Analysis,
                indices: []const usize,
            };
            var states: std.ArrayList(SpecState) = .empty;
            const base_ctx = try arena.dupe(Analysis, &.{first});
            try states.append(arena, .{ .scoped = first, .contexts = base_ctx, .indices = &.{} });

            var spec_err = false;
            for (enc.items, 0..) |be, depth| {
                var expanded: std.ArrayList(SpecState) = .empty;
                var nested_written: [32]bool = @splat(false);
                for (enc.items[depth + 1 ..]) |nb| {
                    var nwpc = nb.event.branch.taken;
                    while (nwpc <= nb.event.branch.not_taken - 4) : (nwpc += 4) {
                        if (destinationReg(try image.codeWord(nwpc))) |dr| nested_written[dr] = true;
                    }
                }
                for (states.items) |st_state| {
                    const lp = countedLoop(arena, st_state.scoped, be.event.branch.taken, be.event.branch.not_taken, be.event.branch.op, opts.party_count) catch {
                        spec_err = true;
                        break;
                    };
                    if (nested_written[lp.counter]) {
                        spec_err = true;
                        break;
                    }
                    var written: [32]bool = @splat(false);
                    var wpc = lp.head;
                    while (wpc <= lp.tail + 4) : (wpc += 4) {
                        if (destinationReg(try image.codeWord(wpc))) |dr| written[dr] = true;
                    }
                    const hslot = st_state.scoped.slotOf(lp.head).?;
                    const tslot = st_state.scoped.slotOf(lp.tail).?;
                    for (0..lp.count) |idx| {
                        var regs = st_state.scoped.before[hslot].?;
                        for (0..32) |r| {
                            if (!written[r]) continue;
                            const step = diffValues(st_state.scoped.after[tslot].?[r], regs[r]);
                            if (idx > 0 and nested_written[r]) {
                                regs[r] = .none;
                            } else if (step != null and step.? != 0) {
                                regs[r] = try operation(arena, .add, regs[r], .{ .int_lit = step.? * @as(i32, @intCast(idx)) });
                            } else if (idx > 0 and step == null) {
                                regs[r] = .none;
                            }
                        }
                        regs[0] = .{ .int_lit = 0 };
                        const sc = try Analysis.init(arena, image, .{
                            .start = entry,
                            .end = lp.tail + 8,
                            .entry = lp.head,
                            .initial = regs,
                            .cut_backedges = true,
                        });
                        var ctx_new = try arena.alloc(Analysis, st_state.contexts.len + 1);
                        @memcpy(ctx_new[0..st_state.contexts.len], st_state.contexts);
                        ctx_new[st_state.contexts.len] = sc;
                        var idx_new = try arena.alloc(usize, st_state.indices.len + 1);
                        @memcpy(idx_new[0..st_state.indices.len], st_state.indices);
                        idx_new[st_state.indices.len] = idx;
                        try expanded.append(arena, .{ .scoped = sc, .contexts = ctx_new, .indices = idx_new });
                        if (expanded.items.len > 128) return error.UnsafeConstructorInstanceCount;
                    }
                }
                if (spec_err) break;
                states = expanded;
            }
            if (spec_err) {
                blocked_cnt += 1;
                continue;
            }

            for (states.items, 0..) |st_state, inst_idx| {
                const scoped = st_state.scoped;
                const sc_calls = try scoped.collectEvents(arena, .call);
                var found_call: ?[4]Value = null;
                for (sc_calls) |sc| {
                    if (sc.pc == site) {
                        found_call = sc.event.call.args;
                        break;
                    }
                }
                const call_args = found_call orelse {
                    blocked_cnt += 1;
                    break;
                };
                const handle = Value{ .call = .{ .target = opts.constructor, .pc = site } };
                const sc_stores = try scoped.collectEvents(arena, .store);

                var slot_uniq: ?i32 = null;
                var slot_multi = false;
                for (sc_stores) |st| {
                    if (!Value.eql(st.event.store.value, handle)) continue;
                    for (owners.items) |own| {
                        if (field(st.event.store.dest, own)) |sl| {
                            if (slot_uniq == null) slot_uniq = sl else if (slot_uniq.? != sl) slot_multi = true;
                        }
                    }
                }

                const evalStack = struct {
                    fn get(a: std.mem.Allocator, ctxs: []const Analysis, s: u32, off: i32) !?i32 {
                        var ci = ctxs.len;
                        while (ci > 0) {
                            ci -= 1;
                            const ctx = ctxs[ci];
                            if (stackConstant(a, ctx, s, off)) |v| return v else |_| {
                                const sp = ctx.before[ctx.slotOf(s).?].?[29];
                                const targ = try member(a, sp, off);
                                for (try ctx.collectEvents(a, .store)) |cst| {
                                    if (Value.eql(cst.event.store.dest, targ)) return null;
                                }
                            }
                        }
                        return null;
                    }
                }.get;

                var init_list: std.ArrayList(StoreOffset) = .empty;
                for (sc_stores) |st| {
                    if (field(st.event.store.dest, handle)) |off| {
                        try init_list.append(arena, .{ .offset = off, .value = st.event.store.value });
                    }
                }

                var st_vals: [9]?i32 = @splat(null);
                if (opts.constructor != graphic_ctor) {
                    for (0..9) |si| {
                        st_vals[si] = try evalStack(arena, st_state.contexts, site, @intCast(16 + 4 * si));
                    }
                } else {
                    st_vals[0] = try evalStack(arena, st_state.contexts, site, 16);
                    st_vals[1] = try evalStack(arena, st_state.contexts, site, 20);
                }

                var setter_list: std.ArrayList(SetterCall) = .empty;
                if (opts.setters.len > 0) {
                    for (sc_calls) |sc| {
                        if (sc.pc <= site) continue;
                        var is_setter = false;
                        for (opts.setters) |st_addr| if (sc.event.call.target == st_addr) {
                            is_setter = true;
                            break;
                        };
                        if (!is_setter) continue;
                        const sarg = stackConstant(arena, scoped, sc.pc, 16) catch null;
                        try setter_list.append(arena, .{
                            .site = sc.pc,
                            .arguments = .{
                                sc.event.call.args[0],
                                sc.event.call.args[1],
                                sc.event.call.args[2],
                                sc.event.call.args[3],
                                if (sarg) |v| .{ .int_lit = v } else .none,
                            },
                        });
                    }
                }

                try rows.append(arena, .{
                    .site = site,
                    .instance = inst_idx,
                    .indices = st_state.indices,
                    .animation = if (call_args[1] == .int_lit) call_args[1].int_lit else null,
                    .delay = if (call_args[2] == .int_lit) call_args[2].int_lit else null,
                    .looping = if (call_args[3] == .int_lit) call_args[3].int_lit else null,
                    .enabled = st_vals[0],
                    .size = st_vals[1],
                    .slot = if (!slot_multi) slot_uniq else null,
                    .initial = try init_list.toOwnedSlice(arena),
                    .arguments = call_args,
                    .stack = st_vals,
                    .setters = try setter_list.toOwnedSlice(arena),
                });
            }
        }

        // Check calls present in full CFG that weren't reached in acyclic first
        for (full_calls) |fc| {
            if (fc.event.call.target != opts.constructor) continue;
            var found_acyclic = false;
            for (first_calls) |ac| if (ac.pc == fc.pc) {
                found_acyclic = true;
                break;
            };
            if (!found_acyclic) blocked_cnt += 1;
        }
    }
    return .{ .objects = try rows.toOwnedSlice(arena), .blocked = blocked_cnt };
}

// =========================================================================
// Shared column constructors & motion (`spell_scene_columns.py`)
// =========================================================================

pub const ColumnSpec = struct {
    site: u32,
    slot: i32,
    segments: u8,
    semitransparent: bool,
    blend: []const u8,
    lower_radius: i32,
    lower_height: i32,
    lower_color: [3]u16,
    upper_radius: i32,
    upper_height: i32,
    upper_color: [3]u16,
    enabled: bool,
    angles: [3]i32,
    scale: [3]i32,
};

pub fn fieldIncrement(arena: std.mem.Allocator, scoped: Analysis, dest: Value, aliases: []const Value) !i32 {
    const stores = try scoped.collectEvents(arena, .store);
    var found: ?i32 = null;
    for (stores) |st| {
        const s = st.event.store;
        if (!Value.eql(s.dest, dest)) continue;
        if (s.value == .op and s.value.op.kind == .add and s.value.op.b == .int_lit) {
            var ok = Value.eql(s.value.op.a, dest);
            for (aliases) |al| if (Value.eql(s.value.op.a, al)) {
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

pub fn helperSlot(arena: std.mem.Allocator, init_a: Analysis, root: Value, handle: Value, mode: enum { unique, last_match }) !i32 {
    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);
    const stores = try init_a.collectEvents(arena, .store);
    for (stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
    var found: ?i32 = null;
    for (stores) |st| {
        if (!Value.eql(st.event.store.value, handle)) continue;
        for (owners.items) |own| {
            if (field(st.event.store.dest, own)) |sl| {
                if (mode == .unique and found != null and found.? != sl) return error.UnresolvedSupportHelperBinding;
                found = sl;
            }
        }
    }
    for (owners.items) |own| {
        if (field(handle, own)) |sl| {
            if (mode == .unique and found != null and found.? != sl) return error.UnresolvedSupportHelperBinding;
            found = sl;
        }
    }
    return found orelse error.UnresolvedSupportHelperBinding;
}

pub fn columnConstructors(arena: std.mem.Allocator, image: Image, facts: SourceFacts) ![]ColumnSpec {
    const root = Value{ .global_addr = facts.state_global };
    const decoded = try constructors(arena, image, facts, .{
        .constructor = column_ctor,
        .setters = &.{column_setter},
    });
    if (decoded.objects.len == 0) return &.{};
    const witnesses = [_]struct { pc: u32, w: u32 }{
        .{ .pc = 0x8012088C, .w = 0xAC850028 }, .{ .pc = 0x80120890, .w = 0xAC860030 },
        .{ .pc = 0x80120894, .w = 0xAC87002C }, .{ .pc = 0x8012089C, .w = 0xAC820034 },
        .{ .pc = 0x80120A84, .w = 0xAEE00000 }, .{ .pc = 0x80120AB4, .w = 0xA440003C },
        .{ .pc = 0x80120AB8, .w = 0xA440003E }, .{ .pc = 0x80120ABC, .w = 0xA4400040 },
        .{ .pc = 0x80120AC0, .w = 0xAC430048 }, .{ .pc = 0x80120AC4, .w = 0xAC43004C },
        .{ .pc = 0x80120AC8, .w = 0xAC430050 },
    };
    for (witnesses) |wt| {
        if (!(try image.matchesWord(wt.pc, wt.w))) return error.ColumnConstructorSourceChanged;
    }

    const init_a = try Analysis.init(arena, image, .{ .start = facts.initializer, .cut_backedges = true });
    const init_stores = try init_a.collectEvents(arena, .store);
    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);
    for (init_stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);

    var out: std.ArrayList(ColumnSpec) = .empty;
    for (decoded.objects) |row| {
        const slot = row.slot orelse return error.DynamicColumnSlot;
        var matched_setter: ?[4]i32 = null;
        var matched_count: usize = 0;
        for (row.setters) |st| {
            const targ = if (st.arguments[0] == .call and st.arguments[0].call.target == column_ctor and st.arguments[0].call.pc == row.site)
                slot
            else
                (helperSlot(arena, init_a, root, st.arguments[0], .unique) catch continue);
            if (targ == slot) {
                if (st.arguments[1] == .int_lit and st.arguments[2] == .int_lit and st.arguments[3] == .int_lit and st.arguments[4] == .int_lit) {
                    matched_setter = .{ st.arguments[1].int_lit, st.arguments[2].int_lit, st.arguments[3].int_lit, st.arguments[4].int_lit };
                    matched_count += 1;
                }
            }
        }
        const shape: [4]i32 = if (matched_count == 1)
            matched_setter.?
        else if (row.setters.len == 0 and row.getInitial(40) != null and row.getInitial(44) != null and row.getInitial(48) != null and row.getInitial(52) != null)
            .{ row.getInitial(40).?, row.getInitial(48).?, row.getInitial(44).?, row.getInitial(52).? }
        else
            return error.UnresolvedColumnEndpoints;

        var vals = [_]i32{ 0, 0, 0, 0, 4096, 4096, 4096 }; // offsets 0, 60, 62, 64, 72, 76, 80
        const field_offs = [7]i32{ 0, 60, 62, 64, 72, 76, 80 };
        for (row.initial) |ii| {
            if (ii.value != .int_lit) continue;
            for (field_offs, 0..) |fo, fi| if (ii.offset == fo) {
                vals[fi] = ii.value.int_lit;
            };
        }
        for (init_stores) |st| {
            if (st.pc <= row.site or st.event.store.dest != .member or st.event.store.value != .int_lit) continue;
            const d = st.event.store.dest.member;
            var owner_match = false;
            for (owners.items) |own| {
                if (field(d.base, own)) |bs| if (bs == slot) {
                    owner_match = true;
                    break;
                };
            }
            if (!owner_match) continue;
            for (field_offs, 0..) |fo, fi| if (d.offset == fo) {
                vals[fi] = st.event.store.value.int_lit;
            };
        }

        const args0 = row.arguments[0].int_lit;
        const args1 = row.arguments[1].int_lit;
        const args2 = row.arguments[2].int_lit;
        const lower_c = [3]u16{ @intCast(row.stack[3].? & 255), @intCast(row.stack[4].? & 255), @intCast(row.stack[5].? & 255) }; // stack[28,32,36]
        const upper_c = [3]u16{ @intCast(row.stack[6].? & 255), @intCast(row.stack[7].? & 255), @intCast(row.stack[8].? & 255) }; // stack[40,44,48]
        try out.append(arena, .{
            .site = row.site,
            .slot = slot,
            .segments = @intCast(args0),
            .semitransparent = args1 != 0,
            .blend = if (args2 == 1) "additive" else if (args2 == 2) "subtractive" else "unsupported",
            .lower_radius = shape[0],
            .lower_height = shape[2],
            .lower_color = lower_c,
            .upper_radius = shape[1],
            .upper_height = shape[3],
            .upper_color = upper_c,
            .enabled = vals[0] != 0,
            .angles = .{ vals[1], vals[2], vals[3] },
            .scale = .{ vals[4], vals[5], vals[6] },
        });
    }
    return out.toOwnedSlice(arena);
}

pub const ColumnParam = enum(usize) {
    enabled = 0,
    lower_radius = 1,
    lower_height = 2,
    upper_radius = 3,
    upper_height = 4,
    angle_x = 5,
    angle_y = 6,
    angle_z = 7,
    scale_x = 8,
    scale_y = 9,
    scale_z = 10,
};

pub const column_param_offsets = [11]i32{ 0, 40, 44, 48, 52, 60, 62, 64, 72, 76, 80 };
pub const column_param_bits = [11]u8{ 32, 32, 32, 32, 32, 16, 16, 16, 32, 32, 32 };

pub const ColumnBinding = struct {
    column: ColumnSpec,
    keys: [11]i32,
};

pub const ColumnMotion = struct {
    plan: ScalarPlan,
    columns: []const ColumnBinding,
};

pub fn columnMotion(spell: *SpellSource) !ColumnMotion {
    const arena = spell.arena;
    const image = spell.image;
    const out_an = try spell.analyze();
    const cols = try columnConstructors(arena, image, out_an.facts);
    const facts = out_an.facts;
    const analysis = out_an.analysis;

    const root = Value{ .global_addr = facts.state_global };
    var nested_list: std.ArrayList(NestedSpec) = .empty;
    var bindings = try arena.alloc(ColumnBinding, cols.len);

    for (cols, 0..) |col, ci| {
        const vals = [11]i32{
            @intFromBool(col.enabled),
            col.lower_radius,
            col.lower_height,
            col.upper_radius,
            col.upper_height,
            col.angles[0],
            col.angles[1],
            col.angles[2],
            col.scale[0],
            col.scale[1],
            col.scale[2],
        };
        const owner = try member(arena, root, col.slot);
        var keys: [11]i32 = undefined;
        for (column_param_offsets, column_param_bits, 0..) |poff, pbits, pi| {
            const key: i32 = 65536 + 256 * @as(i32, @intCast(ci)) + poff;
            keys[pi] = key;
            try nested_list.append(arena, .{
                .dest = try member(arena, owner, poff),
                .key = key,
                .initial = vals[pi],
                .bits = pbits,
            });
        }
        bindings[ci] = .{ .column = col, .keys = keys };
    }

    const nested = try nested_list.toOwnedSlice(arena);
    var plan = try scalarChannels(arena, out_an, nested);

    for (try analysis.collectEvents(arena, .store)) |st| {
        if (st.event.store.dest != .none) continue;
        const store = try image.storeAtSite(st.pc) orelse continue;
        for (column_param_offsets, column_param_bits, 0..) |poff, pbits, pi| {
            if (store.offset == poff and store.width == pbits) {
                for (bindings) |b| {
                    try plan.blocked.put(b.keys[pi], "unbound_column_writer");
                }
            }
        }
    }

    for (try analysis.collectEvents(arena, .call)) |cl| {
        const c = cl.event.call;
        if (c.target == 0x80120B58) continue;
        var is_col_vec = false;
        if (c.target == 0x801207B4) {
            is_col_vec = true;
            for (0..3) |ax| {
                const target = try member(arena, c.args[3], @intCast(4 * ax));
                var in_n = false;
                for (nested) |nf| if (Value.eql(nf.dest, target)) {
                    in_n = true;
                    break;
                };
                if (!in_n) {
                    is_col_vec = false;
                    break;
                }
            }
        }
        if (is_col_vec) continue;
        for (bindings) |b| {
            const owner = try member(arena, root, b.column.slot);
            var uses = false;
            for (c.args) |arg| if (containsValue(arg, owner)) {
                uses = true;
                break;
            };
            if (uses) {
                for (b.keys) |k| {
                    try plan.blocked.put(k, "unlowered_column_helper");
                }
            }
        }
    }

    try plan.removeBlockedChannels();
    return .{ .plan = plan, .columns = bindings };
}

// =========================================================================
// Shared consumers: source_tints, source_scales, screen_flashes, orbits
// =========================================================================

pub fn sourceTints(spell: *SpellSource, duration: usize) ![]const [3]u16 {
    const arena = spell.arena;
    const res = try spell.analyze();
    const plan = try spell.scalarPlan();
    const binding = (try casterTintBinding(arena, res.facts, res.analysis)) orelse return error.UnresolvedCasterTint;
    const flds = [_]i32{binding.field_offset};
    const samples = try sampleScalarChannels(arena, plan, @intCast(duration - 1), &flds);
    const vals = samples.get(binding.field_offset).?;
    const out = try arena.alloc([3]u16, duration);
    for (0..duration) |u| {
        const raw = if (u < vals.len) vals[u] else vals[vals.len - 1];
        const c: u16 = @intCast((@as(u32, @bitCast(raw)) >> 12) & 255);
        out[u] = .{ c, c, c };
    }
    return out;
}

pub fn sourceScales(spell: *SpellSource, duration: usize, fields_opt: ?[3]?i32) ![]const [3]i32 {
    const arena = spell.arena;
    const res = try spell.analyze();
    const plan = try spell.scalarPlan();
    const flds = fields_opt orelse ((try spriteScaleBinding(arena, res.facts, res.analysis)) orelse return error.UnresolvedSpriteScale);
    var req: std.ArrayList(i32) = .empty;
    for (flds) |mf| if (mf) |f| try req.append(arena, f);
    const samples = try sampleScalarChannels(arena, plan, @intCast(duration - 1), req.items);
    const out = try arena.alloc([3]i32, duration);
    for (0..duration) |u| {
        for (flds, 0..) |mf, ax| {
            out[u][ax] = if (mf) |f| (samples.get(f).?[u] >> 12) else 4096;
        }
    }
    return out;
}

pub const FlashCamResolve = struct {
    site: u32,
    updates_at: std.ArrayList(i32),
};

pub const ScreenWashData = struct {
    depth: i32,
    blend: []const u8,
    colors: []const ?[3]u16,
};

pub fn screenFlashes(
    spell: *SpellSource,
    cam_events: ?[]FlashCamResolve,
) ![]ScreenWashData {
    const arena = spell.arena;
    const image = spell.image;
    const res = try spell.analyze();
    const calls = try res.analysis.collectEvents(arena, .call);
    var has_helper = false;
    for (calls) |cl| if (cl.event.call.target == 0x8011D264 or cl.event.call.target == 0x8011D3D4) {
        has_helper = true;
        break;
    };
    if (!has_helper) return &.{};
    for (res.facts.phases) |p| if (p.updates == null) return error.ScreenFlashNeedsTimeline;

    const init_a = try spell.initializerAnalysis(.full);
    const root = Value{ .global_addr = res.facts.state_global };
    const init_calls = try init_a.collectEvents(arena, .call);
    const init_stores = try init_a.collectEvents(arena, .store);
    const plan = try spell.scalarPlan();
    const scalar_samples = try sampleScalarChannels(arena, plan, null, null);
    const clocks = res.clocks;

    var out: std.ArrayList(ScreenWashData) = .empty;
    for (init_calls) |citem| {
        if (citem.event.call.target != flash_ctor) continue;
        const total = citem.event.call.args[0].int_lit;
        const handle = Value{ .call = .{ .target = flash_ctor, .pc = citem.pc } };
        const slot = try helperSlot(arena, init_a, root, handle, .unique);
        const owner = try member(arena, root, slot);

        var st72: i32 = 0;
        var st76: i32 = total;
        var st80: i32 = total;
        var st88: i32 = 0;

        var owners: std.ArrayList(Value) = .empty;
        try owners.append(arena, root);
        for (init_stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
        for (init_stores) |st| {
            var off_opt = field(st.event.store.dest, handle);
            if (off_opt == null) {
                for (owners.items) |p| {
                    off_opt = field(st.event.store.dest, try member(arena, p, slot));
                    if (off_opt != null) break;
                }
            }
            if (off_opt) |off| {
                const v = st.event.store.value.int_lit;
                switch (off) {
                    72 => st72 = v,
                    76 => st76 = v,
                    80 => st80 = v,
                    88 => st88 = v,
                    else => {},
                }
            }
        }

        const depth = st72;
        var samples: std.ArrayList(?[3]u16) = .empty;
        try samples.append(arena, null);

        for (res.facts.phases, res.scopes, 0..) |phase, scope, pi| {
            const scoped = scope.analysis;
            const entry = scoped.entry;

            const ActKind = union(enum) { in_fade, out_fade, camera: usize, set_field: struct { key: i32, val: i32 } };
            const FlashAct = struct { kind: ActKind, guards: []const ScalarGuard };
            var actions: std.ArrayList(FlashAct) = .empty;

            const FlashLower = struct {
                fn run(a: std.mem.Allocator, val: Value, own: Value, rt: Value) !*const ScalarExpr {
                    if (val == .int_lit) {
                        const p = try a.create(ScalarExpr);
                        p.* = .{ .int_lit = val.int_lit };
                        return p;
                    }
                    if (field(val, own)) |hf| if (hf == 72 or hf == 76 or hf == 80 or hf == 88) {
                        const p = try a.create(ScalarExpr);
                        p.* = .{ .value_ref = -(100000 + hf) };
                        return p;
                    };
                    if (field(val, rt)) |rf| {
                        const p = try a.create(ScalarExpr);
                        p.* = .{ .value_ref = rf };
                        return p;
                    }
                    if (val == .op) {
                        const p = try a.create(ScalarExpr);
                        p.* = .{ .op = .{
                            .kind = val.op.kind,
                            .a = try run(a, val.op.a, own, rt),
                            .b = try run(a, val.op.b, own, rt),
                        } };
                        return p;
                    }
                    return error.UnresolvedFlashGuardExpr;
                }
            }.run;

            const branches = try scoped.collectEvents(arena, .branch);
            for (scoped.records, 0..) |evs, idx| {
                const pc = scoped.start + @as(u32, @intCast(idx * 4));
                for (evs) |ev| {
                    var ak: ?ActKind = null;
                    switch (ev) {
                        .call => |cl| {
                            if ((cl.target == 0x8011D264 or cl.target == 0x8011D3D4) and Value.eql(cl.args[0], owner)) {
                                ak = if (cl.target == 0x8011D264) .in_fade else .out_fade;
                            } else if (cam_events) |ces| {
                                for (ces, 0..) |ce, ci| if (ce.site == pc) {
                                    ak = .{ .camera = ci };
                                    break;
                                };
                            }
                        },
                        .store => |st| {
                            if (field(st.dest, owner)) |sf| {
                                if (sf == 72 or sf == 76 or sf == 80 or sf == 88) {
                                    ak = .{ .set_field = .{ .key = -(100000 + sf), .val = st.value.int_lit } };
                                }
                            }
                        },
                        else => {},
                    }
                    if (ak == null) continue;
                    var guards: std.ArrayList(ScalarGuard) = .empty;
                    for (branches) |br_it| {
                        if (br_it.pc == pc or try scoped.reaches(arena, entry, pc, br_it.pc)) continue;
                        const br = br_it.event.branch;
                        const on_yes = try scoped.reaches(arena, br.taken, pc, null);
                        const on_no = try scoped.reaches(arena, br.not_taken, pc, null);
                        if (on_yes == on_no) continue;
                        const le = try FlashLower(arena, br.a, owner, root);
                        const re = if (br.op == 1) blk: {
                            const p = try arena.create(ScalarExpr);
                            p.* = .{ .int_lit = @intCast((try image.codeWord(br_it.pc) >> 16) & 31) };
                            break :blk p;
                        } else try FlashLower(arena, br.b, owner, root);
                        try guards.append(arena, .{ .op = br.op, .left = le, .right = re, .wanted = on_yes });
                    }
                    try actions.append(arena, .{ .kind = ak.?, .guards = try guards.toOwnedSlice(arena) });
                }
            }

            const upd = phase.updates.?;
            if (actions.items.len == 0) {
                try samples.appendNTimes(arena, null, @intCast(upd));
                continue;
            }
            const step = clocks[pi].deltas[0].val;
            var age: i32 = 0;
            while (age < upd) : (age += 1) {
                const update_i = phase.start.? + age + 1;
                var inputs = std.AutoHashMap(i32, i32).init(arena);
                var ss_it = scalar_samples.iterator();
                while (ss_it.next()) |se| try inputs.put(se.key_ptr.*, se.value_ptr.*[@intCast(update_i - 1)]);
                try inputs.put(res.facts.clock_offset, phase.clock_initial.? + step * age);
                try inputs.put(res.facts.phase_offset, @intCast(phase.index));

                var color: ?[3]u16 = null;
                for (actions.items) |act| {
                    try inputs.put(-(100000 + 72), st72);
                    try inputs.put(-(100000 + 76), st76);
                    try inputs.put(-(100000 + 80), st80);
                    try inputs.put(-(100000 + 88), st88);
                    var ok = true;
                    for (act.guards) |g| {
                        if (!(try g.check(&inputs))) {
                            ok = false;
                            break;
                        }
                    }
                    if (!ok) continue;
                    switch (act.kind) {
                        .camera => |ci| try cam_events.?[ci].updates_at.append(arena, update_i),
                        .set_field => |sf| switch (sf.key) {
                            -(100000 + 72) => st72 = sf.val,
                            -(100000 + 76) => st76 = sf.val,
                            -(100000 + 80) => st80 = sf.val,
                            -(100000 + 88) => st88 = sf.val,
                            else => {},
                        },
                        .in_fade, .out_fade => {
                            const is_in = act.kind == .in_fade;
                            if ((is_in and st80 > 0) or (!is_in and st80 < st76)) {
                                const sign: i32 = if (is_in) 1 else -1;
                                st88 = st88 +% sign * @divFloor(@as(i32, 0xFF000), st76);
                                st80 -= sign;
                                const ch: u16 = @intCast((@as(u32, @bitCast(st88)) >> 12) & 255);
                                color = .{ ch, ch, ch };
                            }
                        },
                    }
                }
                try samples.append(arena, color);
            }
        }

        var any_non_null = false;
        for (samples.items) |s| if (s != null) {
            any_non_null = true;
            break;
        };
        if (any_non_null) {
            try out.append(arena, .{
                .depth = depth,
                .blend = "additive",
                .colors = try samples.toOwnedSlice(arena),
            });
        }
    }
    return out.toOwnedSlice(arena);
}

pub const OrbitRandomFields = struct {
    size_mod: i32,
    size_bias: i32,
    angle_mod: i32,
    angle_bias: i32,
    height_range: i32,
};

pub fn orbitRandomParameters(image: Image, init_a: Analysis, ctor_site: u32) !OrbitRandomFields {
    var size_mod: ?i32 = null;
    var size_bias: i32 = 0;
    var angle_mod: ?i32 = null;
    var angle_bias: i32 = 0;

    for (init_a.before, 0..) |mb, si| {
        const st_regs = mb orelse continue;
        const pc = init_a.start + @as(u32, @intCast(si * 4));
        if (pc + 16 >= init_a.end) continue;
        const shift = try image.codeWord(pc);
        const left = try image.codeWord(pc + 4);
        const sub = try image.codeWord(pc + 8);
        if ((shift >> 26) != 0 or (shift & 63) != 3 or (left >> 26) != 0 or (left & 63) != 0 or (sub >> 26) != 0 or (sub & 63) != 35) continue;
        const reg = (shift >> 11) & 31;
        const bits: u5 = @truncate(shift >> 6);
        if (((left >> 11) & 31) != reg or ((left >> 16) & 31) != reg or ((left >> 6) & 31) != bits or ((sub >> 11) & 31) != reg or ((sub >> 16) & 31) != reg) continue;

        const val = try image.codeWord(pc + 12);
        var bias: i32 = 0;
        var spc = pc + 12;
        if ((val >> 26) == 9 and ((val >> 21) & 31) == reg and ((val >> 16) & 31) == reg) {
            bias = sx16(val);
            spc += 4;
        }
        // GCC 2.5.x may schedule an unrelated argument store and `jal` before storing `reg` in the delay slot.
        for (0..3) |step| {
            const cand_pc = spc + @as(u32, @intCast(step * 4));
            if (cand_pc >= init_a.end) break;
            const sw = try image.codeWord(cand_pc);
            if (((sw >> 16) & 31) != reg) continue;
            const sslot = init_a.slotOf(cand_pc) orelse continue;
            const s_regs = init_a.before[sslot] orelse st_regs;
            const base_r = s_regs[(sw >> 21) & 31];
            const imm = sx16(sw);
            const stackOff = struct {
                fn of(v: Value) ?i32 {
                    return switch (v) {
                        .stack => 0,
                        .op => |o| if (o.kind == .add and o.b == .int_lit) (if (of(o.a)) |p| p + o.b.int_lit else null) else null,
                        else => null,
                    };
                }
            }.of;
            if ((sw >> 26) == 43) {
                if (stackOff(base_r)) |bo| if (stackOff(s_regs[29])) |sp_o| {
                    if (bo + imm == sp_o + 20) {
                        size_mod = @as(i32, 1) << bits;
                        size_bias = bias;
                        break;
                    }
                };
            }
            if ((sw >> 26) == 41) {
                var target_base = base_r;
                var total_imm = imm;
                if (target_base == .member) {
                    total_imm += target_base.member.offset;
                    target_base = target_base.member.base;
                }
                if (target_base == .call and target_base.call.target == graphic_ctor and target_base.call.pc == ctor_site and total_imm == 68) {
                    angle_mod = @as(i32, 1) << bits;
                    angle_bias = bias;
                    break;
                }
            }
        }
    }
    var div_val: ?i32 = null;
    for (init_a.before, 0..) |mb, si| {
        const st_regs = mb orelse continue;
        const pc = init_a.start + @as(u32, @intCast(si * 4));
        const w = try image.codeWord(pc);
        if ((w >> 26) == 0 and (w & 63) == 26) {
            const dv = st_regs[(w >> 16) & 31];
            if (dv == .int_lit and dv.int_lit > 1 and dv.int_lit < 512) div_val = dv.int_lit;
        } else if (div_val == null and (w >> 26) == 0 and (w & 63) == 24) {
            // GCC 2.5.x reciprocal division: mult rs, rt; ...; mfhi rd; [addu]; [sra rd, rd, shift].
            const cand_vals = [2]Value{ st_regs[(w >> 16) & 31], st_regs[(w >> 21) & 31] };
            for (cand_vals) |mv| {
                if (mv != .int_lit) continue;
                const mult_const: u64 = @as(u32, @bitCast(mv.int_lit));
                if (mult_const < 0x10000000) continue;
                var k: u32 = 4;
                while (k <= 24 and pc + k < init_a.end) : (k += 4) {
                    const mw = try image.codeWord(pc + k);
                    if ((mw >> 26) == 0 and (mw & 63) == 16) { // mfhi
                        var reg = (mw >> 11) & 31;
                        var sh: u6 = 0;
                        var j: u32 = 4;
                        while (j <= 12 and pc + k + j < init_a.end) : (j += 4) {
                            const nw = try image.codeWord(pc + k + j);
                            if ((nw >> 26) == 0 and (nw & 63) == 33 and (((nw >> 21) & 31) == reg or ((nw >> 16) & 31) == reg)) {
                                reg = (nw >> 11) & 31;
                            } else if ((nw >> 26) == 0 and (nw & 63) == 3 and ((nw >> 16) & 31) == reg) {
                                sh = @intCast((nw >> 6) & 31);
                                break;
                            }
                        }
                        const q = ((@as(u64, 1) << (32 + sh)) + mult_const / 2) / mult_const;
                        if (q > 1 and q < 512) div_val = @intCast(q);
                        break;
                    }
                }
                if (div_val != null) break;
            }
        }
    }
    return .{
        .size_mod = size_mod orelse return error.UnresolvedOrbitRandomSize,
        .size_bias = size_bias,
        .angle_mod = angle_mod orelse return error.UnresolvedOrbitRandomAngle,
        .angle_bias = angle_bias,
        .height_range = div_val orelse return error.UnresolvedOrbitHeightRange,
    };
}
