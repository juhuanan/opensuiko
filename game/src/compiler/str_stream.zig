//! Source framing for the application movie cuts on the four identified PS1 releases.
//! XA audio remains interleaved; this module does not decode MDEC or XA.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");

const sector_bytes = disc.raw_sector_bytes;
const logical_bytes = disc.logical_payload_bytes;
const chunk_bytes = sector_bytes - 16;
const magic = "\x60\x01\x01\x80";
const prefix = disc.mode2_sync ++ "\x00\x00\x00\x02";

pub const Id = enum { logo, opening, attract };
pub const Destination = enum { opening, title };
pub const Spec = struct {
    id: Id,
    path: []const u8,
    source_sha256: *const [64]u8,
    catalog_bytes: u64,
    sectors: u32,
    next: Destination,
    /// The source cut retains only this many sectors of its final frame.
    partial_last_chunks: ?u16 = null,
};
/// Physical addresses are taken from the selected ISO directory. The two raw
/// cuts pin subheaders and user fields, excluding sector addresses and ECC.
pub fn movies(release: ps1.Id) [3]Spec {
    const jp = release == .japan_1_1;
    return .{
        .{ .id = .logo, .path = if (jp) "DEMO/KONAMIC5.STR" else "DEMO/573LOGO.STR", .catalog_bytes = if (jp) 3440640 else 2932736, .sectors = 1135, .next = .opening, .partial_last_chunks = if (jp) 5 else 4, .source_sha256 = if (jp) "16fdd13b9645c4ea8c578218a97b86d20370d77b1c1106289655cb299fd2e95b" else "6f944bf085f22a976cb3c5affe4351a963b6d16ccfb1b5d8f17980cbc12f17c2" },
        .{ .id = .opening, .path = if (jp) "DEMO/OPEN15MX.STR" else "DEMO/SUIKODEN.STR", .catalog_bytes = if (jp) 34607104 else 33830912, .sectors = 16489, .next = .title, .source_sha256 = if (jp) "e0b6626cbc513efe1d51c4fd1c5944091a13e8fe2585b129aeb3612d48b51a8a" else "a3fa056f26760b8dbed6dabc4b3981ee7d291aa168875b777eaa5a0e3e3a04cb" },
        .{ .id = .attract, .path = "OPEN15MX.STR", .catalog_bytes = 39473728, .sectors = 19275, .next = .title, .partial_last_chunks = 7, .source_sha256 = "249f84aab87f95484fd5215cfec2860a67c791d832050d7adf7363c2f16a90a1" },
    };
}
pub const width = 320;
pub const height = 240;
pub const fps = 15;
pub const sample_rate = 37800;

pub const Frame = struct { id: u32, chunks: u16, encoded_bytes: u32 };
pub const Inventory = struct {
    video_sectors: u32 = 0,
    xa_sectors: u32 = 0,
    padding_chunks: u32 = 0,
    partial_chunk_bytes: u32 = 0,
    last_frame_chunks: u16 = 0,
    last_frame: Frame = .{ .id = 0, .chunks = 0, .encoded_bytes = 0 },
};
const Decoded = struct {
    sectors: []const u8,
    inventory: Inventory,
};

pub const Stream = struct { source: catalog.CatalogEntry, sectors: []const u8, inventory: Inventory };

const VideoChunk = struct { index: u16, frame: Frame };

fn videoChunk(payload: []const u8) !VideoChunk {
    if (payload.len < 32 or !std.mem.eql(u8, payload[0..4], magic)) return error.InvalidStrVideoHeader;
    const chunk: VideoChunk = .{
        .index = try catalog.readU16(payload, 4),
        .frame = .{
            .chunks = try catalog.readU16(payload, 6),
            .id = try catalog.readU32(payload, 8),
            .encoded_bytes = try catalog.readU32(payload, 12),
        },
    };
    if (chunk.frame.chunks == 0 or chunk.index >= chunk.frame.chunks or chunk.frame.encoded_bytes == 0 or
        @as(u32, chunk.frame.chunks) * 2016 < chunk.frame.encoded_bytes or
        try catalog.readU16(payload, 16) != width or try catalog.readU16(payload, 18) != height)
        return error.InvalidStrVideoHeader;
    return chunk;
}

fn addVideo(inv: *Inventory, chunk: VideoChunk) !void {
    if (chunk.index == 0) {
        if (chunk.frame.id != inv.last_frame.id + 1 or inv.last_frame_chunks != inv.last_frame.chunks)
            return error.InvalidStrFrameSequence;
        inv.last_frame = chunk.frame;
        inv.last_frame_chunks = 0;
    }
    if (!std.meta.eql(inv.last_frame, chunk.frame) or inv.last_frame_chunks != chunk.index)
        return error.InvalidStrFrameSequence;
    inv.last_frame_chunks += 1;
    inv.video_sectors += 1;
}

fn checkEnd(inv: Inventory, spec: Spec) !void {
    if (inv.video_sectors == 0 or inv.xa_sectors == 0) return error.EmptyStrStream;
    if (spec.partial_last_chunks) |expected| {
        if (inv.last_frame_chunks != expected or expected >= inv.last_frame.chunks)
            return error.UnexpectedStrSourceCut;
    } else if (inv.last_frame_chunks != inv.last_frame.chunks) return error.UnexpectedStrSourceCut;
}

fn checkRawHeader(sector: []const u8) !void {
    if (!std.mem.eql(u8, sector[0..12], &disc.mode2_sync) or sector[15] != 2 or
        !std.mem.eql(u8, sector[16..20], sector[20..24]))
        return error.InvalidStrMode2Header;
}

const Kind = enum { video, xa, padding };

fn classify(subheader: []const u8, payload: []const u8) !Kind {
    if (subheader.len != 8 or payload.len < 4) return error.TruncatedStrSector;
    if (!std.mem.eql(u8, subheader[0..4], subheader[4..8])) return error.InvalidStrXaSubheader;
    if (std.mem.eql(u8, subheader[0..4], "\x00\x01\x42\x80")) {
        if (!std.mem.eql(u8, payload[0..4], magic)) return error.InvalidStrVideoHeader;
        return .video;
    }
    if (std.mem.eql(u8, subheader[0..4], "\x01\x01\x64\x01")) return .xa;
    if (std.mem.allEqual(u8, subheader, 0) and std.mem.allEqual(u8, payload, 0)) return .padding;
    return error.UnrecognizedStrSector;
}

fn readRaw(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entry: catalog.CatalogEntry, spec: Spec) ![]u8 {
    if (!image.geometry.isRaw()) return error.RawImageRequired;
    const out = try allocator.alloc(u8, @as(usize, spec.sectors) * sector_bytes);
    errdefer allocator.free(out);
    const read = try image.file.readPositionalAll(io, out, entry.lba * sector_bytes);
    if (read != out.len) return error.ShortRead;
    return out;
}

fn normal(raw: []const u8, spec: Spec) !Decoded {
    if (raw.len != @as(usize, spec.sectors) * sector_bytes) return error.InvalidStrStreamLength;
    var inv: Inventory = .{};
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    var it = std.mem.window(u8, raw, sector_bytes, sector_bytes);
    while (it.next()) |sector| {
        try checkRawHeader(sector);
        hash.update(sector[16..24]);
        const payload_bytes: usize = if (sector[18] & 0x20 != 0) 2324 else 2048;
        hash.update(sector[24..][0..payload_bytes]);
        switch (try classify(sector[16..24], sector[24..])) {
            .video => try addVideo(&inv, try videoChunk(sector[24..])),
            .xa => inv.xa_sectors += 1,
            .padding => return error.UnexpectedStrPadding,
        }
    }
    if (!std.mem.eql(u8, &std.fmt.bytesToHex(hash.finalResult(), .lower), spec.source_sha256)) return error.StrSourceDigestMismatch;
    try checkEnd(inv, spec);
    return .{ .sectors = raw, .inventory = inv };
}

fn wrapped(allocator: std.mem.Allocator, logical: []const u8, spec: Spec) !Decoded {
    // The last outer 0x89 sector is padding and was not part of Python's
    // submode-0x08 run. The preceding run ends with one short video chunk.
    const run_bytes = (@as(usize, spec.sectors) - 1) * logical_bytes;
    if (logical.len < run_bytes or !std.mem.allEqual(u8, logical[run_bytes..], 0)) return error.InvalidOpen15Tail;
    const stream = logical[0..run_bytes];
    const full_size = stream.len - stream.len % chunk_bytes;
    const tail = stream[full_size..];
    if (tail.len != 1760) return error.InvalidOpen15Tail;
    var inv: Inventory = .{ .partial_chunk_bytes = @intCast(tail.len) };
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, full_size / chunk_bytes * sector_bytes);
    var it = std.mem.window(u8, stream[0..full_size], chunk_bytes, chunk_bytes);
    while (it.next()) |chunk| {
        switch (try classify(chunk[0..8], chunk[8..])) {
            .video => try addVideo(&inv, try videoChunk(chunk[8..])),
            .xa => inv.xa_sectors += 1,
            .padding => {
                inv.padding_chunks += 1;
                continue;
            },
        }
        out.appendSliceAssumeCapacity(prefix);
        out.appendSliceAssumeCapacity(chunk);
    }
    // Record, but do not pad and emit, the partial final chunk. Doing so
    // would change the qualified movie source cut and FFmpeg output.
    const excluded = try videoChunk(tail[8..]);
    if (try classify(tail[0..8], tail[8..]) != .video or
        !std.meta.eql(excluded.frame, inv.last_frame) or excluded.index != inv.last_frame_chunks or
        inv.padding_chunks != 36)
        return error.InvalidOpen15Tail;
    try checkEnd(inv, spec);
    return .{ .sectors = try out.toOwnedSlice(allocator), .inventory = inv };
}

pub fn extract(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, spec: Spec) !Stream {
    const entry = try catalog.findEntry(entries, spec.path);
    if (entry.size != spec.catalog_bytes or spec.sectors > std.math.divCeil(u64, entry.size, logical_bytes) catch unreachable) return error.UnknownStrDiscIdentity;
    if (spec.id != .attract) {
        const raw = try readRaw(io, allocator, image, entry, spec);
        errdefer allocator.free(raw);
        const cut = try normal(raw, spec);
        return .{ .source = entry, .sectors = cut.sectors, .inventory = cut.inventory };
    }
    const logical = if (image.geometry.isRaw()) blk: {
        const raw = try readRaw(io, allocator, image, entry, spec);
        defer allocator.free(raw);
        const out = try allocator.alloc(u8, @as(usize, spec.sectors) * logical_bytes);
        errdefer allocator.free(out);
        var it = std.mem.window(u8, raw, sector_bytes, sector_bytes);
        var outer: usize = 0;
        while (it.next()) |sector| : (outer += 1) {
            try checkRawHeader(sector);
            const submode: u8 = if (outer + 1 == spec.sectors) 0x89 else 0x08;
            if (!std.mem.eql(u8, sector[16..20], &.{ 0, 0, submode, 0 })) return error.InvalidOpen15OuterSector;
            @memcpy(out[outer * logical_bytes ..][0..logical_bytes], sector[24..][0..logical_bytes]);
        }
        break :blk out;
    } else try image.extract(io, allocator, entry.lba, entry.size);
    defer allocator.free(logical);
    if (!std.mem.eql(u8, &catalog.sha256Hex(logical[0..@intCast(entry.size)]), spec.source_sha256)) return error.StrSourceDigestMismatch;
    const cut = try wrapped(allocator, logical, spec);
    return .{ .source = entry, .sectors = cut.sectors, .inventory = cut.inventory };
}

test "STR rejects bad subheaders, unexpected sectors, and video chunks out of order" {
    try std.testing.expectError(error.InvalidStrXaSubheader, classify("\x00\x01\x42\x80\x00\x01\x00\x80", magic));
    try std.testing.expectError(error.UnrecognizedStrSector, classify("\x00\x00\x00\x00\x00\x00\x00\x00", magic));
    try std.testing.expectError(error.InvalidStrVideoHeader, classify("\x00\x01\x42\x80\x00\x01\x42\x80", "bad!"));
    var inv: Inventory = .{};
    const frame: Frame = .{ .id = 1, .chunks = 2, .encoded_bytes = 3030 };
    try std.testing.expectError(error.InvalidStrFrameSequence, addVideo(&inv, .{ .index = 1, .frame = frame }));
    try addVideo(&inv, .{ .index = 0, .frame = frame });
    try std.testing.expectError(error.InvalidStrFrameSequence, addVideo(&inv, .{ .index = 0, .frame = frame }));
    try addVideo(&inv, .{ .index = 1, .frame = frame });
    try std.testing.expectEqual(@as(u32, 2), inv.video_sectors);
}
