//! Pure-Zig CP932 (Shift-JIS), CP950 (Big5), and CP949 (EUC-KR) -> UTF-8
//! transcoder for native JP/CN(TW)/KR Suikoden PC text.
const std = @import("std");
const pc_iso = @import("pc_iso.zig");
const tables = @import("pc_text_tables.zig");

pub const Encoding = enum {
    cp932,
    cp950,
    cp949,

    pub fn fromRelease(release: pc_iso.ReleaseId) Encoding {
        return switch (release) {
            .japan_pc, .unknown_pc => .cp932,
            .china_pc => .cp950,
            .korea_pc => .cp949,
        };
    }
};

fn cp932LeadIndex(b: u8) ?usize {
    if (b >= 0x81 and b <= 0x9F) return b - 0x81;
    if (b >= 0xE0 and b <= 0xFC) return (0x9F - 0x81 + 1) + (b - 0xE0);
    return null;
}

fn cp932TrailIndex(b: u8) ?usize {
    if (b >= 0x40 and b <= 0x7E) return b - 0x40;
    if (b >= 0x80 and b <= 0xFC) return (0x7E - 0x40 + 1) + (b - 0x80);
    return null;
}

fn cp950TrailIndex(b: u8) ?usize {
    if (b >= 0x40 and b <= 0x7E) return b - 0x40;
    if (b >= 0xA1 and b <= 0xFE) return (0x7E - 0x40 + 1) + (b - 0xA1);
    return null;
}

fn cp949TrailIndex(b: u8) ?usize {
    if (b >= 0x41 and b <= 0x5A) return b - 0x41;
    if (b >= 0x61 and b <= 0x7A) return 26 + (b - 0x61);
    if (b >= 0x81 and b <= 0xFE) return 52 + (b - 0x81);
    return null;
}

fn appendCodepoint(allocator: std.mem.Allocator, out: *std.ArrayList(u8), cp: u21) !void {
    var buf: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(cp, &buf) catch {
        try out.appendSlice(allocator, "\xEF\xBF\xBD");
        return;
    };
    try out.appendSlice(allocator, buf[0..n]);
}

/// Decode a Shift-JIS (CP932), Big5 (CP950), or EUC-KR/CP949 byte string into UTF-8.
pub fn decodeToUtf8(allocator: std.mem.Allocator, raw: []const u8, encoding: Encoding) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    try out.ensureTotalCapacity(allocator, raw.len * 2);

    var i: usize = 0;
    while (i < raw.len) {
        const b = raw[i];
        if (b < 0x80) {
            try out.append(allocator, b);
            i += 1;
            continue;
        }

        switch (encoding) {
            .cp932 => {
                // Half-width Katakana (0xA1..0xDF -> U+FF61..U+FF9F)
                if (b >= 0xA1 and b <= 0xDF) {
                    try appendCodepoint(allocator, &out, 0xFF61 + @as(u21, b - 0xA1));
                    i += 1;
                    continue;
                }
                if (cp932LeadIndex(b)) |li| {
                    if (i + 1 < raw.len) {
                        if (cp932TrailIndex(raw[i + 1])) |ti| {
                            const cp = tables.cp932_table[li * 188 + ti];
                            if (cp != 0) {
                                try appendCodepoint(allocator, &out, cp);
                                i += 2;
                                continue;
                            }
                        }
                    }
                }
            },
            .cp950 => {
                if (b >= 0x81 and b <= 0xFE and i + 1 < raw.len) {
                    if (cp950TrailIndex(raw[i + 1])) |ti| {
                        const cp = tables.cp950_table[@as(usize, b - 0x81) * 157 + ti];
                        if (cp != 0) {
                            try appendCodepoint(allocator, &out, cp);
                            i += 2;
                            continue;
                        }
                    }
                }
            },
            .cp949 => {
                if (b >= 0x81 and b <= 0xFE and i + 1 < raw.len) {
                    if (cp949TrailIndex(raw[i + 1])) |ti| {
                        const cp = tables.cp949_table[@as(usize, b - 0x81) * 178 + ti];
                        if (cp != 0) {
                            try appendCodepoint(allocator, &out, cp);
                            i += 2;
                            continue;
                        }
                    }
                }
            },
        }
        try out.appendSlice(allocator, "\xEF\xBF\xBD");
        i += 1;
    }

    return out.toOwnedSlice(allocator);
}

test "decodeToUtf8 decodes real Suikoden PC JP, CN (Big5), and KR area titles" {
    const allocator = std.testing.allocator;

    // JP Shift-JIS: DATA/KOBORUTO/VB6_7S.DAT ("コボルトの村")
    const jp_raw = [_]u8{ 0x83, 0x52, 0x83, 0x7b, 0x83, 0x8b, 0x83, 0x67, 0x82, 0xcc, 0x91, 0xba };
    const jp = try decodeToUtf8(allocator, &jp_raw, .cp932);
    defer allocator.free(jp);
    try std.testing.expectEqualStrings("コボルトの村", jp);

    // JP Shift-JIS: DATA/GREGCAST/VA1.DAT ("グレッグミンスター王宮")
    const jp_palace = [_]u8{ 0x83, 0x4f, 0x83, 0x8c, 0x83, 0x62, 0x83, 0x4f, 0x83, 0x7e, 0x83, 0x93, 0x83, 0x58, 0x83, 0x5e, 0x81, 0x5b, 0x89, 0xa4, 0x8b, 0x7b };
    const jp2 = try decodeToUtf8(allocator, &jp_palace, .cp932);
    defer allocator.free(jp2);
    try std.testing.expectEqualStrings("グレッグミンスター王宮", jp2);

    // CN Big5 (CP950): DATA/GREGCAST/VA1.DAT ("格雷旻斯達王宮")
    const cn_raw = [_]u8{ 0xae, 0xe6, 0xb9, 0x70, 0xcc, 0xc9, 0xb4, 0xb5, 0xb9, 0x46, 0xa4, 0xfd, 0xae, 0x63 };
    const cn = try decodeToUtf8(allocator, &cn_raw, .cp950);
    defer allocator.free(cn);
    try std.testing.expectEqualStrings("格雷旻斯達王宮", cn);

    // KR EUC-KR: DATA/YOUBAR/VAA.DAT ("유바의　전장")
    const kr_raw = [_]u8{ 0xc0, 0xaf, 0xb9, 0xd9, 0xc0, 0xc7, 0xa1, 0xa1, 0xc0, 0xfc, 0xc0, 0xe5 };
    const kr = try decodeToUtf8(allocator, &kr_raw, .cp949);
    defer allocator.free(kr);
    try std.testing.expectEqualStrings("유바의　전장", kr);
}
