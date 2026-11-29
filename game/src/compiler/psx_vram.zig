//! Offline 1024x512x16-bit PS1 VRAM model matching `kit/tools/psx_vram.py`.
//! Supports rectangular word uploads, 4-bit / 8-bit / 16-bit texpage
//! addressing, and CLUT word lookups.
const std = @import("std");

pub const vram_w: usize = 1024;
pub const vram_h: usize = 512;

pub const ColorMode = enum(u2) {
    tp_4bit = 0,
    tp_8bit = 1,
    tp_16bit = 2,
};

pub const Error = error{
    VramOutOfBounds,
    UploadShort,
    InvalidTexpage,
    InvalidClut,
    OutOfMemory,
};

pub const PsxVram = struct {
    words: []u16,

    pub fn init(allocator: std.mem.Allocator) Error!PsxVram {
        const words = try allocator.alloc(u16, vram_w * vram_h);
        @memset(words, 0);
        return .{ .words = words };
    }

    pub fn deinit(self: *PsxVram, allocator: std.mem.Allocator) void {
        allocator.free(self.words);
    }

    pub fn getWord(self: *const PsxVram, x: usize, y: usize) u16 {
        std.debug.assert(x < vram_w and y < vram_h);
        return self.words[y * vram_w + x];
    }

    pub fn setWord(self: *PsxVram, x: usize, y: usize, w: u16) void {
        std.debug.assert(x < vram_w and y < vram_h);
        self.words[y * vram_w + x] = w;
    }

    /// Copy `w * h` little-endian 16-bit words from `data` into VRAM at `(x, y)`.
    pub fn uploadRect(self: *PsxVram, x: usize, y: usize, w: usize, h: usize, data: []const u8) Error!void {
        if (x > vram_w or w > vram_w - x or y > vram_h or h > vram_h - y) {
            return error.VramOutOfBounds;
        }
        const need = w * h * 2;
        if (data.len < need) return error.UploadShort;
        for (0..h) |row| {
            const dst_row = self.words[(y + row) * vram_w + x ..][0..w];
            const src_row = data[row * w * 2 ..][0 .. w * 2];
            for (dst_row, 0..) |*dst, col| {
                dst.* = std.mem.readInt(u16, src_row[col * 2 ..][0..2], .little);
            }
        }
    }

    /// Raw texel at texture-local `(u, v)`: 16-bit returns the RGB555 word;
    /// 4-bit and 8-bit return the palette index.
    pub fn sampleTexel(self: *const PsxVram, texpage: u16, u: usize, v: usize) u16 {
        const base = texpageBase(texpage);
        if (base.mode == .tp_16bit) {
            return self.getWord(base.bx + u, base.by + v);
        }
        const div: usize = if (base.mode == .tp_4bit) 4 else 2;
        const w = self.getWord(base.bx + u / div, base.by + v);
        if (base.mode == .tp_4bit) {
            const shift: u4 = @intCast((u % 4) * 4);
            return (w >> shift) & 0xF;
        }
        const shift: u4 = @intCast((u % 2) * 8);
        return (w >> shift) & 0xFF;
    }
};

pub const TexpageBase = struct {
    bx: usize,
    by: usize,
    mode: ColorMode,
};

pub fn texpageBase(texpage: u16) TexpageBase {
    const mode_raw: u2 = @intCast((texpage >> 7) & 0x3);
    return .{
        .bx = @as(usize, texpage & 0xF) * 64,
        .by = if (texpage & 0x10 != 0) 256 else 0,
        .mode = @fromBackingInt(@intCast(mode_raw)),
    };
}

pub fn texpageEncode(bx: usize, by: usize, mode: ColorMode) Error!u16 {
    if (bx % 64 != 0 or bx >= vram_w) return error.InvalidTexpage;
    if (by != 0 and by != 256) return error.InvalidTexpage;
    return @intCast(((bx / 64) & 0xF) | (if (by == 256) @as(usize, 0x10) else 0) | (@as(usize, @backingInt(mode)) << 7));
}

pub fn clutEncode(cx: usize, cy: usize) Error!u16 {
    if (cx % 16 != 0 or cx >= vram_w or cy >= vram_h) return error.InvalidClut;
    return @intCast(((cx / 16) & 0x3F) | ((cy & 0x1FF) << 6));
}

test "vram 8bit and 4bit uploads and texel sampling" {
    const allocator = std.testing.allocator;
    var vram = try PsxVram.init(allocator);
    defer vram.deinit(allocator);

    // 8-bit upload at non-zero base_x=320, base_y=256 (two texels per word)
    const bytes_8 = [_]u8{ 0x12, 0x34, 0xAB, 0xCD };
    try vram.uploadRect(320, 256, 2, 1, &bytes_8);
    const tp8 = try texpageEncode(320, 256, .tp_8bit);
    try std.testing.expectEqual(@as(u16, 0x12), vram.sampleTexel(tp8, 0, 0));
    try std.testing.expectEqual(@as(u16, 0x34), vram.sampleTexel(tp8, 1, 0));
    try std.testing.expectEqual(@as(u16, 0xAB), vram.sampleTexel(tp8, 2, 0));
    try std.testing.expectEqual(@as(u16, 0xCD), vram.sampleTexel(tp8, 3, 0));

    // 4-bit upload at base_x=960, base_y=0 (four texels per word)
    const bytes_4 = [_]u8{ 0x5A, 0xF1 };
    try vram.uploadRect(960, 0, 1, 1, &bytes_4);
    const tp4 = try texpageEncode(960, 0, .tp_4bit);
    try std.testing.expectEqual(@as(u16, 0xA), vram.sampleTexel(tp4, 0, 0));
    try std.testing.expectEqual(@as(u16, 0x5), vram.sampleTexel(tp4, 1, 0));
    try std.testing.expectEqual(@as(u16, 0x1), vram.sampleTexel(tp4, 2, 0));
    try std.testing.expectEqual(@as(u16, 0xF), vram.sampleTexel(tp4, 3, 0));

    // 16-bit upload
    try vram.uploadRect(64, 0, 1, 1, &[_]u8{ 0x34, 0x12 });
    const tp16 = try texpageEncode(64, 0, .tp_16bit);
    try std.testing.expectEqual(@as(u16, 0x1234), vram.sampleTexel(tp16, 0, 0));
}
