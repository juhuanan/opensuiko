//! Read one authored sequence and check every referenced source piece.
const std = @import("std");
const animation = @import("s2_ordinary_formations").feedback;
pub const SourceSequence = struct { row_offset: usize, sequence: animation.Sequence };
const Reader = struct {
    data: []const u8,
    base: u32,

    fn span(self: Reader, index: usize, n: usize) ![]const u8 {
        if (index > self.data.len or n > self.data.len - index) return error.InvalidFieldAnimationSpan;
        return self.data[index..][0..n];
    }
    fn ptr(self: Reader, index: usize, n: usize) !usize {
        const raw = std.mem.readInt(u32, (try self.span(index, 4))[0..4], .little);
        if (raw < self.base or raw & 3 != 0) return error.InvalidFieldAnimationPointer;
        const off = raw - self.base;
        _ = try self.span(off, n);
        return off;
    }
};

/// Physical piece header selected by a proven animation frame, not an atlas
/// rectangle. Width/height are the original unsigned header values, before
/// the separate live scale and screen transform.
pub const Piece = struct {
    offset: usize,
    part_count: u8,
    width: u16,
    height: u16,
};

fn readPiece(r: Reader, section: usize, index: u8) !Piece {
    const sec = try r.span(section, 32);
    const count: usize = std.mem.readInt(u16, sec[0..2], .little);
    if (index >= count) return error.FieldAnimationPieceOutsideBank;
    const table = try r.ptr(section + 24, 20 * count);
    const entry = table + 20 * @as(usize, index);
    const d = r.data[entry..][0..20];
    const n = d[0];
    if (n == 0) return error.MissingFieldAnimationPiece;
    _ = try r.ptr(entry + 8, @as(usize, n) * 12);
    return .{
        .offset = entry,
        .part_count = n,
        .width = std.mem.readInt(u16, d[2..4], .little),
        .height = std.mem.readInt(u16, d[4..6], .little),
    };
}

pub fn readAnchor(data: []const u8, base: u32, section: usize, id: u8) !animation.child.Anchor {
    const r: Reader = .{ .data = data, .base = base };
    const piece = try readPiece(r, section, id);
    const off = try r.ptr(piece.offset + 16, 2);
    if (off == 0) return error.MissingFieldAnimationPiece;
    return .{ .piece = id, .row = @intCast(piece.offset), .attachment = @intCast(off), .xy = .{ @bitCast(data[off]), @bitCast(data[off + 1]) } };
}
pub fn readSequence(data: []const u8, base: u32, section: usize, raw_id: u8) !SourceSequence {
    const r: Reader = .{ .data = data, .base = base };
    const sec = try r.span(section, 32);
    const count: usize = std.mem.readInt(u16, sec[2..4], .little);
    if (raw_id >= count) return error.FieldAnimationIndexOutsideBank;
    // 80078DDC..80078E58 selects F[raw id], not raw_id & 3 or a
    // character-wide default. F row bytes 0 and 2 are the frame count and
    // loop byte; each frame's piece/duration are its first two bytes.
    const table = try r.ptr(section + 28, count * 8);
    const row_off = table + 8 * @as(usize, raw_id);
    const row = data[row_off..][0..8];
    const frames_n: usize = row[0];
    if (frames_n == 0) return error.EmptyFieldAnimation;
    const frames_off = try r.ptr(row_off + 4, frames_n * 4);
    const raw = data[frames_off..][0 .. frames_n * 4];
    const frames = std.mem.bytesAsSlice(animation.Frame, raw);
    for (frames) |frame| _ = try readPiece(r, section, frame.piece);
    return .{ .row_offset = row_off, .sequence = .{ .id = raw_id, .loops = row[2] != 0, .frames = frames } };
}
