//! Production IC pose and gauge artwork. This does not qualify backdrops,
//! experimental palettes, palette deltas, or flash-colour rendering.
const std = @import("std");
const duels = @import("duels.zig");
const lzss = @import("lzss.zig");
const Pixel = @import("rgba_png.zig").Pixel;

pub const pose_width = 112;
pub const pose_height = 96;
pub const plane_side = 128;
const plane_size = plane_side * plane_side;
const ic_pages = 7;

// Tuple order: LBA, file length in bytes.
const PageLocation = struct { u64, u64 };
const PageSet = struct { family: []const u8, pages: [ic_pages]PageLocation, plane_sha256: []const u8 };
// DATA/12_IKKI/DATA/IC_<family>_<page>.BIN in numeric page order.
// Locations are from the disc catalog; hashes cover concatenated strict LZSS
// planes in that order, independently decoded by ikki_palettes.pages("IC_").
const page_sources = [_]PageSet{
    .{ .family = "KWA", .pages = .{ .{ 162148, 5300 }, .{ 162151, 5250 }, .{ 162154, 5584 }, .{ 162157, 4650 }, .{ 162160, 3255 }, .{ 162162, 3427 }, .{ 162164, 3718 } }, .plane_sha256 = "1e37e698e48a2f482ac51959164e0f69ad5c759f0c0a36df596aea5bda040aee" },
    .{ .family = "PAN", .pages = .{ .{ 162166, 4609 }, .{ 162169, 4577 }, .{ 162172, 4560 }, .{ 162175, 3824 }, .{ 162177, 3672 }, .{ 162179, 3590 }, .{ 162181, 2013 } }, .plane_sha256 = "7c09f4569c49e80ebd20c6b4505024665623f6e9fe88598fd0e54c67958eed05" },
    .{ .family = "SHU", .pages = .{ .{ 162182, 4998 }, .{ 162185, 5261 }, .{ 162188, 5069 }, .{ 162191, 3855 }, .{ 162193, 5323 }, .{ 162196, 3384 }, .{ 162198, 3244 } }, .plane_sha256 = "6cc402447953d6a071291223c2fcfed4e183e0ec31aac55e196d204aef7e2c82" },
    .{ .family = "TEO", .pages = .{ .{ 162200, 5227 }, .{ 162203, 4917 }, .{ 162206, 5342 }, .{ 162209, 4228 }, .{ 162212, 5596 }, .{ 162215, 3514 }, .{ 162217, 3348 } }, .plane_sha256 = "2cbd7ed4fe68d17b43f75cd7a9e2b0295f6c0615800c941853e89246019e947e" },
};

pub const FamilyArt = struct {
    name: []const u8,
    pose_offsets: []usize,
    raw: []const u8,
    palette: [32]u16,
    pages: [ic_pages][]const u8 = undefined,
    first_cell: usize = 0,
};

fn bytes(raw: []const u8, off: usize, len: usize) ![]const u8 {
    if (off > raw.len or len > raw.len - off) return error.TruncatedArtRecord;
    return raw[off..][0..len];
}

fn readPalette(comptime len: usize, raw: []const u8, offset: usize) ![len]u16 {
    const data = try bytes(raw, offset, len * 2);
    var palette: [len]u16 = undefined;
    for (&palette, 0..) |*entry, i| entry.* = std.mem.readInt(u16, data[i * 2 ..][0..2], .little);
    return palette;
}

pub fn describeFamily(allocator: std.mem.Allocator, raw: []const u8, family: duels.Family) !FamilyArt {
    const poses = try duels.readU16(raw, family.context);
    const table = try duels.pointer(raw, family.context + 16);
    const palette_table = try duels.pointer(raw, family.context + 12);
    const offsets = try allocator.alloc(usize, poses);
    for (offsets, 0..) |*offset, i| offset.* = try duels.pointer(raw, table + 4 * i);
    return .{
        .name = family.name,
        .pose_offsets = offsets,
        .raw = raw,
        .palette = try readPalette(32, raw, try duels.pointer(raw, palette_table)),
    };
}

pub fn loadPages(art: *FamilyArt, io: std.Io, allocator: std.mem.Allocator, image: anytype) !void {
    const source = for (page_sources) |s| {
        if (std.mem.eql(u8, art.name, s.family)) break s;
    } else return error.UnknownIcFamily;
    var sha = std.crypto.hash.sha2.Sha256.init(.{});
    for (&art.pages, source.pages) |*page, entry| {
        const lba, const file_size = entry;
        const packed_bytes = try image.extract(io, allocator, lba, file_size);
        defer allocator.free(packed_bytes);
        page.* = try lzss.decodeContainerStrict(allocator, packed_bytes);
        if (page.len != plane_size) return error.InvalidIcPageSize;
        for (page.*) |index| if (index >= art.palette.len) return error.InvalidIcPaletteIndex;
        sha.update(page.*);
    }
    const digest = std.fmt.bytesToHex(sha.finalResult(), .lower);
    if (!std.mem.eql(u8, &digest, source.plane_sha256)) {
        std.log.err("IC_{s} planes: expected SHA-256 {s}, got {s}", .{ art.name, source.plane_sha256, digest });
        return error.IcPlaneDigestMismatch;
    }
}

fn rgba(word: u16, visible: bool) Pixel {
    return .{
        @intCast((word & 31) * 255 / 31),
        @intCast(((word >> 5) & 31) * 255 / 31),
        @intCast(((word >> 10) & 31) * 255 / 31),
        if (visible) 255 else 0,
    };
}

const Piece = struct {
    x: i32,
    y: i32,
    page: u8,
    u: usize,
    v: usize,
    width: usize,
    height: usize,
    flip: bool,

    fn decode(raw: []const u8, anchor: []const u8) !Piece {
        const piece: Piece = .{
            .x = 56 + @as(i32, raw[0]) - anchor[0],
            .y = 72 + @as(i32, raw[1]) - anchor[1],
            .page = raw[2],
            .u = @as(usize, raw[3] & 15) * 8,
            .v = @as(usize, raw[3] >> 4) * 8,
            .width = @as(usize, raw[4]) + 1,
            .height = @as(usize, raw[5]) + 1,
            .flip = raw[7] & 2 != 0,
        };
        if (piece.page >= ic_pages or piece.u + piece.width > plane_side or
            piece.v + piece.height > plane_side or raw[7] & ~@as(u8, 2) != 0)
            return error.InvalidDrawPiece;
        return piece;
    }
};

pub fn drawPose(art: FamilyArt, pose: usize, dest: []Pixel, stride: usize) !void {
    const off = art.pose_offsets[pose];
    const header = try bytes(art.raw, off, 8);
    for (0..header[0]) |i| {
        const p = try Piece.decode(try bytes(art.raw, off + 8 + 8 * i, 8), header[4..6]);
        for (0..p.height) |y| {
            const dy = p.y + @as(i32, @intCast(y));
            if (dy < 0 or dy >= pose_height) continue;
            for (0..p.width) |x| {
                const dx = p.x + @as(i32, @intCast(x));
                if (dx < 0 or dx >= pose_width) continue;
                const sx = p.u + if (p.flip) p.width - 1 - x else x;
                const index = art.pages[p.page][(p.v + y) * plane_side + sx];
                // IC alpha is binary and keyed on index, not the colour word.
                if (index != 0) dest[@as(usize, @intCast(dy)) * stride + @as(usize, @intCast(dx))] = rgba(art.palette[index], true);
            }
        }
    }
}

fn addiuOffset(raw: []const u8, at: usize) !usize {
    const insn = try duels.word(raw, at);
    if (insn >> 26 != 9) return error.InvalidGaugePointer;
    const immediate: i16 = @bitCast(@as(u16, @truncate(insn)));
    return @intCast(0x10000 + @as(i32, immediate));
}

pub const Gauge = struct {
    pixels: []const Pixel,
    rows: [2]u32,
};

pub fn decodeGauge(allocator: std.mem.Allocator, raw: []const u8) !Gauge {
    // 0x800819EC: third embedded page, uploaded as 64x128 VRAM words.
    // 0x80081A88: the separate 256-word band palette, not the SKY CLUT.
    const plane = (try lzss.decodeContainer(allocator, raw, try addiuOffset(raw, 0x19EC))).output;
    defer allocator.free(plane);
    if (plane.len != plane_size) return error.InvalidGaugePageSize;
    const palette = try readPalette(256, raw, try addiuOffset(raw, 0x1A88));
    const table = try addiuOffset(raw, 0x8B40);
    var rows: [2]u32 = undefined;
    for (&rows, 0..) |*row, side| {
        const off = table + side * 32;
        row.* = try duels.word(raw, off + 4);
        if (row.* > 96 or row.* % 32 != 0) return error.InvalidGaugeUv;
        const expected = [_]u32{ 0, row.*, 128, row.*, 0, row.* + 32, 128, row.* + 32 };
        for (expected, 0..) |uv, i| if (try duels.word(raw, off + i * 4) != uv) return error.InvalidGaugeUv;
    }
    const pixels = try allocator.alloc(Pixel, plane.len);
    for (plane, pixels) |index, *pixel| {
        const word = palette[index];
        pixel.* = rgba(word, word != 0);
    }
    return .{ .pixels = pixels, .rows = rows };
}
