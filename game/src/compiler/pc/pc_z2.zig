//! Suikoden PC `0x7A` LZSS (`ZDD.DLL!ZddDecodeZDC`), `"Z2"` indexed images
//! (`.ZIM`/`.ZIC`), `"~A"` multi-frame archives (`.ZAC`), and `.ZDC` battle
//! sprite/animation/script descriptors (`GSWIN.DLL` @ `0x1007a52d..0x1007a876`).
const std = @import("std");
const Pixel = @import("compiler_shared").rgba_png.Pixel;

pub const lzss_magic: u8 = 0x7A;
pub const xor_key: u8 = 0x50;

/// Decompress a `0x7A` LZSS stream (`ZDD.DLL!ZddDecodeZDC` @ `0x10005830`).
/// Enforces exact output length AND 100% input consumption.
pub fn decodeZ7a(allocator: std.mem.Allocator, data: []const u8) ![]u8 {
    if (data.len < 4 or data[0] != lzss_magic) return error.InvalidZ7aMagic;
    const expected: usize = (@as(usize, data[1]) << 16) | (@as(usize, data[2]) << 8) | data[3];
    if (expected > 32 * 1024 * 1024) return error.Z7aOutputTooLarge;

    const out = try allocator.alloc(u8, expected);
    errdefer allocator.free(out);

    var out_pos: usize = 0;
    var pos: usize = 4;
    while (pos < data.len and out_pos < expected) {
        const flags = data[pos];
        pos += 1;
        var bit: usize = 8;
        while (bit > 0 and out_pos < expected) {
            bit -= 1;
            if (((flags >> @intCast(bit)) & 1) != 0) {
                if (pos + 1 >= data.len) return error.TruncatedZ7aBackref;
                const b0: usize = data[pos];
                const b1: usize = data[pos + 1];
                pos += 2;
                const dist = ((b0 << 4) | (b1 >> 4)) + 1;
                const length = (b1 & 0x0F) + 3;
                if (dist > out_pos or out_pos + length > expected) return error.Z7aBackrefOutOfBounds;
                const start = out_pos - dist;
                for (0..length) |i| {
                    out[out_pos + i] = out[start + i];
                }
                out_pos += length;
            } else {
                if (pos >= data.len) return error.TruncatedZ7aLiteral;
                out[out_pos] = data[pos] ^ xor_key;
                pos += 1;
                out_pos += 1;
            }
        }
    }
    if (out_pos != expected) return error.Z7aSizeMismatch;
    if (pos != data.len) return error.Z7aPartialConsumption;
    return out;
}

/// Mirror `ZDD.DLL!ZddLoadZDC`: decompress if byte 0 is `0x7A`, otherwise copy raw.
pub fn loadZdcBuffer(allocator: std.mem.Allocator, data: []const u8) ![]u8 {
    if (data.len > 0 and data[0] == lzss_magic) return decodeZ7a(allocator, data);
    return allocator.dupe(u8, data);
}

/// Decode one PS1-order `0BBBBBGGGGGRRRRR` word per `ZDD.DLL!ZddCreatePalet+0x80`.
pub fn decodeZ2Color(word: u16, index: usize, transparent_index0: bool) Pixel {
    const a: u8 = if (index == 0 and transparent_index0) 0 else 255;
    if (word == 0) return .{ 0, 0, 0, a };
    const r: u8 = @intCast(((word & 0x1F) << 3) | 7);
    const g: u8 = @intCast((((word >> 5) & 0x1F) << 3) | 7);
    const b: u8 = @intCast((((word >> 10) & 0x1F) << 3) | 7);
    return .{ r, g, b, a };
}

pub const Palette = struct {
    len: u16,
    entries: [256]Pixel,
};

pub const Z2Frame = struct {
    tex_w: u16,
    tex_h: u16,
    disp_w: u16,
    disp_h: u16,
    ncols: u16,
    palette: ?Palette,
    indices: []const u8,

    pub fn renderRgba(self: Z2Frame, allocator: std.mem.Allocator, transparent_index0: bool) ![]Pixel {
        const count: usize = @as(usize, self.tex_w) * self.tex_h;
        if (self.indices.len != count) return error.InvalidZ2PixelCount;
        const pixels = try allocator.alloc(Pixel, count);
        if (self.palette) |pal| {
            for (self.indices, pixels) |ci, *px| {
                if (ci < pal.len) {
                    var c = pal.entries[ci];
                    if (!transparent_index0) c[3] = 255;
                    px.* = c;
                } else {
                    px.* = .{ 0, 0, 0, if (ci == 0 and transparent_index0) 0 else 255 };
                }
            }
        } else {
            for (self.indices, pixels) |v, *px| {
                px.* = .{ v, v, v, 255 };
            }
        }
        return pixels;
    }
};

pub fn parseZ2At(buf: []const u8, offset: usize, prev_palette: ?Palette) !struct { frame: Z2Frame, next: usize } {
    if (offset + 12 > buf.len or !std.mem.eql(u8, buf[offset .. offset + 2], "Z2")) return error.InvalidZ2Header;
    const ncols = std.mem.readInt(u16, buf[offset + 2 ..][0..2], .little);
    const tex_w = std.mem.readInt(u16, buf[offset + 4 ..][0..2], .little);
    const tex_h = std.mem.readInt(u16, buf[offset + 6 ..][0..2], .little);
    const disp_w = std.mem.readInt(u16, buf[offset + 8 ..][0..2], .little);
    const disp_h = std.mem.readInt(u16, buf[offset + 10 ..][0..2], .little);
    if (ncols > 256) return error.InvalidZ2PaletteCount;

    const pal_start = offset + 12;
    const pal_end = pal_start + @as(usize, ncols) * 2;
    const pix_end = pal_end + @as(usize, tex_w) * tex_h;
    if (pix_end > buf.len) return error.TruncatedZ2Frame;

    const pal: ?Palette = if (ncols == 0) prev_palette else blk: {
        var p: Palette = .{ .len = ncols, .entries = @splat(.{ 0, 0, 0, 255 }) };
        for (0..ncols) |i| {
            const word = std.mem.readInt(u16, buf[pal_start + i * 2 ..][0..2], .little);
            p.entries[i] = decodeZ2Color(word, i, true);
        }
        break :blk p;
    };

    return .{
        .frame = .{
            .tex_w = tex_w,
            .tex_h = tex_h,
            .disp_w = disp_w,
            .disp_h = disp_h,
            .ncols = ncols,
            .palette = pal,
            .indices = buf[pal_end..pix_end],
        },
        .next = pix_end,
    };
}

pub const OwnedZ2 = struct {
    backing: []u8,
    frame: Z2Frame,

    pub fn deinit(self: OwnedZ2, allocator: std.mem.Allocator) void {
        allocator.free(self.backing);
    }
};

pub fn decodeZ2(allocator: std.mem.Allocator, data: []const u8) !OwnedZ2 {
    const buf = try loadZdcBuffer(allocator, data);
    errdefer allocator.free(buf);
    const parsed = try parseZ2At(buf, 0, null);
    if (parsed.next != buf.len) return error.TrailingZ2Bytes;
    return .{ .backing = buf, .frame = parsed.frame };
}

pub const OwnedZac = struct {
    backing: []u8,
    frames: []Z2Frame,

    pub fn deinit(self: OwnedZac, allocator: std.mem.Allocator) void {
        allocator.free(self.frames);
        allocator.free(self.backing);
    }
};

pub fn decodeZac(allocator: std.mem.Allocator, data: []const u8) !OwnedZac {
    const buf = try loadZdcBuffer(allocator, data);
    errdefer allocator.free(buf);
    if (buf.len < 4) return error.TruncatedZac;

    if (std.mem.eql(u8, buf[0..2], "Z2")) {
        const parsed = try parseZ2At(buf, 0, null);
        if (parsed.next != buf.len) return error.TrailingZacBytes;
        const frames = try allocator.alloc(Z2Frame, 1);
        frames[0] = parsed.frame;
        return .{ .backing = buf, .frames = frames };
    }
    if (!std.mem.eql(u8, buf[0..2], "~A")) return error.InvalidZacMagic;

    const count = std.mem.readInt(u16, buf[2..4], .little);
    const frames = try allocator.alloc(Z2Frame, count);
    errdefer allocator.free(frames);

    var off: usize = 4;
    var prev_pal: ?Palette = null;
    for (0..count) |i| {
        const parsed = try parseZ2At(buf, off, prev_pal);
        frames[i] = parsed.frame;
        prev_pal = parsed.frame.palette;
        off = parsed.next;
    }
    if (off != buf.len) return error.TrailingZacBytes;
    return .{ .backing = buf, .frames = frames };
}

pub const ZdcFrameRecord = struct {
    anchor_x: u16,
    anchor_y: u16,
    extra0: u8,
    extra1: u8,
};

pub const OwnedZdc = struct {
    backing: []u8,
    name: []const u8,
    frame_count: u32,
    anim_count: u32,
    script_count: u32,
    frames: []ZdcFrameRecord,
    animations: [][]const u8,
    scripts: [][]const u8,

    pub fn deinit(self: OwnedZdc, allocator: std.mem.Allocator) void {
        allocator.free(self.scripts);
        allocator.free(self.animations);
        allocator.free(self.frames);
        allocator.free(self.backing);
    }
};

pub fn decodeZdcDescriptor(allocator: std.mem.Allocator, data: []const u8) !OwnedZdc {
    const buf = try loadZdcBuffer(allocator, data);
    errdefer allocator.free(buf);
    if (buf.len < 0x14) return error.TruncatedZdcHeader;

    const name = std.mem.trimEnd(u8, buf[0..4], "\x00");
    const nframes = std.mem.readInt(u32, buf[4..8], .little);
    const nanims = std.mem.readInt(u32, buf[8..12], .little);
    const frame_tbl_bytes = std.mem.readInt(u32, buf[12..16], .little);
    const nscripts = std.mem.readInt(u32, buf[16..20], .little);
    if (frame_tbl_bytes != nframes * 20) return error.InvalidZdcFrameTable;

    const off_tbl: usize = 0x14 + frame_tbl_bytes;
    if (off_tbl + (@as(usize, nanims) + 1) * 4 > buf.len) return error.TruncatedZdcAnimTable;

    const frames = try allocator.alloc(ZdcFrameRecord, nframes);
    errdefer allocator.free(frames);
    for (0..nframes) |i| {
        const o = 0x14 + i * 20;
        frames[i] = .{
            .anchor_x = @as(u16, buf[o + 16]) * 2,
            .anchor_y = @as(u16, buf[o + 17]) * 2,
            .extra0 = buf[o + 18],
            .extra1 = buf[o + 19],
        };
    }

    const anim_data_start = off_tbl + (@as(usize, nanims) + 1) * 4;
    const anim_total = std.mem.readInt(u32, buf[off_tbl + @as(usize, nanims) * 4 ..][0..4], .little);
    const sec3_start = anim_data_start + anim_total;
    if (sec3_start > buf.len) return error.TruncatedZdcAnimData;

    const animations = try allocator.alloc([]const u8, nanims);
    errdefer allocator.free(animations);
    for (0..nanims) |i| {
        const a0 = std.mem.readInt(u32, buf[off_tbl + i * 4 ..][0..4], .little);
        const a1 = std.mem.readInt(u32, buf[off_tbl + (i + 1) * 4 ..][0..4], .little);
        if (a1 < a0 or anim_data_start + a1 > sec3_start) return error.InvalidZdcAnimOffset;
        animations[i] = buf[anim_data_start + a0 .. anim_data_start + a1];
    }

    const scripts = try allocator.alloc([]const u8, nscripts);
    errdefer allocator.free(scripts);
    if (nscripts == 0) {
        if (sec3_start != buf.len) return error.TrailingZdcBytes;
    } else {
        if (sec3_start + (@as(usize, nscripts) + 1) * 4 > buf.len) return error.TruncatedZdcScriptTable;
        const script_data_start = sec3_start + (@as(usize, nscripts) + 1) * 4;
        const script_total = std.mem.readInt(u32, buf[sec3_start + @as(usize, nscripts) * 4 ..][0..4], .little);
        if (script_data_start + script_total != buf.len) return error.InvalidZdcScriptEnd;
        for (0..nscripts) |i| {
            const s0 = std.mem.readInt(u32, buf[sec3_start + i * 4 ..][0..4], .little);
            const s1 = std.mem.readInt(u32, buf[sec3_start + (i + 1) * 4 ..][0..4], .little);
            if (s1 < s0 or script_data_start + s1 > buf.len) return error.InvalidZdcScriptOffset;
            scripts[i] = buf[script_data_start + s0 .. script_data_start + s1];
        }
    }

    return .{
        .backing = buf,
        .name = name,
        .frame_count = nframes,
        .anim_count = nanims,
        .script_count = nscripts,
        .frames = frames,
        .animations = animations,
        .scripts = scripts,
    };
}

test "decodeZ7a handles overlapping backreferences and rejects partial consumption" {
    const allocator = std.testing.allocator;
    const stream = [_]u8{ 0x7A, 0x00, 0x00, 0x06, 0x40, 'A' ^ 0x50, 0x00, 0x02 };
    const decoded = try decodeZ7a(allocator, &stream);
    defer allocator.free(decoded);
    try std.testing.expectEqualStrings("AAAAAA", decoded);

    const extra = stream ++ [_]u8{0x00};
    try std.testing.expectError(error.Z7aPartialConsumption, decodeZ7a(allocator, &extra));
    try std.testing.expectError(error.TruncatedZ7aBackref, decodeZ7a(allocator, stream[0 .. stream.len - 1]));
}

test "decodeZ2Color matches ZddCreatePalet PS1 BGR555 order and index-0 transparency" {
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, decodeZ2Color(0x0000, 0, true));
    try std.testing.expectEqual(Pixel{ 255, 7, 7, 255 }, decodeZ2Color(0x001F, 1, true));
    try std.testing.expectEqual(Pixel{ 7, 255, 7, 255 }, decodeZ2Color(0x03E0, 2, true));
    try std.testing.expectEqual(Pixel{ 7, 7, 255, 255 }, decodeZ2Color(0x7C00, 3, true));
}

test "decodeZac carries palette across ncols=0 frames" {
    const allocator = std.testing.allocator;
    // ~A count=2, frame0: 2x1 ncols=2, frame1: 2x1 ncols=0
    const raw = [_]u8{
        '~',  'A',  2,    0,
        'Z',  '2',  2,    0,
        2,    0,    1,    0,
        2,    0,    1,    0,
        0x00, 0x00, 0x1F, 0x00,
        0,    1,    'Z',  '2',
        0,    0,    2,    0,
        1,    0,    2,    0,
        1,    0,    1,    0,
    };
    const zac = try decodeZac(allocator, &raw);
    defer zac.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 2), zac.frames.len);
    const px = try zac.frames[1].renderRgba(allocator, true);
    defer allocator.free(px);
    try std.testing.expectEqual(Pixel{ 255, 7, 7, 255 }, px[0]);
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, px[1]);
}
