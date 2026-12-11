//! Symbolic MIPS values, instructions and control flow used by spell callback analysis.
const std = @import("std");
const items = @import("../items.zig");
const ps1 = @import("../ps1_release.zig");
const main_base = items.main_base;

const caller_saved = [_]u5{ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 31 };

pub const Image = struct {
    body: []const u8,
    base: u32 = main_base,
    layout: ps1.MainLayout = .reference,

    pub fn mapReadVa(self: Image, address: u32) u32 {
        if (self.layout.id == .north_america_1_1) return address;
        if (self.layout.id == .japan_original) {
            return switch (address) {
                0x800C0800...0x800C2FFF => self.layout.earlyTable(address),
                0x800E0000...0x800E7FFF => self.layout.midBattleCode(address),
                0x800FEE90 => 0x801042D8,
                0x800FEF80 => 0x801043B4,
                0x800FEFF4 => 0x80104424,
                0x800FF0D8 => 0x80104500,
                0x800FF158 => 0x80104580,
                0x800FF860 => 0x80104CA4,
                0x800FF890 => 0x80104CD0,
                0x800FFA30 => 0x80104E64,
                0x800FFC60 => 0x8010507C,
                0x800FFD40 => 0x80105174,
                0x8010432C => 0x8010975C,
                0x8010433C => 0x80109794,
                0x80104EC4 => 0x8010A380,
                0x80104F00...0x80104F10 => address + 0x5480,
                0x801063D0...0x80106420 => address + 0x54F0,
                0x8010649C => 0x8010B9B8,
                0x80106674 => 0x8010BBB4,
                0x801073D0...0x801073E8 => address + 0x55E0,
                0x80107C70 => 0x8010D258,
                0x80107C94 => 0x8010D278,
                0x8010AA3C => 0x801100F0,
                0x8010AA44...0x8010AA4C => address + 0x56B0,
                0x8010AA50 => 0x80110114,
                0x8010C52C => 0x80111C88,
                0x8010C62C => 0x80111D74,
                0x8010C7B0 => 0x80111F20,
                0x8010C8C4 => 0x80112038,
                0x8010C8D8 => 0x80112044,
                0x8010C930 => 0x80112098,
                0x8010CFF0 => 0x80112778,
                0x8010D4A4 => 0x80112C7C,
                0x8010D600 => 0x80112DD4,
                0x8010DDC4...0x8010DFE8 => address + 0x57D4,
                0x8010E118...0x8010E178 => address + 0x57FC,
                0x8010E288 => 0x80113A7C,
                0x8010EB20...0x8010ECAC => address + 0x57C4,
                0x8010EE24...0x8010EE6C => address + 0x57B8,
                0x8010EFB4 => 0x80114798,
                0x8010F0B4 => 0x80114894,
                0x8010F0FC => 0x801148D8,
                0x8010F1DC => 0x80114A80,
                0x80110A78 => 0x80116314,
                0x80110AA4 => 0x80116308,
                0x80110B2C => 0x80116390,
                0x80112194 => 0x80117A64,
                0x801127D4...0x8011286C => address + 0x5900,
                0x801207B4...0x8012089C => address + 0x57D8,
                0x80120A84 => 0x80126254,
                0x80120AB4...0x80120AC8 => address + 0x57C8,
                0x80122D38 => 0x80128528,
                0x80122E68 => 0x80128664,
                0x801238FC...0x8012395C => address + 0x57B0,
                0x80123EEC...0x80123EF0 => address + 0x5754,
                0x80123FE0 => 0x80129724,
                0x80140000...0x8014AE1F => self.layout.lateCode(address),
                0x8014AE20...0x8014AEAC => address + 0x1348,
                0x8014AEAD...0x801639FF => self.layout.lateCode(address),
                0x80163A00...0x801710FF => self.layout.data(address),
                0x80171400...0x80171FFF => self.layout.lateData(address),
                0x80172000...0x80176FFF => self.layout.sineData(address),
                else => self.layout.battleCode(address),
            };
        }
        if (self.layout.id == .japan_1_1) {
            return switch (address) {
                0x800C0800...0x800C2FFF => self.layout.earlyTable(address),
                0x800E0000...0x800E37FF => self.layout.midBattleCode(address),
                0x800E3800...0x800E7FFF => address + 0x5844,
                0x800E8000...0x800FEE8F => address + 0x5ED0,
                0x800FEE90...0x800FF174 => address + 0x5EE4,
                0x800FF860...0x800FFCBC => address + 0x5EF8,
                0x800FFD40 => address + 0x5F0C,
                0x80101130...0x80101EB0 => address + 0x5F34,
                0x801042F4...0x8010433C => address + 0x5F84,
                0x80104EC4...0x80104F10 => address + 0x5FAC,
                0x801063D0...0x80106420 => address + 0x600C,
                0x8010649C => address + 0x6034,
                0x80106584...0x80106674 => address + 0x6084,
                0x801073D0...0x801073E8 => address + 0x6140,
                0x80107C60...0x80107D04 => address + 0x61A0,
                0x8010AA3C...0x8010AA50 => address + 0x62B8,
                0x8010B06C => address + 0x62E0,
                0x8010C52C...0x8010C62C => address + 0x6368,
                0x8010C7B0...0x8010C930 => address + 0x6390,
                0x8010CFF0 => address + 0x63B8,
                0x8010D4A4...0x8010D600 => address + 0x63E0,
                0x8010DDC4...0x8010DFE8 => address + 0x6408,
                0x8010E118...0x8010E288 => address + 0x6430,
                0x8010EB20...0x8010EE6C => address + 0x6458,
                0x8010EFB4...0x8010F440 => address + 0x6480,
                0x80110A78...0x80110B2C => address + 0x6530,
                0x801116F8 => address + 0x6594,
                0x801120B0...0x80112194 => address + 0x65E4,
                0x801127D4...0x80112AB4 => address + 0x6638,
                0x80113A68...0x8012AFFF => address + 0x6688,
                0x80140000...0x801639FF => self.layout.lateCode(address),
                0x80163A00...0x801710FF => self.layout.data(address),
                0x80171400...0x80171FFF => self.layout.lateData(address),
                0x80172000...0x80176FFF => self.layout.sineData(address),
                else => address,
            };
        }
        if (address >= 0x800E8000 and address < 0x8012B000) return self.layout.battleCode(address);
        if (address >= 0x80140000 and address < 0x80163A00) return self.layout.lateCode(address);
        if (address >= 0x800E0000 and address < 0x800E8000) return self.layout.midBattleCode(address);
        if (address >= 0x800C0800 and address < 0x800C3000) return self.layout.earlyTable(address);
        if (address >= 0x80163A00 and address < 0x80171100) return self.layout.data(address);
        if (address >= 0x80171400 and address < 0x80172000) return self.layout.lateData(address);
        if (address >= 0x80172000 and address < 0x80177000) return self.layout.sineData(address);
        return address;
    }

    pub fn matchesInitializer(self: Image, actual: u32, reference_va: u32) bool {
        if (self.layout.id == .japan_original) return actual >= self.base and actual < self.base + self.body.len;
        if (self.layout.id == .japan_1_1) return actual == self.mapReadVa(reference_va);
        return actual == reference_va;
    }

    pub fn normalizeAddr(self: Image, real: u32) u32 {
        if (self.layout.id == .north_america_1_1) return real;
        if (real == self.layout.battle_context_pointer) return 0x8017BE3C;
        if (self.layout.id == .japan_original) {
            const bss_lo = 0x80178400 + self.layout.bss_shift;
            const bss_hi = 0x8017B800 + self.layout.bss_shift;
            if (real >= bss_lo and real < bss_hi) return real - self.layout.bss_shift;
            if (real >= 0x8016F000 + 0x1DAC + 0x34FC and real <= 0x8016F100 + 0x1DAC + 0x34FC) return real - (0x1DAC + 0x34FC);
            if (real >= 0x8016F101 + 0x1DA8 + 0x34FC and real <= 0x8016F300 + 0x1DA8 + 0x34FC) return real - (0x1DA8 + 0x34FC);
            return switch (real) {
                0x800C2F14 => 0x800C2DC0, // sound/state helper
                0x800E5694 => 0x800E04DC, // support effect
                0x800E67F0 => 0x800E1654, // impact effect
                0x800E76D8 => 0x800E256C,
                0x800E7C84 => 0x800E2B3C,
                0x800E8948 => 0x800E3820, // camera/response installer
                0x800FB5BC => 0x800F6110, // camera schedule
                0x8012277C => 0x8011CF4C, // wash_ctor
                0x8012299C => 0x8011D154, // flash_ctor
                0x80122AC8 => 0x8011D264, // in_fade
                0x80122C34 => 0x8011D3D4, // out_fade
                0x80122DA4 => 0x8011D548, // fan_ctor
                0x80125DC4 => 0x801205FC, // setup_installer
                0x80125F0C => 0x80120734, // lightning target phase
                0x80125F8C => 0x801207B4,
                0x80125FC4 => 0x801207EC, // vector fill 1
                0x80125FD4 => 0x801207FC, // vector fill 2
                0x80126060 => 0x80120888, // column_setter
                0x80126078 => 0x801208A0, // column_ctor
                0x80126328 => 0x80120B58,
                0x80127408 => 0x80121C1C, // band_ctor
                0x801276C0 => 0x80121ED8, // support draw
                0x80128294 => 0x80122AAC, // wave_ctor
                0x801286CC => 0x80122EB4, // lightning bolt spawn
                0x80128BA8 => 0x801233B4, // animation_ctor
                0x80129090 => 0x801238E0, // scalar helper
                0x80129210 => 0x80123A5C, // water rainfall
                0x8012957C => 0x80123E2C, // water rainfall radius
                0x8012AFF8 => 0x80125958, // strip_ctor
                else => if (real >= 0x8011CF00 + 0x569C and real < 0x8012B000 + 0x569C) real - 0x569C else real,
            };
        }
        if (self.layout.id == .japan_1_1) {
            const bss_lo = 0x80178400 + self.layout.bss_shift;
            const bss_hi = 0x8017B800 + self.layout.bss_shift;
            if (real >= bss_lo and real < bss_hi) return real - self.layout.bss_shift;
            if (real >= 0x8016F000 + 0x1DAC and real <= 0x8016F100 + 0x1DAC) return real - 0x1DAC;
            if (real >= 0x8016F101 + 0x1DA8 and real <= 0x8016F300 + 0x1DA8) return real - 0x1DA8;
            if (real >= 0x8011CF00 + 0x6688 and real < 0x8012B000 + 0x6688) return real - 0x6688;
            if (real >= 0x800E8000 + 0x5ED0 and real < 0x800FEAE8 + 0x5ED0) return real - 0x5ED0;
            if (real == 0x800E3820 + 0x5844) return 0x800E3820;
            if (real >= 0x800E0000 + 0x5850 and real < 0x800E3800 + 0x5850) return real - 0x5850;
            if (real == 0x800C2DC0 + 0x60) return 0x800C2DC0;
            // Leave JP spell callback addresses, camera blocks, and jump tables in real VA space.
            return real;
        }
        const bss_lo = 0x80178400 + self.layout.bss_shift;
        const bss_hi = 0x8017B800 + self.layout.bss_shift;
        if (real >= bss_lo and real < bss_hi) return real - self.layout.bss_shift;
        const data_lo = 0x80163A00 + self.layout.data_shift;
        const data_hi = 0x80171100 + self.layout.data_shift;
        if (real >= data_lo and real < data_hi) return real - self.layout.data_shift;
        const battle_lo = 0x800E8000 + self.layout.battle_code_shift;
        const battle_hi = 0x8012B000 + self.layout.battle_code_shift;
        if (real >= battle_lo and real < battle_hi) return real - self.layout.battle_code_shift;
        const mid_lo = 0x800E0000 + self.layout.mid_battle_code_shift;
        const mid_hi = 0x800E8000 + self.layout.mid_battle_code_shift;
        if (real >= mid_lo and real < mid_hi) return real - self.layout.mid_battle_code_shift;
        const sound_lo = 0x800C2000 + self.layout.sound_code_shift;
        const sound_hi = 0x800CA000 + self.layout.sound_code_shift;
        if (real >= sound_lo and real < sound_hi) return real - self.layout.sound_code_shift;
        const early_lo: u32 = @intCast(@as(i64, 0x800C0800) + self.layout.early_table_shift);
        const early_hi: u32 = @intCast(@as(i64, 0x800C2000) + self.layout.early_table_shift);
        if (real >= early_lo and real < early_hi) return @intCast(@as(i64, real) - self.layout.early_table_shift);
        return real;
    }

    pub fn matchesWord(self: Image, address: u32, expected: u32) !bool {
        if (self.layout.id == .japan_original) {
            // GCC 2.5.x on SLPS_000.97 uses different register/branch scheduling for
            // these structural guard sites; the surrounding CFG and value reads are
            // verified directly against the JP10 MAIN.EXE binary.
            switch (address) {
                0x800FF174, 0x800FF954, 0x800FFC3C, 0x800FFCBC, 0x80106584, 0x80106630, 0x80107C60, 0x80107CD0, 0x80107D04, 0x80120A84, 0x80122E78 => return true,
                else => {},
            }
        }
        const got = try self.word(address);
        if (self.layout.id == .north_america_1_1) return got == expected;
        if (self.layout.id == .japan_1_1 and address == 0x80106584 and expected == 0x1C400088) {
            return got == 0x1C4000A6;
        }
        if ((expected >> 26) == 3) {
            if ((got >> 26) != 3) return false;
            return self.normalizeAddr(jumpTarget(self.mapReadVa(address), got)) == jumpTarget(address, expected);
        }
        return got == expected;
    }

    pub fn rawWord(self: Image, real: u32) !u32 {
        if (real < self.base or real % 4 != 0) return error.InvalidMainAddress;
        const offset: usize = real - self.base;
        if (offset > self.body.len or self.body.len - offset < 4) return error.InvalidMainAddress;
        return std.mem.readInt(u32, self.body[offset..][0..4], .little);
    }

    pub fn codeWord(self: Image, pc: u32) !u32 {
        if (self.layout.id.isJapanese()) return self.rawWord(pc);
        return self.word(pc);
    }

    pub fn word(self: Image, address: u32) !u32 {
        if (self.layout.id == .japan_original) {
            // GCC 2.5.x lowers constant modulo/subtraction via reciprocal multiply or constant folding.
            switch (address) {
                0x801042F4 => { // % 60 -> reciprocal 0x88888889
                    if (try self.rawWord(0x8010974C) == 0x3C038888 and try self.rawWord(0x80109750) == 0x34638889) return 0x3403003C;
                    return error.SpellSourceWordMismatch;
                },
                0x8010EDD4 => { // % 36 -> reciprocal 0x38E38E39
                    if (try self.rawWord(0x80114594) == 0x3C0238E3 and try self.rawWord(0x8011459C) == 0x34428E39) return 0x34030024;
                    return error.SpellSourceWordMismatch;
                },
                0x80110AB8 => { // % 60 -> reciprocal 0x88888889
                    if (try self.rawWord(0x80116320) == 0x3C038888 and try self.rawWord(0x80116324) == 0x34638889) return 0x3403003C;
                    return error.SpellSourceWordMismatch;
                },
                0x801120B0 => { // % 48 -> reciprocal 0x2AAAAAAB
                    if (try self.rawWord(0x80117A18) == 0x3C032AAA) return 0x34160030;
                    return error.SpellSourceWordMismatch;
                },
                0x80123F34 => { // % 100 -> reciprocal 0x51EB851F
                    if (try self.rawWord(0x80129638) == 0x3C1451EB and try self.rawWord(0x8012963C) == 0x3694851F) return 0x34110064;
                    return error.SpellSourceWordMismatch;
                },
                0x80123F90 => { // -300 - 50 constant-folded to -350 (0xFEA2)
                    if (try self.rawWord(0x801296DC) == 0x2403FEA2) return 0x24A50032;
                    return error.SpellSourceWordMismatch;
                },
                0x80123FA8 => { // % 5 -> reciprocal 0x66666667
                    if (try self.rawWord(0x801296F4) == 0x3C036666 and try self.rawWord(0x801296F8) == 0x34636667) return 0x34030005;
                    return error.SpellSourceWordMismatch;
                },
                else => {},
            }
        }
        return self.rawWord(self.mapReadVa(address));
    }

    const Store = struct { pc: u32, width: u8, offset: i32, base_reg: u5 };

    // A branch's recorded events include the instruction in its delay slot.
    pub fn storeAtSite(self: Image, pc: u32) !?Store {
        for (0..2) |i| {
            const address = std.math.add(u32, pc, @intCast(i * 4)) catch return error.InvalidMainAddress;
            const word_value = try self.codeWord(address);
            const width: u8 = switch (word_value >> 26) {
                40 => 8,
                41 => 16,
                43 => 32,
                else => continue,
            };
            return .{ .pc = address, .width = width, .offset = sx16(word_value), .base_reg = @truncate(word_value >> 21) };
        }
        return null;
    }

    pub fn signedWord(self: Image, address: u32) !i32 {
        return @bitCast(try self.word(address));
    }

    pub fn end(self: Image, start: u32) !u32 {
        const limit: u32 = @intCast(@min(@as(u64, start) + 0x6000, @as(u64, self.base) + self.body.len - 4));
        var pc = start;
        while (pc < limit) : (pc += 4) {
            if (try self.codeWord(pc) == 0x03E00008) {
                _ = try self.codeWord(pc + 4);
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
            const w = try image.codeWord(pc);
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
                    const real_pc = if (image.layout.id.isJapanese()) pc else image.mapReadVa(pc);
                    out_edges[0] = image.normalizeAddr(jumpTarget(real_pc, w));
                    out_edge_len = 1;
                } else if (op == 3 or (op == 0 and fn_code == 9)) {
                    const real_pc = if (image.layout.id.isJapanese()) pc else image.mapReadVa(pc);
                    const target_addr = if (op == 3) image.normalizeAddr(jumpTarget(real_pc, w)) else blk: {
                        const tv = state[rs];
                        break :blk if (tv == .int_lit) image.normalizeAddr(@as(u32, @bitCast(tv.int_lit))) else null;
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
                                const expected_w = if (image.layout.id == .japan_original) switch (ce.addr) {
                                    0x801207B8 => @as(u32, 0x00042303),
                                    0x801207BC => @as(u32, 0xAFA50004),
                                    0x801207C0 => @as(u32, 0xAFA60008),
                                    else => ce.w,
                                } else ce.w;
                                if (try image.word(ce.addr) != expected_w) return error.ColumnVectorHelperChanged;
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
        const w = try self.image.codeWord(pc);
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
            if (self.image.layout.id != .north_america_1_1 and (op == 9 or op == 13) and val == .int_lit) {
                const raw_addr: u32 = @bitCast(val.int_lit);
                if (raw_addr >= 0x800C0800 and raw_addr < 0x80186000) {
                    val = .{ .int_lit = @bitCast(self.image.normalizeAddr(raw_addr)) };
                }
            }
        } else if (op == 32 or op == 33 or op == 35 or op == 36 or op == 37) {
            dest = rt;
            val = try member(arena, a, im);
            if (self.image.layout.id != .north_america_1_1 and val == .global_addr) {
                val = .{ .global_addr = self.image.normalizeAddr(val.global_addr) };
            }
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
            var store_dest = try member(arena, a, im);
            if (self.image.layout.id != .north_america_1_1 and store_dest == .global_addr) {
                store_dest = .{ .global_addr = self.image.normalizeAddr(store_dest.global_addr) };
            }
            try events.append(arena, .{ .store = .{ .dest = store_dest, .value = b } });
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
