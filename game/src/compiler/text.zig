//! The game's single-byte text table (`war_text.py`) for the native
//! compiler: 0x11-0x2A = a-z, 0x2B-0x44 = A-Z, 0x45-0x4E = 0-9, with
//! control bytes 0x01 line break, 0x02 new box, 0x05 pause, 0x06 end.
//! The Python decoder stays the reference oracle; every output using this
//! table is `cmp`-gated against the regenerated Python reference.

const std = @import("std");

/// One glyph through the substitution table; false when the byte is not a
/// table member (`war_text.SUBST`, including the zero-width 0x51 toggle).
fn appendGlyph(out: *std.ArrayList(u8), allocator: std.mem.Allocator, glyph: u8) !bool {
    switch (glyph) {
        0x10 => try out.append(allocator, ' '),
        0x11...0x2A => try out.append(allocator, 'a' + (glyph - 0x11)),
        0x2B...0x44 => try out.append(allocator, 'A' + (glyph - 0x2B)),
        0x45...0x4E => try out.append(allocator, '0' + (glyph - 0x45)),
        0x51 => {}, // emphasis toggle, zero width
        0x4F => try out.append(allocator, ':'),
        0x53 => try out.append(allocator, '\''),
        0x54 => try out.append(allocator, '&'),
        0x55 => try out.append(allocator, ','),
        0x56 => try out.append(allocator, '.'),
        0x57 => try out.append(allocator, '!'),
        0x58 => try out.append(allocator, '?'),
        0x59 => try out.append(allocator, '['),
        0x5A => try out.append(allocator, ']'),
        0x5C => try out.append(allocator, '-'),
        0x68 => try out.appendSlice(allocator, "th"),
        else => return false,
    }
    return true;
}

/// `war_text.is_text_byte`: membership in the substitution table.
pub fn isTextByte(glyph: u8) bool {
    return switch (glyph) {
        0x10,
        0x11...0x2A,
        0x2B...0x44,
        0x45...0x4E,
        0x4F,
        0x51,
        0x53...0x5A,
        0x5C,
        0x68,
        => true,
        else => false,
    };
}

/// `war_text.decode` with its production defaults: stop at NUL, show pause
/// codes as `<pause:N>`. Returns the decoded text.
pub fn decodeText(allocator: std.mem.Allocator, data: []const u8, offset: usize) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i = offset;
    while (i < data.len) {
        const b = data[i];
        switch (b) {
            0x00 => {
                i += 1;
                break;
            },
            0x01 => try out.append(allocator, '\n'),
            0x02 => try out.appendSlice(allocator, "\n[---]\n"),
            0x03 => try out.appendSlice(allocator, "<e3>"),
            0x04 => try out.appendSlice(allocator, "<e4>"),
            0x05 => {
                i += 1;
                const frames: u8 = if (i < data.len) data[i] else 0;
                var buf: [16]u8 = undefined;
                const text = std.fmt.bufPrint(&buf, "<pause:{d}>", .{frames}) catch unreachable;
                try out.appendSlice(allocator, text);
            },
            0x06 => {
                try out.appendSlice(allocator, "<end>");
                i += 1;
                break;
            },
            else => {
                if (try appendGlyph(&out, allocator, b)) {} else {
                    var buf: [8]u8 = undefined;
                    const text = std.fmt.bufPrint(&buf, "\\x{x:0>2}", .{b}) catch unreachable;
                    try out.appendSlice(allocator, text);
                }
            },
        }
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

test "glyph table decodes letters, digits and punctuation" {
    const allocator = std.testing.allocator;
    // "a A 0'?" then NUL: 0x11 'a', 0x10 ' ', 0x2B 'A', 0x10 ' ', 0x45 '0',
    // 0x53 '\'', 0x58 '?', 0x00 stop.
    const data = [_]u8{ 0x11, 0x10, 0x2B, 0x10, 0x45, 0x53, 0x58, 0x00 };
    const text = try decodeText(allocator, &data, 0);
    defer allocator.free(text);
    try std.testing.expectEqualStrings("a A 0'?", text);
}

test "text decoder handles control bytes like war_text" {
    const allocator = std.testing.allocator;
    const pause = [_]u8{ 0x05, 30, 0x00 };
    const pause_text = try decodeText(allocator, &pause, 0);
    defer allocator.free(pause_text);
    try std.testing.expectEqualStrings("<pause:30>", pause_text);

    const end = [_]u8{ 0x01, 0x06, 0x11, 0x00 };
    const end_text = try decodeText(allocator, &end, 0);
    defer allocator.free(end_text);
    try std.testing.expectEqualStrings("\n<end>", end_text);

    const unknown = [_]u8{ 0x7F, 0x00 };
    const unknown_text = try decodeText(allocator, &unknown, 0);
    defer allocator.free(unknown_text);
    try std.testing.expectEqualStrings("\\x7f", unknown_text);
}

test "is_text_byte matches the substitution table" {
    try std.testing.expect(isTextByte(0x10));
    try std.testing.expect(isTextByte(0x11));
    try std.testing.expect(isTextByte(0x44));
    try std.testing.expect(isTextByte(0x51)); // zero-width toggle is a member
    try std.testing.expect(isTextByte(0x68));
    try std.testing.expect(!isTextByte(0x00));
    try std.testing.expect(!isTextByte(0x52));
    try std.testing.expect(!isTextByte(0x7F));
}

/// Optional glyph and phrase overrides for a Western exe. Control bytes
/// retain their meaning in the consuming decoder.
pub const Charmap = struct {
    pub const Glyph = struct { byte: u8, text: []const u8, uv: ?[2]u8 = null };
    pub const Spec = struct {
        schema: []const u8,
        main_sha256: ?[]const u8 = null,
        boot_sha256: ?[]const u8 = null,
        glyphs: []const Glyph,
        dictionary: ?struct { address: u32, first: u8, last: u8, bytes: u32 } = null,
    };
    replacements: [256]?[]const u8 = @splat(null),

    pub fn init(a: std.mem.Allocator, spec: Spec, main: []const u8, base: u32) !Charmap {
        if (!std.mem.eql(u8, spec.schema, "suikoden-ps1-charmap/1")) return error.InvalidCharmap;
        var map: Charmap = .{};
        for (spec.glyphs) |row| {
            if (row.byte < 0x10 or row.byte == 0x51 or row.byte == 0xff or map.replacements[row.byte] != null or row.text.len == 0 or row.text.len > 256) return error.InvalidCharmap;
            var chars = (try std.unicode.Utf8View.init(row.text)).iterator();
            while (chars.nextCodepoint()) |cp| if (cp < 32 or (cp >= 127 and cp <= 159)) return error.InvalidCharmap;
            if (row.uv != null and (try std.unicode.utf8CountCodepoints(row.text)) != 1) return error.InvalidCharmap;
            map.replacements[row.byte] = row.text;
        }
        if (spec.dictionary) |d| {
            if (d.first < 0x10 or d.first > d.last or d.last >= 0xff or (d.first <= 0x51 and d.last >= 0x51) or d.address < base) return error.InvalidCharmap;
            const at = d.address - base;
            const count = @as(usize, d.last) + 1 - d.first;
            if (at > main.len or d.bytes > main.len - at or d.bytes < count * 2) return error.InvalidCharmap;
            const table = main[at..][0..d.bytes];
            for (0..count) |i| {
                const byte = @as(usize, d.first) + i;
                if (map.replacements[byte] != null) return error.InvalidCharmap;
                const start = std.mem.readInt(u16, table[i * 2 ..][0..2], .little);
                if (start < count * 2 or start >= table.len) return error.InvalidCharmap;
                const end = std.mem.indexOfScalarPos(u8, table, start, 0xff) orelse return error.InvalidCharmap;
                if (end - start > 256) return error.InvalidCharmap;
                for (table[start..end]) |code| if (code >= d.first and code <= d.last) return error.RecursiveCharmapEntry;
                map.replacements[byte] = try map.decodeGlyphs(a, table[start..end]);
            }
        }
        return map;
    }

    pub fn decodeGlyphs(self: *const Charmap, a: std.mem.Allocator, bytes: []const u8) ![]const u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(a);
        for (bytes) |code| {
            if (self.replacements[code]) |replacement| {
                try out.appendSlice(a, replacement);
            } else if (!try appendGlyph(&out, a, code)) return error.UnmappedTextByte;
        }
        return out.toOwnedSlice(a);
    }
};

test "charmap expands dictionary phrases including empty entries and rejects recursion" {
    const a = std.testing.allocator;
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const spec: Charmap.Spec = .{
        .schema = "suikoden-ps1-charmap/1",
        .glyphs = &.{.{ .byte = 0x60, .text = "ö" }},
        .dictionary = .{ .address = 0x1000, .first = 0x90, .last = 0x91, .bytes = 8 },
    };
    const table = [_]u8{ 4, 0, 7, 0, 0x11, 0x60, 0xff, 0xff };
    const map = try Charmap.init(arena.allocator(), spec, &table, 0x1000);
    const word = try map.decodeGlyphs(a, &.{ 0x91, 0x90, 0x60 });
    defer a.free(word);
    try std.testing.expectEqualStrings("aöö", word);
    var recursive = table;
    recursive[4] = 0x90;
    try std.testing.expectError(error.RecursiveCharmapEntry, Charmap.init(arena.allocator(), spec, &recursive, 0x1000));
}
