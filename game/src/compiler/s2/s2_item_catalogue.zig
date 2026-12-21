//! Independent release-bound physical catalogue, not stock or a trading UI.
//! Native 80070600 reads seven different fixed-stride banks through both
//! DOUGUYA programs. Each separate 280_GAME table must equal the packed
//! bytes actually used by the shop. A larger padded slot is not another item.
const std = @import("std");
const wire = @import("s2_item_catalogue");
const catalog = @import("compiler_shared").catalog;
const area = @import("s2_area.zig");
const text = @import("s2_text.zig");
const release = @import("s2_release.zig").north_america_1_0_profile;
const tables = @import("s2_item_catalog_layout.zig").tables;
const shop_paths = [_][]const u8{ "CDROM/130_SHOP/DOUGUYA1.BIN", "CDROM/130_SHOP/DOUGUYA2.BIN" };
const bases = [_]u32{ area.buffer1_base, area.buffer2_base };

fn word(b: []const u8, at: usize) ?u32 {
    if (at > b.len or b.len - at < 4) return null;
    return std.mem.readInt(u32, b[at..][0..4], .little);
}
fn eq(b: []const u8, at: usize, want: u32) bool {
    return (word(b, at) orelse return false) == want;
}
fn seq(b: []const u8, at: usize, wants: []const u32) bool {
    for (wants, 0..) |w, n| if (!eq(b, at + n * 4, w)) return false;
    return true;
}
const At = struct { usize, u32 };
fn atWords(b: []const u8, list: []const At) bool {
    for (list) |w| if (!eq(b, w[0], w[1])) return false;
    return true;
}
fn va(body: []const u8, load: u32, pc: u32) ?usize {
    if (pc < load or pc - load > body.len or body.len - (pc - load) < 4) return null;
    return pc - load;
}

/// Trace the non-null embedded catalog arm of SLUS 80070600. The switch
/// targets, stride arithmetic, record offset, unsigned load and ×10 tail
/// are independently constrained for every category, not just medicine.
pub fn hasPricing(exe: []const u8) bool {
    if (exe.len < 2048) return false;
    const body = exe[2048..];
    const load = word(exe, 0x18) orelse return false;
    const start = va(body, load, 0x80070600) orelse return false;
    const jump_table = va(body, load, 0x8006b1dc) orelse return false;
    if (!atWords(body[start..], &.{
        .{ 8, 0x00808821 },    .{ 16, 0x00a09821 },   .{ 24, 0x00c09021 },
        .{ 0x40, 0x2e620007 }, .{ 0x48, 0x3c028007 }, .{ 0x4c, 0x2442b1dc },
        .{ 0x50, 0x00131880 }, .{ 0x54, 0x00621821 }, .{ 0x58, 0x8c620000 },
        .{ 0x60, 0x00400008 },
    }) or !seq(body, start + 0x270, &.{ 0x00031080, 0x00431021, 0x00028040, 0x02001021 })) return false;
    for (tables, 0..) |tbl, k| {
        const target = word(body, jump_table + 4 * k) orelse return false;
        const p = va(body, load, target) orelse return false;
        // bne s1,zero,packed; its delay computes the leading shift of idx.
        const shift: u32 = switch (tbl.stride) {
            64 => 6,
            76 => 2,
            62 => 5,
            56 => 3,
            else => return false,
        };
        if (!seq(body, p, &.{ 0x1620000c, 0x00121000 | (shift << 6) })) return false;
        var q = p + 0x34;
        const scale: []const u32 = switch (tbl.stride) {
            64 => &.{},
            76 => &.{ 0x00521021, 0x00021080, 0x00521023, 0x00021080 },
            62 => &.{ 0x00521023, 0x00021040 },
            56 => &.{ 0x00521023, 0x000210c0 },
            else => return false,
        };
        if (!seq(body, q, scale)) return false;
        q += scale.len * 4;
        if (!seq(body, q, &.{ 0x02221021, 0x94430000 | @as(u32, @intCast(tbl.offset + tbl.stride - 2)) })) return false;
        if (k + 1 == tables.len) {
            if (q + 8 != start + 0x26c or !eq(body, q + 8, 0)) return false;
        } else if (!seq(body, q + 8, &.{ 0x0801c21d, 0x00031080 })) return false;
    }
    return true;
}

fn packedPointer(b: []const u8, base: u32, hi_at: usize, lo_at: usize, high: u32, low: u32) ?usize {
    const hi = word(b, hi_at) orelse return null;
    const lo = word(b, lo_at) orelse return null;
    if (hi >> 16 != high or lo >> 16 != low) return null;
    const signed: i16 = @bitCast(@as(u16, @truncate(lo)));
    const address = (hi << 16) +% @as(u32, @bitCast(@as(i32, signed)));
    return va(b, base, address);
}

fn packedBase(raw: []const u8, base: u32) !usize {
    // The registered primary selection calls 80070600(embedded, category,
    // index); its input is item key bytes, never an S1 global ID. Cross-check
    // the catalogue address against the native sell and bag dispatch paths.
    if (!atWords(raw, &.{
        .{ 0, base + 0x82dc },   .{ 0xad50, base + 0x2894 },
        .{ 0x28a0, 0x3c028007 }, .{ 0x28a4, 0x34420600 },
        .{ 0x28bc, 0x92030011 }, .{ 0x28c0, 0x8e0401d8 },
        .{ 0x28c4, 0x00031880 }, .{ 0x28c8, 0x00641821 },
        .{ 0x28d0, 0x90650000 }, .{ 0x28d4, 0x90660001 },
        .{ 0x28d8, 0x0040f809 },
    })) return error.UnboundS2ItemPrice;
    const bound = packedPointer(raw, base, 0x28cc, 0x28dc, 0x3c04, 0x2484) orelse return error.UnboundS2ItemPrice;
    if ((packedPointer(raw, base, 0x1400, 0x1404, 0x3c02, 0x2454) orelse return error.UnboundS2ItemPrice) != bound or
        (packedPointer(raw, base, 0x8bc8, 0x8bcc, 0x3c04, 0x2484) orelse return error.UnboundS2ItemPrice) != bound) return error.UnboundS2ItemPrice;
    return bound;
}
fn shopEntry(exe: []const u8, entries: []const catalog.CatalogEntry, bank: usize) !catalog.CatalogEntry {
    // Original ISO group 13, selectors 7/8. Name alone cannot authorize a
    // program from the other overlay bank or the similarly named HQ store.
    const body = exe[catalog.psx_header_size..];
    const base = release.boot_load_addr;
    const group = try catalog.vword(body, base, 0x800eb7e0 + 4 * 13);
    const end = try catalog.vword(body, base, 0x800eb7e0 + 4 * 14);
    if (end <= group or end - group != 80 * 4) return error.UnboundS2ItemProgram;
    const desc = try catalog.vword(body, base, group + @as(u32, @intCast(7 + bank)) * 4);
    const file = try catalog.findEntry(entries, shop_paths[bank]);
    if (file.size != try catalog.vword(body, base, desc) or file.lba != try catalog.vword(body, base, desc + 4)) return error.UnboundS2ItemProgram;
    return file;
}
fn evidenceFile(a: std.mem.Allocator, e: catalog.CatalogEntry, raw: []const u8) !wire.File {
    if (e.size != raw.len) return error.InvalidS2ItemSource;
    return .{ .path = e.path, .lba = std.math.cast(u32, e.lba) orelse return error.InvalidS2ItemSource, .bytes = std.math.cast(u32, e.size) orelse return error.InvalidS2ItemSource, .sha256 = try a.dupe(u8, &catalog.sha256Hex(raw)) };
}
fn row(a: std.mem.Allocator, index: u8, data: []const u8) !wire.Row {
    if (data.len < 23) return error.InvalidS2ItemSource;
    const value: u32 = std.mem.readInt(u16, data[data.len - 2 ..][0..2], .little);
    var result = wire.Row{ .index = index, .label = .zero_sentinel, .base_potch = value * 10 };
    if (index == 0) return result;
    if (data[0] == 0) {
        result.label = .empty;
    } else if (try text.decodeFixedName(a, data[0..21])) |label| {
        result.label = .named;
        result.name = label;
    } else result.label = .unresolved;
    return result;
}
pub fn compile(io: std.Io, a: std.mem.Allocator, scratch: std.mem.Allocator, reader: anytype, exe: []const u8, entries: []const catalog.CatalogEntry) !wire.Packet {
    if (exe.len != release.boot_size or !std.mem.eql(u8, &catalog.sha256Hex(exe), release.boot_sha256)) return error.UnrecognizedS2ItemSource;
    if (!hasPricing(exe)) return error.UnboundS2ItemPrice;
    var packet = wire.Packet{ .schema = wire.schema, .executable_sha256 = release.boot_sha256, .content_sha256 = wire.retail_stamp, .shops = undefined, .banks = undefined };
    var embedded: [2][]const u8 = undefined;
    var owners: [2][]u8 = undefined;
    var opened: usize = 0;
    defer for (owners[0..opened]) |owner| scratch.free(owner);
    for (&packet.shops, 0..) |*shop, i| {
        const entry = try shopEntry(exe, entries, i);
        if (entry.size > 256 * 1024) return error.InvalidS2ItemSource;
        const bytes = try reader.extract(io, scratch, entry.lba, entry.size);
        owners[i] = bytes;
        opened += 1;
        shop.* = try evidenceFile(a, entry, bytes);
        embedded[i] = bytes[try packedBase(bytes, bases[i])..];
    }
    for (&packet.banks, tables, 0..) |*bank, t, k| {
        const e = try catalog.findEntry(entries, t.path);
        if (e.size == 0 or e.size % t.stride != 0 or e.size / t.stride > 256) return error.InvalidS2ItemSource;
        const data = try reader.extract(io, scratch, e.lba, e.size);
        defer scratch.free(data);
        const source = try evidenceFile(a, e, data);
        for (embedded) |copy| {
            if (t.offset > copy.len or data.len > copy.len - t.offset or !std.mem.eql(u8, copy[t.offset..][0..data.len], data)) return error.S2ItemBankDisagrees;
        }
        const rows = try a.alloc(wire.Row, data.len / t.stride);
        for (rows, 0..) |*r, j| r.* = try row(a, @intCast(j), data[j * t.stride ..][0..t.stride]);
        bank.* = .{ .source = source, .category = @intCast(k), .stride = @intCast(t.stride), .packed_offset = @intCast(t.offset), .rows = rows };
    }
    try packet.validate(wire.retail_stamp);
    return packet;
}
fn regionalRow(a: std.mem.Allocator, index: u8, data: []const u8, enc: text.Encoding) !wire.Row {
    if (data.len < 23) return error.InvalidS2ItemSource;
    const value: u32 = std.mem.readInt(u16, data[data.len - 2 ..][0..2], .little);
    var result = wire.Row{ .index = index, .label = .zero_sentinel, .base_potch = value * 10 };
    if (index == 0) return result;
    if (data[0] == 0) {
        result.label = .empty;
        return result;
    }
    const nul = std.mem.indexOfScalar(u8, data[0..21], 0) orelse 21;
    const decoded = text.decodeAlloc(a, data[0..nul], .{ .encoding = enc }) catch null;
    if (decoded) |s| {
        const trimmed = std.mem.trim(u8, s, " \t\r\n");
        if (trimmed.len > 0 and trimmed.len <= 168 and std.unicode.utf8ValidateSlice(trimmed)) {
            result.label = .named;
            result.name = trimmed;
            return result;
        }
    }
    result.label = .unresolved;
    return result;
}
pub fn writeRegionalCampaign(io: std.Io, gpa: std.mem.Allocator, out_arena: std.mem.Allocator, reader: anytype, exe: []const u8, entries: []const catalog.CatalogEntry, services: std.Io.Dir, enc: text.Encoding) !?[]const u8 {
    var tmp = std.heap.ArenaAllocator.init(gpa);
    defer tmp.deinit();
    const a = tmp.allocator();
    const boot_sha = try a.dupe(u8, &catalog.sha256Hex(exe));
    var packet = wire.Packet{ .schema = wire.schema, .executable_sha256 = boot_sha, .content_sha256 = "", .shops = undefined, .banks = undefined };
    for (&packet.shops, 0..) |*shop, i| {
        const entry = catalog.findEntry(entries, shop_paths[i]) catch return null;
        if (entry.size == 0 or entry.size > 256 * 1024) return null;
        const bytes = try reader.extract(io, gpa, entry.lba, entry.size);
        defer gpa.free(bytes);
        shop.* = try evidenceFile(a, entry, bytes);
    }
    for (&packet.banks, tables, 0..) |*bank, t, k| {
        const e = catalog.findEntry(entries, t.path) catch return null;
        if (e.size == 0 or e.size % t.stride != 0 or e.size / t.stride > 256) return null;
        const data = try reader.extract(io, gpa, e.lba, e.size);
        defer gpa.free(data);
        const source = try evidenceFile(a, e, data);
        const rows = try a.alloc(wire.Row, data.len / t.stride);
        for (rows, 0..) |*r, j| r.* = try regionalRow(a, @intCast(j), data[j * t.stride ..][0..t.stride], enc);
        bank.* = .{ .source = source, .category = @intCast(k), .stride = @intCast(t.stride), .packed_offset = @intCast(t.offset), .rows = rows };
    }
    const stamp = try packet.computeDigest();
    packet.content_sha256 = &stamp;
    const buf = try packet.encodeRegional(gpa);
    defer gpa.free(buf);
    try services.writeFile(io, .{ .sub_path = "s2_item_catalogue.zon", .data = buf });
    return try out_arena.dupe(u8, &stamp);
}
pub fn writeCampaign(io: std.Io, gpa: std.mem.Allocator, reader: anytype, exe: []const u8, entries: []const catalog.CatalogEntry, services: std.Io.Dir, retail: bool) !?[]const u8 {
    if (!retail) return null;
    var tmp = std.heap.ArenaAllocator.init(gpa);
    defer tmp.deinit();
    const packet = try compile(io, tmp.allocator(), gpa, reader, exe, entries);
    const buf = try packet.encode(gpa);
    defer gpa.free(buf);
    try services.writeFile(io, .{ .sub_path = "s2_item_catalogue.zon", .data = buf });
    return wire.retail_stamp;
}

test "source names are bounded, names are not identities, price does not admit a row" {
    const t = std.testing;
    var a = std.heap.ArenaAllocator.init(t.allocator);
    defer a.deinit();
    var data: [64]u8 = @splat(0);
    std.mem.writeInt(u16, data[62..64], 15, .little);
    try t.expectEqual(wire.Label.zero_sentinel, (try row(a.allocator(), 0, &data)).label);
    const blank = try row(a.allocator(), 1, &data);
    try t.expect(blank.label == .empty and blank.name == null and blank.base_potch == 150);
    data[0] = 0x64;
    try t.expectEqual(wire.Label.unresolved, (try row(a.allocator(), 1, &data)).label);
    data[0] = 0x3b;
    try t.expectEqualStrings("A", (try row(a.allocator(), 1, &data)).name.?);
    @memset(data[0..21], 0x11);
    try t.expectError(error.UnterminatedS2Name, row(a.allocator(), 1, &data));
}

test "original price dispatch and both shop programs agree with all seven physical files" {
    const t = std.testing;
    var tmp = std.heap.ArenaAllocator.init(t.allocator);
    defer tmp.deinit();
    const a = tmp.allocator();
    const names = [_][]const u8{ "SUIKODEN_TEST_S2_ITEM_BANKS", "SUIKODEN_TEST_S2_ITEM_SHOPS", "SUIKODEN_TEST_S2_SLUS" };
    var paths: [3][]const u8 = undefined;
    for (names, 0..) |key, i| paths[i] = t.environ.getAlloc(a, key) catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    const exe = try std.Io.Dir.cwd().readFileAlloc(t.io, paths[2], a, .limited(release.boot_size + 1));
    const lbas = [_]u32{ 91496, 91540, 122126, 122113, 122129, 122138, 122152, 122133, 122118 };
    const sizes = [_]u32{ 89264, 89264, 5888, 7980, 6634, 728, 2856, 4424, 15424 };
    var es: [9]catalog.CatalogEntry = undefined;
    for (&es, 0..) |*entry, i| entry.* = .{ .path = if (i < 2) shop_paths[i] else tables[i - 2].path, .lba = lbas[i], .size = sizes[i] };
    const Reader = struct {
        dirs: [2]std.Io.Dir,
        entries: []const catalog.CatalogEntry,
        seen: [9]bool = @splat(false),
        corrupt: ?usize = null,
        fn extract(r: *@This(), io: std.Io, alloc: std.mem.Allocator, lba: u64, size: u64) ![]u8 {
            for (r.entries, 0..) |e, i| if (e.lba == lba and e.size == size) {
                if (r.seen[i]) return error.DuplicateS2ItemRead;
                r.seen[i] = true;
                const blob = try r.dirs[@intFromBool(i < 2)].readFileAlloc(io, std.fs.path.basename(e.path), alloc, .limited(size + 1));
                if (r.corrupt == i) blob[blob.len - 1] ^= 1;
                return blob;
            };
            return error.UnknownS2ItemRead;
        }
    };
    var reader = Reader{ .dirs = .{ try std.Io.Dir.cwd().openDir(t.io, paths[0], .{}), try std.Io.Dir.cwd().openDir(t.io, paths[1], .{}) }, .entries = &es };
    defer for (&reader.dirs) |*d| d.close(t.io);
    var out = t.tmpDir(.{});
    defer out.cleanup();
    try t.expect((try writeCampaign(t.io, t.allocator, &reader, &.{}, &.{}, out.dir, false)) == null);
    try t.expectEqual(@as(usize, 0), std.mem.count(bool, &reader.seen, &.{true}));
    const p = try compile(t.io, a, t.allocator, &reader, exe, &es);
    try t.expectEqual(@as(usize, 9), std.mem.count(bool, &reader.seen, &.{true}));
    try t.expectEqualStrings("Medicine", p.named(0, 1).?.name.?);
    try t.expect(p.named(3, 0) == null and p.physical(3, 0).?.base_potch == 100);
    // Disagreement in a price byte still fails if the file extent/name match.
    reader.seen = @splat(false);
    reader.corrupt = 2;
    try t.expectError(error.S2ItemBankDisagrees, compile(t.io, a, t.allocator, &reader, exe, &es));
    // Price selector is independently proved, not a constant multiplication.
    const at = catalog.psx_header_size + (0x80070870 - release.boot_load_addr);
    exe[at] ^= 1;
    try t.expect(!hasPricing(exe));
}
