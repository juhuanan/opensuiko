//! An S2 0x60 call may select a native overlay that looks up an area resource.
//! This proves the source row, not a sale, recruit, refill, or playable menu.
//! HQ services are distinct executables, not aliases for adjacent shop banks.
const std = @import("std");
const area = @import("s2_area.zig");

pub const Family = enum { items, smith, appraisal, runes, inn, trade };
const Spec = struct {
    name: []const u8,
    // Offsets from the pointer actually installed at program[0], for the US
    // pair. Both relocations have identical register/data flow, not a shared
    // raw digest. Unknown layouts must earn a new proof rather than guessing.
    anchor: usize,
    argc: u8,
    index_arg: u8 = 0,
    args_reg: u5,
    ctx_reg: u5,
    private_reg: u5,
};
fn spec(family: Family) Spec {
    return switch (family) {
        .items => .{ .name = "DOUGUYA", .anchor = 0x184, .argc = 3, .index_arg = 1, .args_reg = 21, .ctx_reg = 23, .private_reg = 20 },
        .smith => .{ .name = "KAJIYA", .anchor = 0x14c, .argc = 2, .args_reg = 22, .ctx_reg = 30, .private_reg = 21 },
        .appraisal => .{ .name = "KANTEIY", .anchor = 0x140, .argc = 1, .args_reg = 22, .ctx_reg = 30, .private_reg = 21 },
        .runes => .{ .name = "MONSYOY", .anchor = 0x168, .argc = 2, .args_reg = 22, .ctx_reg = 30, .private_reg = 20 },
        .inn => .{ .name = "YADOYA", .anchor = 0x11c, .argc = 2, .args_reg = 18, .ctx_reg = 21, .private_reg = 19 },
        .trade => .{ .name = "KOUEKI", .anchor = 0x128, .argc = 2, .args_reg = 18, .ctx_reg = 8, .private_reg = 19 },
    };
}
pub const Kind = struct { family: Family, bank: u1 };
pub fn classify(file: []const u8) ?Kind {
    const prefix = "CDROM/130_SHOP/";
    if (!std.mem.startsWith(u8, file, prefix)) return null;
    const basename = file[prefix.len..];
    for (std.meta.tags(Family)) |family| {
        const name = spec(family).name;
        if (!std.mem.startsWith(u8, basename, name)) continue;
        const suffix = basename[name.len..];
        if (std.mem.eql(u8, suffix, "1.BIN")) return .{ .family = family, .bank = 0 };
        if (std.mem.eql(u8, suffix, "2.BIN")) return .{ .family = family, .bank = 1 };
    }
    return null;
}
pub fn bankBase(bank: u1) u32 {
    return if (bank == 0) area.buffer1_base else area.buffer2_base;
}
fn word(b: []const u8, at: usize) ?u32 {
    if (at > b.len or b.len - at < 4) return null;
    return std.mem.readInt(u32, b[at..][0..4], .little);
}
pub fn pointer(b: []const u8, base: u32, at: usize, need: usize) ?usize {
    const addr = word(b, at) orelse return null;
    if (addr < base or addr & 3 != 0) return null;
    const off: usize = addr - base;
    if (off >= b.len or b.len - off < need) return null;
    return off;
}
fn i(op: u6, rs: u5, rt: u5, imm: u16) u32 {
    return @as(u32, op) << 26 | @as(u32, rs) << 21 | @as(u32, rt) << 16 | imm;
}
fn r(rs: u5, rt: u5, rd: u5, sh: u5, f: u6) u32 {
    return @as(u32, rs) << 21 | @as(u32, rt) << 16 | @as(u32, rd) << 11 | @as(u32, sh) << 6 | f;
}
fn matches(b: []const u8, off: usize, expected: u32) bool {
    return (word(b, off) orelse return false) == expected;
}
// Does this instruction write the named GPR? Conservatively reject unknowns.
// This is a local straight-line witness of preserved arguments, not a MIPS VM.
fn preserves(w: u32, reg: u5) bool {
    const op: u6 = @truncate(w >> 26);
    const rt: u5 = @truncate(w >> 16);
    const rd: u5 = @truncate(w >> 11);
    return switch (op) {
        0 => switch (@as(u6, @truncate(w))) {
            8, 0x11, 0x13, 0x18...0x1b => true,
            0, 2...7, 9, 0x10, 0x12, 0x20...0x2b => rd != reg,
            else => false,
        },
        1...7, 0x28...0x2e => true, // branch/jump/store (link writes ra)
        8...15, 0x20...0x26 => rt != reg,
        else => false,
    };
}
fn held(b: []const u8, from: usize, to: usize, reg: u5) bool {
    var pc = from;
    while (pc < to) : (pc += 4) if (!preserves(word(b, pc) orelse return false, reg)) return false;
    return true;
}

pub const Program = struct {
    selector: u8,
    file: []const u8,
    lba: u32,
    size: u32,
    entry_offset: u32,
    sha256: [64]u8,
};
pub const Binding = struct {
    source: Program,
    family: Family,
    bank: u1,
    entry_offset: u32,
};
/// The catalog record must already match the native loader descriptor's
/// physical LBA + byte length. The name alone never admits an executable.
pub fn verify(source: Program, raw: []const u8) ?Binding {
    const k = classify(source.file) orelse return null;
    if (source.size != raw.len) return null;
    const s = spec(k.family);
    const entry = pointer(raw, bankBase(k.bank), 0, s.anchor + 0x30) orelse return null;
    const pc = entry + s.anchor;
    const trade = k.family == .trade;
    const args_copy = entry + @as(usize, if (trade) 8 else 16);
    if (!matches(raw, args_copy, r(5, 0, s.args_reg, 0, 0x21)) or !held(raw, args_copy + 4, pc + 4, s.args_reg)) return null;
    if (trade) {
        if (!matches(raw, entry + 0x1c, i(0x2b, 29, 4, 72)) or !matches(raw, pc - 16, i(0x23, 29, s.ctx_reg, 72))) return null;
    } else {
        if (!matches(raw, entry + 8, r(4, 0, s.ctx_reg, 0, 0x21)) or !held(raw, entry + 12, pc - 8, s.ctx_reg)) return null;
    }
    const index: u5 = if (k.family == .items) 3 else 2;
    const header: u5 = if (k.family == .items) 7 else 3;
    const store_pc = pc + @as(usize, if (k.family == .inn) 0x1c else 0x24);
    if (!matches(raw, pc - 8, i(0x23, s.ctx_reg, index, 0x88)) or
        !held(raw, pc - 4, pc, index) or
        !matches(raw, pc, i(0x23, index, header, 0x2cc)) or // live area descriptor
        !matches(raw, pc + 4, i(0x24, s.args_reg, index, s.index_arg)) or // native argument byte
        !matches(raw, pc + 8, i(0x23, header, header, 0x18)) or
        !matches(raw, pc + 12, r(0, index, index, 2, 0)) or // four-byte pointer array
        !matches(raw, pc + 16, r(index, header, index, 0, 0x21)) or
        !matches(raw, pc + 20, i(0x23, index, index, 0)) or
        !held(raw, pc + 24, store_pc, index) or
        !matches(raw, store_pc, i(0x2b, s.private_reg, index, if (trade) 0x22c else 0x364))) return null;
    var verified = source;
    verified.entry_offset = @intCast(entry);
    return .{ .source = verified, .family = k.family, .bank = k.bank, .entry_offset = verified.entry_offset };
}

/// Regional verifier for non-US PS1 S2 service modules (JP Rev 1 & PAL) where
/// prologue instruction offsets may shift slightly while preserving the exact
/// live-area descriptor + `0x18` resource pointer-array lookup sequence.
pub fn verifyRegional(source: Program, raw: []const u8) ?Binding {
    if (verify(source, raw)) |b| return b;
    const k = classify(source.file) orelse return null;
    if (source.size != raw.len) return null;
    const s = spec(k.family);
    const entry = pointer(raw, bankBase(k.bank), 0, 0x40) orelse return null;
    const scan_start = entry + 0x40;
    const scan_end = @min(raw.len, entry + 0x300);
    const reg_pairs = [_][2]u5{ .{ 2, 3 }, .{ 3, 7 } };
    for (reg_pairs) |pair| {
        const index = pair[0];
        const header = pair[1];
        var pc = scan_start;
        while (pc + 24 <= scan_end) : (pc += 4) {
            if (matches(raw, pc, i(0x23, index, header, 0x2cc)) and
                matches(raw, pc + 4, i(0x24, s.args_reg, index, s.index_arg)) and
                matches(raw, pc + 8, i(0x23, header, header, 0x18)) and
                matches(raw, pc + 12, r(0, index, index, 2, 0)) and
                matches(raw, pc + 16, r(index, header, index, 0, 0x21)) and
                matches(raw, pc + 20, i(0x23, index, index, 0)))
            {
                var verified = source;
                verified.entry_offset = @intCast(entry);
                return .{ .source = verified, .family = k.family, .bank = k.bank, .entry_offset = verified.entry_offset };
            }
        }
    }
    return null;
}
pub const Receipt = struct {
    family: Family,
    physical_selector: u8,
    module: []const u8,
    module_lba: u32,
    module_bytes: u32,
    module_entry_offset: u32,
    area_base: u32,
    resource_argument: u8,
    resource_index: u8,
    resource_table_offset: u32,
    row_offset: u32,
};
pub const Registry = struct {
    slots: [6][2]?Binding = @splat(@splat(null)),

    pub fn add(self: *Registry, binding: Binding) !void {
        const dst = &self.slots[@backingInt(binding.family)][binding.bank];
        if (dst.* != null) return error.AmbiguousFacilityProgram;
        for (self.slots) |pair| for (pair) |maybe| {
            if (maybe) |b| if (b.source.selector == binding.source.selector) return error.AmbiguousFacilityProgram;
        };
        dst.* = binding;
    }
    /// Native selector is base+1 for a zero registry flag. Physical bytes for
    /// the caller must live in the opposite buffer. Null/unregistered callers,
    /// HQ modules, wrong arities and out-of-table rows remain unbound.
    pub fn resolve(self: *const Registry, first_selector: u8, flag: u8, overlay: []const u8, arguments: []const u8) ?Receipt {
        const bank: u1 = @intFromBool(flag == 0);
        const selector = std.math.add(u8, first_selector, bank) catch return null;
        const base = area.detectLoadBase(overlay) catch return null;
        if (base != bankBase(1 - bank)) return null;
        for (self.slots) |pair| {
            const b = pair[bank] orelse continue;
            if (b.source.selector != selector) continue;
            const s = spec(b.family);
            if (arguments.len != s.argc) return null;
            const index = arguments[s.index_arg];
            const h = pointer(overlay, base, 0, 28) orelse return null;
            const table = pointer(overlay, base, h + 0x18, 4) orelse return null;
            const slot = table + @as(usize, index) * 4;
            // Distinguish a neighboring scene/callback table from extra rows.
            // Null slots are legal. A code address or non-pointer before the
            // selected index ends this conservative, independently checked ABI.
            for ([_]usize{ 0, 8, 12, 20 }) |member| if (pointer(overlay, base, h + member, 1)) |limit| {
                if (limit > table and slot >= limit) return null;
            };
            for (0..@as(usize, index) + 1) |j| {
                const q = table + j * 4;
                const value = word(overlay, q) orelse return null;
                if (value == 0) continue;
                const off = pointer(overlay, base, q, 4) orelse return null;
                if (off <= h or (off >= table and off <= slot + 3)) return null;
            }
            const row = pointer(overlay, base, slot, 4) orelse return null;
            return .{ .family = b.family, .physical_selector = selector, .module = b.source.file, .module_lba = b.source.lba, .module_bytes = b.source.size, .module_entry_offset = b.entry_offset, .area_base = base, .resource_argument = s.index_arg, .resource_index = index, .resource_table_offset = @intCast(table), .row_offset = @intCast(row) };
        }
        return null;
    }
};

test "physical bank, counted argument, and native row establish identity, not a matching byte alone" {
    const test_a = std.testing;
    var reg: Registry = .{};
    const source = Program{ .file = "CDROM/130_SHOP/DOUGUYA2.BIN", .selector = 8, .lba = 700, .size = 240, .entry_offset = 40, .sha256 = @splat(0) };
    const binding = Binding{ .source = source, .family = .items, .bank = 1, .entry_offset = 40 };
    try reg.add(binding);
    try test_a.expectError(error.AmbiguousFacilityProgram, reg.add(binding));
    var b: [168]u8 = @splat(0);
    const base = area.buffer1_base;
    const put = struct {
        fn f(raw: []u8, k: usize, v: u32) void {
            std.mem.writeInt(u32, raw[k..][0..4], v, .little);
        }
    }.f;
    put(&b, 0, base + 24);
    put(&b, 48, base + 80);
    put(&b, 84, base + 140);
    put(&b, 88, base + 144);
    const rec = reg.resolve(7, 0, &b, &.{ 1, 2, 5 }) orelse return error.MissingResource;
    try test_a.expectEqual(@as(u32, 144), rec.row_offset);
    try test_a.expectEqual(@as(u8, 2), rec.resource_index);
    try test_a.expectEqual(@as(u32, 140), reg.resolve(7, 0, &b, &.{ 2, 1, 5 }).?.row_offset);
    try test_a.expect(reg.resolve(7, 1, &b, &.{ 1, 2, 5 }) == null);
    try test_a.expect(reg.resolve(8, 0, &b, &.{ 1, 2, 5 }) == null and reg.resolve(7, 0, &b, &.{ 1, 2 }) == null);
    try test_a.expect(reg.resolve(7, 0, &b, &.{ 1, 2, 5, 0 }) == null);
    try test_a.expect(reg.resolve(7, 0, &b, &.{ 1, 0, 5 }) == null);
    put(&b, 36, base + 88);
    try test_a.expect(reg.resolve(7, 0, &b, &.{ 1, 2, 5 }) == null);
    put(&b, 36, 0);
    put(&b, 84, base + 24);
    try test_a.expect(reg.resolve(7, 0, &b, &.{ 1, 2, 5 }) == null);
    put(&b, 84, base + 140);
    put(&b, 88, base + 145);
    try test_a.expect(reg.resolve(7, 0, &b, &.{ 1, 2, 5 }) == null);
    for ([_][]const u8{ "CDROM/140_HONP/HDOUGUYA.BIN", "CDROM/130_SHOP/PARTYIN2.BIN", "CDROM/140_HONP/YADOYA1.BIN" }) |name| try test_a.expect(classify(name) == null);
}
