//! Strict LZSS decoder -- the Zig port of `kit/tools/lzss.py` v2.0.0, the
//! canonical implementation of `text_decode_stream @0x800C3144` (MAIN.EXE,
//! load base 0x800C0800). The Python decoder stays the reference oracle;
//! `make test-disc-compiler` replays the golden fixtures
//! (`kit/tests/fixtures/lzss/manifest.zon`).
//!
//! Hardware contract (verified instruction-by-instruction; lzss.py carries
//! the disassembly evidence):
//! - Flag bytes, LSB-first, each ORed with 0xFF00; bit 0 is tested, the
//!   word shifts right, and when bit 8 (0x100) clears the next flag byte
//!   loads.
//! - Flag 0: literal -- one input byte to output and history.
//! - Flag 1: control byte t0:
//!     t0 < 0x80    2-byte match: (t0>>2)+3 bytes copied do-while-style
//!                  from the 10-bit ABSOLUTE history index
//!                  t1 | ((t0 & 3) << 8);
//!     0x80..0xBF   1-byte match: ((t0&0x30)>>4)+2 bytes from the relative
//!                  index (hpos - (t0 & 0x0F)) & 0x3FF;
//!     t0 >= 0xC0   LITERAL RUN: (t0&0x3F)+8 FRESH input bytes (lbu every
//!                  iteration, no bounds check -- NOT RLE).
//! - History: 0x400 bytes, fully zeroed offline (hardware zeroes
//!   [0, 0x3E0); the last 32 bytes keep unknowable stale RAM); the write
//!   index starts at 0x3DE and wraps with & 0x3FF.
//!
//! Strictness (the AGENTS.md consumption contract): input ending MID-TOKEN
//! is `error.Truncation`; a stream ending exactly at a token boundary with
//! flag bits remaining stops cleanly, which is how every real game blob
//! terminates. There is no silent partial success: production callers use
//! `decodeStrict` / `decodeContainerStrict`, whose full-consumption checks
//! exist precisely because a decoder that returns the right size while
//! leaving input unconsumed produces wrong pixels.

const std = @import("std");

pub const hist_size: usize = 0x400;
/// Hardware write-index init (`ori $a3,$zero,0x3DE`).
pub const hist_start: usize = 0x3DE;

pub const Error = error{
    /// Input ends mid-token: control/offset byte missing, literal run short.
    Truncation,
    /// Strict decode finished with unconsumed input bytes remaining.
    TrailingBytes,
};

pub const Decoded = struct {
    output: []u8,
    consumed: usize,
};

pub const Container = struct {
    output: []u8,
    used: usize,
};

fn finish(allocator: std.mem.Allocator, out: *std.ArrayList(u8), consumed: usize) std.mem.Allocator.Error!Decoded {
    return .{ .output = try out.toOwnedSlice(allocator), .consumed = consumed };
}

/// Shared core. `strict = false` (exploratory candidate scanning only)
/// stops at a mid-token shortage and returns the partial output; production
/// callers always use the strict entry points.
fn decodeImpl(allocator: std.mem.Allocator, payload: []const u8, strict: bool, rle_zero_runs: bool) (Error || std.mem.Allocator.Error)!Decoded {
    const n = payload.len;
    var hist: [hist_size]u8 = @splat(0);
    var hpos: usize = hist_start;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var pos: usize = 0;

    if (n == 0) return finish(allocator, &out, 0);
    var t2: u32 = @as(u32, payload[0]) | 0xFF00;
    pos = 1;
    if (pos >= n) return finish(allocator, &out, pos);

    while (true) {
        if (pos >= n) {
            // Token boundary, flag bits remain: clean stop. (Hardware would
            // fetch OOB for a pending bit; unknowable offline, no output
            // effect. All real game blobs terminate exactly this way.)
            return finish(allocator, &out, pos);
        }
        if (t2 & 1 != 0) {
            // flag=1: control byte (hardware loads with no bounds check).
            const t0 = payload[pos];
            pos += 1;
            if (t0 < 0x80) {
                // 2-byte absolute match; copies (t0>>2)+3 (do-while).
                if (pos >= n) {
                    if (strict) return error.Truncation;
                    return finish(allocator, &out, pos);
                }
                const t1 = payload[pos];
                pos += 1;
                const length: usize = (@as(usize, t0) >> 2) + 3;
                const offset: usize = (@as(usize, t1) | (@as(usize, t0 & 3) << 8)) & 0x3FF;
                try copyMatch(allocator, &out, &hist, &hpos, offset, length);
            } else if (t0 < 0xC0) {
                // 1-byte relative match; copies ((t0&0x30)>>4)+2.
                const length: usize = @as(usize, (t0 & 0x30) >> 4) + 2;
                const offset: usize = (hpos -% (t0 & 0x0F)) & 0x3FF;
                try copyMatch(allocator, &out, &hist, &hpos, offset, length);
            } else if (rle_zero_runs) {
                // SadNES cITy Italian RLE extension (MAIN.EXE 0x80168300..0x801683F0):
                // when bit 31 of the container length header is set, control >= 0xC0
                // emits (t0 & 0x3F) + 2 zero bytes without updating the history ring.
                const length: usize = @as(usize, t0 & 0x3F) + 2;
                try out.appendNTimes(allocator, 0, length);
            } else {
                // LITERAL RUN: (t0&0x3F)+8 fresh input bytes (not RLE).
                const length: usize = @as(usize, t0 & 0x3F) + 8;
                if (pos + length > n) {
                    if (strict) return error.Truncation;
                    return finish(allocator, &out, pos);
                }
                var i: usize = 0;
                while (i < length) : (i += 1) {
                    const b = payload[pos];
                    pos += 1;
                    try out.append(allocator, b);
                    hist[hpos] = b;
                    hpos = (hpos + 1) & 0x3FF;
                }
            }
        } else {
            // flag=0: literal. (Hardware stores before the bounds check; a
            // literal at the last input byte is emitted, then it returns --
            // the top-of-loop check models that stop minus the OOB byte.)
            const b = payload[pos];
            pos += 1;
            try out.append(allocator, b);
            hist[hpos] = b;
            hpos = (hpos + 1) & 0x3FF;
        }

        t2 >>= 1;
        if (t2 & 0x100 != 0) continue;
        if (pos >= n) return finish(allocator, &out, pos); // refill-exact: clean stop
        // Hardware fetches unconditionally here (one OOB byte fetched and
        // discarded when input ends exactly at a refill point).
        t2 = @as(u32, payload[pos]) | 0xFF00;
        pos += 1;
    }
}

fn copyMatch(allocator: std.mem.Allocator, out: *std.ArrayList(u8), hist: []u8, hpos: *usize, start_offset: usize, length: usize) std.mem.Allocator.Error!void {
    var offset = start_offset;
    var i: usize = 0;
    while (i < length) : (i += 1) {
        const b = hist[offset];
        try out.append(allocator, b);
        hist[hpos.*] = b;
        hpos.* = (hpos.* + 1) & 0x3FF;
        offset = (offset + 1) & 0x3FF;
    }
}

/// Decode `payload`. Returns output and bytes consumed. Raises
/// `error.Truncation` if the stream ends mid-token; a well-formed blob
/// consumes 100% of the input.
pub fn decode(allocator: std.mem.Allocator, payload: []const u8) (Error || std.mem.Allocator.Error)!Decoded {
    return decodeImpl(allocator, payload, true, false);
}

/// Decode `payload`, requiring 100% input consumption. Streams ending at a
/// token boundary with flag bits remaining stop cleanly. Production asset
/// code must use this entry point.
pub fn decodeStrict(allocator: std.mem.Allocator, payload: []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    const decoded = try decodeImpl(allocator, payload, true, false);
    if (decoded.consumed != payload.len) {
        allocator.free(decoded.output);
        return error.TrailingBytes;
    }
    return decoded.output;
}

fn decodeStrictRle(allocator: std.mem.Allocator, payload: []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    const decoded = try decodeImpl(allocator, payload, true, true);
    if (decoded.consumed != payload.len) {
        allocator.free(decoded.output);
        return error.TrailingBytes;
    }
    return decoded.output;
}

/// Decode Twisted Phoenix's German PAL LZSS variant (hooked at SLES_005.27
/// 0x800563CC..0x800564D8 for containers whose u32 header is 0x00408000).
fn decodeTwistedPhoenix(allocator: std.mem.Allocator, blob: []const u8, offset: usize) (Error || std.mem.Allocator.Error)!Container {
    const out_size: usize = 0x4000;
    var out = try allocator.alloc(u8, out_size);
    errdefer allocator.free(out);
    var src = offset + 4;
    var dst: usize = 0;
    if (src >= blob.len) return error.Truncation;
    var flags: u16 = @as(u16, blob[src]) | 0xFF00;
    src += 1;
    while (dst < out_size) {
        if ((flags & 0x0100) == 0) {
            if (src >= blob.len) return error.Truncation;
            flags = @as(u16, blob[src]) | 0xFF00;
            src += 1;
        }
        const bit = flags & 1;
        flags >>= 1;
        if (src >= blob.len) return error.Truncation;
        const a3 = blob[src];
        src += 1;
        if (bit == 0) {
            out[dst] = a3;
            dst += 1;
        } else {
            const kind = a3 & 0xC0;
            if (kind == 0x00 or kind == 0x40) {
                const count: usize = @as(usize, a3 & 0x1F) + 3;
                if (src >= blob.len) return error.Truncation;
                const dist: usize = ((@as(usize, a3) << 3) & 0xFF00) | blob[src];
                src += 1;
                if (dist == 0 or dist > dst or dst + count > out_size) return error.Truncation;
                for (0..count) |_| {
                    out[dst] = out[dst - dist];
                    dst += 1;
                }
            } else if (kind == 0x80) {
                const count: usize = @as(usize, a3 >> 4) - 6;
                const dist: usize = a3 & 0x0F;
                if (dist == 0 or dist > dst or dst + count > out_size) return error.Truncation;
                for (0..count) |_| {
                    out[dst] = out[dst - dist];
                    dst += 1;
                }
            } else {
                const count: usize = @as(usize, a3) - 0xB8;
                if (src + count > blob.len or dst + count > out_size) return error.Truncation;
                @memcpy(out[dst..][0..count], blob[src..][0..count]);
                src += count;
                dst += count;
            }
        }
    }
    return .{ .output = out, .used = src - offset };
}

/// Decode a `[u32 LE comp_len][comp_len bytes payload]` container at
/// `offset`. Honors the compressed-length field and requires full
/// consumption of that region. Returns output and `4 + comp_len`.
pub fn decodeContainer(allocator: std.mem.Allocator, blob: []const u8, offset: usize) (Error || std.mem.Allocator.Error)!Container {
    if (offset + 4 > blob.len) return error.Truncation;
    const raw_header = std.mem.readInt(u32, blob[offset..][0..4], .little);
    if (raw_header == 0x00408000) return decodeTwistedPhoenix(allocator, blob, offset);
    const rle_zero_runs = (raw_header & 0x80000000) != 0;
    const comp_len: usize = raw_header & 0x7FFFFFFF;
    const start = offset + 4;
    if (start + comp_len > blob.len) return error.Truncation;
    const output = if (rle_zero_runs)
        try decodeStrictRle(allocator, blob[start .. start + comp_len])
    else
        try decodeStrict(allocator, blob[start .. start + comp_len]);
    return .{ .output = output, .used = 4 + comp_len };
}

/// `decodeContainer` plus the "container ends exactly here" check. Raises
/// `error.TrailingBytes` when the blob is longer than the unit its header
/// declares, so a partial read can never silently become pixels.
pub fn decodeContainerStrict(allocator: std.mem.Allocator, blob: []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    const container = try decodeContainer(allocator, blob, 0);
    if (container.used != blob.len) {
        allocator.free(container.output);
        return error.TrailingBytes;
    }
    return container.output;
}

test "empty payload decodes to nothing" {
    const out = try decodeStrict(std.testing.allocator, &[_]u8{});
    defer std.testing.allocator.free(out);
    try std.testing.expectEqual(@as(usize, 0), out.len);
}

test "lone flag byte is a clean stop" {
    // Flag byte loaded, then input ends: no output, everything consumed.
    const out = try decodeStrict(std.testing.allocator, &.{0x00});
    defer std.testing.allocator.free(out);
    try std.testing.expectEqual(@as(usize, 0), out.len);
}

test "literal only with flag-refill-exact termination" {
    // Eight zero flag bits -> eight literals, then the refill finds the
    // input exhausted: clean stop, 100% consumption.
    const payload = [_]u8{ 0x00, 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H' };
    const out = try decodeStrict(std.testing.allocator, &payload);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("ABCDEFGH", out);
}

test "1-byte relative match copies zeroed history" {
    // Control 0x81: length ((0x81&0x30)>>4)+2 = 2, back 1 -> offset
    // (0x3DE - 1) & 0x3FF; the history is zeroed offline, so two zero bytes.
    const payload = [_]u8{ 0x01, 0x81 };
    const out = try decodeStrict(std.testing.allocator, &payload);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualSlices(u8, &[_]u8{ 0, 0 }, out);
}

test "1-byte relative match can reference a just-written literal" {
    // Literal 'Q' lands at hist[0x3DE]; control 0x81 steps back 1 from
    // hpos 0x3DF onto it.
    const payload = [_]u8{ 0x02, 'Q', 0x81 };
    const out = try decodeStrict(std.testing.allocator, &payload);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("QQQ", out);
}

test "2-byte absolute match uses the 10-bit absolute history index" {
    // Literal 'X' at hist[0x3DE]; control 0x07 -> length (0x07>>2)+3 = 4,
    // offset 0xDE | (3 << 8) = 0x3DE, an absolute index.
    const payload = [_]u8{ 0x02, 'X', 0x07, 0xDE };
    const out = try decodeStrict(std.testing.allocator, &payload);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("XXXXX", out);
}

test "literal run consumes fresh input bytes, not history" {
    // Control 0xC0: (0xC0&0x3F)+8 = 8 fresh bytes.
    const payload = [_]u8{ 0x01, 0xC0, 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h' };
    const out = try decodeStrict(std.testing.allocator, &payload);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("abcdefgh", out);
}

test "longest literal run wraps the history ring" {
    // Control 0xFF: (0x3F)+8 = 71 bytes; hpos runs from 0x3DE past 0x400
    // and wraps. Output is exactly the fresh input.
    var payload: [2 + 71]u8 = undefined;
    payload[0] = 0x01;
    payload[1] = 0xFF;
    for (payload[2..], 0..) |*byte, i| byte.* = @truncate(0x40 + i);
    const out = try decodeStrict(std.testing.allocator, &payload);
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualSlices(u8, payload[2..], out);
}

test "truncated literal run raises" {
    const payload = [_]u8{ 0x01, 0xC0, 'a', 'b' };
    try std.testing.expectError(error.Truncation, decodeStrict(std.testing.allocator, &payload));
}

test "2-byte match with missing offset byte raises" {
    const payload = [_]u8{ 0x01, 0x04 };
    try std.testing.expectError(error.Truncation, decodeStrict(std.testing.allocator, &payload));
}

test "container happy path" {
    const stream = [_]u8{ 0x00, 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H' };
    var blob: [4 + stream.len]u8 = undefined;
    std.mem.writeInt(u32, blob[0..4], @intCast(stream.len), .little);
    @memcpy(blob[4..], &stream);
    const container = try decodeContainer(std.testing.allocator, &blob, 0);
    defer std.testing.allocator.free(container.output);
    try std.testing.expectEqual(@as(usize, blob.len), container.used);
    try std.testing.expectEqualStrings("ABCDEFGH", container.output);
    // The strict variant additionally requires the blob to end here.
    const strict = try decodeContainerStrict(std.testing.allocator, &blob);
    defer std.testing.allocator.free(strict);
    try std.testing.expectEqualStrings("ABCDEFGH", strict);
}

test "container claiming more bytes than available raises" {
    var blob: [4 + 2]u8 = undefined;
    std.mem.writeInt(u32, blob[0..4], 999, .little);
    blob[4] = 0x01;
    blob[5] = 0x81;
    try std.testing.expectError(error.Truncation, decodeContainer(std.testing.allocator, &blob, 0));
}

test "container with trailing bytes raises TrailingBytes" {
    const stream = [_]u8{ 0x01, 0x81 };
    var blob: [4 + stream.len + 3]u8 = undefined;
    std.mem.writeInt(u32, blob[0..4], @intCast(stream.len), .little);
    @memcpy(blob[4..][0..stream.len], &stream);
    blob[6] = 0xAA;
    blob[7] = 0xBB;
    blob[8] = 0xCC;
    try std.testing.expectError(error.TrailingBytes, decodeContainerStrict(std.testing.allocator, &blob));
}

test "SadNES cITy bit-31 RLE-LZSS container emits zero runs without modifying history" {
    const allocator = std.testing.allocator;
    // Header: bit 31 set | payload length 5.
    // Flag byte 0x06 (bits: 0=lit, 1=ctrl 0xC0 -> 2 zeros, 2=ctrl 0xC2 -> 4 zeros, 3=lit).
    const blob = [_]u8{ 0x05, 0x00, 0x00, 0x80, 0x06, 0xAA, 0xC0, 0xC2, 0xBB };
    const decoded = try decodeContainerStrict(allocator, &blob);
    defer allocator.free(decoded);
    try std.testing.expectEqualSlices(u8, &.{ 0xAA, 0, 0, 0, 0, 0, 0, 0xBB }, decoded);
}
