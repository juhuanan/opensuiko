//! Source framing for the application movie cuts on the four identified PS1 releases.
//! XA audio remains interleaved; this module does not decode MDEC or XA.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const text = @import("text.zig");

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
    catalog_bytes: u64,
    sectors: u32,
    next: Destination,
    /// The source cut retains only this many sectors of its final frame.
    partial_last_chunks: ?u16 = null,
    /// First video frame id in this cut (1 for retail cuts; 287 for SadNES cITy Italian opening).
    start_frame_id: u32 = 1,
};
/// Physical addresses are taken from the selected ISO directory.
pub fn movies(release: ps1.Id) [3]Spec {
    const jp = release.isJapanese();
    const it = text.active_pal_translation == .italian;
    return .{
        .{
            .id = .logo,
            .path = if (jp) "DEMO/KONAMIC5.STR" else "DEMO/573LOGO.STR",
            .catalog_bytes = if (jp) 3440640 else 2932736,
            .sectors = if (it) 1432 else 1135,
            .next = .opening,
            .partial_last_chunks = if (it) null else if (jp) 5 else 4,
        },
        .{
            .id = .opening,
            .path = if (jp) "DEMO/OPEN15MX.STR" else "DEMO/SUIKODEN.STR",
            .catalog_bytes = if (jp) 34607104 else 33830912,
            .sectors = if (it) 16393 else if (text.active_pal_translation == .spanish) 16470 else 16489,
            .next = .title,
            .start_frame_id = if (it) 287 else 1,
        },
        .{
            .id = .attract,
            .path = "OPEN15MX.STR",
            .catalog_bytes = 39473728,
            .sectors = if (it) 1679 else 19275,
            .next = .title,
            .partial_last_chunks = if (it) null else 7,
        },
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

fn addVideo(inv: *Inventory, chunk: VideoChunk, start_frame_id: u32) !void {
    if (chunk.index == 0) {
        const expected = if (inv.last_frame.id == 0) start_frame_id else inv.last_frame.id + 1;
        if (chunk.frame.id != expected or inv.last_frame_chunks != inv.last_frame.chunks)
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
    if (std.mem.eql(u8, subheader[0..4], "\x00\x01\x42\x80") or
        std.mem.eql(u8, subheader[0..4], "\x01\x01\x42\x80") or
        ((text.active_pal_translation == .spanish or text.active_pal_translation == .italian) and std.mem.eql(u8, subheader[0..4], "\x00\x01\x48\x00")))
    {
        if (!std.mem.eql(u8, payload[0..4], magic)) return error.InvalidStrVideoHeader;
        return .video;
    }
    if (std.mem.eql(u8, subheader[0..4], "\x01\x01\x64\x01")) return .xa;
    if ((std.mem.allEqual(u8, subheader, 0) or
        (text.active_pal_translation == .italian and std.mem.eql(u8, subheader[0..4], "\x01\x00\x00\x00"))) and
        std.mem.allEqual(u8, payload[0..@min(payload.len, logical_bytes)], 0)) return .padding;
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

fn normal(allocator: std.mem.Allocator, raw: []const u8, spec: Spec) !Decoded {
    if (raw.len != @as(usize, spec.sectors) * sector_bytes) return error.InvalidStrStreamLength;
    var inv: Inventory = .{};
    const filter_padding = text.active_pal_translation == .italian and spec.id == .attract;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (filter_padding) try out.ensureTotalCapacity(allocator, raw.len);
    var it = std.mem.window(u8, raw, sector_bytes, sector_bytes);
    while (it.next()) |sector| {
        try checkRawHeader(sector);
        switch (try classify(sector[16..24], sector[24..])) {
            .video => {
                try addVideo(&inv, try videoChunk(sector[24..]), spec.start_frame_id);
                if (filter_padding) out.appendSliceAssumeCapacity(sector);
            },
            .xa => {
                inv.xa_sectors += 1;
                if (filter_padding) out.appendSliceAssumeCapacity(sector);
            },
            .padding => {
                if (!filter_padding) return error.UnexpectedStrPadding;
                inv.padding_chunks += 1;
            },
        }
    }
    try checkEnd(inv, spec);
    if (filter_padding) {
        allocator.free(raw);
        return .{ .sectors = try out.toOwnedSlice(allocator), .inventory = inv };
    }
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
            .video => try addVideo(&inv, try videoChunk(chunk[8..]), spec.start_frame_id),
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
    if (spec.id != .attract or text.active_pal_translation == .italian) {
        const raw = try readRaw(io, allocator, image, entry, spec);
        errdefer allocator.free(raw);
        const cut = try normal(allocator, raw, spec);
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
    const cut = try wrapped(allocator, logical, spec);
    return .{ .source = entry, .sectors = cut.sectors, .inventory = cut.inventory };
}

test "STR rejects bad subheaders, unexpected sectors, and video chunks out of order" {
    try std.testing.expectError(error.InvalidStrXaSubheader, classify("\x00\x01\x42\x80\x00\x01\x00\x80", magic));
    try std.testing.expectError(error.UnrecognizedStrSector, classify("\x00\x00\x00\x00\x00\x00\x00\x00", magic));
    try std.testing.expectError(error.InvalidStrVideoHeader, classify("\x00\x01\x42\x80\x00\x01\x42\x80", "bad!"));
    var inv: Inventory = .{};
    const frame: Frame = .{ .id = 1, .chunks = 2, .encoded_bytes = 3030 };
    try std.testing.expectError(error.InvalidStrFrameSequence, addVideo(&inv, .{ .index = 1, .frame = frame }, 1));
    try addVideo(&inv, .{ .index = 0, .frame = frame }, 1);
    try std.testing.expectError(error.InvalidStrFrameSequence, addVideo(&inv, .{ .index = 0, .frame = frame }, 1));
    try addVideo(&inv, .{ .index = 1, .frame = frame }, 1);
    try std.testing.expectEqual(@as(u32, 2), inv.video_sectors);
}
