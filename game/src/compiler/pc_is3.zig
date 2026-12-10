//! InstallShield v3 (`_SETUP.1`) TOC parser and pure-Zig PKWARE Data
//! Compression Library (DCL) `explode` decompressor.
//!
//! Enables reading `FDATA/{G,MAGIC,MONSTER,PLAYER,SOUND}` directly from JP and
//! CN Suikoden PC ISOs without external tools.
const std = @import("std");

pub const is3_magic: u32 = 0x8C655D13;

pub const Entry = struct {
    path: []const u8,
    uncompressed_size: u32,
    compressed_size: u32,
    data_offset: u32,
};

fn mapGroup(group: []const u8) []const u8 {
    if (std.mem.eql(u8, group, "Group1")) return "";
    if (std.mem.eql(u8, group, "Group4")) return "FDATA/G";
    if (std.mem.eql(u8, group, "Group5")) return "FDATA/MAGIC";
    if (std.mem.eql(u8, group, "Group6")) return "FDATA/MONSTER";
    if (std.mem.eql(u8, group, "Group7")) return "FDATA/PLAYER";
    if (std.mem.eql(u8, group, "Group8")) return "FDATA/SOUND";
    return group;
}

pub fn parseToc(allocator: std.mem.Allocator, archive: []const u8) ![]Entry {
    if (archive.len < 0x35) return error.TruncatedIs3Header;
    if (std.mem.readInt(u32, archive[0..4], .little) != is3_magic) return error.InvalidIs3Magic;

    const file_count = std.mem.readInt(u16, archive[12..14], .little);
    const toc_off = std.mem.readInt(u32, archive[0x29..0x2D], .little);
    const dir_count = std.mem.readInt(u16, archive[0x31..0x33], .little);
    if (toc_off >= archive.len) return error.InvalidIs3TocOffset;

    var pos: usize = toc_off;
    const dirs = try allocator.alloc([]const u8, dir_count);
    defer allocator.free(dirs);
    for (0..dir_count) |i| {
        if (pos + 6 > archive.len) return error.TruncatedIs3Dir;
        const chunk_sz = std.mem.readInt(u16, archive[pos + 2 ..][0..2], .little);
        const name_len = std.mem.readInt(u16, archive[pos + 4 ..][0..2], .little);
        if (chunk_sz < 6 or pos + 6 + name_len > archive.len or pos + chunk_sz > archive.len) return error.InvalidIs3Dir;
        dirs[i] = archive[pos + 6 .. pos + 6 + name_len];
        pos += chunk_sz;
    }

    const entries = try allocator.alloc(Entry, file_count);
    errdefer allocator.free(entries);
    for (0..file_count) |i| {
        if (pos + 0x1E > archive.len) return error.TruncatedIs3File;
        const dir_idx = std.mem.readInt(u16, archive[pos + 1 ..][0..2], .little);
        const uncomp_sz = std.mem.readInt(u32, archive[pos + 3 ..][0..4], .little);
        const comp_sz = std.mem.readInt(u32, archive[pos + 7 ..][0..4], .little);
        const data_off = std.mem.readInt(u32, archive[pos + 11 ..][0..4], .little);
        const chunk_sz = std.mem.readInt(u16, archive[pos + 0x17 ..][0..2], .little);
        const name_len = archive[pos + 0x1D];
        if (dir_idx >= dir_count or chunk_sz < 0x1E or pos + 0x1E + name_len > archive.len or pos + chunk_sz > archive.len) {
            return error.InvalidIs3File;
        }
        if (@as(u64, data_off) + comp_sz > archive.len) return error.InvalidIs3Extent;
        const name = archive[pos + 0x1E .. pos + 0x1E + name_len];
        const prefix = mapGroup(dirs[dir_idx]);
        const full = if (prefix.len == 0)
            try allocator.dupe(u8, name)
        else
            try std.fmt.allocPrint(allocator, "{s}/{s}", .{ prefix, name });
        for (full) |*ch| ch.* = std.ascii.toUpper(ch.*);
        entries[i] = .{
            .path = full,
            .uncompressed_size = uncomp_sz,
            .compressed_size = comp_sz,
            .data_offset = data_off,
        };
        pos += chunk_sz;
    }
    return entries;
}

const HuffTable = struct {
    count: [14]u16,
    symbol: [256]u16,
};

fn buildHuff(comptime rep: []const u8) HuffTable {
    var lengths: [256]u8 = @splat(0);
    var n: usize = 0;
    for (rep) |byte| {
        const cnt: usize = (byte >> 4) + 1;
        const blen: u8 = byte & 0x0F;
        for (0..cnt) |_| {
            lengths[n] = blen;
            n += 1;
        }
    }
    var count: [14]u16 = @splat(0);
    for (lengths[0..n]) |l| count[l] += 1;
    var offs: [14]u16 = @splat(0);
    for (1..13) |l| offs[l + 1] = offs[l] + count[l];
    var symbol: [256]u16 = @splat(0);
    for (lengths[0..n], 0..) |l, sym| {
        if (l != 0) {
            symbol[offs[l]] = @intCast(sym);
            offs[l] += 1;
        }
    }
    return .{ .count = count, .symbol = symbol };
}

const len_huff = buildHuff(&.{ 2, 35, 36, 53, 38, 23 });
const dist_huff = buildHuff(&.{ 2, 20, 53, 230, 247, 151, 248 });
const lit_huff = buildHuff(&.{
    11, 124, 8,   7,  28, 7,   188, 13,  76,  4,   10,  8,  12, 10, 12, 10, 8,  23, 8,
    9,  7,   6,   7,  8,  7,   6,   55,  8,   23,  24,  12, 11, 7,  9,  11, 12, 6,  7,
    22, 5,   7,   24, 6,  11,  9,   6,   7,   22,  7,   11, 38, 7,  9,  8,  25, 11, 8,
    11, 9,   12,  8,  12, 5,   38,  5,   38,  5,   11,  7,  5,  6,  21, 6,  10, 53, 8,
    7,  24,  10,  27, 44, 253, 253, 253, 252, 252, 252, 13, 12, 45, 12, 45, 12, 61, 12,
    45, 44,  173,
});
const len_base = [16]u16{ 3, 2, 4, 5, 6, 7, 8, 9, 10, 12, 16, 24, 40, 72, 136, 264 };
const len_extra = [16]u5{ 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8 };

const BitReader = struct {
    data: []const u8,
    pos: usize = 2,
    bitbuf: u32 = 0,
    bitcnt: u5 = 0,

    fn readBits(self: *BitReader, need: u5) !u32 {
        if (need == 0) return 0;
        var val = self.bitbuf;
        var cnt: u6 = self.bitcnt;
        while (cnt < need) {
            if (self.pos >= self.data.len) return error.TruncatedDclStream;
            val |= @as(u32, self.data[self.pos]) << @intCast(cnt);
            self.pos += 1;
            cnt += 8;
        }
        self.bitbuf = val >> need;
        self.bitcnt = @intCast(cnt - need);
        return val & ((@as(u32, 1) << need) - 1);
    }

    fn decodeSym(self: *BitReader, table: *const HuffTable) !u16 {
        var code: i32 = 0;
        var first: i32 = 0;
        var index: usize = 0;
        var length: usize = 1;
        while (length <= 13) : (length += 1) {
            if (self.bitcnt == 0) {
                if (self.pos >= self.data.len) return error.TruncatedDclHuffman;
                self.bitbuf = self.data[self.pos];
                self.pos += 1;
                self.bitcnt = 8;
            }
            code |= @intCast((self.bitbuf & 1) ^ 1);
            self.bitbuf >>= 1;
            self.bitcnt -= 1;
            const c: i32 = table.count[length];
            if (code - c < first) {
                return table.symbol[index + @as(usize, @intCast(code - first))];
            }
            index += @intCast(c);
            first = (first + c) << 1;
            code <<= 1;
        }
        return error.InvalidDclHuffmanCode;
    }
};

/// Decompress a PKWARE DCL implode stream.
pub fn explode(allocator: std.mem.Allocator, data: []const u8, expected_size: ?usize) ![]u8 {
    if (data.len < 2) return error.TruncatedDclHeader;
    const lit_coded = data[0];
    const dict_bits = data[1];
    if ((lit_coded != 0 and lit_coded != 1) or (dict_bits < 4 or dict_bits > 6)) return error.InvalidDclHeader;

    var br: BitReader = .{ .data = data };
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (expected_size) |cap| try out.ensureTotalCapacity(allocator, cap);

    while (true) {
        if ((try br.readBits(1)) != 0) {
            const sym = try br.decodeSym(&len_huff);
            const length: usize = len_base[sym] + try br.readBits(len_extra[sym]);
            if (length == 519) break;
            const dist_extra: u5 = if (length == 2) 2 else @intCast(dict_bits);
            const dist: usize = (@as(usize, try br.decodeSym(&dist_huff)) << dist_extra) + try br.readBits(dist_extra) + 1;
            if (dist > out.items.len) return error.DclBackrefOutOfBounds;
            try out.ensureUnusedCapacity(allocator, length);
            const start = out.items.len - dist;
            for (0..length) |i| {
                out.appendAssumeCapacity(out.items[start + i]);
            }
        } else {
            const byte: u8 = if (lit_coded != 0)
                @intCast(try br.decodeSym(&lit_huff))
            else
                @intCast(try br.readBits(8));
            try out.append(allocator, byte);
        }
    }

    if (expected_size) |exp| if (out.items.len != exp) return error.DclSizeMismatch;
    return out.toOwnedSlice(allocator);
}

test "dcl explode decodes binary-mode stream with literal and end-of-stream marker" {
    const allocator = std.testing.allocator;
    // Header: lit_coded=0 (binary), dict_bits=6.
    // Stream (LSB-first): bit0=0 (literal), bits 1..8 = 'Z' (0x5A), bit9=1 (copy),
    // bits 10..16 = 0000000 (inverted -> 1111111 -> sym 15: base 264 + 8 extra bits),
    // bits 17..24 = 0xFF (255 -> 264 + 255 = 519 = EOS).
    const compressed = [_]u8{ 0x00, 0x06, 0xB4, 0x02, 0xFE, 0x01 };
    const decoded = try explode(allocator, &compressed, 1);
    defer allocator.free(decoded);
    try std.testing.expectEqualStrings("Z", decoded);
}
