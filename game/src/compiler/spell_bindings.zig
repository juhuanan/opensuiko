//! Static setup-chain analysis for spell texture bindings. It does not run
//! original instructions or lower the phase bodies. Forward CFG joins retain
//! only agreed facts; recursion and loop backedges are outside this slice.
const std = @import("std");
const ps1 = @import("ps1_release.zig");

const Image = struct {
    body: []const u8,
    layout: ps1.MainLayout = .reference,
    const base: u32 = 0x800C0800;

    fn word(self: Image, address: u32) !u32 {
        if (address < base or address % 4 != 0) return error.InvalidMainAddress;
        const offset: usize = address - base;
        if (offset > self.body.len or self.body.len - offset < 4) return error.InvalidMainAddress;
        return std.mem.readInt(u32, self.body[offset..][0..4], .little);
    }

    fn functionEnd(self: Image, start: u32) !u32 {
        var pc = start;
        while (pc - start < 0x6000) : (pc += 4) {
            if (try self.word(pc) == 0x03E00008) {
                _ = try self.word(pc + 4);
                return pc + 8;
            }
        }
        return error.UnboundedSpellFunction;
    }
};

const descriptor_table = 0x8016D33C;
const setup_installer = 0x801205FC;
const animation_ctor = 0x801233B4;
const wave_ctor = 0x80122AAC;
const archive_base = 0x800AA000;
const battle_context_pointer = 0x8017BE3C;

pub const Binding = struct {
    site: u32,
    section: u8,
    resource: union(enum) { animation: ?u8, wave_piece: u8 },
};

pub const Spell = struct {
    id: u8,
    initializer: u32,
    preparation: []const u32,
    updater: u32,
    bindings: []const Binding,

    pub fn primarySection(self: Spell) u8 {
        for (self.bindings) |binding| {
            if (binding.resource == .animation) return binding.section;
        }
        unreachable; // compile requires at least one animation constructor.
    }
};

const Value = union(enum) {
    unknown,
    literal: u32,
    stack: i32,
    stack_load: struct { offset: i32, node: usize },
    global_load: u32,
    state_field: struct { root: u32, offset: i32 },
    state_guard,
};
const unknown: Value = .unknown;
const zero: Value = .{ .literal = 0 };
const Registers = [34]Value;
const Store = struct {
    offset: i32,
    size: u8,
    value: Value,

    fn overlaps(self: Store, offset: i32) bool {
        return @as(i64, self.offset) < @as(i64, offset) + 4 and
            @as(i64, self.offset) + self.size > offset;
    }
};
const Call = struct { target: u32, a0: Value, a1: Value };
const Node = struct {
    incoming: ?Registers = null,
    successors: [2]?usize = @splat(null),
    store: ?Store = null,
    call: ?Call = null,
};

fn literal(v: u32) Value {
    return .{ .literal = v };
}

fn signed(v: u32) i32 {
    return @bitCast(v);
}

fn immediate(w: u32) i32 {
    return @as(i16, @bitCast(@as(u16, @truncate(w))));
}

fn jumpTarget(pc: u32, w: u32) u32 {
    return ((pc + 4) & 0xF0000000) | ((w & 0x03FFFFFF) << 2);
}

const Binary = enum { add, sub, and_bits, or_bits, xor_bits, lt, ult, shl, shr, sar };

fn binary(op: Binary, a: Value, b: Value) Value {
    if (a == .literal and b == .literal) {
        const x = a.literal;
        const y = b.literal;
        const shift: u5 = @truncate(y);
        return literal(switch (op) {
            .add => x +% y,
            .sub => x -% y,
            .and_bits => x & y,
            .or_bits => x | y,
            .xor_bits => x ^ y,
            .lt => @intFromBool(signed(x) < signed(y)),
            .ult => @intFromBool(x < y),
            .shl => x << shift,
            .shr => x >> shift,
            .sar => @bitCast(signed(x) >> shift),
        });
    }
    if ((op == .lt or op == .ult) and
        ((a == .state_field and small(b)) or (b == .state_field and small(a)))) return .state_guard;
    if (op == .add or op == .or_bits) {
        if (std.meta.eql(b, zero)) return a;
        if (std.meta.eql(a, zero)) return b;
    }
    if (op == .add and a == .stack and b == .literal)
        return .{ .stack = a.stack +% signed(b.literal) };
    return unknown;
}

fn small(value: Value) bool {
    return value == .literal and value.literal < 16;
}

const Flow = struct {
    start: u32,
    end: u32,
    nodes: []Node,
    dispatcher: bool = false,
    installed: ?u32 = null,
    multiple_installs: bool = false,

    fn nextCallback(self: Flow) !u32 {
        if (self.multiple_installs) return error.AmbiguousSpellInstall;
        return self.installed orelse error.MissingSpellInstall;
    }

    fn transfer(self: *Flow, image: Image, pc: u32, index: usize, r: *Registers) !void {
        const node = &self.nodes[index];
        const w = try image.word(pc);
        const op = w >> 26;
        const rs: u5 = @truncate(w >> 21);
        const rt: u5 = @truncate(w >> 16);
        const rd: u5 = @truncate(w >> 11);
        const fun = w & 63;
        const a, const b = .{ r[rs], r[rt] };
        const imm = immediate(w);
        const signed_imm = literal(@bitCast(imm));
        const unsigned_imm = literal(w & 0xFFFF);
        switch (op) {
            0 => switch (fun) {
                0, 2, 3, 4, 6, 7 => {
                    const how: Binary = switch (fun & 3) {
                        0 => .shl,
                        2 => .shr,
                        3 => .sar,
                        else => unreachable,
                    };
                    r[rd] = binary(how, b, if (fun < 4) literal((w >> 6) & 31) else a);
                },
                16 => r[rd] = r[32],
                18 => r[rd] = r[33],
                17 => r[32] = unknown,
                19 => r[33] = unknown,
                24...27 => {
                    r[32] = unknown;
                    r[33] = unknown;
                    if (a == .literal and b == .literal) {
                        const x: i64 = if (fun == 24 or fun == 26) signed(a.literal) else a.literal;
                        const y: i64 = if (fun == 24 or fun == 26) signed(b.literal) else b.literal;
                        if (fun <= 25) {
                            const bits = @as(u64, @bitCast(x)) *% @as(u64, @bitCast(y));
                            r[32] = literal(@truncate(bits >> 32));
                            r[33] = literal(@truncate(bits));
                        } else if (y != 0) {
                            r[32] = literal(@bitCast(@as(i32, @truncate(@rem(x, y)))));
                            r[33] = literal(@bitCast(@as(i32, @truncate(@divTrunc(x, y)))));
                        }
                    }
                },
                32...38, 42, 43 => r[rd] = binary(switch (fun) {
                    32, 33 => .add,
                    34, 35 => .sub,
                    36 => .and_bits,
                    37 => .or_bits,
                    38 => .xor_bits,
                    42 => .lt,
                    43 => .ult,
                    else => unreachable,
                }, a, b),
                8, 9, 12, 13, 48, 49, 50, 51, 52, 54 => {},
                else => return error.UnsupportedSpellInstruction,
            },
            8, 9 => r[rt] = binary(.add, a, signed_imm),
            10 => r[rt] = binary(.lt, a, signed_imm),
            11 => r[rt] = binary(.ult, a, signed_imm),
            12 => r[rt] = binary(.and_bits, a, unsigned_imm),
            13 => r[rt] = binary(.or_bits, a, unsigned_imm),
            14 => r[rt] = binary(.xor_bits, a, unsigned_imm),
            15 => r[rt] = literal(w << 16),
            32, 33, 35, 36, 37 => {
                r[rt] = switch (a) {
                    .literal => |addr| if (op == 35) .{ .global_load = addr +% @as(u32, @bitCast(imm)) } else unknown,
                    .stack => |offset| if (op == 35) .{ .stack_load = .{ .offset = offset +% imm, .node = index } } else unknown,
                    .global_load => |addr| if (addr >= 0x80179F00 + image.layout.bss_shift and addr < 0x8017A100 + image.layout.bss_shift)
                        .{ .state_field = .{ .root = addr, .offset = imm } }
                    else
                        unknown,
                    else => unknown,
                };
            },
            40, 41, 43, 42, 46 => {
                if (a == .stack) {
                    const address = a.stack +% imm;
                    node.store = .{
                        .offset = if (op == 42 or op == 46) address & ~@as(i32, 3) else address,
                        .size = switch (op) {
                            40 => 1,
                            41 => 2,
                            else => 4,
                        },
                        .value = if (op == 43) b else unknown,
                    };
                }
                if (op == 43 and a == .global_load and a.global_load == image.layout.battle_context_pointer and imm == 20 and b == .literal) {
                    const callback = b.literal;
                    if (callback >= self.end and callback - self.end < 0x2000) {
                        if (self.installed) |previous| self.multiple_installs = self.multiple_installs or previous != callback;
                        self.installed = callback;
                    }
                }
            },
            16, 18 => if (rs == 0 or rs == 2) {
                r[rt] = unknown;
            },
            1...7, 50, 58 => {},
            else => return error.UnsupportedSpellInstruction,
        }
        r[0] = zero;
    }

    fn connect(self: Flow, node: *Node, pc: u32, target: u32, edge: usize, regs: Registers) void {
        if (target <= pc or target >= self.end) return;
        const index = (target - self.start) / 4;
        node.successors[edge] = index;
        const dest = &self.nodes[index].incoming;
        if (dest.*) |*current| {
            for (current, regs) |*a, b| if (!std.meta.eql(a.*, b)) {
                a.* = unknown;
            };
        } else dest.* = regs;
    }

    fn analyze(arena: std.mem.Allocator, image: Image, start: u32) !Flow {
        const end = try image.functionEnd(start);
        const nodes = try arena.alloc(Node, (end - start) / 4);
        @memset(nodes, .{});
        var initial: Registers = @splat(unknown);
        initial[0] = zero;
        initial[29] = .{ .stack = 0 };
        nodes[0].incoming = initial;
        var self: Flow = .{ .start = start, .end = end, .nodes = nodes };
        for (nodes, 0..) |*node, index| {
            var r = node.incoming orelse continue;
            const pc = start + @as(u32, @intCast(index)) * 4;
            const w = try image.word(pc);
            const op = w >> 26;
            const fun = w & 63;
            const rt: u5 = @truncate(w >> 16);
            const a, const b = .{ r[@as(u5, @truncate(w >> 21))], r[rt] };
            const branch = op == 1 or (op >= 4 and op <= 7);
            const register_jump = op == 0 and (fun == 8 or fun == 9);
            try self.transfer(image, pc, index, &r);
            if (branch or op == 2 or op == 3 or register_jump) {
                try self.transfer(image, pc + 4, index, &r);
                if (branch) {
                    if (op == 1 and rt > 1) return error.UnsupportedSpellInstruction;
                    const target = (pc + 4) +% @as(u32, @bitCast(immediate(w) * 4));
                    const checked_bound = (a == .state_guard and std.meta.eql(b, zero)) or
                        (b == .state_guard and std.meta.eql(a, zero));
                    const equal_case = (a == .state_field and small(b)) or (b == .state_field and small(a));
                    if (((op == 4 or op == 5) and checked_bound) or (op == 4 and equal_case)) {
                        // A phase-state bound/selector is sufficient to stop the
                        // setup walk; no claim is made about its cases or clocks.
                        self.dispatcher = true;
                    }
                    const taken = if (target > pc) constantBranch(op, rt, a, b) else null;
                    if (taken != false) self.connect(node, pc, target, 0, r);
                    if (taken != true) self.connect(node, pc, pc + 8, 1, r);
                } else if (op == 2) {
                    self.connect(node, pc, jumpTarget(pc, w), 0, r);
                } else if (op == 3 or fun == 9) {
                    const target = if (op == 3) jumpTarget(pc, w) else if (a == .literal) a.literal else null;
                    if (target) |address| node.call = .{ .target = address, .a0 = r[4], .a1 = r[5] };
                    for ([_]usize{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 31, 32, 33 }) |reg| r[reg] = unknown;
                    self.connect(node, pc, pc + 8, 0, r);
                }
            } else if (!(op == 0 and (fun == 12 or fun == 13 or w == 0x30))) {
                self.connect(node, pc, pc + 4, 0, r);
            }
        }
        return self;
    }

    // Require an unambiguous spill that dominates the load, not just the
    // constructor. An overlapping byte/halfword write cannot prove a pointer.
    fn stackOwner(self: Flow, arena: std.mem.Allocator, load_index: usize, offset: i32) !Value {
        var candidate: ?Value = null;
        for (self.nodes[0..load_index]) |node| {
            const store = node.store orelse continue;
            if (!store.overlaps(offset)) continue;
            if (store.offset != offset or store.size != 4 or store.value == .unknown) return error.AmbiguousSpellSpill;
            if (candidate) |seen| {
                if (!std.meta.eql(seen, store.value)) return error.AmbiguousSpellSpill;
            } else candidate = store.value;
        }
        const owner = candidate orelse return error.MissingSpellSpill;
        const reachable = try arena.alloc(bool, load_index + 1);
        defer arena.free(reachable);
        for (self.nodes[0..load_index], 0..) |node, index| {
            const store = node.store orelse continue;
            if (store.offset != offset) continue;
            @memset(reachable, false);
            reachable[0] = true;
            for (self.nodes[0..load_index], 0..) |at, i| {
                if (i == index or !reachable[i]) continue;
                for (at.successors) |edge| if (edge) |j| {
                    if (j <= load_index) reachable[j] = true;
                };
            }
            if (!reachable[load_index]) return owner;
        }
        return error.NonDominatingSpellSpill;
    }
};

fn constantBranch(op: u32, rt: u5, a: Value, b: Value) ?bool {
    if (a != .literal) return null;
    const x = signed(a.literal);
    return switch (op) {
        1 => if (rt == 0) x < 0 else if (rt == 1) x >= 0 else null,
        4 => if (b == .literal) a.literal == b.literal else null,
        5 => if (b == .literal) a.literal != b.literal else null,
        6 => x <= 0,
        7 => x > 0,
        else => unreachable,
    };
}

fn collect(flow: Flow, scratch: std.mem.Allocator, arena: std.mem.Allocator, image: Image, bindings: *std.ArrayList(Binding)) !void {
    const anim_ctor: u32 = if (image.layout.id == .japan_original) 0x80128BA8 else image.layout.battleCode(animation_ctor);
    const wave_c: u32 = if (image.layout.id == .japan_original) 0x80128294 else image.layout.battleCode(wave_ctor);
    for (flow.nodes, 0..) |node, index| {
        const call = node.call orelse continue;
        if (call.target != anim_ctor and call.target != wave_c) continue;
        const owner = if (call.a0 == .stack_load)
            try flow.stackOwner(scratch, call.a0.stack_load.node, call.a0.stack_load.offset)
        else
            call.a0;
        if (owner != .global_load or owner.global_load < archive_base + 4 or
            owner.global_load >= archive_base + 8 * 4 or owner.global_load % 4 != 0)
            return error.UnresolvedSpellSection;
        const resource: @FieldType(Binding, "resource") = if (call.target == wave_c) blk: {
            const wave_piece_va: u32 = if (image.layout.id == .japan_original) 0x801282F8 else image.layout.battleCode(0x80122B10);
            if (try image.word(wave_piece_va) != 0x34050002) return error.ScreenWavePieceChanged;
            break :blk .{ .wave_piece = 2 };
        } else .{ .animation = if (call.a1 == .literal) std.math.cast(u8, call.a1.literal) orelse
            return error.InvalidSpellAnimation else null };
        try bindings.append(arena, .{
            .site = flow.start + @as(u32, @intCast(index)) * 4,
            .section = @intCast((owner.global_load - archive_base) / 4),
            .resource = resource,
        });
    }
}

test "setup analysis folds signed address construction and reads call delay slots" {
    const words = [_]u32{
        0x3C048010, // lui a0, 0x8010
        0x0C04817F, // jal setup_installer
        0x2484EB14, // addiu a0, a0, -5356
        0x03E00008, // jr ra
        0,
    };
    var body: [words.len * 4]u8 = undefined;
    for (words, 0..) |word, i| std.mem.writeInt(u32, body[i * 4 ..][0..4], word, .little);
    var temp = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer temp.deinit();
    const graph = try Flow.analyze(temp.allocator(), .{ .body = &body }, Image.base);
    const call = graph.nodes[1].call.?;
    try std.testing.expectEqual(setup_installer, call.target);
    try std.testing.expectEqualDeep(literal(0x800FEB14), call.a0);
}

test "owner requires a dominating word spill without overlapping stores" {
    const value: Value = .{ .global_load = archive_base + 6 * 4 };
    var nodes = [_]Node{
        .{ .successors = .{ 1, null } },
        .{ .successors = .{ 2, null }, .store = .{ .offset = -56, .size = 4, .value = value } },
        .{ .successors = .{ 3, null } },
        .{},
    };
    const graph: Flow = .{ .nodes = &nodes, .start = Image.base, .end = Image.base + 16 };
    const allocator = std.testing.allocator;
    try std.testing.expectEqualDeep(value, try graph.stackOwner(allocator, 3, -56));
    nodes[0].successors[1] = 2;
    try std.testing.expectError(error.NonDominatingSpellSpill, graph.stackOwner(allocator, 3, -56));
    nodes[0].successors[1] = null;
    nodes[2].store = .{ .offset = -55, .size = 1, .value = unknown };
    try std.testing.expectError(error.AmbiguousSpellSpill, graph.stackOwner(allocator, 3, -56));
}

/// Input is the headerless MAIN.EXE body. Returned records belong to arena;
/// per-function CFG state does not outlive its spell.
pub fn compile(arena: std.mem.Allocator, body: []const u8) ![33]Spell {
    return compileForLayout(arena, body, .reference);
}

pub fn compileForLayout(arena: std.mem.Allocator, body: []const u8, layout: ps1.MainLayout) ![33]Spell {
    const image: Image = .{ .body = body, .layout = layout };
    const setup_target: u32 = if (layout.id == .japan_original) 0x80125DC4 else layout.battleCode(setup_installer);
    var spells: [33]Spell = undefined;
    for (&spells, 1..) |*spell, id| {
        var temp = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer temp.deinit();
        const scratch = temp.allocator();
        const jp = layout.id.isJapanese();
        const table_va: u32 = switch (layout.id) {
            .japan_1_1 => 0x8016F218,
            .japan_original => 0x8016F218 + 0x34FC,
            else => layout.data(descriptor_table),
        };
        const descriptor = try image.word(table_va + @as(u32, @intCast(id * 4)));
        const wrapper = try image.word(try std.math.add(u32, descriptor, if (jp) @as(u32, 0x14) else 0x1C));
        const wrapper_flow = try Flow.analyze(scratch, image, wrapper);
        var initializer: ?u32 = null;
        for (wrapper_flow.nodes) |node| {
            const call = node.call orelse continue;
            if (call.target != setup_target) continue;
            if (initializer != null or call.a0 != .literal) return error.AmbiguousSpellInitializer;
            initializer = call.a0.literal;
        }
        const start = initializer orelse return error.MissingSpellInitializer;
        if (start != wrapper_flow.end) return error.UnexpectedSpellWrapper;
        var bindings: std.ArrayList(Binding) = .empty;
        var preparation: std.ArrayList(u32) = .empty;
        const init = try Flow.analyze(scratch, image, start);
        try collect(init, scratch, arena, image, &bindings);
        var callback = try init.nextCallback();
        while (true) {
            const flow = try Flow.analyze(scratch, image, callback);
            if (flow.dispatcher) break;
            if (preparation.items.len == 2) return error.TooManySpellPreparations;
            try preparation.append(arena, callback);
            try collect(flow, scratch, arena, image, &bindings);
            callback = try flow.nextCallback();
        }
        for (bindings.items) |binding| {
            if (binding.resource == .animation) break;
        } else return error.MissingSpellGraphics;
        spell.* = .{
            .id = @intCast(id),
            .initializer = start,
            .updater = callback,
            .preparation = preparation.items,
            .bindings = bindings.items,
        };
    }
    return spells;
}
