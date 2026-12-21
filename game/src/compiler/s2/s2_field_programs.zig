//! North American region-13 physical modules. A registered extent is not an
//! executable host callback. PARTYIN is admitted only as source-proven data.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const release = @import("s2_release.zig").north_america_1_0_profile;
const calls = @import("s2_program_args").calls;

pub const count = 80;
const region13: u32 = 0x800eb7e0 + 13 * 4;
const partyin_hashes = [_][]const u8{
    "f7b8b4555f8b0bbfee65570b8df1514acca50a53ace4fc52a6a0d755024c6db2",
    "9aec26342860cb95feba500fd9b9a5c928854f81656acf906a15a94eaa8d10b3",
};
fn eq(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn at(data: []const u8, off: usize) !u32 {
    if (off > data.len or data.len - off < 4) return error.InvalidS2FieldProgramTable;
    return std.mem.readInt(u32, data[off..][0..4], .little);
}
fn ram(data: []const u8, addr: u32) !u32 {
    if (addr < release.boot_load_addr or addr & 3 != 0) return error.InvalidS2FieldProgramTable;
    return at(data, 2048 + @as(usize, addr - release.boot_load_addr));
}

fn span(slus: []const u8) !struct { list: u32, end: u32 } {
    const list = try ram(slus, region13);
    const end = try ram(slus, region13 + 4);
    if (end <= list or list & 3 != 0 or end & 3 != 0) return error.InvalidS2FieldProgramTable;
    return .{ .list = list, .end = end };
}

fn spanAt(exe: []const u8, load_addr: u32, loader_table_ram: u32) !struct { list: u32, end: u32 } {
    const r13 = loader_table_ram + 13 * 4;
    if (r13 < load_addr or r13 & 3 != 0) return error.InvalidS2FieldProgramTable;
    const list = try at(exe, 2048 + @as(usize, r13 - load_addr));
    const end = try at(exe, 2048 + @as(usize, (r13 + 4) - load_addr));
    if (end <= list or list & 3 != 0 or end & 3 != 0) return error.InvalidS2FieldProgramTable;
    return .{ .list = list, .end = end };
}

pub const Extent = struct { lba: u32, size: u32 };

pub fn extentAt(exe: []const u8, load_addr: u32, loader_table_ram: u32, selector: u8) !Extent {
    const table = try spanAt(exe, load_addr, loader_table_ram);
    const delta = @as(u32, selector) * 4;
    if (delta + 4 > table.end - table.list) return error.InvalidS2FieldProgramSelector;
    const desc_addr = table.list + delta;
    if (desc_addr < load_addr or desc_addr & 3 != 0) return error.InvalidS2FieldProgramTable;
    const desc = try at(exe, 2048 + @as(usize, desc_addr - load_addr));
    if (desc < load_addr or desc & 3 != 0) return error.InvalidS2FieldProgramTable;
    const size = try at(exe, 2048 + @as(usize, desc - load_addr));
    const lba_addr = std.math.add(u32, desc, 4) catch return error.InvalidS2FieldProgramTable;
    const lba = try at(exe, 2048 + @as(usize, lba_addr - load_addr));
    if (size == 0 or lba == 0) return error.InvalidS2FieldProgramTable;
    return .{ .lba = lba, .size = size };
}

/// Structural descriptor decoding only; this does not qualify an executable,
/// a module identity, or a callable root.
pub fn extent(slus: []const u8, selector: u8) !Extent {
    return extentAt(slus, release.boot_load_addr, 0x800eb7e0, selector);
}

const Table = struct {
    exe: []const u8,

    fn verify(exe: []const u8) !Table {
        if (exe.len != release.boot_size or !eq(&catalog.sha256Hex(exe), release.boot_sha256) or
            try at(exe, 24) != release.boot_load_addr) return error.UnrecognizedS2FieldProgramExecutable;
        const table = try span(exe);
        if (table.end - table.list != 4 * count) return error.InvalidS2FieldProgramTable;
        return .{ .exe = exe };
    }

    fn file(self: Table, entries: []const catalog.CatalogEntry, selector: u8) !catalog.CatalogEntry {
        const where = try extent(self.exe, selector);
        if (where.size < 4) return error.InvalidS2FieldProgramTable;
        return fromExtent(entries, where.lba, where.size);
    }
};
fn fromExtent(entries: []const catalog.CatalogEntry, lba: u32, size: u32) !catalog.CatalogEntry {
    var result: ?catalog.CatalogEntry = null;
    for (entries) |e| {
        if (e.dir or e.lba != lba or e.size != size) continue;
        if (result != null) return error.ConflictingS2FieldProgramExtent;
        result = e;
    }
    const found = result orelse return error.MissingS2FieldProgramExtent;
    if (!std.mem.startsWith(u8, found.path, "CDROM/") or !std.mem.endsWith(u8, found.path, ".BIN") or
        std.mem.indexOfScalar(u8, found.path, 0) != null) return error.InvalidS2FieldProgramPath;
    var n: usize = 0;
    for (entries) |e| if (!e.dir and eq(e.path, found.path)) {
        n += 1;
    };
    if (n != 1) return error.ConflictingS2FieldProgramPath;
    return found;
}

pub fn physical(slus: []const u8, entries: []const catalog.CatalogEntry, selector: u8) !catalog.CatalogEntry {
    return (try Table.verify(slus)).file(entries, selector);
}

const party_checks = [_][2]u32{
    .{ 0x2c8, 0x27bdffe8 },  .{ 0x2d4, 0x3c058006 },  .{ 0x2e0, 0x34a522ca },
    .{ 0x2f0, 0x2463ef28 },  .{ 0x2f4, 0xae03005c },  .{ 0x310, 0x3c028007 },
    .{ 0x314, 0x3442549c },  .{ 0x320, 0x240500ac },  .{ 0x350, 0x0040f809 },
    .{ 0x12d8, 0x27bdffb0 },
    // Four child pointers via 8008BEB4; graphic via 8008A994;
    // then the 172-byte owner itself via 800755E8 and state cleared.
    .{ 0x34d8, 0x3c108008 }, .{ 0x34dc, 0x3610beb4 },
    .{ 0x34e0, 0x8ea40094 }, .{ 0x34e8, 0x0200f809 }, .{ 0x34f0, 0x8ea40098 },
    .{ 0x34f4, 0x0200f809 }, .{ 0x34fc, 0x8ea4009c }, .{ 0x3500, 0x0200f809 },
    .{ 0x3508, 0x8ea400a0 }, .{ 0x350c, 0x0200f809 }, .{ 0x3514, 0x8ea400a4 },
    .{ 0x3528, 0x306300fe }, .{ 0x3534, 0x3442a994 }, .{ 0x3538, 0x0040f809 },
    .{ 0x3544, 0x344255e8 }, .{ 0x354c, 0x02a02821 }, .{ 0x3550, 0x0040f809 },
    .{ 0x3558, 0x0000a821 },
};
fn partyWords(data: []const u8, bank: u1) !void {
    const base: u32 = if (bank == 0) 0x8010dc50 else 0x8015dc50;
    if (try at(data, 0) != base + 0x2c8 or
        try at(data, 0x2dc) != (0x0c000000 | (((base + 0x30c) >> 2) & 0x03ffffff)) or
        try at(data, 0x2ec) != (0x3c030000 | ((base + 0x12d8 + 0x8000) >> 16)))
        return error.UnrecognizedS2PartyProgram;
    for (party_checks) |c| if (try at(data, c[0]) != c[1]) return error.UnrecognizedS2PartyProgram;
}
pub fn partyProgram(data: []const u8, selector: u8) !?calls.PartyProgram {
    if (selector != 27 and selector != 28) return null;
    return party(data, selector, &catalog.sha256Hex(data));
}
fn party(data: []const u8, selector: u8, digest: []const u8) !?calls.PartyProgram {
    if (selector != 27 and selector != 28) return null;
    const bank: u1 = @intCast(selector - 27);
    if (data.len != 66224 or !eq(digest, partyin_hashes[bank])) return error.UnrecognizedS2PartyProgram;
    try partyWords(data, bank);
    return .{ .bank = bank, .constructor = 0x2c8, .update = 0x12d8, .handle_bytes = 172 };
}
const material = calls.material;

fn immediate(data: []const u8, off: usize, op_regs: u16) !u16 {
    const instruction = try at(data, off);
    if (instruction >> 16 != op_regs) return error.UnrecognizedS2PartySetup;
    return @truncate(instruction);
}

fn operandOffset(data: []const u8, off: usize, op_regs: u16) !u8 {
    return std.math.cast(u8, try immediate(data, off, op_regs)) orelse error.UnrecognizedS2PartySetup;
}

/// Project the constructor's data access, not its effects. The previously
/// authenticated module decides which original members to remove, match,
/// compact or copy. This record only makes those byte layouts explicit.
fn setupImage(resource: *const calls.Resource, raw: []const u8) !material.Image {
    const family = resource.family orelse return error.UnrecognizedS2PartySetup;
    const global_args = (@as(u32, try immediate(raw, 0x2d4, 0x3c05)) << 16) | try immediate(raw, 0x2e0, 0x34a5);
    const args_offset = std.math.sub(u32, global_args, 0x80061000) catch return error.UnrecognizedS2PartySetup;
    for ([_][2]u32{
        .{ 0x478, 0xa0600010 }, // initialize each handle row CID, then type/slot sentinels
        .{ 0x47c, 0xa0640011 },
        .{ 0x480, 0xa0640012 },
        .{ 0x48c, 0x1440fffa },
        .{ 0x490, 0x24630003 }, .{ 0x4c8, 0x24840002 }, // independent row and argument strides
        .{ 0x538, 0x16220015 }, .{ 0x59c, 0x1440ffd5 }, // branches around the copy and repeat
    }) |c| if (try at(raw, c[0]) != c[1]) return error.UnrecognizedS2PartySetup;
    return .{
        .selector = resource.selector,
        .bank = family.bank,
        .lba = resource.lba,
        .size = resource.size,
        .first_word = resource.first_word,
        .source_sha256 = resource.sha256,
        .setup = .{
            .args_offset = std.math.cast(u16, args_offset) orelse return error.UnrecognizedS2PartySetup,
            .mode_arg = try operandOffset(raw, 0x36c, 0x9103),
            .count_arg = try operandOffset(raw, 0x390, 0x9103),
            .cid_arg = try operandOffset(raw, 0x540, 0x92a2),
            .role_arg = try operandOffset(raw, 0x54c, 0x92a2),
            .arg_stride = try operandOffset(raw, 0x5a0, 0x26b5),
            .mode_state = try operandOffset(raw, 0x38c, 0xa283),
            .count_state = try operandOffset(raw, 0x398, 0xa283),
            .rows_state = try operandOffset(raw, 0x548, 0xa2e2),
            .role_state = try operandOffset(raw, 0x558, 0xa2e2),
            .row_stride = try operandOffset(raw, 0x584, 0x26f7),
            .row_slots = try operandOffset(raw, 0x488, 0x2a42),
            .ids_state = try operandOffset(raw, 0x4b4, 0xa062),
        },
    };
}
pub const Collection = struct {
    resources: []const calls.Resource,
    setup: [material.byte_len]u8,
    party_in: calls.party_in.Packet,
};

/// Output borrows catalog paths. Retains only source facts, never original
/// payload bytes or a callable overlay. Releases each temporary read.
pub fn collect(io: std.Io, a: std.mem.Allocator, image: *disc.Image, slus: []const u8, entries: []const catalog.CatalogEntry) !Collection {
    const table = try Table.verify(slus);
    const out = try a.alloc(calls.Resource, count);
    errdefer a.free(out);
    var setup: [2]material.Image = undefined;
    var party_in: calls.party_in.Packet = undefined;
    for (out, 0..) |*r, i| {
        const selector: u8 = @intCast(i);
        const e = try table.file(entries, selector);
        const raw = try image.extract(io, a, e.lba, e.size);
        defer a.free(raw);
        const digest = catalog.sha256Hex(raw);
        r.* = .{ .selector = selector, .file = e.path, .lba = @intCast(e.lba), .size = @intCast(e.size), .sha256 = digest, .first_word = try at(raw, 0), .family = try party(raw, selector, &digest) };
        if (selector == 27 or selector == 28) {
            setup[selector - 27] = try setupImage(r, raw);
            party_in.workers[selector - 27] = try @import("s2_party_in_source.zig").project(a, r.*, raw);
        }
    }
    try calls.validateResources(out);
    try party_in.validate(out);
    return .{ .resources = out, .setup = try material.encode(setup), .party_in = party_in };
}

test "region 13 unique catalog extent and path, not just either one" {
    const a = catalog.CatalogEntry{ .path = "CDROM/130_SHOP/A.BIN", .lba = 21, .size = 5 };
    const b = catalog.CatalogEntry{ .path = "CDROM/130_SHOP/B.BIN", .lba = 21, .size = 5 };
    const c = catalog.CatalogEntry{ .path = a.path, .lba = 42, .size = 7 };
    try std.testing.expectEqual(a, try fromExtent(&.{a}, 21, 5));
    try std.testing.expectError(error.MissingS2FieldProgramExtent, fromExtent(&.{a}, 21, 6));
    try std.testing.expectError(error.ConflictingS2FieldProgramExtent, fromExtent(&.{ a, b }, 21, 5));
    try std.testing.expectError(error.ConflictingS2FieldProgramPath, fromExtent(&.{ a, c }, 21, 5));
    try std.testing.expectError(error.UnrecognizedS2FieldProgramExecutable, physical("PS-X EXE", &.{a}, 27));
}

test "PARTYIN native self-install and each resource release must be present in both relocations" {
    const a = std.testing.allocator;
    const buf = try a.alloc(u8, 66224);
    defer a.free(buf);
    for ([_]u1{ 0, 1 }) |bank| {
        const base: u32 = if (bank == 0) 0x8010dc50 else 0x8015dc50;
        @memset(buf, 0);
        std.mem.writeInt(u32, buf[0..4], base + 0x2c8, .little);
        std.mem.writeInt(u32, buf[0x2dc..][0..4], 0x0c000000 | (((base + 0x30c) >> 2) & 0x03ffffff), .little);
        std.mem.writeInt(u32, buf[0x2ec..][0..4], 0x3c030000 | ((base + 0x12d8 + 0x8000) >> 16), .little);
        for (party_checks) |c| std.mem.writeInt(u32, buf[c[0]..][0..4], c[1], .little);
        try partyWords(buf, bank);
        const selector = @as(u8, bank) + 27;
        try std.testing.expectError(error.UnrecognizedS2PartyProgram, partyProgram(buf, selector)); // original bytes required
        try std.testing.expect(try partyProgram(buf, 26) == null);
        for ([_]usize{ 0x2f4, 0x34e8, 0x34f4, 0x3500, 0x350c, 0x3538, 0x3550 }) |off| {
            buf[off] ^= 1;
            try std.testing.expectError(error.UnrecognizedS2PartyProgram, partyWords(buf, bank));
            buf[off] ^= 1;
        }
    }
}

test "original manager stage selection, returned handle and independently registered update branch in both A46 modes" {
    const t = std.testing;
    const a = t.allocator;
    const filename = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_SLUS") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(filename);
    const exe = try std.Io.Dir.cwd().readFileAlloc(t.io, filename, a, .limited(1024 * 1024));
    defer a.free(exe);
    _ = try Table.verify(exe);
    for ([_][2]u32{
        // The manager initializes both pairs empty and done. Loading the
        // first field then polls and writes just its selected pair.
        .{ 0x800904c8, 0x24030001 }, .{ 0x800904cc, 0x240200ff }, .{ 0x800904dc, 0xa203000b },
        .{ 0x800904e0, 0xa2020005 }, .{ 0x800904e4, 0xa2020006 }, .{ 0x800904e8, 0xa2020007 },
        .{ 0x800904ec, 0xa2020008 }, .{ 0x80090690, 0x92220004 }, .{ 0x800906d8, 0x0c01e9e2 },
        .{ 0x800906f8, 0xa222000b }, .{ 0x80090710, 0xa2230005 }, .{ 0x80090718, 0xa2240006 },
        .{ 0x80090740, 0xa2230007 }, .{ 0x80090748, 0xa2240008 },
        // Global completion or rewind; A=0 first word in lower, A=1/2 upper.
        .{ 0x800eccc8, 0x800a0ac8 },
        .{ 0x800a0ad0, 0x90c2000b }, .{ 0x800a0ad8, 0x14400009 }, .{ 0x800a0af4, 0x2442ffff },
        .{ 0x800a0b34, 0x3c078011 }, .{ 0x800a0b38, 0x8ce7dc50 }, .{ 0x800a0b48, 0x28420003 },
        .{ 0x800a0b54, 0x3c078016 }, .{ 0x800a0b58, 0x8ce7dc50 }, .{ 0x800a0b60, 0xacc7005c },
        .{ 0x800a0b68, 0x14a20002 }, .{ 0x800a0b6c, 0x24020038 }, .{ 0x800a0b70, 0x24020032 },
        // Both branches store the constructor result at +58 and re-read
        // +5C on subsequent updates. Neither constructor nor input is "done".
        .{ 0x800916ec, 0x144000eb }, .{ 0x800916fc, 0x8e22005c }, .{ 0x80091704, 0x0040f809 },
        .{ 0x80091710, 0xae220058 }, .{ 0x80091714, 0x8e250058 }, .{ 0x80091718, 0x8e22005c },
        .{ 0x80091720, 0x0040f809 }, .{ 0x80091728, 0x104000dc }, .{ 0x800917b8, 0x8e22005c },
        .{ 0x800917c0, 0x0040f809 }, .{ 0x800917c8, 0xae220058 }, .{ 0x800917d8, 0x8e250058 },
        .{ 0x800917dc, 0x8e22005c }, .{ 0x800917e4, 0x0040f809 }, .{ 0x800917ec, 0x104000ab },
    }) |check| try t.expectEqual(check[1], try ram(exe, check[0]));
}

test "normalized PARTYIN setup volume reads both real relocations and cannot manufacture a constructor layout" {
    const t = std.testing;
    const a = t.allocator;
    const dirname = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_CALL_PARTY_DIR") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(dirname);
    var dir = try std.Io.Dir.cwd().openDir(t.io, dirname, .{});
    defer dir.close(t.io);
    const FixtureRegistry = struct {
        setup_sha256: ?[64]u8 = null,
        rows: [2]calls.Resource,

        pub fn resource(self: *const @This(), id: u8) ?*const calls.Resource {
            if (id != 27 and id != 28) return null;
            return &self.rows[id - 27];
        }
    };
    var registry: FixtureRegistry = .{ .rows = undefined };
    var setup: [2]material.Image = undefined;
    const expected: material.Setup = .{
        .args_offset = 0x12ca,
        .mode_arg = 0,
        .count_arg = 1,
        .cid_arg = 2,
        .role_arg = 3,
        .arg_stride = 2,
        .mode_state = 5,
        .count_state = 9,
        .rows_state = 16,
        .role_state = 17,
        .row_stride = 3,
        .row_slots = 8,
        .ids_state = 40,
    };
    for ([_][]const u8{ "PARTYIN1.BIN", "PARTYIN2.BIN" }, 0..) |file, bank| {
        const raw = try dir.readFileAlloc(t.io, file, a, .limited(80 * 1024));
        defer a.free(raw);
        const selector: u8 = @intCast(bank + 27);
        registry.rows[bank] = .{
            .selector = selector,
            .file = if (bank == 0) "CDROM/130_SHOP/PARTYIN1.BIN" else "CDROM/130_SHOP/PARTYIN2.BIN",
            .lba = if (bank == 0) 91924 else 91957,
            .size = @intCast(raw.len),
            .sha256 = catalog.sha256Hex(raw),
            .first_word = try at(raw, 0),
            .family = try partyProgram(raw, selector),
        };
        try t.expectError(error.UnrecognizedS2PartyProgram, partyProgram(raw, if (bank == 0) 28 else 27));
        setup[bank] = try setupImage(&registry.rows[bank], raw);
        try t.expectEqualDeep(expected, setup[bank].setup);
        raw[0x548 + 2] ^= 1; // different register, same destination offset
        try t.expectError(error.UnrecognizedS2PartySetup, setupImage(&registry.rows[bank], raw));
        raw[0x548 + 2] ^= 1;
    }
    const bytes = try material.encode(setup);
    try t.expectEqual(@as(usize, 128), bytes.len);
    try t.expectEqualStrings(material.retail_stamp, &material.sha(&bytes));
    try t.expectError(error.MissingS2PartySetupClaim, material.Volume.open(&bytes, &registry));
    registry.setup_sha256 = material.sha(&bytes);
    var volume = try material.Volume.open(&bytes, &registry);
    for (registry.rows, setup) |row, image| try t.expectEqualDeep(image, try volume.read(row));
    try t.expectError(error.InvalidS2PartySetupImage, material.Volume.open(bytes[0 .. bytes.len - 1], &registry));
    var other = registry.rows[0];
    other.lba = registry.rows[1].lba;
    try t.expectError(error.UnboundS2PartySetupImage, volume.read(&other));
    registry.rows[0].first_word += 4;
    try t.expectError(error.UnboundS2PartySetupImage, material.Volume.open(&bytes, &registry));
    registry.rows[0].first_word -= 4;
    var counterfeit = bytes;
    counterfeit[bytes.len - 1] = 41;
    registry.setup_sha256 = material.sha(&counterfeit);
    try t.expectError(error.S2PartySetupMismatch, material.Volume.open(&counterfeit, &registry));
    volume.images[0].setup.cid_arg = 3;
    try t.expectError(error.S2PartySetupMismatch, volume.read(&registry.rows[0]));
}
