//! Suikoden II US physical item identities, as read by the ordinary shop
//! pricing program. These are source-table rows, not a shelf, bag, purchase,
//! resale price or translation into Suikoden I inventory IDs.
const std = @import("std");
const zon = @import("zon_load");
const Sha = std.crypto.hash.sha2.Sha256;
pub const schema = "suikoden2-item-catalogue/1";
pub const max_bytes = 256 * 1024;
// Independently derived from SLUS, both DOUGUYA programs and seven 280_GAME
// files. Includes every physical row, not just unique, priced or named rows.
pub const retail_stamp = "73c703b570703039a471458a71ffdbecb1ff7cef24fe506210aa105a20b454a5";
pub const File = struct { path: []const u8, lba: u32, bytes: u32, sha256: []const u8 };
pub const Label = enum(u8) { zero_sentinel, empty, unresolved, named };
pub const Row = struct {
    index: u8,
    label: Label,
    name: ?[]const u8 = null,
    base_potch: u32,
};
pub const Bank = struct { category: u8, source: File, stride: u8, packed_offset: u32, rows: []const Row };
pub const Packet = struct {
    schema: []const u8,
    executable_sha256: []const u8,
    shops: [2]File,
    banks: [7]Bank,
    content_sha256: []const u8,

    pub fn physical(self: *const Packet, category: u8, index: u8) ?*const Row {
        if (category >= self.banks.len) return null;
        const bank = &self.banks[category];
        if (bank.category != category or index >= bank.rows.len or bank.rows[index].index != index) return null;
        return &bank.rows[index];
    }
    pub fn named(self: *const Packet, category: u8, index: u8) ?*const Row {
        const row = self.physical(category, index) orelse return null;
        return if (row.label == .named) row else null;
    }
    pub fn computeDigest(self: *const Packet) ![64]u8 {
        if (!std.mem.eql(u8, self.schema, schema)) return error.WrongS2ItemCatalogueSchema;
        var h = Sha.init(.{});
        h.update(schema ++ "\x00");
        h.update(&try hashBytes(self.executable_sha256));
        for (self.shops) |shop| try hashFile(&h, shop);
        for (self.banks, 0..) |bank, k| {
            if (bank.category != k or bank.stride == 0 or bank.rows.len == 0 or bank.rows.len > 256 or bank.source.bytes != bank.rows.len * bank.stride) return error.InvalidS2ItemBank;
            h.update(&.{ bank.category, bank.stride });
            integer(&h, u32, bank.packed_offset);
            try hashFile(&h, bank.source);
            integer(&h, u16, @intCast(bank.rows.len));
            for (bank.rows, 0..) |row, j| {
                if (row.index != j or ((j == 0) != (row.label == .zero_sentinel)) or
                    ((row.label == .named) != (row.name != null)) or row.base_potch > 655350 or row.base_potch % 10 != 0) return error.InvalidS2ItemRow;
                const s = row.name orelse "";
                if (s.len > 168 or (row.label == .named and s.len == 0)) return error.InvalidS2ItemRow;
                h.update(&.{ row.index, @backingInt(row.label) });
                integer(&h, u32, row.base_potch);
                integer(&h, u16, @intCast(s.len));
                h.update(s);
            }
        }
        return std.fmt.bytesToHex(h.finalResult(), .lower);
    }
    pub fn validateRegional(self: *const Packet, expected: []const u8) !void {
        _ = try hashBytes(expected);
        const actual = try self.computeDigest();
        if (!std.mem.eql(u8, &actual, expected) or !std.mem.eql(u8, self.content_sha256, expected)) return error.S2ItemCatalogueMismatch;
    }
    pub fn validate(self: *const Packet, expected: []const u8) !void {
        if (!std.mem.eql(u8, self.schema, schema)) return error.WrongS2ItemCatalogueSchema;
        if (!std.mem.eql(u8, expected, retail_stamp)) return error.UnrecognizedS2ItemCatalogueClaim;
        const actual = try self.computeDigest();
        if (!std.mem.eql(u8, &actual, expected) or !std.mem.eql(u8, self.content_sha256, expected)) return error.S2ItemCatalogueMismatch;
    }
    pub fn encode(self: *const Packet, a: std.mem.Allocator) ![]u8 {
        try self.validate(retail_stamp);
        return zon.stringifyAllocOptions(a, self.*, .{ .emit_default_optional_fields = false, .whitespace = true });
    }
    pub fn encodeRegional(self: *const Packet, a: std.mem.Allocator) ![]u8 {
        try self.validateRegional(self.content_sha256);
        return zon.stringifyAllocOptions(a, self.*, .{ .emit_default_optional_fields = false, .whitespace = true });
    }
};
fn integer(h: *Sha, comptime T: type, n: T) void {
    var b: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &b, n, .little);
    h.update(&b);
}
fn hashBytes(s: []const u8) ![32]u8 {
    if (s.len != 64) return error.InvalidS2ItemHash;
    var b: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&b, s) catch return error.InvalidS2ItemHash;
    if (!std.mem.eql(u8, &std.fmt.bytesToHex(b, .lower), s)) return error.InvalidS2ItemHash;
    return b;
}
fn hashFile(h: *Sha, f: File) !void {
    if (f.path.len == 0 or f.path.len > 128 or std.mem.indexOfScalar(u8, f.path, 0) != null or f.bytes == 0) return error.InvalidS2ItemBank;
    h.update(f.path);
    h.update(&.{0});
    integer(h, u32, f.lba);
    integer(h, u32, f.bytes);
    h.update(&try hashBytes(f.sha256));
}
// The caller must establish a genuine retail BOOT/seed + Journey + package
// claim, then provide the separately read executable SHA. No file sniffing.
pub fn load(a: std.mem.Allocator, bytes: []const u8, boot: []const u8, expected: []const u8) !zon.Parsed(Packet) {
    if (bytes.len > max_bytes) return error.S2ItemCatalogueTooLarge;
    const result = try zon.parseWire(Packet, a, bytes, .{});
    errdefer result.deinit();
    try result.value.validate(expected);
    if (!std.mem.eql(u8, result.value.executable_sha256, boot)) return error.S2ItemDiscSourceMismatch;
    return result;
}
pub fn loadRegional(a: std.mem.Allocator, bytes: []const u8, boot: []const u8, expected: []const u8) !zon.Parsed(Packet) {
    if (bytes.len > max_bytes) return error.S2ItemCatalogueTooLarge;
    const result = try zon.parseWire(Packet, a, bytes, .{});
    errdefer result.deinit();
    try result.value.validateRegional(expected);
    if (!std.mem.eql(u8, result.value.executable_sha256, boot)) return error.S2ItemDiscSourceMismatch;
    return result;
}
pub fn loadModified(a: std.mem.Allocator, bytes: []const u8) !zon.Parsed(Packet) {
    if (bytes.len > max_bytes) return error.S2ItemCatalogueTooLarge;
    const result = try zon.parseWire(Packet, a, bytes, .{});
    errdefer result.deinit();
    _ = try result.value.computeDigest();
    return result;
}
