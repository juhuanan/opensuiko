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
