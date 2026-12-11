const std = @import("std");
const catalog = @import("catalog.zig");
const japanese = @import("japanese_text.zig");
const compiler_text = @import("text.zig");
const disc = @import("disc.zig");
const ps1 = @import("ps1_release.zig");
const ps1_reader = @import("ps1_reader.zig");
const Rules = @import("inn_content").Rules;

pub const disc_path = ps1.vb6_path;
pub const Text = enum { english, japanese };
const na11 = ps1.vb6Pin(.north_america_1_1);
const na10 = ps1.vb6Pin(.north_america_1_0);
pub const max_overlay_size = @max(na11.size, na10.size, ps1.vb6Pin(.japan_1_1).size);

pub fn textForRelease(release: ps1.Id) Text {
    return switch (release) {
        .north_america_1_1, .north_america_1_0, .europe, .asia => .english,
        .japan_1_1, .japan_original => .japanese,
    };
}

const overlay_base = 0x80010000;
const inn_room = 7;
const innkeeper = 2;
const choice_index = 46;
const inn_script = [_]u8{
    0x17, 0x00, 0x1c, 0x01, 0x01, 0x2c, 0x02, 0x18, 0x17, 0x80, 0x12, 0x01, 0x08,
    0x1c, 0x01, 0x01, 0x2e, 0x05, 0x00, 0x03, 0x01, 0x18, 0x46, 0x2f, 0x83, 0xfc,
    0xfb, 0x43, 0x06, 0x01, 0xfd, 0xfc, 0xfd, 0xfb, 0x43, 0x07, 0xff, 0xfd, 0x00,
};

pub const Layout = struct {
    script_offset: usize,
    context_offset: usize,
    rate_offset: usize,
    rate: u8,
    multiplier: u8,
    choices_offset: usize,
    insufficient_funds_offset: usize,

    pub fn pricePerMember(self: Layout) u16 {
        return @as(u16, self.rate) * self.multiplier;
    }
};

// Follow the interaction and service pointer chain in the selected overlay.
pub fn inspect(data: []const u8) !Layout {
    const root = try pointer(data, 0);
    const rooms = try pointer(data, root + 8);
    const room = try bytes(data, rooms + inn_room * 16, 16);
    if (room[4] <= innkeeper) return error.MissingInnkeeper;
    const entities = try pointer(data, rooms + inn_room * 16);
    const interaction = try pointer(data, entities + innkeeper * 24 + 20);
    if (!std.mem.eql(u8, try bytes(data, interaction, inn_script.len), &inn_script)) return error.UnsupportedInnScript;

    const arguments = try pointer(data, root + 16);
    const context = try pointer(data, arguments + 12 + 4);
    const rate_offset = try pointer(data, context);
    const rate = try bytes(data, rate_offset, 2);
    const text_tables = try pointer(data, root + 20);
    const text_table = try pointer(data, text_tables + 4);
    return .{
        .script_offset = interaction,
        .context_offset = context,
        .rate_offset = rate_offset,
        .rate = rate[0],
        .multiplier = rate[1],
        .choices_offset = try pointer(data, text_table + choice_index * 4),
        .insufficient_funds_offset = try pointer(data, context + 4),
    };
}

pub const DiscInn = struct {
    profile: *const ps1.Profile,
    file: catalog.CatalogEntry,
    sha256: [64]u8,
    data: []u8,
    layout: Layout,
    text: Text,
};

/// The caller owns the overlay bytes. The entry path belongs to the catalog.
pub fn readDisc(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !DiscInn {
    const profile = try ps1.identifyRetail(io, allocator, image, entries);
    const pin = ps1.vb6Pin(profile.id);
    const vb6 = ps1.readPinned(io, allocator, image, entries, disc_path, pin, profile.id) catch |err| switch (err) {
        error.SourceSizeMismatch => return error.InnOverlaySizeMismatch,
        error.SourceDigestMismatch => return error.InnOverlayDigestMismatch,
        else => return err,
    };
    errdefer allocator.free(vb6.data);
    return .{ .profile = profile, .file = vb6.entry, .sha256 = pin.sha256.*, .data = vb6.data, .layout = try inspect(vb6.data), .text = textForRelease(profile.id) };
}

/// Detached overlays have no executable pair to identify their release.
/// Retain the English structural checks used by the original overlay input.
pub fn extractOverlay(allocator: std.mem.Allocator, data: []const u8) !Rules {
    if (data.len != na11.size and data.len != na10.size) return error.WrongVb6OverlaySize;
    return extract(allocator, data);
}

pub fn extract(arena: std.mem.Allocator, data: []const u8) !Rules {
    return rulesForText(arena, data, try inspect(data), .english);
}

pub fn rulesForText(arena: std.mem.Allocator, data: []const u8, layout: Layout, text: Text) !Rules {
    const choice_data = data[layout.choices_offset..];
    const funds_data = data[layout.insufficient_funds_offset..];
    const choices = switch (text) {
        .english => try decodeText(arena, choice_data),
        .japanese => try japanese.decode(arena, choice_data[0..@min(choice_data.len, Rules.max_text_bytes + 1)], .compact),
    };
    var labels = std.mem.splitScalar(u8, choices, '\n');
    const stay = labels.next() orelse return error.UnsupportedInnChoices;
    const decline = labels.next() orelse return error.UnsupportedInnChoices;
    const save = labels.next() orelse return error.UnsupportedInnChoices;
    if (text == .english and compiler_text.active_pal_translation != null) {
        if (stay.len == 0 or decline.len == 0 or save.len == 0) return error.UnsupportedInnChoices;
    } else {
        const expected: [3][]const u8 = switch (text) {
            .english => .{ "Stay", "Don't stay", "Save" },
            .japanese => .{ "「泊まる」", "「泊まらない」", "「セーブする」" },
        };
        for ([3][]const u8{ stay, decline, save }, expected) |actual, want| {
            if (!std.mem.eql(u8, actual, want)) return error.UnsupportedInnChoices;
        }
    }
    if (labels.next() != null) return error.UnsupportedInnChoices;

    const rules: Rules = .{
        .schema = Rules.schema_id,
        .room = "vb6_inn",
        .npc = "innkeeper",
        .price_per_member = layout.pricePerMember(),
        .choices = .{ stay, decline },
        .insufficient_funds = switch (text) {
            .english => try decodeText(arena, funds_data),
            .japanese => try japanese.decode(arena, funds_data[0..@min(funds_data.len, 2 * (Rules.max_text_bytes + 1))], .little_endian_u16),
        },
    };
    try rules.validate();
    return rules;
}

fn bytes(data: []const u8, offset: usize, count: usize) ![]const u8 {
    if (offset > data.len or count > data.len - offset) return error.TruncatedOverlay;
    return data[offset..][0..count];
}

fn pointer(data: []const u8, offset: usize) !usize {
    return ps1_reader.pointer(data, offset, overlay_base) catch |err| switch (err) {
        error.SourceShort => error.TruncatedOverlay,
        error.PointerOutsideSource => error.InvalidOverlayPointer,
    };
}

// The inn fields use NUL-terminated plain text in the original glyph encoding.
fn decodeText(arena: std.mem.Allocator, data: []const u8) ![]const u8 {
    const input = data[0..@min(data.len, Rules.max_text_bytes + 1)];
    const end = std.mem.indexOfScalar(u8, input, 0) orelse return error.UnterminatedInnText;
    if (compiler_text.active_charmap != null) {
        const decoded = try compiler_text.decodeText(arena, input[0..end], 0);
        if (std.mem.indexOf(u8, decoded, "\\x") != null or std.mem.indexOf(u8, decoded, "[---]") != null) return error.UnsupportedInnText;
        return decoded;
    }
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

test "PS1 inn inspects the shared service before applying a text decoder" {
    var data: [0x300]u8 = @splat(0);
    const fixture = struct {
        fn ptr(buf: []u8, offset: usize, target: u32) void {
            std.mem.writeInt(u32, buf[offset..][0..4], overlay_base + target, .little);
        }
    };
    fixture.ptr(&data, 0, 0x10);
    fixture.ptr(&data, 0x10 + 8, 0x30);
    const room = 0x30 + 7 * 16;
    data[room + 4] = 3;
    fixture.ptr(&data, room, 0xc0);
    fixture.ptr(&data, 0xc0 + 2 * 24 + 20, 0x120);
    @memcpy(data[0x120..][0..inn_script.len], &inn_script);
    fixture.ptr(&data, 0x10 + 16, 0x160);
    fixture.ptr(&data, 0x160 + 16, 0x180);
    fixture.ptr(&data, 0x180, 0x1a0);
    fixture.ptr(&data, 0x180 + 4, 0x1b0);
    data[0x1a0..][0..2].* = .{ 75, 2 };
    fixture.ptr(&data, 0x10 + 20, 0x1d0);
    fixture.ptr(&data, 0x1d0 + 4, 0x200);
    fixture.ptr(&data, 0x200 + 46 * 4, 0x2d0);
    data[0x2d0] = 0xdf;

    const layout = try inspect(&data);
    try std.testing.expectEqual(@as(u16, 150), layout.pricePerMember());
    try std.testing.expectEqual(@as(usize, 0x2d0), layout.choices_offset);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.UnsupportedInnChoices, rulesForText(arena.allocator(), &data, layout, textForRelease(.japan_1_1)));
    // Compact choices and a wide funds message come through different pointers.
    const labels = [_]u8{ 0xdf, 2, 5, 0x64, 0x70, 0xe0, 0x0e, 0xdf, 2, 5, 0x64, 0x6e, 0x5a, 0x47, 0xe0, 0x0e, 0xdf, 0xa3, 0xdc, 0xd4, 0x52, 0x70, 0xe0, 0 };
    @memcpy(data[layout.choices_offset..][0..labels.len], &labels);
    data[layout.insufficient_funds_offset..][0..4].* = .{ 0x0b, 1, 0, 0 };
    const rules = try rulesForText(arena.allocator(), &data, layout, .japanese);
    try std.testing.expectEqualStrings("「泊まらない」", rules.choices[1]);
    try std.testing.expectEqualStrings("金", rules.insufficient_funds);
    try std.testing.expectEqual(@as(u16, 150), rules.price_per_member);
    data[0x120] ^= 1;
    try std.testing.expectError(error.UnsupportedInnScript, inspect(&data));
}
