//! Typed dialogue token decoding and menu normalization.
const std = @import("std");
const field_ast = @import("field_ast.zig");
const text = @import("text.zig");

pub fn decodeTextTokens(allocator: std.mem.Allocator, data: []const u8, offset: usize) ![]field_ast.Token {
    return decodeMappedTokens(allocator, data, offset, null);
}

pub fn decodeJapaneseTokens(allocator: std.mem.Allocator, data: []const u8, offset: usize) ![]field_ast.Token {
    if (offset >= data.len) return error.InvalidText;
    const jp = @import("japanese_text.zig");
    const source = jp.decodeEventDialogue(allocator, data[offset..]) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidText,
    };
    var tokens: std.ArrayList(field_ast.Token) = .empty;
    errdefer tokens.deinit(allocator);
    for (source) |unit| switch (unit) {
        .text => |bytes| {
            var it = (try std.unicode.Utf8View.init(try allocator.dupe(u8, bytes))).iterator();
            while (it.nextCodepointSlice()) |ch| try tokens.append(allocator, .{ .kind = .glyph, .text = ch });
        },
        .font_cell => |cell| if (cell == 0xec) try tokens.append(allocator, .{ .kind = .glyph, .text = "\u{e0ec}" }) else return error.InvalidText,
        .timing => |value| try tokens.append(allocator, .{ .kind = .timing, .value = value }),
        inline else => |_, tag| try tokens.append(allocator, .{ .kind = @field(@FieldType(field_ast.Token, "kind"), @tagName(tag)) }),
    };
    var result = tokens.items;
    while (result.len > 0 and result[0].kind == .newline) result = result[1..];
    while (result.len > 0 and result[result.len - 1].kind == .newline) result = result[0 .. result.len - 1];
    return allocator.dupe(field_ast.Token, result);
}

pub fn decodeMappedTokens(allocator: std.mem.Allocator, data: []const u8, offset: usize, map: ?*const text.Charmap) ![]field_ast.Token {
    var tokens: std.ArrayList(field_ast.Token) = .empty;
    errdefer tokens.deinit(allocator);
    var cursor = offset;
    var terminated = false;
    while (cursor < data.len) {
        if (map != null and cursor - offset >= 4096) return error.InvalidText;
        const code = data[cursor];
        cursor += 1;
        if (code == 0) {
            terminated = true;
            break;
        }
        if (code == 1 or code == 3) {
            try tokens.append(allocator, .{ .kind = .newline });
        } else if (code == 2) {
            try tokens.append(allocator, .{ .kind = .page });
        } else if (code == 4 or code == 5) {
            if (cursor >= data.len) return error.InvalidText;
            try tokens.append(allocator, .{ .kind = if (code == 4) .pace else .countdown, .value = data[cursor] });
            cursor += 1;
        } else if (code == 6) {
            if (cursor >= data.len) return error.InvalidText;
            const arg = data[cursor];
            cursor += 1;
            if (arg == 0) {
                try tokens.append(allocator, .{ .kind = .player_name });
            } else if (arg == 1 and map == null) {
                for ("Toran") |ch| try tokens.append(allocator, .{ .kind = .glyph, .text = try allocator.dupe(u8, &.{ch}) });
            } else if (arg == 6 and map == null and text.active_pal_translation == .spanish) {
                // foldo Spanish 0.8 VB5BG (6, 2) has a duplicated 0x06 prefix (`06 06 00 00`).
            } else return error.InvalidText;
        } else if (code == 7) {
            if (map != null) return error.InvalidText;
            if (cursor + 2 > data.len) return error.InvalidText;
            const arg = data[cursor];
            cursor += 2;
            const fallback: []const u8 = if (arg == 0) " ? " else "?";
            for (fallback) |glyph| try tokens.append(allocator, .{ .kind = .glyph, .text = try allocator.dupe(u8, &.{glyph}) });
        } else if (map) |charmap| {
            const replacement = charmap.decodeGlyphs(allocator, &.{code}) catch |err| switch (err) {
                error.UnmappedTextByte => return error.InvalidText,
                else => return err,
            };
            var chars = (try std.unicode.Utf8View.init(replacement)).iterator();
            while (chars.nextCodepointSlice()) |ch| try tokens.append(allocator, .{ .kind = .glyph, .text = ch });
        } else if (text.isTextByte(code)) {
            const decoded = try text.decodeText(allocator, data[cursor - 1 ..][0..1], 0);
            var chars = (try std.unicode.Utf8View.init(decoded)).iterator();
            while (chars.nextCodepointSlice()) |ch| try tokens.append(allocator, .{ .kind = .glyph, .text = ch });
        } else {
            return error.InvalidText;
        }
    }
    if (map != null and !terminated) return error.InvalidText;
    var result = tokens.items;
    while (result.len > 0 and result[0].kind == .newline) result = result[1..];
    while (result.len > 0 and result[result.len - 1].kind == .newline) result = result[0 .. result.len - 1];
    return allocator.dupe(field_ast.Token, result);
}

test "mapped field text preserves live names and rejects unrepresented substitutions" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var map: text.Charmap = .{};
    map.replacements[0x60] = "é";
    const tokens = try decodeMappedTokens(a, &.{ 0x60, 6, 0, 5, 10, 0 }, 0, &map);
    try std.testing.expectEqual(@as(usize, 3), tokens.len);
    try std.testing.expectEqualStrings("é", tokens[0].text.?);
    try std.testing.expectEqual(.player_name, tokens[1].kind);
    try std.testing.expectEqual(.countdown, tokens[2].kind);
    try std.testing.expectEqual(10, tokens[2].value.?);
    try std.testing.expectError(error.InvalidText, decodeMappedTokens(a, &.{ 6, 1, 0 }, 0, &map));
    try std.testing.expectError(error.InvalidText, decodeMappedTokens(a, &.{ 7, 1, 0, 0 }, 0, &map));
    try std.testing.expectError(error.InvalidText, decodeMappedTokens(a, &.{0x60}, 0, &map));
}

pub const MenuPolicy = enum {
    ordinary,
    inn,

    /// Journey offers staying and declining at the inn. The third source arm saves.
    pub fn displayedCount(self: MenuPolicy, source_count: u8) u8 {
        return if (self == .inn and source_count == 3) 2 else source_count;
    }
};

test "only an inn projects a three-option menu to two choices" {
    try std.testing.expectEqual(2, MenuPolicy.inn.displayedCount(3));
    try std.testing.expectEqual(3, MenuPolicy.ordinary.displayedCount(3));
    try std.testing.expectEqual(2, MenuPolicy.inn.displayedCount(2));
    try std.testing.expectEqual(1, MenuPolicy.ordinary.displayedCount(1));
}

pub fn normalizeMenuText(allocator: std.mem.Allocator, tokens: []const field_ast.Token, count: usize, omit_save: bool) ![]field_ast.Token {
    var flat: std.ArrayList(field_ast.Token) = .empty;
    defer flat.deinit(allocator);
    for (tokens) |token| if (token.kind != .page) try flat.append(allocator, token);
    var lines: std.ArrayList([]const field_ast.Token) = .empty;
    defer lines.deinit(allocator);
    var start: usize = 0;
    for (flat.items, 0..) |token, i| {
        if (token.kind != .newline) continue;
        if (start < i) try lines.append(allocator, flat.items[start..i]);
        start = i + 1;
    }
    if (start < flat.items.len) try lines.append(allocator, flat.items[start..]);
    const source_count = count + @intFromBool(omit_save and lines.items.len > count);
    var merged: std.ArrayList(field_ast.Token) = .empty;
    var used: usize = 0;
    for (lines.items, 0..) |line, i| {
        const wrap = if (merged.items.len > 0) merged.items[merged.items.len - 1].text else null;
        const space_wrap = used + lines.items.len - i > source_count and wrap != null and std.mem.eql(u8, wrap.?, " ");
        const pal_wrap = text.active_pal_translation != null and used > 0 and used + lines.items.len - i > source_count and
            (if (lines.items.len == source_count * 2) (i % 2) == 1 else (wrap == null or !(std.mem.eql(u8, wrap.?, ".") or std.mem.eql(u8, wrap.?, "!") or std.mem.eql(u8, wrap.?, "?"))));
        if (pal_wrap) {
            if (wrap == null or !std.mem.eql(u8, wrap.?, " ")) {
                try merged.append(allocator, .{ .kind = .glyph, .text = try allocator.dupe(u8, " ") });
            }
        } else if (!space_wrap) {
            if (used != 0) try merged.append(allocator, .{ .kind = .newline });
            used += 1;
        }
        try merged.appendSlice(allocator, line);
    }
    if (used != source_count) return error.InvalidText;
    if (source_count > count) {
        var end = merged.items.len;
        while (end > 0 and merged.items[end - 1].kind != .newline) end -= 1;
        merged.items.len = end - 1;
    }
    return merged.toOwnedSlice(allocator);
}

pub fn mergeGraphMenu(allocator: std.mem.Allocator, rows: []const []const field_ast.Token, count: usize, inn: bool) ![]field_ast.Token {
    if (rows.len == 1) return normalizeMenuText(allocator, rows[0], count, inn);
    if (rows.len != count and !(inn and rows.len == count + 1)) return error.InvalidText;
    var merged: std.ArrayList(field_ast.Token) = .empty;
    errdefer merged.deinit(allocator);
    for (rows[0..count], 0..) |tokens, i| {
        if (i != 0) try merged.append(allocator, .{ .kind = .newline });
        const first = merged.items.len;
        for (tokens) |token| {
            if (token.kind == .page) continue;
            if (token.kind == .newline) {
                if (merged.items.len == first or graphSpace(merged.items[merged.items.len - 1])) continue;
                try merged.append(allocator, .{ .kind = .glyph, .text = try allocator.dupe(u8, " ") });
            } else try merged.append(allocator, token);
        }
        while (merged.items.len > first and graphSpace(merged.items[merged.items.len - 1])) merged.items.len -= 1;
        if (merged.items.len == first) return error.InvalidText;
    }
    return merged.toOwnedSlice(allocator);
}

pub fn graphSpace(token: field_ast.Token) bool {
    return if (token.text) |glyph| std.mem.eql(u8, glyph, " ") else false;
}

pub fn speakerName(code: u8) ?[]const u8 {
    return switch (code) {
        3 => "Camille",
        32 => "Tai Ho",
        38 => "Yam Koo",
        1 => "Cleo",
        2 => "Gremio",
        4 => "Kirkis",
        6 => "Pahn",
        9 => "Sylvina",
        10 => "Sonya",
        12 => "Varkas",
        14 => "Kuromimi",
        16 => "Kasim",
        19 => "Futch",
        26 => "Luc",
        27 => "Mathiu",
        28 => "Milich",
        31 => "Sydonia",
        35 => "Viktor",
        40 => "Kessler",
        78 => "Ledon",
        36 => "Valeria",
        46 => "Marie",
        70 => "Maas",
        75 => "Stallion",
        97 => "Viki",
        103 => "Marco",
        105 => "Chandler",
        108 => "Ted",
        17 => "Flik",
        115 => "Sanchez",
        109 => "Odessa",
        110 => "Teo",
        111 => "Barbarosa",
        112 => "Windy",
        113 => "Kraze",
        114 => "Kanaan",
        116 => "Grady",
        117 => "Ain Gide",
        118 => "Leknaat",
        120, 124, 125 => "Soldier",
        else => null,
    };
}

pub fn speakerTokens(allocator: std.mem.Allocator, name: []const u8) ![]field_ast.Token {
    const bytes = try allocator.dupe(u8, name);
    errdefer allocator.free(bytes);
    var tokens: std.ArrayList(field_ast.Token) = .empty;
    errdefer tokens.deinit(allocator);
    var it = (std.unicode.Utf8View.init(bytes) catch return error.InvalidText).iterator();
    while (it.nextCodepointSlice()) |ch| try tokens.append(allocator, .{ .kind = .glyph, .text = ch });
    return tokens.toOwnedSlice(allocator);
}

pub fn equalTokens(a: []const field_ast.Token, b: []const field_ast.Token) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if (left.kind != right.kind or left.value != right.value) return false;
        if (left.text) |bytes| {
            if (!std.mem.eql(u8, bytes, right.text orelse return false)) return false;
        } else if (right.text != null) return false;
    }
    return true;
}
