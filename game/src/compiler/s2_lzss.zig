//! Suikoden II (`SLUS_009.58 @0x80075D04`) compressed container decoder.
//!
//! Container layout: `[u32 LE comp_len][u8 mode][comp_len bytes payload]`.
//! - `mode == 0` (`0x80075F58`): exact Suikoden I LZSS (`lzss.decodeStrict`).
//! - `mode == 1` (`0x80075DE0`): 4 KiB (`0x1000`) history ring (write index
//!   starting at 1), MSB-first flag bits (`mask` starts at `0x80`, shifts
//!   right by 1, wraps to `0x80` and reloads `bitbuf` after consuming a
//!   token's bytes). Bit 1 = 1 literal byte; bit 0 = big-endian 16-bit word
//!   `(b0 << 8) | b1` where `ref = word >> 4` (`ref == 0` stops cleanly) and
//!   `length = (word & 0x0F) + 2`.
//!
//! Enforces 100% consumption of the declared `comp_len` bytes on both modes.

const std = @import("std");
const lzss = @import("lzss.zig");

pub const hist_mode1_size: usize = 0x1000;

pub const Error = error{
    Truncation,
    TrailingBytes,
    UnsupportedMode,
};

pub const Decoded = struct {
    output: []u8,
    consumed: usize,
};

pub const Container = struct {
    output: []u8,
    used: usize,
    mode: u8,
};

/// Direct port of `SLUS_009.58 @0x80075DE0` (mode 1).
pub fn decodeMode1(allocator: std.mem.Allocator, payload: []const u8) (Error || std.mem.Allocator.Error)!Decoded {
    const n = payload.len;
    var hist: [hist_mode1_size]u8 = @splat(0);
    var hpos: usize = 1;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    if (n == 0) return .{ .output = try out.toOwnedSlice(allocator), .consumed = 0 };
    var pos: usize = 0;
    var bitbuf: u8 = payload[pos];
    pos += 1;
    var mask: u8 = 0x80;

    while (true) {
        const bit = (bitbuf & mask) != 0;
        mask >>= 1;
        if (mask == 0) mask = 0x80;

        if (bit) {
            if (pos >= n) return error.Truncation;
            const ch = payload[pos];
            pos += 1;
            if (mask == 0x80 and pos < n) {
                bitbuf = payload[pos];
                pos += 1;
            }
            try out.append(allocator, ch);
            hist[hpos] = ch;
            hpos = (hpos + 1) & 0xFFF;
        } else {
            if (pos + 2 > n) return error.Truncation;
            const b0 = payload[pos];
            const b1 = payload[pos + 1];
            pos += 2;
            if (mask == 0x80 and pos < n) {
                bitbuf = payload[pos];
                pos += 1;
            }
            const word: u16 = (@as(u16, b0) << 8) | @as(u16, b1);
            const ref: usize = @as(usize, word >> 4);
            if (ref == 0) return .{ .output = try out.toOwnedSlice(allocator), .consumed = pos };
            const length: usize = @as(usize, word & 0x0F) + 2;
            var i: usize = 0;
            while (i < length) : (i += 1) {
                const ch = hist[(ref + i) & 0xFFF];
                try out.append(allocator, ch);
                hist[hpos] = ch;
                hpos = (hpos + 1) & 0xFFF;
            }
        }
    }
}

/// Decode a `[u32 LE comp_len][u8 mode][payload]` container at `offset`.
pub fn decodeContainer(allocator: std.mem.Allocator, blob: []const u8, offset: usize) (Error || std.mem.Allocator.Error)!Container {
    if (offset + 5 > blob.len) return error.Truncation;
    const comp_len: usize = std.mem.readInt(u32, blob[offset..][0..4], .little);
    const mode = blob[offset + 4];
    const start = offset + 5;
    if (start + comp_len > blob.len) return error.Truncation;
    const payload = blob[start .. start + comp_len];
    const output = switch (mode) {
        0 => lzss.decodeStrict(allocator, payload) catch |err| switch (err) {
            error.Truncation => return error.Truncation,
            error.TrailingBytes => return error.TrailingBytes,
            error.OutOfMemory => return error.OutOfMemory,
        },
        1 => blk: {
            const decoded = try decodeMode1(allocator, payload);
            if (decoded.consumed != payload.len) {
                allocator.free(decoded.output);
                return error.TrailingBytes;
            }
            break :blk decoded.output;
        },
        else => return error.UnsupportedMode,
    };
    return .{ .output = output, .used = 5 + comp_len, .mode = mode };
}

test "mode 1 decodes literals, overlapping matches, and ref==0 terminator" {
    const payload = [_]u8{ 0xC0, 'A', 'B', 0x00, 0x11, 0x00, 0x00 };
    var blob: [5 + payload.len]u8 = undefined;
    std.mem.writeInt(u32, blob[0..4], @intCast(payload.len), .little);
    blob[4] = 1;
    @memcpy(blob[5..], &payload);

    const container = try decodeContainer(std.testing.allocator, &blob, 0);
    defer std.testing.allocator.free(container.output);
    try std.testing.expectEqual(@as(usize, blob.len), container.used);
    try std.testing.expectEqual(@as(u8, 1), container.mode);
    try std.testing.expectEqualStrings("ABABA", container.output);
}

test "mode 0 dispatches directly to Suikoden I LZSS" {
    const stream = [_]u8{ 0x00, 'S', 'U', 'I', 'K', 'O', 'D', 'E', 'N' };
    var blob: [5 + stream.len]u8 = undefined;
    std.mem.writeInt(u32, blob[0..4], @intCast(stream.len), .little);
    blob[4] = 0;
    @memcpy(blob[5..], &stream);

    const container = try decodeContainer(std.testing.allocator, &blob, 0);
    defer std.testing.allocator.free(container.output);
    try std.testing.expectEqual(@as(usize, blob.len), container.used);
    try std.testing.expectEqual(@as(u8, 0), container.mode);
    try std.testing.expectEqualStrings("SUIKODEN", container.output);
}

test "rejects unsupported mode, truncated payload, and trailing bytes" {
    const bad_mode = [_]u8{ 1, 0, 0, 0, 2, 0x00 };
    try std.testing.expectError(error.UnsupportedMode, decodeContainer(std.testing.allocator, &bad_mode, 0));

    const trunc = [_]u8{ 1, 0, 0, 0, 1, 0x80 };
    try std.testing.expectError(error.Truncation, decodeContainer(std.testing.allocator, &trunc, 0));

    // Mode 1 stream terminating early with 1 unconsumed trailing byte.
    const trailing = [_]u8{ 4, 0, 0, 0, 1, 0x00, 0x00, 0x00, 0xFF };
    try std.testing.expectError(error.TrailingBytes, decodeContainer(std.testing.allocator, &trailing, 0));
}
