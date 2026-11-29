const std = @import("std");
const Rules = @import("inn_content").Rules;

const overlay_base = 0x80010000;
const inn_room = 7;
const innkeeper = 2;
const choice_index = 46;
const inn_script = [_]u8{
    0x17, 0x00, 0x1c, 0x01, 0x01, 0x2c, 0x02, 0x18, 0x17, 0x80, 0x12, 0x01, 0x08,
    0x1c, 0x01, 0x01, 0x2e, 0x05, 0x00, 0x03, 0x01, 0x18, 0x46, 0x2f, 0x83, 0xfc,
    0xfb, 0x43, 0x06, 0x01, 0xfd, 0xfc, 0xfd, 0xfb, 0x43, 0x07, 0xff, 0xfd, 0x00,
};

// The US v1.1 VB6 layout and script are pinned by assets/inn.provenance.json.
pub fn extract(arena: std.mem.Allocator, data: []const u8) !Rules {
    const root = try pointer(data, 0);
    const rooms = try pointer(data, root + 8);
    const room = try bytes(data, rooms + inn_room * 16, 16);
    if (room[4] <= innkeeper) return error.MissingInnkeeper;
    const entities = try pointer(data, rooms + inn_room * 16);
    const interaction = try pointer(data, entities + innkeeper * 24 + 20);
    if (!std.mem.eql(u8, try bytes(data, interaction, inn_script.len), &inn_script)) return error.UnsupportedInnScript;

    const arguments = try pointer(data, root + 16);
    const context = try pointer(data, arguments + 12 + 4);
    const rate = try bytes(data, try pointer(data, context), 2);
    const failure = try pointer(data, context + 4);
    const text_tables = try pointer(data, root + 20);
    const text_table = try pointer(data, text_tables + 4);
    const choice_text = try pointer(data, text_table + choice_index * 4);

    var labels = std.mem.splitScalar(u8, try decodeText(arena, data[choice_text..]), '\n');
    const stay = labels.next() orelse return error.UnsupportedInnChoices;
    const decline = labels.next() orelse return error.UnsupportedInnChoices;
    const save = labels.next() orelse return error.UnsupportedInnChoices;
    if (!std.mem.eql(u8, stay, "Stay") or !std.mem.eql(u8, decline, "Don't stay") or
        !std.mem.eql(u8, save, "Save") or labels.next() != null) return error.UnsupportedInnChoices;

    const rules: Rules = .{
        .schema = Rules.schema_id,
        .room = "vb6_inn",
        .npc = "innkeeper",
        .price_per_member = @as(u16, rate[0]) * rate[1],
        .choices = .{ stay, decline },
        .insufficient_funds = try decodeText(arena, data[failure..]),
    };
    try rules.validate();
    return rules;
}

fn bytes(data: []const u8, offset: usize, count: usize) ![]const u8 {
    if (offset > data.len or count > data.len - offset) return error.TruncatedOverlay;
    return data[offset..][0..count];
}

fn pointer(data: []const u8, offset: usize) !usize {
    const address = std.mem.readInt(u32, (try bytes(data, offset, 4))[0..4], .little);
    if (address < overlay_base or address - overlay_base >= data.len) return error.InvalidOverlayPointer;
    return address - overlay_base;
}

// The inn fields use NUL-terminated plain text in the original glyph encoding.
fn decodeText(arena: std.mem.Allocator, data: []const u8) ![]const u8 {
    const input = data[0..@min(data.len, Rules.max_text_bytes + 1)];
    const end = std.mem.indexOfScalar(u8, input, 0) orelse return error.UnterminatedInnText;
    const text = try arena.alloc(u8, end);
    for (input[0..end], text) |glyph, *out| {
        out.* = switch (glyph) {
            0x01 => '\n',
            0x10 => ' ',
            0x11...0x2a => 'a' + (glyph - 0x11),
            0x2b...0x44 => 'A' + (glyph - 0x2b),
            0x53 => '\'',
            0x56 => '.',
            else => return error.UnsupportedInnText,
        };
    }
    return text;
}

test "inn extraction rejects truncated pointers and dialogue controls" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.TruncatedOverlay, extract(arena.allocator(), &.{0}));
    try std.testing.expectError(error.InvalidOverlayPointer, extract(arena.allocator(), &.{ 0, 0, 0, 0 }));
    try std.testing.expectError(error.UnterminatedInnText, decodeText(arena.allocator(), &.{0x11}));
    try std.testing.expectError(error.UnsupportedInnText, decodeText(arena.allocator(), &.{ 0x02, 0 }));
}
