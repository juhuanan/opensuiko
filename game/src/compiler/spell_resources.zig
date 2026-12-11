//! BATTLE.BIN resource inventory and indexed4 spell crops. This does not
//! resolve MAIN.EXE effect callbacks or compose a runtime atlas.
const std = @import("std");
const lzss = @import("lzss.zig");
const ps1_color = @import("ps1_color.zig");

pub const source_path = "DATA/00_INIT/BATTLE.BIN";
const load_base: u32 = 0x800AA000;
const section_count = 8;
const spell_pages = 10;
const packed_palette_offset = 0x1429C;
const page_width = 256; // Indexed4 texels, not upload words.
const page_height = 128;
const row_bytes = page_width / 2;
const PageBytes = [row_bytes * page_height]u8;

pub const Entry = struct {
    source_offset: usize,
    bytes: [8]u8,

    pub fn page(self: Entry) u8 {
        return self.bytes[2];
    }
};

pub const Piece = struct {
    source_offset: usize,
    header: [8]u8,
    entries: []const Entry,

    pub fn placement(self: Piece, entry: Entry) [2]i16 {
        return .{
            @as(i16, entry.bytes[0]) - self.header[4],
            @as(i16, entry.bytes[1]) - self.header[5],
        };
    }
};

pub const Frame = struct { piece: u8, ticks: u16 };
pub const Animation = struct { source_offset: usize, header: [4]u8, frames: []const Frame };
pub const Page = struct { source_offset: usize, compressed_len: usize, bytes: *const PageBytes };
pub const Palette = struct { source_offset: usize, words: [32]u16 };
pub const Section = struct {
    header_offset: usize,
    d_flags: u8,
    initial_slot_base: u8,
    initial_palette_base: u8,
    tables: struct { c: usize, d: ?usize, e: usize, f: usize },
    pages: []const Page,
    palettes: []const Palette,
    pieces: []const Piece,
    animations: []const Animation,
};

pub const Archive = struct {
    sections: [section_count]Section,
    packed_palette: Page,

    /// Resolve an ordinary entry through its section's C-table. Section 0
    /// has a different draw consumer and is inventoried but not sampled here.
    pub fn crop(self: *const Archive, allocator: std.mem.Allocator, section_index: usize, entry: Entry) !Image {
        if (section_index == 0 or section_index >= self.sections.len) return error.NotSpellSection;
        const pages = self.sections[section_index].pages;
        if (entry.page() >= pages.len) return error.InvalidPageIndex;
        return cropIndexed4(allocator, pages[entry.page()].bytes, self.packed_palette.bytes, entry);
    }
};

fn span(data: []const u8, at: usize, len: usize) ![]const u8 {
    if (at > data.len or len > data.len - at) return error.TruncatedBattleResource;
    return data[at..][0..len];
}

fn word(data: []const u8, at: usize) !u32 {
    return std.mem.readInt(u32, (try span(data, at, 4))[0..4], .little);
}

fn resolve(data: []const u8, address: u32) !usize {
    if (address < load_base or address - load_base >= data.len) return error.InvalidBattlePointer;
    return address - load_base;
}

fn pointer(data: []const u8, at: usize) !usize {
    return resolve(data, try word(data, at));
}

/// Allocations belong to the caller's arena. Shared C entries reuse one
/// strict decode by file offset; the section-local upload order is retained.
pub fn decode(arena: std.mem.Allocator, data: []const u8) !Archive {
    var cache: std.AutoHashMapUnmanaged(usize, Page) = .empty;
    defer cache.deinit(arena);
    var archive: Archive = undefined;
    for (&archive.sections, 0..) |*section, index| {
        const at = try pointer(data, index * 4);
        const header = try span(data, at, 24);
        const piece_count = std.mem.readInt(u16, header[0..2], .little);
        const anim_count = std.mem.readInt(u16, header[2..4], .little);
        const page_count = header[4];
        const d_flags = header[5];
        const palette_count = d_flags & 0x3f;
        if (index == 0) {
            if (page_count != 3 or d_flags != 0x83) return error.UnexpectedBattleSection;
        } else if (page_count != spell_pages or d_flags != 0) return error.UnexpectedBattleSection;

        const c = try pointer(data, at + 8);
        const d = if (try word(data, at + 12) == 0) null else try pointer(data, at + 12);
        const e = try pointer(data, at + 16);
        const f = try pointer(data, at + 20);
        if ((d != null) != (palette_count != 0)) return error.UnexpectedBattleSection;
        _ = try span(data, c, @as(usize, page_count) * 4);
        _ = try span(data, e, @as(usize, piece_count) * 4);
        _ = try span(data, f, @as(usize, anim_count) * 4);

        const pages = try arena.alloc(Page, page_count);
        for (pages, 0..) |*page, i| {
            const offset = try pointer(data, c + i * 4);
            const cached = try cache.getOrPut(arena, offset);
            if (!cached.found_existing) {
                const len = try word(data, offset);
                if (len == 0) return error.EmptyBattlePage;
                const decoded = lzss.decodeContainer(arena, data, offset) catch |err| switch (err) {
                    error.Truncation => return error.TruncatedBattleResource,
                    else => return err,
                };
                const bytes = decoded.output;
                if (bytes.len != @sizeOf(PageBytes)) return error.UnexpectedBattlePageSize;
                cached.value_ptr.* = .{ .source_offset = offset, .compressed_len = @intCast(decoded.used - 4), .bytes = bytes[0..@sizeOf(PageBytes)] };
            }
            page.* = cached.value_ptr.*;
        }

        const palettes = try arena.alloc(Palette, palette_count);
        if (d) |table| {
            _ = try span(data, table, @as(usize, palette_count) * 4);
            for (palettes, 0..) |*palette, i| {
                const offset = try pointer(data, table + i * 4);
                const raw = try span(data, offset, 64);
                palette.source_offset = offset;
                for (&palette.words, 0..) |*color, j| color.* = std.mem.readInt(u16, raw[j * 2 ..][0..2], .little);
            }
        }

        const pieces = try arena.alloc(Piece, piece_count);
        for (pieces, 0..) |*piece, i| {
            const offset = try pointer(data, e + i * 4);
            const raw_header = (try span(data, offset, 8))[0..8].*;
            const entries = try arena.alloc(Entry, raw_header[0]);
            for (entries, 0..) |*entry, j| {
                const start = offset + 8 + j * 8;
                entry.* = .{ .source_offset = start, .bytes = (try span(data, start, 8))[0..8].* };
                if (entry.page() >= page_count) return error.InvalidPageIndex;
            }
            piece.* = .{ .source_offset = offset, .header = raw_header, .entries = entries };
        }

        const animations = try arena.alloc(Animation, anim_count);
        for (animations, 0..) |*animation, i| {
            const offset = try pointer(data, f + i * 4);
            const raw_header = (try span(data, offset, 4))[0..4].*;
            const count = raw_header[0];
            const raw = try span(data, offset + 4, @as(usize, count) * 2);
            const frames = try arena.alloc(Frame, count);
            for (frames, 0..) |*frame, j| {
                const id = raw[j * 2];
                // Section 0 contains IDs beyond its local piece count. Preserve
                // those references verbatim rather than treating them as spells.
                if (index != 0 and id >= piece_count) return error.InvalidSpellPieceIndex;
                const ticks = raw[j * 2 + 1];
                frame.* = .{ .piece = id, .ticks = if (ticks == 0) 256 else ticks };
            }
            animation.* = .{ .source_offset = offset, .header = raw_header, .frames = frames };
        }

        section.* = .{
            .header_offset = at,
            .d_flags = d_flags,
            .initial_slot_base = header[6],
            .initial_palette_base = header[7],
            .tables = .{ .c = c, .d = d, .e = e, .f = f },
            .pages = pages,
            .palettes = palettes,
            .pieces = pieces,
            .animations = animations,
        };
    }
    archive.packed_palette = archive.sections[1].pages[spell_pages - 1];
    if (archive.packed_palette.source_offset != packed_palette_offset or cache.count() != 13)
        return error.UnexpectedSpellPages;
    for (archive.sections[2..]) |section| {
        for (section.pages, archive.sections[1].pages) |actual, expected| {
            if (actual.source_offset != expected.source_offset) return error.UnexpectedSpellPages;
        }
    }
    return archive;
}

pub const Image = @import("area_art.zig").RgbaImage;

fn rgbChannel(word_value: u16, shift: u4) u8 {
    return ps1_color.channel5(word_value, shift);
}

/// Same scope as Python entry_image: an indexed4 crop, not blend/effect
/// composition. Only index 0 is transparent (even an RGB555 black at a
/// nonzero index is opaque). The caller owns the returned pixel allocation.
pub fn cropIndexed4(allocator: std.mem.Allocator, page: *const PageBytes, bank: *const PageBytes, entry: Entry) !Image {
    const b = entry.bytes;
    const flags = b[7];
    const flip_x = flags & 2 != 0;
    const flip_y = !flip_x and flags & 1 != 0;
    // Subtract half the 256-texel page in wrapping UV space.
    const u: usize = (b[3] & 15) * 8 -% @as(u8, if (flags & 0x80 != 0) 128 else 0);
    const v: usize = (b[3] >> 4) * 8;
    const w = @as(usize, b[4]) + 1;
    const h = @as(usize, b[5]) + 1;
    if (u + w > page_width or v + h > page_height) return error.SpellCropOutsidePage;

    const slot: usize = b[6];
    const palette_start = row_bytes * (slot / 2) + 64 + 32 * (slot % 2);
    var colors: [16][4]u8 = undefined;
    colors[0] = .{ 0, 0, 0, 0 };
    for (colors[1..], 1..) |*color, i| {
        const value = std.mem.readInt(u16, bank[palette_start + 2 * i ..][0..2], .little);
        color.* = .{ rgbChannel(value, 0), rgbChannel(value, 5), rgbChannel(value, 10), 255 };
    }
    const pixels = try allocator.alloc([4]u8, w * h);
    for (0..h) |y| {
        const sy = v + if (flip_y) h - 1 - y else y;
        for (0..w) |x| {
            const sx = u + if (flip_x) w - 1 - x else x;
            const packed_byte = page[sy * row_bytes + sx / 2];
            const color_index = if (sx % 2 == 0) packed_byte & 15 else packed_byte >> 4;
            pixels[y * w + x] = colors[color_index];
        }
    }
    return .{ .width = @intCast(w), .height = @intCast(h), .pixels = pixels };
}

test "spell crop wraps right, honors horizontal priority, and uses index transparency" {
    var page: PageBytes = @splat(0);
    var bank: PageBytes = @splat(0);
    page[64] = 0x10;
    page[row_bytes + 64] = 0x32;
    // Last slot, including a colored zero and black nonzero index.
    const end = bank.len;
    bank[end - 32] = 31;
    bank[end - 28] = 16;
    bank[end - 25] = 0x7c;
    const entry: Entry = .{ .source_offset = 0, .bytes = .{ 0, 0, 0, 0, 1, 1, 255, 0x83 } };
    const allocator = std.testing.allocator;
    const image = try cropIndexed4(allocator, &page, &bank, entry);
    defer allocator.free(image.pixels);
    try std.testing.expectEqualSlices([4]u8, &.{
        .{ 0, 0, 0, 255 },   .{ 0, 0, 0, 0 },
        .{ 0, 0, 255, 255 }, .{ 131, 0, 0, 255 },
    }, image.pixels);
    var vertical = entry;
    vertical.bytes[7] = 0x81;
    const flipped = try cropIndexed4(allocator, &page, &bank, vertical);
    defer allocator.free(flipped.pixels);
    try std.testing.expectEqualSlices([4]u8, &.{
        .{ 131, 0, 0, 255 }, .{ 0, 0, 255, 255 },
        .{ 0, 0, 0, 0 },     .{ 0, 0, 0, 255 },
    }, flipped.pixels);
}

test "bounds failures are returned before sampling or reading pointers" {
    const blank: PageBytes = @splat(0);
    const entry: Entry = .{ .source_offset = 0, .bytes = .{ 0, 0, 0, 0xff, 0, 8, 0, 0 } };
    const allocator = std.testing.allocator;
    try std.testing.expectError(error.SpellCropOutsidePage, cropIndexed4(allocator, &blank, &blank, entry));
    try std.testing.expectError(error.TruncatedBattleResource, decode(allocator, &.{}));
    try std.testing.expectError(error.InvalidBattlePointer, decode(allocator, &.{ 0, 0, 0, 0 }));
}
