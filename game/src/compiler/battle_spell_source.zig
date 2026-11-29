//! Static MIPS callback analyzer, scalar channel compiler, constructor loop
//! lowerer, column motion compiler, and screen-flash extractor for spells 1..33.
//!
//! Python reference oracles:
//!   kit/tools/spell_scene_source.py
//!   kit/tools/spell_scene_objects.py
//!   kit/tools/spell_scene_columns.py
//!   kit/tools/spell_scene_support.py
const std = @import("std");
const battle_unites = @import("battle_unites.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const items = @import("items.zig");
const spell_bindings = @import("spell_bindings.zig");

pub const main_base: u32 = items.main_base;
pub const graphic_ctor: u32 = 0x801233B4;
pub const column_ctor: u32 = 0x801208A0;
pub const column_setter: u32 = 0x80120888;
pub const flash_ctor: u32 = 0x8011D154;

const caller_saved = [_]u5{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 31 };

pub const Image = struct {
    body: []const u8,
    base: u32 = main_base,

    pub fn word(self: Image, address: u32) !u32 {
        if (address < self.base or address % 4 != 0) return error.InvalidMainAddress;
        const offset: usize = address - self.base;
        if (offset > self.body.len or self.body.len - offset < 4) return error.InvalidMainAddress;
        return std.mem.readInt(u32, self.body[offset..][0..4], .little);
    }

    pub fn signedWord(self: Image, address: u32) !i32 {
        return @bitCast(try self.word(address));
    }

    pub fn end(self: Image, start: u32) !u32 {
        const limit: u32 = @intCast(@min(@as(u64, start) + 0x6000, @as(u64, self.base) + self.body.len - 4));
        var pc = start;
        while (pc < limit) : (pc += 4) {
            if (try self.word(pc) == 0x03E00008) {
                _ = try self.word(pc + 4);
                return pc + 8;
            }
        }
        return error.UnboundedCallback;
    }
};

pub fn sx16(w: u32) i32 {
    return @as(i16, @bitCast(@as(u16, @truncate(w))));
}

pub fn signed32(v: i64) i32 {
    const masked: u32 = @truncate(@as(u64, @bitCast(v)));
    return @bitCast(masked);
}

pub fn jumpTarget(pc: u32, w: u32) u32 {
    return ((pc + 4) & 0xF0000000) | ((w & 0x03FFFFFF) << 2);
}

pub const OpKind = enum {
    add,
    sub,
    or_bits,
    and_bits,
    xor_bits,
    shl,
    sar,
    shr,
    lt,
    ult,
};

pub const OpExpr = struct {
    kind: OpKind,
    a: Value,
    b: Value,
};

pub const MemberExpr = struct {
    base: Value,
    offset: i32,
};

pub const ReadExpr = struct {
    pc: u32,
    dest: Value,
    op: u8,
};

pub const CallVal = struct {
    target: u32,
    pc: u32,
};

pub const Value = union(enum) {
    none,
    int_lit: i32,
    stack,
    global_addr: u32,
    call: CallVal,
    op: *const OpExpr,
    member: *const MemberExpr,
    read: *const ReadExpr,

    pub fn eql(a: Value, b: Value) bool {
        if (@backingInt(a) != @backingInt(b)) return false;
        return switch (a) {
            .none, .stack => true,
            .int_lit => |v| v == b.int_lit,
            .global_addr => |v| v == b.global_addr,
            .call => |c| c.target == b.call.target and c.pc == b.call.pc,
            .op => |o| o == b.op or (o.kind == b.op.kind and eql(o.a, b.op.a) and eql(o.b, b.op.b)),
            .member => |m| m == b.member or (m.offset == b.member.offset and eql(m.base, b.member.base)),
            .read => |r| r == b.read or (r.pc == b.read.pc and r.op == b.read.op and eql(r.dest, b.read.dest)),
        };
    }

    pub fn reprLen(self: Value) usize {
        return switch (self) {
            .none => 4,
            .int_lit => |v| blk: {
                var n: usize = if (v < 0) 1 else 0;
                var x: u64 = @abs(@as(i64, v));
                if (x == 0) break :blk 1;
                while (x > 0) : (x /= 10) n += 1;
                break :blk n;
            },
            .stack => 10,
            .global_addr => 22,
            .call => 30,
            .member => |m| 14 + m.base.reprLen() + (Value{ .int_lit = m.offset }).reprLen(),
            .read => |r| 22 + r.dest.reprLen(),
            .op => |o| 10 + o.a.reprLen() + o.b.reprLen(),
        };
    }

    pub fn hashInto(self: Value, hasher: *std.hash.Wyhash) void {
        const tag: u8 = @backingInt(self);
        hasher.update(&.{tag});
        switch (self) {
            .none, .stack => {},
            .int_lit => |v| hasher.update(std.mem.asBytes(&v)),
            .global_addr => |v| hasher.update(std.mem.asBytes(&v)),
            .call => |c| {
                hasher.update(std.mem.asBytes(&c.target));
                hasher.update(std.mem.asBytes(&c.pc));
            },
            .member => |m| {
                m.base.hashInto(hasher);
                hasher.update(std.mem.asBytes(&m.offset));
            },
            .read => |r| {
                hasher.update(std.mem.asBytes(&r.pc));
                hasher.update(&.{r.op});
                r.dest.hashInto(hasher);
            },
            .op => |o| {
                const k: u8 = @backingInt(o.kind);
                hasher.update(&.{k});
                o.a.hashInto(hasher);
                o.b.hashInto(hasher);
            },
        }
    }
};

pub fn evalIntOp(kind: OpKind, a: i32, b: i32) i32 {
    const au: u32 = @bitCast(a);
    const bu: u32 = @bitCast(b);
    const sh: u5 = @truncate(bu);
    return switch (kind) {
        .add => a +% b,
        .sub => a -% b,
        .or_bits => @bitCast(au | bu),
        .and_bits => @bitCast(au & bu),
        .xor_bits => @bitCast(au ^ bu),
        .shl => @bitCast(au << sh),
        .sar => a >> sh,
        .shr => @bitCast(au >> sh),
        .lt => @intFromBool(a < b),
        .ult => @intFromBool(au < bu),
    };
}

pub fn operation(arena: std.mem.Allocator, kind: OpKind, a: Value, b: Value) !Value {
    if (a == .none or b == .none) return .none;
    if (a == .int_lit and b == .int_lit) return .{ .int_lit = evalIntOp(kind, a.int_lit, b.int_lit) };
    if (kind == .add or kind == .or_bits) {
        if (b == .int_lit and b.int_lit == 0) return a;
        if (a == .int_lit and a.int_lit == 0) return b;
    }
    if ((kind == .sub or kind == .shl or kind == .shr or kind == .sar) and b == .int_lit and b.int_lit == 0) return a;
    if (4 + a.reprLen() + b.reprLen() > 240) return .none;
    const ptr = try arena.create(OpExpr);
    ptr.* = .{ .kind = kind, .a = a, .b = b };
    return .{ .op = ptr };
}

pub fn member(arena: std.mem.Allocator, base: Value, offset: i32) !Value {
    if (base == .int_lit) {
        const addr: u32 = @bitCast(base.int_lit +% offset);
        return .{ .global_addr = addr };
    }
    if (base == .none) return .none;
    if (base == .op and base.op.kind == .add) {
        if (base.op.b == .int_lit) return member(arena, base.op.a, offset +% base.op.b.int_lit);
        if (base.op.a == .int_lit) return member(arena, base.op.b, offset +% base.op.a.int_lit);
    }
    const ptr = try arena.create(MemberExpr);
    ptr.* = .{ .base = base, .offset = offset };
    return .{ .member = ptr };
}

pub fn field(value: Value, root: Value) ?i32 {
    if (value == .member and Value.eql(value.member.base, root)) return value.member.offset;
    return null;
}

pub fn containsValue(haystack: Value, needle: Value) bool {
    if (Value.eql(haystack, needle)) return true;
    return switch (haystack) {
        .op => |o| containsValue(o.a, needle) or containsValue(o.b, needle),
        .member => |m| containsValue(m.base, needle),
        .read => |r| containsValue(r.dest, needle),
        else => false,
    };
}

pub fn containsGlobalRootRange(v: Value, lo: u32, hi: u32) ?MemberExpr {
    if (v == .member and v.member.base == .global_addr) {
        const g = v.member.base.global_addr;
        if (g >= lo and g < hi) return v.member.*;
    }
    switch (v) {
        .op => |o| {
            if (containsGlobalRootRange(o.a, lo, hi)) |found| return found;
            if (containsGlobalRootRange(o.b, lo, hi)) |found| return found;
        },
        .member => |m| return containsGlobalRootRange(m.base, lo, hi),
        .read => |r| return containsGlobalRootRange(r.dest, lo, hi),
        else => {},
    }
    return null;
}

pub const Registers = [34]Value;

pub const Event = union(enum) {
    store: struct { dest: Value, value: Value, bits: ?u8 = null },
    branch: struct { op: u8, a: Value, b: Value, taken: u32, not_taken: u32 },
    call: struct { target: u32, args: [4]Value },
    indirect: Value,
};

pub const IndirectEdges = struct {
    pc: u32,
    targets: []const u32,
};

pub const NestedSpec = struct {
    dest: Value,
    key: i32,
    initial: i32,
    bits: u8,
};

pub const AnalysisOpts = struct {
    start: u32,
    end: ?u32 = null,
    entry: ?u32 = null,
    indirect: []const IndirectEdges = &.{},
    initial: ?Registers = null,
    barriers: []const u32 = &.{},
    cut_backedges: bool = false,
    scalar_root: ?Value = null,
    scalar_offsets: []const i32 = &.{},
    scalar_fields: []const NestedSpec = &.{},
};

pub const RecordItem = struct {
    pc: u32,
    event: Event,
};

pub const Analysis = struct {
    image: Image,
    start: u32,
    end: u32,
    entry: u32,
    before: []?Registers,
    after: []?Registers,
    records: [][]const Event,
    edges: [][]const u32,
    scalar_root: ?Value,
    scalar_offsets: []const i32,
    scalar_fields: []const NestedSpec,

    pub fn indirectEdges(self: Analysis, arena: std.mem.Allocator) ![]const IndirectEdges {
        var inds: std.ArrayList(IndirectEdges) = .empty;
        for (self.records, 0..) |evs, idx| {
            for (evs) |ev| {
                if (ev == .indirect) {
                    try inds.append(arena, .{ .pc = self.start + @as(u32, @intCast(idx * 4)), .targets = self.edges[idx] });
                }
            }
        }
        return inds.toOwnedSlice(arena);
    }

    pub fn slotOf(self: Analysis, pc: u32) ?usize {
        if (pc < self.start or pc >= self.end or (pc - self.start) % 4 != 0) return null;
        return (pc - self.start) / 4;
    }

    fn isBarrier(barriers: []const u32, pc: u32) bool {
        for (barriers) |b| if (b == pc) return true;
        return false;
    }

    fn hasScalarOffset(self: *const Analysis, off: i32) bool {
        for (self.scalar_offsets) |o| if (o == off) return true;
        return false;
    }

    fn hasScalarField(self: *const Analysis, v: Value) bool {
        for (self.scalar_fields) |nf| if (Value.eql(nf.dest, v)) return true;
        return false;
    }

    pub fn init(arena: std.mem.Allocator, image: Image, opts: AnalysisOpts) !Analysis {
        const start = opts.start;
        const end = opts.end orelse try image.end(start);
        const entry = opts.entry orelse start;
        const count: usize = (end - start) / 4;

        var self = Analysis{
            .image = image,
            .start = start,
            .end = end,
            .entry = entry,
            .before = try arena.alloc(?Registers, count),
            .after = try arena.alloc(?Registers, count),
            .records = try arena.alloc([]const Event, count),
            .edges = try arena.alloc([]const u32, count),
            .scalar_root = opts.scalar_root,
            .scalar_offsets = opts.scalar_offsets,
            .scalar_fields = opts.scalar_fields,
        };
        @memset(self.before, null);
        @memset(self.after, null);
        @memset(self.records, &.{});
        @memset(self.edges, &.{});

        var init_regs: Registers = @splat(.none);
        if (opts.initial) |custom| {
            init_regs = custom;
        } else {
            init_regs[0] = .{ .int_lit = 0 };
            init_regs[29] = .stack;
        }
        const propagate_hilo = opts.cut_backedges or (opts.initial != null);

        const QueueItem = struct { pc: u32, regs: Registers };
        var queue: std.ArrayList(QueueItem) = .empty;
        try queue.append(arena, .{ .pc = entry, .regs = init_regs });
        var qhead: usize = 0;

        while (qhead < queue.items.len) : (qhead += 1) {
            const item = queue.items[qhead];
            const pc = item.pc;
            if (pc < start or pc >= end or isBarrier(opts.barriers, pc)) continue;
            const sidx = (pc - start) / 4;

            var state: Registers = undefined;
            if (self.before[sidx]) |prev| {
                var same = true;
                for (0..34) |r| {
                    if (Value.eql(prev[r], item.regs[r])) {
                        state[r] = prev[r];
                    } else {
                        state[r] = .none;
                        same = false;
                    }
                }
                if (same) continue;
            } else {
                state = item.regs;
            }
            self.before[sidx] = state;

            var regs = state;
            const w = try image.word(pc);
            const op: u8 = @intCast(w >> 26);
            const fn_code: u8 = @intCast(w & 63);
            const rs: u5 = @truncate(w >> 21);
            const rt: u5 = @truncate(w >> 16);

            var events: std.ArrayList(Event) = .empty;
            try self.transfer(arena, pc, &regs, &events, propagate_hilo);

            var out_edges: [16]u32 = undefined;
            var out_edge_len: usize = 0;

            const is_ctrl = (op >= 1 and op <= 7) or (op == 0 and (fn_code == 8 or fn_code == 9));
            if (is_ctrl) {
                try self.transfer(arena, pc + 4, &regs, &events, propagate_hilo);
                if (op == 1 or op == 4 or op == 5 or op == 6 or op == 7) {
                    const taken_pc: u32 = @bitCast(@as(i32, @bitCast(pc + 4)) +% (sx16(w) << 2));
                    const fall_pc: u32 = pc + 8;
                    const ba = state[rs];
                    const bb = state[rt];
                    try events.append(arena, .{ .branch = .{
                        .op = op,
                        .a = ba,
                        .b = bb,
                        .taken = taken_pc,
                        .not_taken = fall_pc,
                    } });

                    var handled_fold = false;
                    if (opts.cut_backedges and taken_pc > pc) {
                        var taken_opt: ?bool = null;
                        if ((op == 4 or op == 5) and ba == .int_lit and bb == .int_lit) {
                            taken_opt = if (op == 4) (ba.int_lit == bb.int_lit) else (ba.int_lit != bb.int_lit);
                        } else if (ba == .int_lit) {
                            if (op == 1 and (rt == 0 or rt == 1)) {
                                taken_opt = if (rt == 0) (ba.int_lit < 0) else (ba.int_lit >= 0);
                            } else if (op == 6) {
                                taken_opt = ba.int_lit <= 0;
                            } else if (op == 7) {
                                taken_opt = ba.int_lit > 0;
                            }
                        }
                        if (taken_opt) |t| {
                            out_edges[0] = if (t) taken_pc else fall_pc;
                            out_edge_len = 1;
                            handled_fold = true;
                        }
                    }
                    if (!handled_fold) {
                        out_edges[0] = taken_pc;
                        out_edges[1] = fall_pc;
                        out_edge_len = 2;
                    }
                } else if (op == 2) {
                    out_edges[0] = jumpTarget(pc, w);
                    out_edge_len = 1;
                } else if (op == 3 or (op == 0 and fn_code == 9)) {
                    const target_addr = if (op == 3) jumpTarget(pc, w) else blk: {
                        const tv = state[rs];
                        break :blk if (tv == .int_lit) @as(u32, @bitCast(tv.int_lit)) else null;
                    };
                    if (target_addr) |taddr| {
                        try events.append(arena, .{ .call = .{
                            .target = taddr,
                            .args = .{ regs[4], regs[5], regs[6], regs[7] },
                        } });
                        if (taddr == 0x801207EC or taddr == 0x801207FC) {
                            const expected = [4]u32{ 0xAC850008, 0xAC850004, 0x03E00008, 0xAC850000 };
                            for (expected, 0..) |ew, i| {
                                if (try image.word(taddr + @as(u32, @intCast(4 * i))) != ew) return error.VectorFillHelperChanged;
                            }
                            for (0..3) |axis| {
                                try events.append(arena, .{ .store = .{
                                    .dest = try member(arena, regs[4], @intCast(4 * axis)),
                                    .value = regs[5],
                                    .bits = 32,
                                } });
                            }
                        }
                        if (opts.scalar_fields.len > 0 and taddr == 0x801207B4) {
                            const col_expected = [_]struct { addr: u32, w: u32 }{
                                .{ .addr = 0x801207B4, .w = 0xAFA40000 }, .{ .addr = 0x801207B8, .w = 0xAFA50004 },
                                .{ .addr = 0x801207BC, .w = 0xAFA60008 }, .{ .addr = 0x801207C0, .w = 0x00042303 },
                                .{ .addr = 0x801207C4, .w = 0xACE40000 }, .{ .addr = 0x801207C8, .w = 0x8FA20004 },
                                .{ .addr = 0x801207CC, .w = 0x00000000 }, .{ .addr = 0x801207D0, .w = 0x00021303 },
                                .{ .addr = 0x801207D4, .w = 0xACE20004 }, .{ .addr = 0x801207D8, .w = 0x8FA20008 },
                                .{ .addr = 0x801207DC, .w = 0x00000000 }, .{ .addr = 0x801207E0, .w = 0x00021303 },
                                .{ .addr = 0x801207E4, .w = 0x03E00008 }, .{ .addr = 0x801207E8, .w = 0xACE20008 },
                            };
                            for (col_expected) |ce| {
                                if (try image.word(ce.addr) != ce.w) return error.ColumnVectorHelperChanged;
                            }
                            for (0..3) |axis| {
                                const dest = try member(arena, regs[7], @intCast(4 * axis));
                                if (self.hasScalarField(dest)) {
                                    try events.append(arena, .{ .store = .{
                                        .dest = dest,
                                        .value = try operation(arena, .sar, regs[4 + axis], .{ .int_lit = 12 }),
                                        .bits = 32,
                                    } });
                                }
                            }
                        }
                        for (caller_saved) |cr| regs[cr] = .none;
                        if (propagate_hilo) {
                            regs[32] = .none;
                            regs[33] = .none;
                        }
                        regs[2] = .{ .call = .{ .target = taddr, .pc = pc } };
                        out_edges[0] = pc + 8;
                        out_edge_len = 1;
                    } else {
                        // jalr with symbolic target cannot happen in our callbacks; treat as call
                        try events.append(arena, .{ .call = .{ .target = 0, .args = .{ regs[4], regs[5], regs[6], regs[7] } } });
                        for (caller_saved) |cr| regs[cr] = .none;
                        out_edges[0] = pc + 8;
                        out_edge_len = 1;
                    }
                } else {
                    // jr (fn == 8)
                    try events.append(arena, .{ .indirect = state[rs] });
                    for (opts.indirect) |ie| {
                        if (ie.pc == pc) {
                            const kept = try arena.alloc(u32, ie.targets.len);
                            var kl: usize = 0;
                            for (ie.targets) |t| {
                                if (t >= start and t < end and (!opts.cut_backedges or t > pc)) {
                                    kept[kl] = t;
                                    kl += 1;
                                }
                            }
                            self.edges[sidx] = kept[0..kl];
                            out_edge_len = 0;
                            for (kept[0..kl]) |t| try queue.append(arena, .{ .pc = t, .regs = regs });
                            break;
                        }
                    }
                }
            } else if (op == 0 and (fn_code == 12 or fn_code == 13 or (fn_code == 48 and rs == 0 and rt == 0))) {
                out_edge_len = 0;
            } else {
                out_edges[0] = pc + 4;
                out_edge_len = 1;
            }

            regs[0] = .{ .int_lit = 0 };
            self.records[sidx] = try events.toOwnedSlice(arena);
            self.after[sidx] = regs;

            if (out_edge_len > 0) {
                var valid_buf: [16]u32 = undefined;
                var vn: usize = 0;
                for (out_edges[0..out_edge_len]) |e| {
                    if (e >= start and e < end and (!opts.cut_backedges or e > pc)) {
                        valid_buf[vn] = e;
                        vn += 1;
                    }
                }
                self.edges[sidx] = try arena.dupe(u32, valid_buf[0..vn]);
                for (valid_buf[0..vn]) |nxt| {
                    try queue.append(arena, .{ .pc = nxt, .regs = regs });
                }
            }
        }
        return self;
    }

    fn transfer(
        self: *const Analysis,
        arena: std.mem.Allocator,
        pc: u32,
        regs: *Registers,
        events: *std.ArrayList(Event),
        propagate_hilo: bool,
    ) !void {
        const w = try self.image.word(pc);
        const op: u8 = @intCast(w >> 26);
        const rs: u5 = @truncate(w >> 21);
        const rt: u5 = @truncate(w >> 16);
        const rd: u5 = @truncate(w >> 11);
        const fn_code: u8 = @intCast(w & 63);
        const sh: u5 = @truncate(w >> 6);
        const im = sx16(w);
        const a = regs[rs];
        const b = regs[rt];
        var dest: ?u5 = null;
        var val: Value = .none;

        if (op == 15) {
            dest = rt;
            val = .{ .int_lit = @bitCast((w & 0xFFFF) << 16) };
        } else if (op >= 8 and op <= 14) {
            dest = rt;
            const kind: OpKind = switch (op) {
                8, 9 => .add,
                10 => .lt,
                11 => .ult,
                12 => .and_bits,
                13 => .or_bits,
                14 => .xor_bits,
                else => unreachable,
            };
            const rhs: i32 = if (op >= 12) @intCast(w & 0xFFFF) else im;
            val = try operation(arena, kind, a, .{ .int_lit = rhs });
        } else if (op == 32 or op == 33 or op == 35 or op == 36 or op == 37) {
            dest = rt;
            val = try member(arena, a, im);
            const in_scalar_root = if (self.scalar_root) |sr|
                (field(val, sr)) != null and self.hasScalarOffset(field(val, sr).?)
            else
                false;
            if (in_scalar_root or self.hasScalarField(val)) {
                const rp = try arena.create(ReadExpr);
                rp.* = .{ .pc = pc, .dest = val, .op = op };
                val = .{ .read = rp };
            }
        } else if (op == 40 or op == 41 or op == 43) {
            try events.append(arena, .{ .store = .{ .dest = try member(arena, a, im), .value = b } });
        } else if (op == 0) {
            switch (fn_code) {
                32, 33, 34, 35, 36, 37, 38, 42, 43 => {
                    dest = rd;
                    const kind: OpKind = switch (fn_code) {
                        32, 33 => .add,
                        34, 35 => .sub,
                        36 => .and_bits,
                        37 => .or_bits,
                        38 => .xor_bits,
                        42 => .lt,
                        43 => .ult,
                        else => unreachable,
                    };
                    val = try operation(arena, kind, a, b);
                },
                0, 2, 3 => {
                    dest = rd;
                    const kind: OpKind = switch (fn_code) {
                        0 => .shl,
                        2 => .shr,
                        3 => .sar,
                        else => unreachable,
                    };
                    val = try operation(arena, kind, b, .{ .int_lit = sh });
                },
                4, 6, 7 => {
                    dest = rd;
                    const kind: OpKind = switch (fn_code) {
                        4 => .shl,
                        6 => .shr,
                        7 => .sar,
                        else => unreachable,
                    };
                    val = try operation(arena, kind, b, a);
                },
                16, 18 => {
                    dest = rd;
                    if (propagate_hilo) val = regs[if (fn_code == 16) 32 else 33];
                },
                24, 25, 26, 27 => if (propagate_hilo) {
                    regs[32] = .none;
                    regs[33] = .none;
                    if (a == .int_lit and b == .int_lit) {
                        if (fn_code == 24 or fn_code == 25) {
                            const xa: i64 = if (fn_code == 24) a.int_lit else @as(u32, @bitCast(a.int_lit));
                            const yb: i64 = if (fn_code == 24) b.int_lit else @as(u32, @bitCast(b.int_lit));
                            const prod = xa *% yb;
                            regs[32] = .{ .int_lit = signed32(prod >> 32) };
                            regs[33] = .{ .int_lit = signed32(prod) };
                        } else if (b.int_lit != 0) {
                            if (fn_code == 26) {
                                const x = a.int_lit;
                                const y = b.int_lit;
                                const q = @divTrunc(x, y);
                                regs[32] = .{ .int_lit = x -% q *% y };
                                regs[33] = .{ .int_lit = q };
                            } else {
                                const x: u32 = @bitCast(a.int_lit);
                                const y: u32 = @bitCast(b.int_lit);
                                regs[32] = .{ .int_lit = @bitCast(x % y) };
                                regs[33] = .{ .int_lit = @bitCast(x / y) };
                            }
                        }
                    }
                },
                8, 9, 17, 19, 12, 13, 48, 49, 50, 51, 52, 54 => {},
                else => return error.UnsupportedSpecialInstruction,
            }
        } else if (op == 16 or op == 18) {
            if (rs == 0 or rs == 2) dest = rt;
        } else if (op != 1 and op != 2 and op != 3 and op != 4 and op != 5 and op != 6 and op != 7 and op != 42 and op != 46 and op != 50 and op != 58) {
            return error.UnsupportedMipsInstruction;
        }
        if (dest) |d| {
            if (d != 0) regs[d] = val;
        }
    }

    pub fn collectEvents(self: Analysis, arena: std.mem.Allocator, kind: std.meta.Tag(Event)) ![]RecordItem {
        var out: std.ArrayList(RecordItem) = .empty;
        for (self.records, 0..) |evs, idx| {
            const pc: u32 = self.start + @as(u32, @intCast(idx * 4));
            for (evs) |ev| {
                if (std.meta.activeTag(ev) == kind) {
                    try out.append(arena, .{ .pc = pc, .event = ev });
                }
            }
        }
        return out.toOwnedSlice(arena);
    }

    pub fn reachable(self: Analysis, arena: std.mem.Allocator, entry_pc: u32, avoid: ?u32) ![]bool {
        const seen = try arena.alloc(bool, self.before.len);
        @memset(seen, false);
        var stack: std.ArrayList(u32) = .empty;
        try stack.append(arena, entry_pc);
        while (stack.items.len > 0) {
            const pc = stack.pop().?;
            if (avoid) |av| if (pc == av) continue;
            const sidx = self.slotOf(pc) orelse continue;
            if (seen[sidx]) continue;
            seen[sidx] = true;
            for (self.edges[sidx]) |nx| try stack.append(arena, nx);
        }
        return seen;
    }

    pub fn reaches(self: Analysis, arena: std.mem.Allocator, start_pc: u32, target_pc: u32, avoid: ?u32) !bool {
        if (target_pc < self.start or target_pc >= self.end) return false;
        const r = try self.reachable(arena, start_pc, avoid);
        return r[self.slotOf(target_pc) orelse return false];
    }
};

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

    pub fn entryForPhase(self: SourceFacts, index: usize) ?u32 {
        for (self.cases) |c| if (c.index == index) return c.entry;
        return null;
    }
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
        if (min_b < 1 or min_b > 16) return error.UnresolvedPhaseTableBound;
        const targets = try arena.alloc(u32, @intCast(min_b));
        for (0..@intCast(min_b)) |i| {
            const addr = try image.word(tv + @as(u32, @intCast(4 * i)));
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

const AnalyzeOut = struct { facts: SourceFacts, analysis: Analysis };

pub fn analyze(arena: std.mem.Allocator, image: Image, initializer: u32) !AnalyzeOut {
    const init_ana = try Analysis.init(arena, image, .{ .start = initializer });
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
    facts.phases = try timeline(arena, facts, d.analysis);
    facts.camera_schedule = try cameraSchedule(arena, facts, d.analysis);
    return .{ .facts = facts, .analysis = d.analysis };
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

fn buildBarriers(arena: std.mem.Allocator, facts: SourceFacts, self_idx: usize) ![]u32 {
    var set: std.ArrayList(u32) = .empty;
    const self_entry = facts.cases[self_idx].entry;
    for (facts.cases) |c| if (c.entry != self_entry) try set.append(arena, c.entry);
    return set.toOwnedSlice(arena);
}

fn phaseClocks(arena: std.mem.Allocator, facts: SourceFacts, analysis: Analysis) ![]PhaseClock {
    const root = Value{ .global_addr = facts.state_global };
    const clock = try member(arena, root, facts.clock_offset);
    const phase = try member(arena, root, facts.phase_offset);
    const ctx_cb = try member(arena, .{ .global_addr = 0x8017BE3C }, 20);
    const indirect_arr = blk: {
        // Carry existing indirects over from analysis
        var inds: std.ArrayList(IndirectEdges) = .empty;
        for (analysis.records, 0..) |evs, idx| {
            for (evs) |ev| {
                if (ev == .indirect) {
                    const pc = analysis.start + @as(u32, @intCast(idx * 4));
                    try inds.append(arena, .{ .pc = pc, .targets = analysis.edges[idx] });
                }
            }
        }
        break :blk try inds.toOwnedSlice(arena);
    };

    var result = try arena.alloc(PhaseClock, facts.cases.len);
    for (facts.cases, 0..) |case_item, ci| {
        const entry = case_item.entry;
        const barriers = try buildBarriers(arena, facts, ci);
        const eslot = analysis.slotOf(entry) orelse return error.MissingCaseEntry;
        const scoped = try Analysis.init(arena, analysis.image, .{
            .start = analysis.start,
            .end = analysis.end,
            .indirect = indirect_arr,
            .entry = entry,
            .initial = analysis.before[eslot],
            .barriers = barriers,
        });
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

fn timeline(arena: std.mem.Allocator, facts: SourceFacts, analysis: Analysis) ![]PhaseInfo {
    const root = Value{ .global_addr = facts.state_global };
    const clock = try member(arena, root, facts.clock_offset);
    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);
    var init_val: ?i32 = null;

    var init_entries: std.ArrayList(u32) = .empty;
    try init_entries.append(arena, facts.initializer);
    try init_entries.appendSlice(arena, facts.preparation);
    for (init_entries.items) |ep| {
        const init_a = try Analysis.init(arena, analysis.image, .{ .start = ep });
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

    const clocks = try phaseClocks(arena, facts, analysis);
    const indirect_arr = blk: {
        var inds: std.ArrayList(IndirectEdges) = .empty;
        for (analysis.records, 0..) |evs, idx| {
            for (evs) |ev| {
                if (ev == .indirect) {
                    const pc = analysis.start + @as(u32, @intCast(idx * 4));
                    try inds.append(arena, .{ .pc = pc, .targets = analysis.edges[idx] });
                }
            }
        }
        break :blk try inds.toOwnedSlice(arena);
    };

    var out = try arena.alloc(PhaseInfo, clocks.len);
    var elapsed: ?i32 = 0;
    for (clocks, 0..) |ph, pi| {
        const barriers = try buildBarriers(arena, facts, pi);
        const eslot = analysis.slotOf(ph.entry).?;
        const scoped = try Analysis.init(arena, analysis.image, .{
            .start = analysis.start,
            .end = analysis.end,
            .indirect = indirect_arr,
            .entry = ph.entry,
            .initial = analysis.before[eslot],
            .barriers = barriers,
        });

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
                    if (try analysis.image.word(pc) == 0x03E00008) try exits.append(arena, pc);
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

fn cameraSchedule(arena: std.mem.Allocator, facts: SourceFacts, analysis: Analysis) ![]CameraCall {
    const root = Value{ .global_addr = facts.state_global };
    var values = try initialValues(arena, facts, analysis.image);
    const indirect_arr = blk: {
        var inds: std.ArrayList(IndirectEdges) = .empty;
        for (analysis.records, 0..) |evs, idx| {
            for (evs) |ev| {
                if (ev == .indirect) {
                    const pc = analysis.start + @as(u32, @intCast(idx * 4));
                    try inds.append(arena, .{ .pc = pc, .targets = analysis.edges[idx] });
                }
            }
        }
        break :blk try inds.toOwnedSlice(arena);
    };

    var out: std.ArrayList(CameraCall) = .empty;
    for (facts.phases, 0..) |phase, pi| {
        const entry = facts.entryForPhase(phase.index).?;
        const barriers = try buildBarriers(arena, facts, pi);
        const scoped = try Analysis.init(arena, analysis.image, .{
            .start = analysis.start,
            .end = analysis.end,
            .indirect = indirect_arr,
            .entry = entry,
            .initial = analysis.before[analysis.slotOf(entry).?],
            .barriers = barriers,
        });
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

pub fn scalarChannels(arena: std.mem.Allocator, facts: SourceFacts, analysis: Analysis, nested: []const NestedSpec) !ScalarPlan {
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

    const indirect_arr = blk: {
        var inds: std.ArrayList(IndirectEdges) = .empty;
        for (analysis.records, 0..) |evs, idx| {
            for (evs) |ev| {
                if (ev == .indirect) {
                    const pc = analysis.start + @as(u32, @intCast(idx * 4));
                    try inds.append(arena, .{ .pc = pc, .targets = analysis.edges[idx] });
                }
            }
        }
        break :blk try inds.toOwnedSlice(arena);
    };

    var scalar_offs_list: std.ArrayList(i32) = .empty;
    var oit = offsets.keyIterator();
    while (oit.next()) |ok| try scalar_offs_list.append(arena, ok.*);
    const scalar_offs = try scalar_offs_list.toOwnedSlice(arena);

    for (facts.phases, 0..) |phase, pi| {
        const entry = facts.entryForPhase(phase.index).?;
        const barriers = try buildBarriers(arena, facts, pi);
        const scoped = try Analysis.init(arena, analysis.image, .{
            .start = analysis.start,
            .end = analysis.end,
            .indirect = indirect_arr,
            .entry = entry,
            .initial = analysis.before[analysis.slotOf(entry).?],
            .barriers = barriers,
            .scalar_root = root,
            .scalar_offsets = scalar_offs,
            .scalar_fields = nested,
        });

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

fn destinationReg(w: u32) ?u5 {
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

fn diffValues(after: Value, before: Value) ?i32 {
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
                        if (destinationReg(try image.word(nwpc))) |dr| nested_written[dr] = true;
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
                        if (destinationReg(try image.word(wpc))) |dr| written[dr] = true;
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

fn slotOfHelper(arena: std.mem.Allocator, init_a: Analysis, root: Value, handle: Value) !i32 {
    var owners: std.ArrayList(Value) = .empty;
    try owners.append(arena, root);
    const stores = try init_a.collectEvents(arena, .store);
    for (stores) |st| if (Value.eql(st.event.store.dest, root)) try owners.append(arena, st.event.store.value);
    var found: ?i32 = null;
    for (stores) |st| {
        if (!Value.eql(st.event.store.value, handle)) continue;
        for (owners.items) |own| {
            if (field(st.event.store.dest, own)) |sl| {
                if (found != null and found.? != sl) return error.UnresolvedSupportHelperBinding;
                found = sl;
            }
        }
    }
    for (owners.items) |own| {
        if (field(handle, own)) |sl| {
            if (found != null and found.? != sl) return error.UnresolvedSupportHelperBinding;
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
        if (try image.word(wt.pc) != wt.w) return error.ColumnConstructorSourceChanged;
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
                (slotOfHelper(arena, init_a, root, st.arguments[0]) catch continue);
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

pub fn columnMotion(arena: std.mem.Allocator, image: Image, facts_in: SourceFacts) !ColumnMotion {
    const cols = try columnConstructors(arena, image, facts_in);
    const out_an = try analyze(arena, image, facts_in.initializer);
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
    var plan = try scalarChannels(arena, facts, analysis, nested);

    for (try analysis.collectEvents(arena, .store)) |st| {
        if (st.event.store.dest != .none) continue;
        var w = try image.word(st.pc);
        if ((w >> 26) != 40 and (w >> 26) != 41 and (w >> 26) != 43) w = try image.word(st.pc + 4);
        const off = sx16(w);
        const bits: u8 = switch (w >> 26) {
            40 => 8,
            41 => 16,
            43 => 32,
            else => continue,
        };
        for (column_param_offsets, column_param_bits, 0..) |poff, pbits, pi| {
            if (off == poff and bits == pbits) {
                for (bindings) |b| {
                    try plan.blocked.put(b.keys[pi], "unbound_column_writer");
                    _ = plan.channels.remove(b.keys[pi]);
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
                    _ = plan.channels.remove(k);
                }
            }
        }
    }

    // Dependency closure after blocking column writers
    var changed = true;
    while (changed) {
        changed = false;
        var ck_list: std.ArrayList(i32) = .empty;
        var it = plan.channels.keyIterator();
        while (it.next()) |kp| try ck_list.append(arena, kp.*);
        for (ck_list.items) |k| {
            const ch = plan.channels.get(k).?;
            var bad = false;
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
                        if (plan.blocked.contains(rk.*)) {
                            bad = true;
                            break;
                        }
                    }
                    if (bad) break;
                }
                if (bad) break;
            }
            if (bad) {
                try plan.blocked.put(k, "unresolved_scalar_dependency");
                _ = plan.channels.remove(k);
                changed = true;
            }
        }
    }

    return .{ .plan = plan, .columns = bindings };
}

// =========================================================================
// Shared consumers: source_tints, source_scales, screen_flashes, orbits
// =========================================================================

pub fn sourceTints(arena: std.mem.Allocator, image: Image, initializer: u32, duration: usize) ![]const [3]u16 {
    const res = try analyze(arena, image, initializer);
    const plan = try scalarChannels(arena, res.facts, res.analysis, &.{});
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

pub fn sourceScales(arena: std.mem.Allocator, image: Image, initializer: u32, duration: usize, fields_opt: ?[3]?i32) ![]const [3]i32 {
    const res = try analyze(arena, image, initializer);
    const plan = try scalarChannels(arena, res.facts, res.analysis, &.{});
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
    arena: std.mem.Allocator,
    image: Image,
    initializer: u32,
    cam_events: ?[]FlashCamResolve,
) ![]ScreenWashData {
    const res = try analyze(arena, image, initializer);
    const calls = try res.analysis.collectEvents(arena, .call);
    var has_helper = false;
    for (calls) |cl| if (cl.event.call.target == 0x8011D264 or cl.event.call.target == 0x8011D3D4) {
        has_helper = true;
        break;
    };
    if (!has_helper) return &.{};
    for (res.facts.phases) |p| if (p.updates == null) return error.ScreenFlashNeedsTimeline;

    const init_a = try Analysis.init(arena, image, .{ .start = initializer });
    const root = Value{ .global_addr = res.facts.state_global };
    const init_calls = try init_a.collectEvents(arena, .call);
    const init_stores = try init_a.collectEvents(arena, .store);
    const plan = try scalarChannels(arena, res.facts, res.analysis, &.{});
    const scalar_samples = try sampleScalarChannels(arena, plan, null, null);
    const clocks = try phaseClocks(arena, res.facts, res.analysis);

    const indirect_arr = blk: {
        var inds: std.ArrayList(IndirectEdges) = .empty;
        for (res.analysis.records, 0..) |evs, idx| {
            for (evs) |ev| {
                if (ev == .indirect) {
                    const pc = res.analysis.start + @as(u32, @intCast(idx * 4));
                    try inds.append(arena, .{ .pc = pc, .targets = res.analysis.edges[idx] });
                }
            }
        }
        break :blk try inds.toOwnedSlice(arena);
    };

    var out: std.ArrayList(ScreenWashData) = .empty;
    for (init_calls) |citem| {
        if (citem.event.call.target != flash_ctor) continue;
        const total = citem.event.call.args[0].int_lit;
        const handle = Value{ .call = .{ .target = flash_ctor, .pc = citem.pc } };
        const slot = try slotOfHelper(arena, init_a, root, handle);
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

        for (res.facts.phases, 0..) |phase, pi| {
            const entry = res.facts.entryForPhase(phase.index).?;
            const barriers = try buildBarriers(arena, res.facts, pi);
            const scoped = try Analysis.init(arena, image, .{
                .start = res.analysis.start,
                .end = res.analysis.end,
                .indirect = indirect_arr,
                .entry = entry,
                .initial = res.analysis.before[res.analysis.slotOf(entry).?],
                .barriers = barriers,
            });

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
                            p.* = .{ .int_lit = @intCast((try image.word(br_it.pc) >> 16) & 31) };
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
        const shift = try image.word(pc);
        const left = try image.word(pc + 4);
        const sub = try image.word(pc + 8);
        if ((shift >> 26) != 0 or (shift & 63) != 3 or (left >> 26) != 0 or (left & 63) != 0 or (sub >> 26) != 0 or (sub & 63) != 35) continue;
        const reg = (shift >> 11) & 31;
        const bits: u5 = @truncate(shift >> 6);
        if (((left >> 11) & 31) != reg or ((left >> 16) & 31) != reg or ((left >> 6) & 31) != bits or ((sub >> 11) & 31) != reg or ((sub >> 16) & 31) != reg) continue;

        const val = try image.word(pc + 12);
        var bias: i32 = 0;
        var spc = pc + 12;
        if ((val >> 26) == 9 and ((val >> 21) & 31) == reg and ((val >> 16) & 31) == reg) {
            bias = sx16(val);
            spc += 4;
        }
        const sw = try image.word(spc);
        if (((sw >> 16) & 31) != reg) continue;
        const sslot = init_a.slotOf(spc) orelse continue;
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
            }
        }
    }
    var div_val: ?i32 = null;
    for (init_a.before, 0..) |mb, si| {
        const st_regs = mb orelse continue;
        const pc = init_a.start + @as(u32, @intCast(si * 4));
        const w = try image.word(pc);
        if ((w >> 26) == 0 and (w & 63) == 26) {
            const dv = st_regs[(w >> 16) & 31];
            if (dv == .int_lit and dv.int_lit > 1 and dv.int_lit < 512) div_val = dv.int_lit;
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

// =========================================================================
// Tests
// =========================================================================

test "operation and member symbolic simplification" {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const a = arena_impl.allocator();

    const g = Value{ .global_addr = 0x8017A030 };
    const off4 = try operation(a, .add, g, .{ .int_lit = 4 });
    const m = try member(a, off4, 16);
    try std.testing.expect(m == .member);
    try std.testing.expectEqual(@as(i32, 20), m.member.offset);
    try std.testing.expect(Value.eql(m.member.base, g));
    try std.testing.expectEqual(@as(i32, -8), (try operation(a, .sar, .{ .int_lit = -0x8000 }, .{ .int_lit = 12 })).int_lit);
}

test "battle_spell_source matches Python oracle invariants across all 33 disc spells" {
    var arena_impl = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_impl.deinit();
    const arena = arena_impl.allocator();
    const io = std.testing.io;

    var empty_env = std.process.Environ.Map.init(arena);
    var image_file = disc.resolve(.{
        .io = io,
        .allocator = arena,
        .environ = &empty_env,
    }, null) catch return;
    defer image_file.close(io);

    const catalog_bytes = std.Io.Dir.cwd().readFileAlloc(
        io,
        "kit/data/catalogs/extracted/iso_files.json",
        arena,
        .limited(4 * 1024 * 1024),
    ) catch std.Io.Dir.cwd().readFileAlloc(
        io,
        "../kit/data/catalogs/extracted/iso_files.json",
        arena,
        .limited(4 * 1024 * 1024),
    ) catch return;

    const entries = try catalog.parseCatalog(arena, catalog_bytes);
    const main = try catalog.loadMain(io, arena, &image_file, entries);
    const main_exe = main.body;
    const img = Image{ .body = main_exe };

    const bindings = try spell_bindings.compile(arena, main_exe);
    var col_spells: usize = 0;
    var total_objs: usize = 0;
    for (bindings, 1..) |sp, sid| {
        const res = try analyze(arena, img, sp.initializer);
        const tint = try casterTintBinding(arena, res.facts, res.analysis);
        const objs = try constructors(arena, img, res.facts, .{});
        const cols = try columnConstructors(arena, img, res.facts);
        try std.testing.expectEqual(@as(usize, 0), objs.blocked);
        total_objs += objs.objects.len;
        if (cols.len > 0) col_spells += 1;

        if (sid == 1) {
            try std.testing.expectEqual(@as(i32, 184), res.facts.phase_offset);
            try std.testing.expectEqual(@as(i32, 180), res.facts.clock_offset);
            try std.testing.expectEqual(@as(i32, 176), tint.?.field_offset);
            try std.testing.expectEqual(@as(usize, 17), objs.objects.len);
        } else if (sid == 32) {
            try std.testing.expectEqual(@as(usize, 6), res.facts.phases.len);
            try std.testing.expect(tint == null);
            try std.testing.expectEqual(@as(usize, 72), objs.objects.len);
        } else if (sid == 33) {
            try std.testing.expectEqual(@as(usize, 5), cols.len);
            const cm = try columnMotion(arena, img, res.facts);
            try std.testing.expectEqual(@as(usize, 5), cm.columns.len);
        }
    }
    try std.testing.expectEqual(@as(usize, 14), col_spells);
    try std.testing.expectEqual(@as(usize, 990), total_objs);
    const fl4 = try screenFlashes(arena, img, bindings[3].initializer, null);
    try std.testing.expect(fl4.len > 0);
}
