//! Native Suikoden disc reader -- the Zig port of `kit/tools/disc.py`, which
//! stays the reference oracle for every read performed here
//! (`make test-disc-compiler` compares byte-for-byte against a manifest the
//! Python reader generated).
//!
//! Geometry (mirrors disc.py exactly):
//!   .bin  MODE2/2352 raw dump -- 2048-byte Form 1 user payload at sector
//!         offset 24; the 280 EDC/ECC bytes are never part of the logical
//!         stream, so .bin and .iso return identical bytes per LBA.
//!   .iso  ISO9660 -- plain 2048-byte sectors, payload at offset 0.
//! A size that is an exact whole number of the OTHER container's sectors is
//! the container-mixup trap and is refused (`error.GeometryError`), never
//! read as shifted garbage. A size divisible by neither is a truncated dump
//! of the named container: the geometry stays the extension's and every
//! read is bounds-checked (`error.ShortRead`).
//! Unrecognised extensions are sniffed: the 12-byte MODE2 sync signature
//! positively identifies a raw dump; ambiguity is never resolved by guessing.
//!
//! Resolution order: an explicit path argument, then $SUIKODEN_DISC /
//! $SUIKODEN_ISO (strict -- a missing override is an error and the automatic
//! search is NOT attempted, so a typo cannot silently resolve another
//! image), then cwd-relative `disc/` and `../disc/` candidates (the ../
//! form covers `cd game && zig build` invocations). disc.py's
//! pre-relocation absolute-path candidates are deliberately NOT ported
//! (AGENTS.md: nothing new may add a path literal).
//!
//! Form 2 sectors (XA audio, STR video) carry a 2324-byte user field that
//! the logical stream cannot express; callers needing subheaders use
//! `resolveRaw` and read raw sectors through the returned image.

const std = @import("std");

pub const iso_name = "Suikoden (v1.1).iso";
pub const bin_name = "Suikoden (v1.1).bin";

/// 12-byte MODE2 sync pattern at byte 0 of every 2352-byte raw sector.
pub const mode2_sync = [12]u8{ 0x00, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x00 };

/// Logical payload bytes per sector for both containers (Form 1 user data;
/// never `sector - offset`, which would splice EDC/ECC into the stream).
pub const logical_payload_bytes: u64 = 2048;

/// The canonical raw geometry returned by `resolveRaw`.
pub const raw_sector_bytes: u64 = 2352;
pub const mode1_payload_offset: u64 = 16;
pub const raw_payload_offset: u64 = 24;

pub const Extent = struct { lba: u64, size: u64 };

pub const DirectoryRecord = struct {
    name: []const u8,
    extent: Extent,
    dir: bool,

    fn parse(bytes: []const u8) !DirectoryRecord {
        if (bytes.len < 34 or bytes[0] < 34 or bytes[0] > bytes.len) return error.InvalidIsoDirectory;
        const end = 33 + @as(usize, bytes[32]);
        if (bytes[32] == 0 or end > bytes[0]) return error.InvalidIsoDirectory;
        const lba = std.mem.readInt(u32, bytes[2..6], .little);
        const size = std.mem.readInt(u32, bytes[10..14], .little);
        if (lba != std.mem.readInt(u32, bytes[6..10], .big) or
            size != std.mem.readInt(u32, bytes[14..18], .big)) return error.InvalidIsoDirectory;
        return .{
            .name = bytes[33..end],
            // File data follows any extended attribute blocks at the extent.
            .extent = .{ .lba = @as(u64, lba) + bytes[1], .size = size },
            .dir = bytes[25] & 2 != 0,
        };
    }
};

/// Directory records end at a logical block boundary. A zero length pads
/// the rest of this sector, including in the middle of a multi-sector directory.
pub const DirectorySector = struct {
    remaining: []const u8,

    pub fn next(self: *DirectorySector) !?DirectoryRecord {
        while (self.remaining.len != 0 and self.remaining[0] != 0) {
            var record = try DirectoryRecord.parse(self.remaining);
            self.remaining = self.remaining[self.remaining[0]..];
            if (record.name.len == 1 and record.name[0] <= 1) continue; // self, parent
            record.name = std.mem.sliceTo(record.name, ';');
            if (record.name.len == 0 or std.mem.indexOfAny(u8, record.name, "/\x00") != null)
                return error.InvalidIsoDirectory;
            return record;
        }
        return null;
    }
};

pub const Geometry = struct {
    sector_bytes: u64,
    payload_offset: u64,

    /// Raw MODE2/2352 (PS1 XA/STR subheaders and Form 2 user field).
    pub fn isRaw(self: Geometry) bool {
        return self.sector_bytes == raw_sector_bytes and self.payload_offset == raw_payload_offset;
    }

    /// Raw MODE1/2352 (Sega Saturn Track 01 data sectors).
    pub fn isMode1Raw(self: Geometry) bool {
        return self.sector_bytes == raw_sector_bytes and self.payload_offset == mode1_payload_offset;
    }

    /// Any 2352-byte raw sector image (MODE1, MODE2, or CD-DA audio tracks).
    pub fn isRaw2352(self: Geometry) bool {
        return self.sector_bytes == raw_sector_bytes;
    }
};

/// Automatic-search locations, in order (cwd-relative). Explicit arguments
/// and environment overrides are consulted before these.
const auto_candidates = [_][]const u8{
    "disc/" ++ iso_name,
    "disc/" ++ bin_name,
    "../disc/" ++ iso_name,
    "../disc/" ++ bin_name,
};

/// Everything the reader needs from the caller; `environ` is the process
/// environment map from `std.process.Init.environ_map`.
pub const Context = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    environ: *std.process.Environ.Map,
};

pub const Image = struct {
    path: []const u8,
    file: std.Io.File,
    geometry: Geometry,
    size: u64,

    allow_patched: bool = false,
    // Patched executables retain their observed hashes for provenance consumers.
    observed_boot: [64]u8 = undefined,
    observed_main: [64]u8 = undefined,
    observed_profile: ?@import("ps1_release.zig").Profile = null,

    pub fn close(self: *Image, io: std.Io) void {
        self.file.close(io);
    }

    /// Read the root directory extent from the primary volume descriptor.
    pub fn rootDirectory(self: *Image, io: std.Io, allocator: std.mem.Allocator) !Extent {
        var lba: u64 = 16;
        while (true) : (lba += 1) {
            const descriptor = try self.extract(io, allocator, lba, logical_payload_bytes);
            defer allocator.free(descriptor);
            if (!std.mem.eql(u8, descriptor[1..6], "CD001") or descriptor[6] != 1) return error.InvalidIsoVolume;
            switch (descriptor[0]) {
                1 => {
                    if (std.mem.readInt(u16, descriptor[128..130], .little) != logical_payload_bytes or
                        std.mem.readInt(u16, descriptor[130..132], .big) != logical_payload_bytes) return error.InvalidIsoVolume;
                    const root = try DirectoryRecord.parse(descriptor[156..190]);
                    if (!root.dir or !std.mem.eql(u8, root.name, &.{0}) or root.extent.size == 0) return error.InvalidIsoVolume;
                    return root.extent;
                },
                255 => return error.InvalidIsoVolume,
                else => continue,
            }
        }
    }

    /// Read `size` logical payload bytes starting at `lba` (the Form 1 user
    /// stream; identical bytes from .bin and .iso). Bounds are checked per
    /// sector: a read that would run past the end of the image raises
    /// `error.ShortRead`; no trailer bytes and no partial chunks are ever
    /// appended.
    pub fn extract(self: *Image, io: std.Io, allocator: std.mem.Allocator, lba: u64, size: u64) ![]u8 {
        const total: usize = @intCast(size);
        const out = try allocator.alloc(u8, total);
        errdefer allocator.free(out);
        var filled: usize = 0;
        var cur: u64 = lba;
        while (filled < total) {
            const need_u64: u64 = @min(logical_payload_bytes, size - filled);
            const need: usize = @intCast(need_u64);
            const pos: u64 = cur * self.geometry.sector_bytes + self.geometry.payload_offset;
            if (pos + need_u64 > self.size) return error.ShortRead;
            const read = self.file.readPositionalAll(io, out[filled..][0..need], pos) catch |err| {
                std.log.err("short read: LBA {d}, need bytes [{d}, {d}) of {s} ({s})", .{ lba, pos, pos + need_u64, self.path, @errorName(err) });
                return error.ShortRead;
            };
            if (read != need) return error.ShortRead;
            filled += need;
            cur += 1;
        }
        return out;
    }

    /// Read `sector_count` full 2352-byte raw sectors starting at `start_lba`
    /// (for CD-DA audio tracks or raw sector inspection).
    pub fn extractRawSectors(self: *Image, io: std.Io, allocator: std.mem.Allocator, start_lba: u64, sector_count: u64) ![]u8 {
        if (!self.geometry.isRaw2352()) return error.RawImageRequired;
        const total_u64 = std.math.mul(u64, sector_count, raw_sector_bytes) catch return error.ShortRead;
        const start_pos = std.math.mul(u64, start_lba, raw_sector_bytes) catch return error.ShortRead;
        const end_pos = std.math.add(u64, start_pos, total_u64) catch return error.ShortRead;
        if (end_pos > self.size) return error.ShortRead;
        const total: usize = @intCast(total_u64);
        const out = try allocator.alloc(u8, total);
        errdefer allocator.free(out);
        const read = self.file.readPositionalAll(io, out, start_pos) catch return error.ShortRead;
        if (read != total) return error.ShortRead;
        return out;
    }
};

const Override = struct {
    path: []const u8,
    source: []const u8,
};

fn envOverride(ctx: Context) ?[]const u8 {
    if (ctx.environ.get("SUIKODEN_DISC")) |value| return value;
    if (ctx.environ.get("SUIKODEN_ISO")) |value| return value;
    return null;
}

/// The single explicit selection, or null for automatic search. An explicit
/// argument outranks the environment; exactly one override is honoured and a
/// missing override is an error, never a licence to fall back to the search.
fn explicitOverride(ctx: Context, explicit: ?[]const u8) ?Override {
    if (explicit) |path| return .{ .path = path, .source = "path argument" };
    if (envOverride(ctx)) |path| return .{ .path = path, .source = "environment override" };
    return null;
}

fn extensionOf(path: []const u8) []const u8 {
    const basename = if (std.mem.lastIndexOfScalar(u8, path, '/')) |slash| path[slash + 1 ..] else path;
    const dot = std.mem.lastIndexOfScalar(u8, basename, '.') orelse return "";
    return basename[dot..];
}

fn rawPayloadOffset(head: []const u8) u64 {
    if (head.len >= 16 and std.mem.eql(u8, head[0..mode2_sync.len], &mode2_sync) and head[15] == 1) {
        return mode1_payload_offset;
    }
    return raw_payload_offset;
}

/// Geometry by extension, validated against the actual size; unknown
/// extensions are sniffed from `head`. See the module docstring for the two
/// very different size-mismatch cases (mixup vs truncated dump).
pub fn geometryFrom(ext: []const u8, size: u64, head: []const u8) !Geometry {
    if (size == 0) return error.GeometryError; // empty image refused
    if (std.ascii.eqlIgnoreCase(ext, ".bin")) return validateNamed(.{ .sector_bytes = 2352, .payload_offset = rawPayloadOffset(head) }, size);
    if (std.ascii.eqlIgnoreCase(ext, ".iso")) return validateNamed(.{ .sector_bytes = 2048, .payload_offset = 0 }, size);
    // Unknown extension: sniff the bytes, never guess.
    if (head.len >= mode2_sync.len and std.mem.eql(u8, head[0..mode2_sync.len], &mode2_sync) and size >= raw_sector_bytes) {
        // Positive sync signature: trust the bytes over the size, so a
        // truncated raw dump is still addressable sector by sector.
        return .{ .sector_bytes = 2352, .payload_offset = rawPayloadOffset(head) };
    }
    if (size % 2352 == 0 and size % 2048 != 0) return .{ .sector_bytes = 2352, .payload_offset = rawPayloadOffset(head) };
    if (size % 2048 == 0) return .{ .sector_bytes = 2048, .payload_offset = 0 };
    if (size % 2352 == 0) return .{ .sector_bytes = 2352, .payload_offset = rawPayloadOffset(head) };
    return error.DiscNotFound;
}

fn validateNamed(geometry: Geometry, size: u64) !Geometry {
    if (size % geometry.sector_bytes == 0) return geometry;
    const other: u64 = if (geometry.sector_bytes == 2352) 2048 else 2352;
    if (size % other == 0) {
        // An exact whole number of the OTHER container's sectors: the
        // container-mixup trap. Refuse to read shifted garbage.
        return error.GeometryError;
    }
    // Divisible by neither: a truncated dump of the named container;
    // extract() bounds-checks every read.
    return geometry;
}

fn openValidated(ctx: Context, path: []const u8, source: []const u8) !Image {
    const file = std.Io.Dir.cwd().openFile(ctx.io, path, .{ .mode = .read_only, .allow_directory = false }) catch |err| {
        std.log.err("explicit disc image not found: {s} (from {s}, {s}); automatic search was NOT attempted", .{ path, source, @errorName(err) });
        return error.DiscNotFound;
    };
    errdefer file.close(ctx.io);
    return validateOpened(ctx, path, file);
}

fn validateOpened(ctx: Context, path: []const u8, file: std.Io.File) !Image {
    const size = try file.length(ctx.io);
    var head_buffer: [16]u8 = undefined;
    const head: []const u8 = blk: {
        const read = try file.readPositionalAll(ctx.io, &head_buffer, 0);
        break :blk head_buffer[0..read];
    };
    const geometry = try geometryFrom(extensionOf(path), size, head);
    return .{ .path = try ctx.allocator.dupe(u8, path), .file = file, .geometry = geometry, .size = size, .allow_patched = std.mem.eql(u8, ctx.environ.get("SUIKODEN_ALLOW_PATCHED_DISC") orelse "", "1") };
}

/// Resolve the disc image. An explicit argument or environment override
/// must exist and be readable; otherwise the cwd-relative default locations
/// are searched. A candidate with contradicting geometry aborts the search
/// loudly (mirroring disc.py, where GeometryError propagates rather than
/// being skipped).
pub fn resolveIfPresent(ctx: Context, explicit: ?[]const u8) !?Image {
    if (explicitOverride(ctx, explicit)) |over| return try openValidated(ctx, over.path, over.source);
    for (auto_candidates) |candidate| {
        const file = std.Io.Dir.cwd().openFile(ctx.io, candidate, .{ .mode = .read_only, .allow_directory = false }) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        errdefer file.close(ctx.io);
        return try validateOpened(ctx, candidate, file);
    }
    return null;
}

pub fn resolve(ctx: Context, explicit: ?[]const u8) !Image {
    if (try resolveIfPresent(ctx, explicit)) |image| return image;
    std.log.err("no Suikoden disc image found. Set $SUIKODEN_DISC to the .bin or .iso, or place it under disc/. Searched (cwd-relative):", .{});
    for (auto_candidates) |candidate| std.log.err("  {s}", .{candidate});
    return error.DiscNotFound;
}

/// Resolve the RAW MODE2/2352 image, for subheader bytes and the Form 2
/// user field (STR, XA). With an explicit selection that file must itself
/// be raw (`error.RawImageRequired` otherwise -- never a substitution).
/// Without an override the automatic search skips non-raw and unvalidatable
/// candidates; subheaders are never synthesised from an .iso.
pub fn resolveRaw(ctx: Context, explicit: ?[]const u8) !Image {
    if (explicitOverride(ctx, explicit)) |over| {
        var image = try openValidated(ctx, over.path, over.source);
        if (!image.geometry.isRaw()) {
            std.log.err("resolveRaw needs the raw MODE2/2352 image, but {s} is not raw; subheader and Form 2 bytes do not exist in an ISO9660 .iso. Refusing to substitute a different file.", .{over.path});
            image.close(ctx.io);
            ctx.allocator.free(image.path);
            return error.RawImageRequired;
        }
        return image;
    }
    for (auto_candidates) |candidate| {
        const file = std.Io.Dir.cwd().openFile(ctx.io, candidate, .{ .mode = .read_only, .allow_directory = false }) catch continue;
        var image = validateOpened(ctx, candidate, file) catch |err| {
            file.close(ctx.io);
            switch (err) {
                error.DiscNotFound, error.GeometryError => continue,
                else => return err,
            }
        };
        if (image.geometry.isRaw()) return image;
        image.close(ctx.io);
        ctx.allocator.free(image.path);
    }
    return error.DiscNotFound;
}

test "mode2 sync constant is 00 FF*10 00" {
    try std.testing.expectEqual(@as(u8, 0x00), mode2_sync[0]);
    try std.testing.expectEqual(@as(u8, 0x00), mode2_sync[11]);
    for (mode2_sync[1..11]) |byte| try std.testing.expectEqual(@as(u8, 0xff), byte);
}

test "geometry: named containers accept exact whole sectors" {
    const bin_geometry = try geometryFrom(".bin", 3 * 2352, &[_]u8{});
    try std.testing.expectEqual(@as(u64, 2352), bin_geometry.sector_bytes);
    try std.testing.expectEqual(@as(u64, 24), bin_geometry.payload_offset);
    const iso_geometry = try geometryFrom(".iso", 3 * 2048, &[_]u8{});
    try std.testing.expectEqual(@as(u64, 2048), iso_geometry.sector_bytes);
    try std.testing.expectEqual(@as(u64, 0), iso_geometry.payload_offset);
}

test "geometry: container mixup is refused" {
    // A 2048 B/sector ISO named .bin, and a raw dump named .iso.
    try std.testing.expectError(error.GeometryError, geometryFrom(".bin", 5 * 2048, &[_]u8{}));
    try std.testing.expectError(error.GeometryError, geometryFrom(".iso", 5 * 2352, &[_]u8{}));
}

test "geometry: truncated dump of the named container is accepted" {
    // Divisible by neither sector size: the extension's geometry stands.
    const truncated = try geometryFrom(".bin", 3 * 2352 + 100, &[_]u8{});
    try std.testing.expectEqual(@as(u64, 2352), truncated.sector_bytes);
}

test "geometry: unknown extensions are sniffed, never guessed" {
    // Positive MODE2 sync signature wins even over size divisibility.
    var head: [12]u8 = undefined;
    @memcpy(&head, &mode2_sync);
    const raw = try geometryFrom(".img", 2 * 2352, &head);
    try std.testing.expect(raw.isRaw());
    // The signature only counts for at least one full raw sector (mirrors
    // disc.py's `size >= RAW_SECTOR` guard); below that and divisible by
    // neither, no layout is claimed.
    try std.testing.expectError(error.DiscNotFound, geometryFrom(".img", 2352 - 100, &head));
    // No sync: size divisibility decides, ISO only when 2352 cannot apply.
    const iso_by_size = try geometryFrom(".img", 5 * 2048, &[_]u8{});
    try std.testing.expectEqual(@as(u64, 2048), iso_by_size.sector_bytes);
    const bin_by_size = try geometryFrom(".img", 7 * 2352, &[_]u8{});
    try std.testing.expect(bin_by_size.isRaw());
    // Divisible by neither and no signature: no known layout.
    try std.testing.expectError(error.DiscNotFound, geometryFrom(".img", 2048 * 2352 + 1, &[_]u8{}));
}

test "geometry: empty image is refused" {
    try std.testing.expectError(error.GeometryError, geometryFrom(".bin", 0, &[_]u8{}));
}

test "geometry: extension matching is case-insensitive" {
    const upper = try geometryFrom(".BIN", 2 * 2352, &[_]u8{});
    try std.testing.expect(upper.isRaw());
}

test "extensionOf preserves case; only geometry matching is case-insensitive" {
    try std.testing.expectEqualStrings(".bin", extensionOf("disc/Suikoden (v1.1).bin"));
    try std.testing.expectEqualStrings(".ISO", extensionOf("Suikoden (v1.1).ISO"));
    try std.testing.expectEqualStrings("", extensionOf("disc/README"));
}

test "ISO directory records bound each identifier to its record and sector" {
    const name = "XA1.;1";
    var bytes: [40]u8 = @splat(0);
    bytes[0] = bytes.len;
    bytes[32] = name.len;
    @memcpy(bytes[33..][0..name.len], name);
    var sector: DirectorySector = .{ .remaining = &bytes };
    try std.testing.expectEqualStrings("XA1.", (try sector.next()).?.name);
    try std.testing.expect(try sector.next() == null);

    sector.remaining = bytes[0 .. bytes.len - 1];
    try std.testing.expectError(error.InvalidIsoDirectory, sector.next());
    sector.remaining = &bytes;
    bytes[32] = 8;
    try std.testing.expectError(error.InvalidIsoDirectory, sector.next());
    bytes[32] = name.len;
    bytes[2] = 1;
    try std.testing.expectError(error.InvalidIsoDirectory, sector.next());
}

test "geometry: MODE1/2352 vs MODE2/2352 sector header mode byte" {
    var mode1_head: [16]u8 = @splat(0);
    @memcpy(mode1_head[0..12], &mode2_sync);
    mode1_head[15] = 1;
    const saturn = try geometryFrom(".bin", 2 * 2352, &mode1_head);
    try std.testing.expect(saturn.isMode1Raw());
    try std.testing.expect(saturn.isRaw2352());
    try std.testing.expect(!saturn.isRaw());
    try std.testing.expectEqual(@as(u64, 16), saturn.payload_offset);

    var mode2_head = mode1_head;
    mode2_head[15] = 2;
    const ps1 = try geometryFrom(".bin", 2 * 2352, &mode2_head);
    try std.testing.expect(ps1.isRaw());
    try std.testing.expect(ps1.isRaw2352());
    try std.testing.expect(!ps1.isMode1Raw());
    try std.testing.expectEqual(@as(u64, 24), ps1.payload_offset);
}
