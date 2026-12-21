//! US v1.0 native field A60 service resource ownership. No seller transaction,
//! healer, prices from S1 rules, save writes, or active field mode.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const release = @import("s2_release.zig").north_america_1_0_profile;
const campaign = @import("s2_campaign_compiler.zig");
const resource = @import("s2_service_resource.zig");
const stock = @import("s2_shop_stock.zig");

pub const Program = resource.Program;
pub const Outcome = struct {
    receipt: resource.Receipt,
    primary: ?stock.Shelf = null,
    inn_rate: ?u16 = null,
};

const Exe = struct {
    bytes: []const u8,

    fn offset(e: Exe, ram: u32, size: usize) ?usize {
        if (e.bytes.len < 2048 or ram < release.boot_load_addr or ram & 3 != 0) return null;
        const start = 2048 + @as(usize, ram - release.boot_load_addr);
        if (start > e.bytes.len or size > e.bytes.len - start) return null;
        return start;
    }
    fn word(e: Exe, ram: u32) ?u32 {
        const start = e.offset(ram, 4) orelse return null;
        return std.mem.readInt(u32, e.bytes[start..][0..4], .little);
    }
    fn check(e: Exe, at: u32, value: u32) bool {
        return e.word(at) == value;
    }
};

const known = [_]struct { selector: u8, file: []const u8 }{
    .{ .selector = 7, .file = "CDROM/130_SHOP/DOUGUYA1.BIN" },
    .{ .selector = 8, .file = "CDROM/130_SHOP/DOUGUYA2.BIN" },
    .{ .selector = 9, .file = "CDROM/130_SHOP/KAJIYA1.BIN" },
    .{ .selector = 10, .file = "CDROM/130_SHOP/KAJIYA2.BIN" },
    .{ .selector = 11, .file = "CDROM/130_SHOP/KANTEIY1.BIN" },
    .{ .selector = 12, .file = "CDROM/130_SHOP/KANTEIY2.BIN" },
    .{ .selector = 13, .file = "CDROM/130_SHOP/MONSYOY1.BIN" },
    .{ .selector = 14, .file = "CDROM/130_SHOP/MONSYOY2.BIN" },
    .{ .selector = 15, .file = "CDROM/130_SHOP/YADOYA1.BIN" },
    .{ .selector = 16, .file = "CDROM/130_SHOP/YADOYA2.BIN" },
    .{ .selector = 31, .file = "CDROM/130_SHOP/KOUEKI1.BIN" },
    .{ .selector = 32, .file = "CDROM/130_SHOP/KOUEKI2.BIN" },
};
const module_table: u32 = 0x800eb7e0;
const area_table: u32 = 0x800eba70;

fn physicalAt(e: Exe, load_addr: u32, loader_table_ram: u32, entries: []const catalog.CatalogEntry, selector: u8, expected_file: []const u8) !catalog.CatalogEntry {
    const extent = @import("s2_field_programs.zig").extentAt(e.bytes, load_addr, loader_table_ram, selector) catch return error.InvalidS2ServiceTable;
    var match: ?catalog.CatalogEntry = null;
    for (entries) |file| {
        if (file.dir) continue;
        const named = std.mem.eql(u8, file.path, expected_file);
        const at_extent = file.lba == extent.lba and file.size == extent.size;
        if (named != at_extent) return error.WrongS2ServiceModule;
        if (!at_extent) continue;
        if (match != null) return error.AmbiguousS2ServiceModule;
        match = file;
    }
    return match orelse error.MissingS2ServiceModule;
}
fn physical(e: Exe, entries: []const catalog.CatalogEntry, selector: u8, expected_file: []const u8) !catalog.CatalogEntry {
    return physicalAt(e, release.boot_load_addr, module_table, entries, selector, expected_file);
}

pub const Source = struct {
    programs: [known.len]Program,
    registry: resource.Registry = .{},
    stocks: std.StaticBitSet(256) = .empty,
    rates: std.StaticBitSet(256) = .empty,
    executable: Exe,
    loader_table_ram: u32 = module_table,
    area_table_ram: u32 = area_table,

    pub fn openForProfile(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, profile: *const @import("s2_release.zig").Profile, exe_bytes: []const u8, entries: []const catalog.CatalogEntry) !Source {
        if (profile.id == .north_america_1_0) return open(io, allocator, image, exe_bytes, entries);
        const e: Exe = .{ .bytes = exe_bytes };
        if (exe_bytes.len != profile.boot_size or !std.mem.eql(u8, &catalog.sha256Hex(exe_bytes), profile.boot_sha256))
            return error.UnrecognizedS2ServiceExecutable;
        var result: Source = .{
            .programs = undefined,
            .executable = e,
            .loader_table_ram = profile.loader_table_ram,
            .area_table_ram = profile.area_table_ram,
        };
        for (&result.programs, known) |*program, expected| {
            const file = try physicalAt(e, profile.boot_load_addr, profile.loader_table_ram, entries, expected.selector, expected.file);
            const raw = try image.extract(io, allocator, file.lba, file.size);
            defer allocator.free(raw);
            const b = resource.verifyRegional(.{
                .selector = expected.selector,
                .file = expected.file,
                .lba = @intCast(file.lba),
                .size = @intCast(file.size),
                .entry_offset = 0,
                .sha256 = catalog.sha256Hex(raw),
            }, raw) orelse return error.UnrecognizedS2ServiceModule;
            try result.registry.add(b);
            program.* = b.source;
            if (b.family == .items or b.family == .runes) result.stocks.set(expected.selector);
            if (b.family == .inn) result.rates.set(expected.selector);
        }
        return result;
    }

    /// Borrows the already-owned original SLUS bytes for the Source lifetime.
    /// Reads exactly the twelve qualified modules once; no HQ/other banks.
    pub fn open(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, slus: []const u8, entries: []const catalog.CatalogEntry) !Source {
        const e: Exe = .{ .bytes = slus };
        if (slus.len != release.boot_size or !std.mem.eql(u8, &catalog.sha256Hex(slus), release.boot_sha256))
            return error.UnrecognizedS2ServiceExecutable;
        // Native A60 dispatcher → module region 13, buffer query with a0=0
        // then physical selector base or base+1. Do not admit a derived
        // program from its name or its standalone file order.
        if (!e.check(0x800ecbb0 + 0x60 * 4, 0x800a056c) or
            !e.check(0x800a08bc, 0x0c024a79) or !e.check(0x800a08e4, 0x26730001) or
            !e.check(0x800a0928, 0x2405000d) or !e.check(0x800a0938, 0x0c024a4a) or
            !e.check(0x800929f8, 0x90420004) or !e.check(0x80092a00, 0x10400006))
            return error.InvalidS2ServiceTable;
        var result: Source = .{ .programs = undefined, .executable = e };
        const stock_lookup = stock.hasCategoryLookup(slus);
        const count_zero = hasPartyCount(e);
        for (&result.programs, known) |*program, expected| {
            const file = try physical(e, entries, expected.selector, expected.file);
            const raw = try image.extract(io, allocator, file.lba, file.size);
            defer allocator.free(raw);
            const b = resource.verify(.{
                .selector = expected.selector,
                .file = expected.file,
                .lba = @intCast(file.lba),
                .size = @intCast(file.size),
                .entry_offset = 0,
                .sha256 = catalog.sha256Hex(raw),
            }, raw) orelse return error.UnrecognizedS2ServiceModule;
            try result.registry.add(b);
            program.* = b.source;
            if (stock_lookup and stock.hasInitializer(b, raw)) result.stocks.set(expected.selector);
            if (count_zero and b.family == .inn and hasFeeInitializer(b.entry_offset, raw)) result.rates.set(expected.selector);
        }
        return result;
    }

    /// Area number is the native zero-based selector. Tie the public flag to
    /// the exact US executable and to the caller's real ISO extent, not to
    /// a filename or nearby descriptor. World, HQ, and unregistered slots
    /// cannot provide a flag (not even a default zero).
    pub fn areaFlag(self: *const Source, slus: []const u8, region: u8, area: u8, lba: u64, size: usize) ?u8 {
        if (region >= 11 or slus.ptr != self.executable.bytes.ptr or slus.len != self.executable.bytes.len)
            return null;
        const actual: catalog.CatalogEntry = .{ .path = "", .lba = lba, .size = size };
        if (!campaign.loaderMatchesFileAt(slus, self.loader_table_ram, region, area, actual)) return null;
        const by_region = self.executable.word(self.area_table_ram + @as(u32, region) * 4) orelse return null;
        const at = std.math.add(u32, by_region, @as(u32, area) * 16) catch return null;
        const off = self.executable.offset(at, 16) orelse return null;
        return slus[off + 2];
    }

    /// `flag` must come from areaFlag on the exact ISO extent furnishing
    /// `raw`. The caller owns that read and the verified A60 operand boundary.
    /// Receipt proves a resource row, not initialization/entry or wallet state.
    pub fn resolve(self: *const Source, allocator: std.mem.Allocator, first: u8, flag: u8, raw: []const u8, args: []const u8) !?Outcome {
        const receipt = self.registry.resolve(first, flag, raw, args) orelse return null;
        return .{
            .receipt = receipt,
            .primary = if (self.stocks.isSet(receipt.physical_selector)) try stock.read(allocator, raw, receipt) else null,
            .inn_rate = if (self.rates.isSet(receipt.physical_selector)) innRate(raw, receipt) else null,
        };
    }
};

fn hasPartyCount(exe: Exe) bool {
    return exe.check(0x80074494, 0x90a20000) and exe.check(0x8007449c, 0x10400010) and
        exe.check(0x800744a0, 0x28c20006) and exe.check(0x800744d0, 0x254a0001) and
        exe.check(0x800744dc, 0x24e70001) and exe.check(0x8006b60c, 0x80074518) and
        exe.check(0x8007451c, 0x01403021) and exe.check(0x80074548, 0x00c01021);
}

fn hasFeeInitializer(entry: usize, raw: []const u8) bool {
    const words = [_][2]u32{
        .{ 0x80, 0x3c038007 },  .{ 0x84, 0x34634468 },  .{ 0xa4, 0x00002021 },
        .{ 0xdc, 0x0060f809 },  .{ 0xe4, 0xa262000b },  .{ 0x114, 0x8ea20088 },
        .{ 0x11c, 0x8c4302cc }, .{ 0x120, 0x92420000 }, .{ 0x124, 0x8c630018 },
        .{ 0x128, 0x00021080 }, .{ 0x12c, 0x00431021 }, .{ 0x130, 0x8c420000 },
        .{ 0x13c, 0x84430002 }, .{ 0x140, 0x9262000b }, .{ 0x148, 0x00620018 },
        .{ 0x16c, 0x00004812 }, .{ 0x170, 0xac6918f4 },
    };
    if (entry > raw.len or raw.len - entry < 0x174) return false;
    for (words) |pair| {
        if (std.mem.readInt(u32, raw[entry + pair[0] ..][0..4], .little) != pair[1]) return false;
    }
    return true;
}

fn innRate(raw: []const u8, receipt: resource.Receipt) ?u16 {
    const row: usize = receipt.row_offset;
    if (receipt.family != .inn or row > raw.len or raw.len - row < 4) return null;
    const amount = std.mem.readInt(i16, raw[row + 2 ..][0..2], .little);
    return std.math.cast(u16, amount);
}

/// The source's A0=0 count returns populated slots 0..5, including
/// occupied status-filtered slots; it does not charge convoy slots 6–7.
fn partyFee(rate: u16, slots: [8]u8) u32 {
    var count: u32 = 0;
    for (slots[0..6]) |cid| count += @intFromBool(cid != 0);
    return count * rate;
}

test "inn quote counts occupied first six only, never assumes a total party size" {
    try std.testing.expectEqual(@as(u32, 200), partyFee(100, .{ 1, 0, 80, 0, 0, 0, 19, 20 }));
    try std.testing.expectEqual(@as(u32, 0), partyFee(100, .{ 0, 0, 0, 0, 0, 0, 19, 20 }));
    try std.testing.expectEqual(@as(u32, 0), partyFee(0, @splat(1)));
}

test "same-name and same-location decoys cannot stand in for the actual regional module descriptor" {
    const allocator = std.testing.allocator;
    const bytes = try allocator.alloc(u8, @intCast(release.boot_size));
    defer allocator.free(bytes);
    @memset(bytes, 0);
    const e: Exe = .{ .bytes = bytes };
    const list: u32 = 0x800eb590;
    const desc: u32 = 0x800eb4a8;
    for ([_][2]u32{
        .{ module_table + 13 * 4, list }, .{ module_table + 14 * 4, list + 32 },
        .{ list + 28, desc },             .{ desc, 2000 },
        .{ desc + 4, 1234 },
    }) |kv| std.mem.writeInt(u32, bytes[e.offset(kv[0], 4).?..][0..4], kv[1], .little);
    const want = known[0].file;
    const good: catalog.CatalogEntry = .{ .path = want, .lba = 1234, .size = 2000 };
    const same_name: catalog.CatalogEntry = .{ .path = want, .lba = 1234, .size = 2001 };
    const same_extent: catalog.CatalogEntry = .{ .path = known[1].file, .lba = 1234, .size = 2000 };
    try std.testing.expectEqual(good.lba, (try physical(e, &.{good}, 7, want)).lba);
    try std.testing.expectError(error.WrongS2ServiceModule, physical(e, &.{same_name}, 7, want));
    try std.testing.expectError(error.WrongS2ServiceModule, physical(e, &.{ good, same_extent }, 7, want));
    try std.testing.expectError(error.AmbiguousS2ServiceModule, physical(e, &.{ good, good }, 7, want));
    try std.testing.expectError(error.InvalidS2ServiceTable, physical(e, &.{good}, 8, want));
}

test "native service source binds all twelve retail modules and the original merchants in both overlay banks" {
    const t = std.testing;
    const io = t.io;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const disc_path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_SERVICE_DISC") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    const slus_path = t.environ.getAlloc(a, "SUIKODEN_TEST_S2_SLUS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    const slus = try std.Io.Dir.cwd().readFileAlloc(io, slus_path, a, .limited(1024 * 1024));
    var env = std.process.Environ.Map.init(a);
    defer env.deinit();
    var image = try disc.resolve(.{ .io = io, .allocator = a, .environ = &env }, disc_path);
    defer image.close(io);
    const entries = try catalog.readCatalog(io, a, &image);
    const source = try Source.open(io, a, &image, slus, entries);
    const module_rows = [_][3]u32{
        .{ 7, 91496, 89264 },   .{ 8, 91540, 89264 },   .{ 9, 91584, 75488 },  .{ 10, 91621, 75488 },
        .{ 11, 91658, 63608 },  .{ 12, 91690, 63608 },  .{ 13, 91844, 80716 }, .{ 14, 91884, 80716 },
        .{ 15, 92100, 113656 }, .{ 16, 92156, 113656 }, .{ 31, 91722, 74816 }, .{ 32, 91759, 74816 },
    };
    for (source.programs, module_rows) |module, row| {
        try t.expectEqual(row, [3]u32{ module.selector, module.lba, module.size });
        try t.expect(module.entry_offset > 0 and module.entry_offset < module.size);
        for (module.sha256) |digit| try t.expect(std.ascii.isHex(digit));
    }
    // An actual DOUGUYA2 byte mutation at its verified resource-load
    // instruction must be rejected even though the catalog extent stays real.
    const merchant = source.programs[1];
    const merchant_raw = try image.extract(io, a, merchant.lba, merchant.size);
    try t.expectEqual(merchant.sha256, catalog.sha256Hex(merchant_raw));
    merchant_raw[merchant.entry_offset + 0x184] ^= 1;
    try t.expect(resource.verify(merchant, merchant_raw) == null);
    const changed_exe = try a.dupe(u8, slus);
    const opcode_entry = source.executable.offset(0x800ecbb0 + 0x60 * 4, 4) orelse return error.MissingOriginalServiceOpcode;
    changed_exe[opcode_entry] ^= 1;
    try t.expectError(error.UnrecognizedS2ServiceExecutable, Source.open(io, a, &image, changed_exe, entries));

    const Case = struct {
        path: []const u8,
        region: u8,
        area: u8,
        flag: u8,
        scene: u8,
        event: u8,
        pc: u8,
        physical_selector: u8,
        row: u32,
        rate: ?u16 = null,
        primary: ?[]const stock.Line = null,
        secondary_count: u8 = 0,
    };
    for ([_]Case{
        .{ .path = "CDROM/020_ARB/VB14.BIN", .region = 1, .area = 13, .flag = 1, .scene = 0, .event = 29, .pc = 11, .physical_selector = 7, .row = 0x3fd8, .primary = &.{
            .{ .category = 0, .index = 1 }, .{ .category = 0, .index = 3 }, .{ .category = 0, .index = 34 }, .{ .category = 1, .index = 67 },
        }, .secondary_count = 2 },
        .{ .path = "CDROM/010_ARA/VA03.BIN", .region = 0, .area = 2, .flag = 0, .scene = 1, .event = 63, .pc = 0, .physical_selector = 8, .row = 0x90f4, .primary = &.{
            .{ .category = 0, .index = 1 }, .{ .category = 0, .index = 3 }, .{ .category = 0, .index = 34 }, .{ .category = 1, .index = 50 }, .{ .category = 1, .index = 67 },
        }, .secondary_count = 2 },
        .{ .path = "CDROM/020_ARB/VB14.BIN", .region = 1, .area = 13, .flag = 1, .scene = 2, .event = 0, .pc = 0, .physical_selector = 15, .row = 0x418c, .rate = 0 },
        .{ .path = "CDROM/010_ARA/VA03.BIN", .region = 0, .area = 2, .flag = 0, .scene = 1, .event = 58, .pc = 0, .physical_selector = 16, .row = 0x8ff0, .rate = 100 },
    }) |case| {
        const file = try catalog.findEntry(entries, case.path);
        const raw = try image.extract(io, a, file.lba, file.size);
        const flag = source.areaFlag(slus, case.region, case.area, file.lba, raw.len) orelse return error.MissingOriginalAreaBank;
        try t.expectEqual(case.flag, flag);
        try t.expect(source.areaFlag(slus, case.region, case.area, file.lba + 1, raw.len) == null);
        try t.expect(source.areaFlag(slus, case.region, case.area, file.lba, raw.len - 1) == null);
        try t.expect(source.areaFlag(slus, 12, case.area, file.lba, raw.len) == null);
        try t.expect(source.areaFlag(changed_exe, case.region, case.area, file.lba, raw.len) == null);

        // Independently follow native header, logical scene, event, and
        // script pointers. No serializer or ledger yields these operands.
        const base: u32 = if (flag == 0) 0x8010dc50 else 0x8015dc50;
        const header = resource.pointer(raw, base, 0, 28) orelse return error.MissingOriginalFieldHeader;
        const scene_pair = resource.pointer(raw, base, header, 4) orelse return error.MissingOriginalScenePair;
        const scenes = resource.pointer(raw, base, scene_pair, (@as(usize, case.scene) + 1) * 24) orelse return error.MissingOriginalScenes;
        const table = resource.pointer(raw, base, scenes + @as(usize, case.scene) * 24 + 20, (@as(usize, case.event) + 1) * 12) orelse return error.MissingOriginalEventTable;
        const script = resource.pointer(raw, base, table + @as(usize, case.event) * 12 + 8, @as(usize, case.pc) + 8) orelse return error.MissingOriginalScript;
        const cmd = raw[script + case.pc ..];
        try t.expectEqual(@as(u8, 0x60), cmd[0]);
        const count = cmd[7];
        try t.expect(cmd.len >= 8 + @as(usize, count));
        const args = cmd[8..][0..count];
        const result = (try source.resolve(a, cmd[1], flag, raw, args)) orelse return error.MissingOriginalMerchantRow;
        try t.expectEqual(case.physical_selector, result.receipt.physical_selector);
        try t.expectEqual(case.row, result.receipt.row_offset);
        try t.expectEqual(case.rate, result.inn_rate);
        if (case.primary) |lines| {
            const shelf = result.primary orelse return error.MissingOriginalPrimaryStock;
            try t.expectEqualSlices(stock.Line, lines, shelf.primary);
            try t.expectEqual(case.secondary_count, shelf.secondary_count_byte);
        } else try t.expect(result.primary == null);
        try t.expect(try source.resolve(a, cmd[1], flag ^ 1, raw, args) == null);
        try t.expect(try source.resolve(a, cmd[1], flag, raw, args[0 .. args.len - 1]) == null);

        // A fake row pointing back to the real area header cannot exploit
        // the table or silently become zero-price stock.
        const bad = try a.dupe(u8, raw);
        const slot = @as(usize, result.receipt.resource_table_offset) + 4 * @as(usize, result.receipt.resource_index);
        std.mem.writeInt(u32, bad[slot..][0..4], base + @as(u32, @intCast(header)), .little);
        try t.expect(try source.resolve(a, cmd[1], flag, bad, args) == null);
    }
}
