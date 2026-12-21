//! Suikoden II (`SLUS_009.58`) single-byte text and dialogue control decoder.
//!
//! Character ranges verified across `CDROM/280_GAME/*.BIN` and `VA01.BIN`:
//!   0x10        space
//!   0x11..0x2A  'a'..'z'  (unchanged from Suikoden I)
//!   0x3B..0x54  'A'..'Z'  (+0x10 from Suikoden I)
//!   0x98..0xA1  '0'..'9'
//!   0x65..0xA6  punctuation (',', '.', '!', '?', '(', ')', '+', '-', '/', '%', '#', '"', '\'')
//!   0xA7..0xBF  inline item/equipment/rune glyph icons
//! Dialogue control codes (< 0x10):
//!   0x00        NUL string terminator (note: `0x05 0x00` is a 2-byte name substitution!)
//!   0x05 <id>   name substitution (`id == 0` = Hero name)
//!   0x07 <arg>  timed pause / wait
//!   0x0D        page break / wait for confirm
//!   0x0E        line break

const std = @import("std");
const s2_japanese_text = @import("s2_japanese_text.zig");
const s2_release = @import("s2_release.zig");

pub const Encoding = s2_release.TextEncoding;

pub const Options = struct {
    /// When true, `0x05 <id>` and `0x07 <arg>` consume their 1-byte operand
    /// (required for area dialogue strings where `0x05 0x00` inserts Hero's name).
    dialogue_controls: bool = false,
    encoding: Encoding = .english,
};

fn europeanGlyph(b: u8) ?[]const u8 {
    return switch (b) {
        0x2B => "é",
        0x2C => "à",
        0x2D => "è",
        0x2E => "ù",
        0x2F => "â",
        0x30 => "ê",
        0x31 => "î",
        0x32 => "ô",
        0x33 => "û",
        0x34 => "ä",
        0x35 => "ë",
        0x36 => "ï",
        0x37 => "ö",
        0x38 => "ü",
        0x39 => "ç",
        0x55 => "É",
        0x56 => "À",
        0x57 => "È",
        0x58 => "Ù",
        0x59 => "Â",
        0x5A => "Ê",
        0x5B => "Î",
        0x5C => "Ô",
        0x5D => "Û",
        0x5E => "Ä",
        0x5F => "Ë",
        0x60 => "Ï",
        0x61 => "Ö",
        0x62 => "Ü",
        0x63 => "Ç",
        0x97 => "ß",
        0xAA => "á",
        0xAB => "í",
        0xAC => "ó",
        0xAD => "ú",
        0xAE => "ñ",
        0xAF => "Á",
        0xB0 => "Í",
        0xB1 => "Ó",
        0xB2 => "Ú",
        0xB3 => "Ñ",
        0xB4 => "¡",
        0xB5 => "¿",
        0xC0 => "#",
        0xC1 => "œ",
        0xC2 => "Œ",
        0xC3 => "ì",
        0xC4 => "ò",
        else => null,
    };
}

fn punctByte(b: u8) ?u8 {
    return switch (b) {
        0x10 => ' ',
        0x65 => ',',
        0x66 => '.',
        0x67 => '!',
        0x68 => '?',
        0x69 => '(',
        0x6A => ')',
        0x6B => '+',
        0x6C => '-',
        0x6F, 0x78 => '/',
        0x94 => '%',
        0x95 => '#',
        0xA4 => '"',
        0xA6 => '\'',
        else => null,
    };
}

fn iconTag(b: u8) ?[]const u8 {
    return switch (b) {
        0xA7 => "[scroll]",
        0xA8 => "[orb]",
        0xA9 => "[rune]",
        0xB7 => "[shield]",
        0xBB => "[antique]",
        0xBC => "[helm]",
        0xBD => "[armor]",
        0xBF => "[acc]",
        else => null,
    };
}

/// 8008D57C..750. F0/F1 consume a bit index that can be zero and
/// are not character names. Keep their behavior separate from visible text.
pub fn auxCommand(raw: []const u8) bool {
    return raw.len >= 2 and raw[0] == 5 and (raw[1] == 0xf0 or raw[1] == 0xf1);
}

/// Use for physical, fixed-width name fields. Unknown bytes stay unbound;
/// diagnostic <xx> escapes and dialogue commands are not display names.
pub fn decodeFixedName(allocator: std.mem.Allocator, field: []const u8) !?[]u8 {
    const n = std.mem.indexOfScalar(u8, field, 0) orelse return error.UnterminatedS2Name;
    for (field[0..n]) |c| {
        if ((c >= 0x11 and c <= 0x2a) or (c >= 0x3b and c <= 0x54) or
            (c >= 0x98 and c <= 0xa1) or punctByte(c) != null or iconTag(c) != null) continue;
        return null;
    }
    return try decodeAlloc(allocator, field[0..n], .{});
}

/// Decode a Suikoden II single-byte string into a UTF-8/ASCII buffer.
pub fn decodeAlloc(allocator: std.mem.Allocator, raw: []const u8, options: Options) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < raw.len) {
        const b = raw[i];
        i += 1;
        if (b == 0x00) break;

        if (options.encoding == .japanese) {
            if (b >= 1 and b <= 3) {
                if (i >= raw.len) break;
                const trail = raw[i];
                i += 1;
                const gid: u16 = 0xF8 + (@as(u16, b - 1) << 8) + trail;
                if (s2_japanese_text.lookup(gid)) |ch| {
                    try out.appendSlice(allocator, ch);
                } else {
                    var buf: [12]u8 = undefined;
                    const tag = std.fmt.bufPrint(&buf, "<{x:0>3}>", .{gid}) catch unreachable;
                    try out.appendSlice(allocator, tag);
                }
                continue;
            }
            if (options.dialogue_controls and b == 0x0E) {
                try out.append(allocator, '\n');
                continue;
            }
            if (options.dialogue_controls and b == 0x0D) {
                try out.appendSlice(allocator, "\n---\n");
                continue;
            }
            if (options.dialogue_controls and auxCommand(raw[i - 1 ..])) {
                if (raw.len - i < 2) break;
                i += 2;
                continue;
            }
            if (options.dialogue_controls and b == 0x05) {
                const arg: u8 = if (i < raw.len) blk: {
                    const v = raw[i];
                    i += 1;
                    break :blk v;
                } else 0;
                if (arg == 0) {
                    try out.appendSlice(allocator, "{hero}");
                } else {
                    var buf: [16]u8 = undefined;
                    const tag = std.fmt.bufPrint(&buf, "{{name:{d}}}", .{arg}) catch unreachable;
                    try out.appendSlice(allocator, tag);
                }
                continue;
            }
            if (options.dialogue_controls and b == 0x07) {
                const arg: u8 = if (i < raw.len) blk: {
                    const v = raw[i];
                    i += 1;
                    break :blk v;
                } else 0;
                var buf: [16]u8 = undefined;
                const tag = std.fmt.bufPrint(&buf, "{{pause:{d}}}", .{arg}) catch unreachable;
                try out.appendSlice(allocator, tag);
                continue;
            }
            if (options.dialogue_controls and (b == 0x04 or b == 0x06)) {
                if (i < raw.len) i += 1;
                continue;
            }
            if (b >= 0x10) {
                if (s2_japanese_text.lookup(b)) |ch| {
                    try out.appendSlice(allocator, ch);
                    continue;
                }
            }
            var buf: [8]u8 = undefined;
            const tag = std.fmt.bufPrint(&buf, "<{x:0>2}>", .{b}) catch unreachable;
            try out.appendSlice(allocator, tag);
            continue;
        }

        if (b >= 0x11 and b <= 0x2A) {
            try out.append(allocator, 'a' + (b - 0x11));
        } else if (b >= 0x3B and b <= 0x54) {
            try out.append(allocator, 'A' + (b - 0x3B));
        } else if (b >= 0x98 and b <= 0xA1) {
            try out.append(allocator, '0' + (b - 0x98));
        } else if (punctByte(b)) |ch| {
            try out.append(allocator, ch);
        } else if (options.encoding == .european and europeanGlyph(b) != null) {
            try out.appendSlice(allocator, europeanGlyph(b).?);
        } else if (iconTag(b)) |tag| {
            try out.appendSlice(allocator, tag);
        } else if (options.dialogue_controls and b == 0x0E) {
            try out.append(allocator, '\n');
        } else if (options.dialogue_controls and b == 0x0D) {
            try out.appendSlice(allocator, "\n---\n");
        } else if (options.dialogue_controls and auxCommand(raw[i - 1 ..])) {
            if (raw.len - i < 2) break;
            i += 2;
        } else if (options.dialogue_controls and b == 0x05) {
            const arg: u8 = if (i < raw.len) blk: {
                const v = raw[i];
                i += 1;
                break :blk v;
            } else 0;
            if (arg == 0) {
                try out.appendSlice(allocator, "{hero}");
            } else {
                var buf: [16]u8 = undefined;
                const tag = std.fmt.bufPrint(&buf, "{{name:{d}}}", .{arg}) catch unreachable;
                try out.appendSlice(allocator, tag);
            }
        } else if (options.dialogue_controls and b == 0x07) {
            const arg: u8 = if (i < raw.len) blk: {
                const v = raw[i];
                i += 1;
                break :blk v;
            } else 0;
            var buf: [16]u8 = undefined;
            const tag = std.fmt.bufPrint(&buf, "{{pause:{d}}}", .{arg}) catch unreachable;
            try out.appendSlice(allocator, tag);
        } else if (options.dialogue_controls and options.encoding == .european and b == 0x06) {
            if (i < raw.len) i += 1;
        } else {
            var buf: [8]u8 = undefined;
            const tag = std.fmt.bufPrint(&buf, "<{x:0>2}>", .{b}) catch unreachable;
            try out.appendSlice(allocator, tag);
        }
    }
    return out.toOwnedSlice(allocator);
}

test "decodes 280_GAME names, descriptions, and icons" {
    const name_suikoden = [_]u8{ 0x4D, 0x25, 0x19, 0x1B, 0x1F, 0x14, 0x15, 0x1E, 0x00 };
    const s1 = try decodeAlloc(std.testing.allocator, &name_suikoden, .{});
    defer std.testing.allocator.free(s1);
    try std.testing.expectEqualStrings("Suikoden", s1);

    const heals_100 = [_]u8{ 0x42, 0x15, 0x11, 0x1C, 0x23, 0x10, 0x99, 0x98, 0x98, 0x10, 0x42, 0x4A, 0x00 };
    const s2 = try decodeAlloc(std.testing.allocator, &heals_100, .{});
    defer std.testing.allocator.free(s2);
    try std.testing.expectEqualStrings("Heals 100 HP", s2);

    const fire_orb = [_]u8{ 0xA8, 0x10, 0x40, 0x19, 0x22, 0x15, 0x00 };
    const s3 = try decodeAlloc(std.testing.allocator, &fire_orb, .{});
    defer std.testing.allocator.free(s3);
    try std.testing.expectEqualStrings("[orb] Fire", s3);
}

test "decodes VA01 dialogue controls without truncating on 0x05 0x00" {
    // "Hey {hero}!\nLet's go."
    const raw = [_]u8{
        0xA4, 0x42, 0x15, 0x29, 0x10, 0x05, 0x00, 0x67,
        0x0E, 0x46, 0x15, 0x24, 0xA6, 0x23, 0x10, 0x17,
        0x1F, 0x66, 0xA4, 0x00,
    };
    const out = try decodeAlloc(std.testing.allocator, &raw, .{ .dialogue_controls = true });
    defer std.testing.allocator.free(out);
    try std.testing.expectEqualStrings("\"Hey {hero}!\nLet's go.\"", out);
}

test "decodes European PAL accented Latin glyphs" {
    // FR: "Remède Méga", DE: "Ton-Wächter" / "ß", ES: "¿Ó?", IT: "più / abilità / Sì / Può"
    const fr = [_]u8{ 0x4C, 0x15, 0x1D, 0x2D, 0x14, 0x15, 0x10, 0x47, 0x2B, 0x17, 0x11, 0x00 };
    const fr_out = try decodeAlloc(std.testing.allocator, &fr, .{ .encoding = .european });
    defer std.testing.allocator.free(fr_out);
    try std.testing.expectEqualStrings("Remède Méga", fr_out);

    const de = [_]u8{ 0x4E, 0x1F, 0x1E, 0x6C, 0x51, 0x34, 0x13, 0x18, 0x24, 0x15, 0x22, 0x97, 0x00 };
    const de_out = try decodeAlloc(std.testing.allocator, &de, .{ .encoding = .european });
    defer std.testing.allocator.free(de_out);
    try std.testing.expectEqualStrings("Ton-Wächterß", de_out);

    const es_it = [_]u8{ 0xB5, 0xB1, 0x68, 0x10, 0x20, 0x19, 0x2E, 0x10, 0x2C, 0xC3, 0xC4, 0xC1, 0x00 };
    const es_it_out = try decodeAlloc(std.testing.allocator, &es_it, .{ .encoding = .european });
    defer std.testing.allocator.free(es_it_out);
    try std.testing.expectEqualStrings("¿Ó? più àìòœ", es_it_out);
}

test "decodes Japanese S2 glyphs and preserves 0x01 0x00 trail byte" {
    // おくすり = 0x4a 0x4d 0x52 0x6f
    const okusuri = [_]u8{ 0x4a, 0x4d, 0x52, 0x6f, 0x00 };
    const s1 = try decodeAlloc(std.testing.allocator, &okusuri, .{ .encoding = .japanese });
    defer std.testing.allocator.free(s1);
    try std.testing.expectEqualStrings("おくすり", s1);

    // ビクトール = 0xd3 0x95 0x9c 0xdc 0xc0 ... Wait from earlier: d3 95 9c dc
    // Test dialogue with 0x01 0x00 ("解") + 0x05 0x00 ({hero})
    const dlg = [_]u8{ 0x01, 0x00, 0x05, 0x00, 0x0e, 0x4a, 0x00 };
    const s2 = try decodeAlloc(std.testing.allocator, &dlg, .{ .dialogue_controls = true, .encoding = .japanese });
    defer std.testing.allocator.free(s2);
    try std.testing.expectEqualStrings("解{hero}\nお", s2);
}
