//! Shared ISO catalog, PS-X EXE loader, 04_PLAY resource loader, and binary/text readers.
const std = @import("std");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const ps1 = @import("ps1_release.zig");
const ps1_reader = @import("ps1_reader.zig");
const sort = @import("sort.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");

pub const slus_path = "SLUS_002.92";
pub const slus_base: u32 = 0x80010000;
pub const main_base: u32 = 0x800C0800;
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
    release: ps1.Id = .north_america_1_1,

    /// Japanese `04_PLAY` headers allocate 8 bytes for the character name
    /// (`header[1..9]`) instead of the 9-byte western field (`header[1..10]`),
    /// shifting `character_type`, `equipment_kind_mask`, and
    /// `allowed_restricted_runes` down by one byte.
    pub fn characterType(self: PlayResource) u8 {
        return self.header[if (self.release == .japan_1_1) 9 else 10];
    }

    pub fn equipmentKindMask(self: PlayResource) u8 {
        return self.header[if (self.release == .japan_1_1) 10 else 11];
    }

    pub fn allowedRestrictedRunes(self: PlayResource) [8]u8 {
        const start: usize = if (self.release == .japan_1_1) 11 else 12;
        return self.header[start..][0..8].*;
    }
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
    return zon.parseFromSliceLeaky([]const CatalogEntry, allocator, catalog_bytes, .{ .ignore_unknown_fields = true });
}

/// Enumerate directories and files in ISO record order, visiting each
/// directory before its next sibling. The caller owns the paths and slice.
pub fn readCatalog(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image) ![]CatalogEntry {
    var rows: std.ArrayList(CatalogEntry) = .empty;
    errdefer {
        for (rows.items) |row| allocator.free(row.path);
        rows.deinit(allocator);
    }
    var ancestors: std.ArrayList(u64) = .empty;
    defer ancestors.deinit(allocator);
    try appendDirectory(io, allocator, image, try image.rootDirectory(io, allocator), "", &ancestors, &rows);
    return rows.toOwnedSlice(allocator);
}

pub fn freeCatalog(allocator: std.mem.Allocator, entries: []CatalogEntry) void {
    for (entries) |entry| allocator.free(entry.path);
    allocator.free(entries);
}

/// Native compilers enumerate their image. An explicit override imports a historical catalog.
pub fn inputCatalog(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, override_path: ?[]const u8) ![]const CatalogEntry {
    const path = override_path orelse return readCatalog(io, arena, image);
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(16 * 1024 * 1024));
    return parseCatalog(arena, bytes);
}

fn appendDirectory(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    directory: disc.Extent,
    prefix: []const u8,
    ancestors: *std.ArrayList(u64),
    rows: *std.ArrayList(CatalogEntry),
) error{ InvalidIsoDirectory, ShortRead, OutOfMemory }!void {
    if (std.mem.indexOfScalar(u64, ancestors.items, directory.lba) != null) return error.InvalidIsoDirectory;
    try ancestors.append(allocator, directory.lba);
    defer _ = ancestors.pop();
    var offset: u64 = 0;
    while (offset < directory.size) : (offset += disc.logical_payload_bytes) {
        const lba = directory.lba + offset / disc.logical_payload_bytes;
        const length = @min(directory.size - offset, disc.logical_payload_bytes);
        const bytes = try image.extract(io, allocator, lba, length);
        defer allocator.free(bytes);
        var sector: disc.DirectorySector = .{ .remaining = bytes };
        while (try sector.next()) |entry| {
            try rows.ensureUnusedCapacity(allocator, 1);
            const path = if (prefix.len == 0)
                try allocator.dupe(u8, entry.name)
            else
                try std.fmt.allocPrint(allocator, "{s}/{s}", .{ prefix, entry.name });
            rows.appendAssumeCapacity(.{ .path = path, .lba = entry.extent.lba, .size = entry.extent.size, .dir = entry.dir });
            if (entry.dir) try appendDirectory(io, allocator, image, entry.extent, path, ancestors, rows);
        }
    }
}

pub fn findFileBySuffix(entries: []const CatalogEntry, suffix: []const u8) !CatalogEntry {
    var found: ?CatalogEntry = null;
    for (entries) |entry| {
        if (entry.dir or !std.mem.endsWith(u8, entry.path, suffix)) continue;
        if (found != null) return error.CatalogRowAmbiguous;
        found = entry;
    }
    return found orelse error.CatalogRowMissing;
}

test "catalog file suffix lookup requires one matching file" {
    const rows = [_]CatalogEntry{
        .{ .path = "A/VA1.BIN", .lba = 2, .size = 15 },
        .{ .path = "B/VA1.BIN", .lba = 3, .size = 16 },
        .{ .path = "C/VA1.BIN", .lba = 4, .size = 2048, .dir = true },
    };
    try std.testing.expectEqual(rows[1], try findFileBySuffix(rows[1..], "/VA1.BIN"));
    try std.testing.expectError(error.CatalogRowAmbiguous, findFileBySuffix(&rows, "/VA1.BIN"));
    try std.testing.expectError(error.CatalogRowMissing, findFileBySuffix(&rows, "/VA.BIN"));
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

pub const sha256Hex = identity.sha256Hex;

pub fn loadExe(io: std.Io, allocator: std.mem.Allocator, image: anytype, entry: CatalogEntry, load_base: u32) !ExeImage {
    const file = try image.extract(io, allocator, entry.lba, entry.size);
    errdefer allocator.free(file);
    if (file.len <= psx_header_size) return error.SourceShort;
    const body = file[psx_header_size..];
    if (!std.mem.eql(u8, file[0..8], "PS-X EXE") or
        try readU32(file, 24) != load_base or try readU32(file, 28) != body.len) return error.InvalidPsxExe;
    return .{
        .file = file,
        .body = body,
        .lba = entry.lba,
        .size = entry.size,
        .file_sha256 = sha256Hex(file),
        .body_sha256 = sha256Hex(body),
    };
}

test "PS-X executable uses its catalog extent once and checks the linked image bounds" {
    const Reader = struct {
        calls: usize = 0,
        size_field: u32 = 4,

        pub fn extract(self: *@This(), _: std.Io, a: std.mem.Allocator, lba: u64, size: u64) ![]u8 {
            try std.testing.expectEqual(729, lba);
            try std.testing.expectEqual(psx_header_size + 4, size);
            self.calls += 1;
            const bytes = try a.alloc(u8, @intCast(size));
            @memset(bytes, 0);
            @memcpy(bytes[0..8], "PS-X EXE");
            std.mem.writeInt(u32, bytes[24..28], main_base, .little);
            std.mem.writeInt(u32, bytes[28..32], self.size_field, .little);
            @memcpy(bytes[psx_header_size..], "body");
            return bytes;
        }
    };
    var reader: Reader = .{};
    const a = std.testing.allocator;
    const row: CatalogEntry = .{ .path = "MAIN.EXE", .lba = 729, .size = psx_header_size + 4 };
    const exe = try loadExe(std.testing.io, a, &reader, row, main_base);
    defer a.free(exe.file);
    try std.testing.expectEqual(1, reader.calls);
    try std.testing.expectEqualStrings("body", exe.body);
    try std.testing.expect(exe.body.ptr == exe.file[psx_header_size..].ptr);
    try std.testing.expectError(error.InvalidPsxExe, loadExe(std.testing.io, a, &reader, row, slus_base));
    reader.size_field = 8;
    try std.testing.expectError(error.InvalidPsxExe, loadExe(std.testing.io, a, &reader, row, main_base));
}

// Callers with unresolved NA 1.1 link addresses must use the verified reference
// executable. Migrated consumers select their layout through ps1.executables.
fn referenceExe(io: std.Io, allocator: std.mem.Allocator, image: anytype, entry: CatalogEntry, base: u32, pin: *const [64]u8) !ExeImage {
    const exe = try loadExe(io, allocator, image, entry, base);
    errdefer allocator.free(exe.file);
    if (!std.mem.eql(u8, &exe.file_sha256, pin)) {
        std.log.err("{s} at LBA {d} has SHA-256 {s}. This extractor uses the NA 1.1 executable layout.", .{ entry.path, exe.lba, exe.file_sha256 });
        return error.UnsupportedExecutableLayout;
    }
    return exe;
}

pub fn loadSlus(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const CatalogEntry) !ExeImage {
    const ref = ps1.profileFor(.north_america_1_1);
    const boot = try ps1.bootEntry(io, allocator, image, entries);
    return referenceExe(io, allocator, image, boot, slus_base, ref.boot_sha256);
}

pub fn loadMain(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const CatalogEntry) !ExeImage {
    return referenceExe(io, allocator, image, try findEntry(entries, "MAIN.EXE"), main_base, ps1.profileFor(.north_america_1_1).main_sha256);
}

pub fn readReferenceMain(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image) !ExeImage {
    const entries = try readCatalog(io, allocator, image);
    defer freeCatalog(allocator, entries);
    return loadMain(io, allocator, image, entries);
}

/// Load all `DATA/04_PLAY/*.BIN` files in sorted path order, matching `face_portraits.sprite_names()`.
pub fn loadPlayResources(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const CatalogEntry) ![]PlayResource {
    return loadPlayResourcesForRelease(io, allocator, image, entries, .north_america_1_1);
}

pub fn loadPlayResourcesForRelease(io: std.Io, allocator: std.mem.Allocator, image: anytype, entries: []const CatalogEntry, release: ps1.Id) ![]PlayResource {
    var selected: std.ArrayList(CatalogEntry) = .empty;
    for (entries) |entry| {
        if (!entry.dir and std.mem.startsWith(u8, entry.path, "DATA/04_PLAY/")) {
            try selected.append(allocator, entry);
        }
    }
    const sorted = try selected.toOwnedSlice(allocator);
    sort.byField(CatalogEntry, "path", sorted);

    var out: std.ArrayList(PlayResource) = .empty;
    for (sorted) |entry| {
        if (entry.size < 0x40) return error.InvalidPlayResource;
        const data = try image.extract(io, allocator, entry.lba, entry.size);
        const cid = data[0];
        const name = if (release == .japan_1_1)
            try @import("japanese_text.zig").decode(allocator, data[1..9], .compact)
        else name: {
            var j: usize = 1;
            while (j < 40 and text.isTextByte(data[j])) j += 1;
            break :name try text.decodeText(allocator, data[0..j], 1);
        };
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
            .release = release,
        });
    }
    return out.toOwnedSlice(allocator);
}

pub const readU16 = ps1_reader.readU16;
pub const readI16 = ps1_reader.readI16;
pub const readU32 = ps1_reader.readU32;

pub const toOffset = ps1_reader.toOffset;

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
    const min_raw: usize = if (text.active_charmap != null) 1 else 3;
    if (end >= start + limit or end >= body.len or body[end] != 0 or end - start < min_raw) return null;
    const raw_decoded = try text.decodeText(allocator, body, start);
    const decoded = if (text.active_charmap != null) blk: {
        defer allocator.free(raw_decoded);
        break :blk try allocator.dupe(u8, std.mem.trimEnd(u8, raw_decoded, " \t\r\n"));
    } else raw_decoded;
    const valid_first = decoded.len > 0 and (std.ascii.isAlphanumeric(decoded[0]) or (text.active_charmap != null and decoded[0] >= 0xC0));
    if (!valid_first or (text.active_charmap != null and decoded.len < 2)) {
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
    const valid_first = trimmed.len >= 3 and (std.ascii.isAlphanumeric(trimmed[0]) or (text.active_charmap != null and trimmed[0] >= 0xC0));
    if (!valid_first) return null;
    if (text.active_charmap != null) {
        if (!std.unicode.utf8ValidateSlice(trimmed)) return null;
        for (trimmed) |c| {
            if (c < 0x20 or c == 0x7F) return null;
        }
    } else {
        for (trimmed) |c| {
            if (c < 0x20 or c > 0x7E) return null;
        }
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
