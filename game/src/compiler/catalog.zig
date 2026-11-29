//! Shared ISO catalog, PS-X EXE loader, 04_PLAY resource loader, and binary/text readers.
const std = @import("std");
const items = @import("items.zig");
const text = @import("text.zig");

pub const slus_path = "SLUS_002.92";
pub const slus_base: u32 = 0x80010000;
pub const psx_header_size: usize = 2048;

pub const CatalogEntry = struct {
    path: []const u8,
    lba: u64,
    size: u64,
    dir: bool = false,
};

pub const PlayResource = struct {
    character_id: u8,
    name: []const u8,
    sprite_file: []const u8,
    path: []const u8,
    lba: u64,
    size: u64,
    sha256: [64]u8,
    header: [32]u8,
};

pub const ExeImage = struct {
    file: []const u8,
    body: []const u8,
    lba: u64,
    size: u64,
    file_sha256: [64]u8,
    body_sha256: [64]u8,
};

pub const Error = error{
    CatalogEntryMissing,
    CatalogEntryInvalid,
    InvalidPsxExe,
    SourceShort,
    PointerOutsideSource,
    InvalidPlayResource,
    OutOfMemory,
};

pub fn parseCatalog(allocator: std.mem.Allocator, catalog_bytes: []const u8) ![]const CatalogEntry {
    return std.json.parseFromSliceLeaky([]const CatalogEntry, allocator, catalog_bytes, .{ .ignore_unknown_fields = true });
}

pub fn findEntry(entries: []const CatalogEntry, path: []const u8) !CatalogEntry {
    var found: ?CatalogEntry = null;
    for (entries) |entry| {
        if (!std.mem.eql(u8, entry.path, path)) continue;
        if (entry.dir or entry.size == 0 or found != null) return error.CatalogEntryInvalid;
        found = entry;
    }
    return found orelse error.CatalogEntryMissing;
}

pub fn sha256Hex(data: []const u8) [64]u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

pub fn loadSlus(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const CatalogEntry) !ExeImage {
    const entry = try findEntry(entries, slus_path);
    const file = try image.extract(io, allocator, entry.lba, entry.size);
    if (file.len <= psx_header_size) return error.SourceShort;
    if (!std.mem.eql(u8, file[0..8], "PS-X EXE")) return error.InvalidPsxExe;
    const body = file[psx_header_size..];
    return .{
        .file = file,
        .body = body,
        .lba = entry.lba,
        .size = entry.size,
        .file_sha256 = sha256Hex(file),
        .body_sha256 = sha256Hex(body),
    };
}

pub fn loadMain(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const CatalogEntry) !ExeImage {
    const entry = try findEntry(entries, "MAIN.EXE");
    const file = try items.mainFile(io, allocator, image);
    const body = try items.mainBody(io, allocator, image);
    return .{
        .file = file,
        .body = body,
        .lba = entry.lba,
        .size = entry.size,
        .file_sha256 = sha256Hex(file),
        .body_sha256 = sha256Hex(body),
    };
}

/// Load all `DATA/04_PLAY/*.BIN` files in sorted path order, matching `face_portraits.sprite_names()`.
pub fn loadPlayResources(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const CatalogEntry) ![]PlayResource {
    var selected: std.ArrayList(CatalogEntry) = .empty;
    for (entries) |entry| {
        if (!entry.dir and std.mem.startsWith(u8, entry.path, "DATA/04_PLAY/")) {
            try selected.append(allocator, entry);
        }
    }
    const sorted = try selected.toOwnedSlice(allocator);
    const Less = struct {
        fn less(_: void, a: CatalogEntry, b: CatalogEntry) bool {
            return std.mem.lessThan(u8, a.path, b.path);
        }
    };
    std.mem.sort(CatalogEntry, sorted, {}, Less.less);

    var out: std.ArrayList(PlayResource) = .empty;
    for (sorted) |entry| {
        if (entry.size < 0x40) return error.InvalidPlayResource;
        const data = try image.extract(io, allocator, entry.lba, entry.size);
        const cid = data[0];
        var j: usize = 1;
        while (j < 40 and text.isTextByte(data[j])) j += 1;
        const name = try text.decodeText(allocator, data[0..j], 1);
        if (name.len == 0) continue;
        const slash = std.mem.lastIndexOfScalar(u8, entry.path, '/').?;
        var header: [32]u8 = undefined;
        @memcpy(&header, data[0..32]);
        try out.append(allocator, .{
            .character_id = cid,
            .name = name,
            .sprite_file = entry.path[slash + 1 ..],
            .path = entry.path,
            .lba = entry.lba,
            .size = entry.size,
            .sha256 = sha256Hex(data),
            .header = header,
        });
    }
    return out.toOwnedSlice(allocator);
}

pub fn readU16(data: []const u8, offset: usize) !u16 {
    if (offset > data.len or 2 > data.len - offset) return error.SourceShort;
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

pub fn readI16(data: []const u8, offset: usize) !i16 {
    if (offset > data.len or 2 > data.len - offset) return error.SourceShort;
    return std.mem.readInt(i16, data[offset..][0..2], .little);
}

pub fn readU32(data: []const u8, offset: usize) !u32 {
    if (offset > data.len or 4 > data.len - offset) return error.SourceShort;
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}

pub fn toOffset(base: u32, address: u32, size: usize) !usize {
    if (address < base) return error.PointerOutsideSource;
    const offset: usize = @intCast(address - base);
    if (offset >= size) return error.PointerOutsideSource;
    return offset;
}

pub fn vword(body: []const u8, base: u32, va: u32) !u32 {
    return readU32(body, try toOffset(base, va, body.len));
}

pub fn vhalf(body: []const u8, base: u32, va: u32) !u16 {
    return readU16(body, try toOffset(base, va, body.len));
}

pub fn vbyte(body: []const u8, base: u32, va: u32) !u8 {
    return body[try toOffset(base, va, body.len)];
}

/// `item_tables.name_at`: NUL-terminated game-text name within `limit` bytes, or null.
pub fn nameAt(allocator: std.mem.Allocator, body: []const u8, base: u32, va: u32, limit: usize) !?[]const u8 {
    if (va < base) return null;
    const start: usize = @intCast(va - base);
    if (start >= body.len or !text.isTextByte(body[start])) return null;
    var end = start;
    while (end < start + limit and end < body.len and text.isTextByte(body[end])) end += 1;
    if (end >= start + limit or end >= body.len or body[end] != 0 or end - start < 3) return null;
    const decoded = try text.decodeText(allocator, body, start);
    if (decoded.len == 0 or !std.ascii.isAlphanumeric(decoded[0])) {
        allocator.free(decoded);
        return null;
    }
    return decoded;
}

/// `item_tables.literal_at`: fixed-width game-text literal of `n` bytes, NUL- or space-padded.
pub fn literalAt(allocator: std.mem.Allocator, body: []const u8, base: u32, va: u32, n: usize) !?[]const u8 {
    if (va < base) return null;
    const start: usize = @intCast(va - base);
    if (start + n > body.len) return null;
    const decoded = try text.decodeText(allocator, body[start .. start + n], 0);
    defer allocator.free(decoded);
    var trimmed = decoded;
    if (std.mem.indexOfScalar(u8, trimmed, 0)) |nul| trimmed = trimmed[0..nul];
    while (trimmed.len > 0 and std.ascii.isWhitespace(trimmed[trimmed.len - 1])) {
        trimmed = trimmed[0 .. trimmed.len - 1];
    }
    if (trimmed.len < 3 or !std.ascii.isAlphanumeric(trimmed[0])) return null;
    for (trimmed) |c| {
        if (c < 0x20 or c > 0x7E) return null;
    }
    return try allocator.dupe(u8, trimmed);
}

test "literalAt trims trailing spaces and rejects control characters" {
    const allocator = std.testing.allocator;
    // "Abc " in game text: 0x2B 'A', 0x12 'b', 0x13 'c', 0x10 ' ', 0x10 ' '
    const bytes = [_]u8{ 0x2B, 0x12, 0x13, 0x10, 0x10 };
    const got = (try literalAt(allocator, &bytes, 0x80000000, 0x80000000, 5)).?;
    defer allocator.free(got);
    try std.testing.expectEqualStrings("Abc", got);

    const short = [_]u8{ 0x2B, 0x12, 0x00, 0x10, 0x10 };
    try std.testing.expect((try literalAt(allocator, &short, 0x80000000, 0x80000000, 5)) == null);
}
