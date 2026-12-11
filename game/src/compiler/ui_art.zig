//! Canonical glyph and default window contributions for the room atlas.
//! No final atlas coordinates or text rendering policy are assigned here.
const std = @import("std");
const catalog = @import("catalog.zig");
const ps1 = @import("ps1_release.zig");
const text = @import("text.zig");
const mips = @import("war_source.zig");
const pixels = @import("ui_pixels.zig");
const zon = @import("zon_fmt.zig");
const Pixel = @import("rgba_png.zig").Pixel;

pub const Role = enum { center, top_left, top_right, bottom_left, bottom_right, top, bottom, left, right };
const UploadRole = enum { ui, glyph_top, glyph_bottom, palettes };
const VramRect = struct { x_words: u16, y: u16, w_words: u16, h: u16 };
const Upload = struct { role: UploadRole, va: u32, rect: VramRect, payload: []const u8 };
const Uv = struct { u: u8, v: u8 };

pub const Glyph = struct {
    code: u8,
    character: u8,
    advance: u8,
    uv: ?Uv = null,
    pixels: ?[8 * 12]Pixel = null,
};
pub const WindowPiece = struct { role: Role, uv: Uv, pixels: [12 * 12]Pixel };
pub const Contribution = struct {
    // In Python's allocation order (space does not allocate a rectangle).
    glyphs: [73]Glyph,
    window: [9]WindowPiece,
    provenance: []const u8,
};

pub const AtlasRect = struct { x: u16, y: u16, w: u16, h: u16 };
pub const GlyphRow = struct { character: []const u8, rect: ?AtlasRect, advance: u8 };
pub const WindowRow = struct { role: Role, rect: AtlasRect };
pub const PlacedFont = struct {
    // No default: `stringifyCompactAlloc` must not drop the document schema.
    schema: []const u8,
    glyphs: [73]GlyphRow,
    window: [9]WindowRow,
};

pub const JapaneseGlyph = struct {
    id: u16,
    character: []const u8,
    advance: u8,
    pixels: ?[12 * 12]Pixel = null,
};

pub const JapaneseContribution = struct {
    glyphs: []const JapaneseGlyph,
    window: [9]WindowPiece,
};

pub const PlacedJapaneseFont = struct {
    schema: []const u8,
    glyphs: []const GlyphRow,
    window: [9]WindowRow,
};

pub fn placedJapaneseFont(
    allocator: std.mem.Allocator,
    art: *const JapaneseContribution,
    glyph_rects: []const ?AtlasRect,
    window_rects: [9]AtlasRect,
    atlas_width: u16,
    atlas_height: u16,
) !PlacedJapaneseFont {
    if (glyph_rects.len != art.glyphs.len) return error.InvalidUiAtlasPlacement;
    const rows = try allocator.alloc(GlyphRow, art.glyphs.len);
    for (art.glyphs, glyph_rects, rows) |glyph, rect, *row| {
        if ((glyph.pixels == null) != (rect == null)) return error.InvalidUiAtlasPlacement;
        if (rect) |r| try validatePlacement(r, 12, 12, atlas_width, atlas_height);
        row.* = .{ .character = glyph.character, .rect = rect, .advance = glyph.advance };
    }
    var window: [9]WindowRow = undefined;
    for (&art.window, window_rects, &window) |*piece, rect, *row| {
        try validatePlacement(rect, 12, 12, atlas_width, atlas_height);
        row.* = .{ .role = piece.role, .rect = rect };
    }
    return .{ .schema = "suikoden-ui-font/1", .glyphs = rows, .window = window };
}

pub fn compileJapanese(allocator: std.mem.Allocator, exe: ps1.Executables, layout: ps1.RoomLayout) !JapaneseContribution {
    const jp = @import("japanese_text.zig");
    const slus = exe.boot;
    const main = exe.main.body;
    if (try catalog.readU32(slus.file, 0x18) != catalog.slus_base or try catalog.readU32(slus.file, 0x1c) != slus.body.len)
        return error.InvalidUiExeMapping;
    const page0_va = try mips.address(slus.body, try catalog.toOffset(catalog.slus_base, layout.ui_upload_pair, slus.body.len));
    const page0_off = try catalog.toOffset(catalog.slus_base, page0_va, slus.body.len);
    const pal_va = try mips.address(slus.body, try catalog.toOffset(catalog.slus_base, layout.ui_palettes_pair, slus.body.len));
    const pal_off = try catalog.toOffset(catalog.slus_base, pal_va, slus.body.len);
    if (8192 > slus.body.len - page0_off or 256 > slus.body.len - pal_off) return error.TruncatedUiUpload;
    var clut: [16]u16 = undefined;
    for (&clut, 0..) |*word, i| word.* = try catalog.readU16(slus.body, pal_off + i * 2);

    var window: [9]WindowPiece = undefined;
    for (&window, std.enums.values(Role), 0..) |*piece, role, i| {
        const va = layout.window_uv + 2 * @as(u32, @intCast(i));
        const uv: Uv = .{
            .u = try catalog.vbyte(main, catalog.main_base, va),
            .v = try catalog.vbyte(main, catalog.main_base, va + 1),
        };
        if (@as(usize, uv.u) + 12 > 128 or @as(usize, uv.v) + 12 > 128) return error.InvalidUiTextureRect;
        var out_px: [12 * 12]Pixel = undefined;
        for (0..12) |y| for (0..12) |x| {
            const pu = @as(usize, uv.u) + x;
            const pv = @as(usize, uv.v) + y;
            const packed_byte = slus.body[page0_off + pv * 64 + pu / 2];
            const index = if (pu % 2 == 0) packed_byte & 15 else packed_byte >> 4;
            out_px[y * 12 + x] = pixels.rgba(clut[index], .psx_window);
        };
        piece.* = .{ .role = role, .uv = uv, .pixels = out_px };
    }

    var out_glyphs: std.ArrayList(JapaneseGlyph) = .empty;
    for (jp.glyphs, 0..) |value, id| {
        const ch = value orelse if (id == 0xec) "\u{e0ec}" else continue;
        if (id == 0x10) {
            try out_glyphs.append(allocator, .{ .id = @intCast(id), .character = ch, .advance = 12, .pixels = null });
            continue;
        }
        const page = page0_off + (id / 100) * 8192;
        if (slus.body.len < page + 8192) return error.TruncatedUiUpload;
        var out_px: [12 * 12]Pixel = undefined;
        for (0..12) |y| for (0..12) |x| {
            const u = id % 10 * 12 + x;
            const v = id / 10 % 10 * 12 + y;
            const index = (slus.body[page + v * 64 + u / 2] >> @intCast(4 * (u % 2))) & 15;
            out_px[y * 12 + x] = pixels.rgba(clut[index], .binary);
        };
        try out_glyphs.append(allocator, .{ .id = @intCast(id), .character = ch, .advance = 12, .pixels = out_px });
    }
    return .{ .glyphs = try out_glyphs.toOwnedSlice(allocator), .window = window };
}

fn validatePlacement(rect: AtlasRect, w: u16, h: u16, width: u16, height: u16) !void {
    if (rect.w != w or rect.h != h or @as(u32, rect.x) + rect.w > width or
        @as(u32, rect.y) + rect.h > height) return error.InvalidUiAtlasPlacement;
}

/// Convert owner-assigned rectangles to canonical ui.zon rows. The owner
/// must use the same rectangles when composing the shared atlas image.
pub fn placedFont(
    allocator: std.mem.Allocator,
    art: *const Contribution,
    glyph_rects: [73]?AtlasRect,
    window_rects: [9]AtlasRect,
    atlas_width: u16,
    atlas_height: u16,
) !PlacedFont {
    var result: PlacedFont = .{ .schema = "suikoden-ui-font/1", .glyphs = undefined, .window = undefined };
    for (&art.glyphs, glyph_rects, &result.glyphs) |*glyph, rect, *row| {
        if ((glyph.pixels == null) != (rect == null)) return error.InvalidUiAtlasPlacement;
        if (rect) |r| try validatePlacement(r, 8, 12, atlas_width, atlas_height);
        row.* = .{ .character = try allocator.dupe(u8, &.{glyph.character}), .rect = rect, .advance = glyph.advance };
    }
    for (&art.window, window_rects, &result.window) |*piece, rect, *row| {
        try validatePlacement(rect, 12, 12, atlas_width, atlas_height);
        row.* = .{ .role = piece.role, .rect = rect };
    }
    return result;
}

const Source = struct {
    uploads: [4]Upload,
    cluts: [8][16]u16,

    fn sample(self: *const Source, u: usize, v: usize) u16 {
        // Qualified tpage (960,0), 4 bpp with CLUT (1008,504).
        // Uploads do not overlap at these coordinates; glyph pages follow
        // the left UI plane in x, with two uploads in y.
        const upload: usize = if (u < 128) 0 else if (v < 128) 1 else 2;
        const i = u % 128;
        const packed_byte = self.uploads[upload].payload[(v % 128) * 64 + i / 2];
        const index = if (i % 2 == 0) packed_byte & 15 else packed_byte >> 4;
        return self.cluts[0][index];
    }

    fn crop(self: *const Source, comptime w: usize, comptime h: usize, uv: Uv, alpha: pixels.Alpha) ![w * h]Pixel {
        if (@as(usize, uv.u) + w > 256 or @as(usize, uv.v) + h > 256 or
            (uv.u < 128 and @as(usize, uv.v) + h > 128)) return error.InvalidUiTextureRect;
        var out: [w * h]Pixel = undefined;
        for (&out, 0..) |*pixel, i| {
            pixel.* = pixels.rgba(self.sample(@as(usize, uv.u) + i % w, @as(usize, uv.v) + i / w), alpha);
        }
        return out;
    }
};

fn readSource(slus: []const u8, first_pair: u32) !Source {
    const base = catalog.slus_base;
    const Specs = struct { role: UploadRole, pair: u32, rect: VramRect };
    const specs = [_]Specs{
        .{ .role = .ui, .pair = 0x00, .rect = .{ .x_words = 960, .y = 0, .w_words = 32, .h = 128 } },
        .{ .role = .glyph_top, .pair = 0x24, .rect = .{ .x_words = 992, .y = 0, .w_words = 32, .h = 128 } },
        .{ .role = .glyph_bottom, .pair = 0x44, .rect = .{ .x_words = 992, .y = 128, .w_words = 32, .h = 128 } },
        .{ .role = .palettes, .pair = 0x74, .rect = .{ .x_words = 1008, .y = 504, .w_words = 16, .h = 8 } },
    };
    var source: Source = undefined;
    for (specs, &source.uploads) |spec, *upload| {
        const pair_off = try catalog.toOffset(base, first_pair + spec.pair, slus.len);
        const va = try mips.address(slus, pair_off);
        const off = try catalog.toOffset(base, va, slus.len);
        const size = @as(usize, spec.rect.w_words) * spec.rect.h * 2;
        if (size > slus.len - off) return error.TruncatedUiUpload;
        upload.* = .{ .role = spec.role, .va = va, .rect = spec.rect, .payload = slus[off..][0..size] };
    }
    for (&source.cluts, 0..) |*clut, row| {
        for (clut, 0..) |*word, i| word.* = try catalog.readU16(source.uploads[3].payload, (16 * row + i) * 2);
    }
    return source;
}

fn glyphUv(code: u8) Uv {
    var i = code - 0x11;
    if (i < 62) return .{ .u = 128 + 8 * (i & 15), .v = 12 * (i >> 4) };
    i += 26;
    return .{ .u = 128 + 8 * (i & 15), .v = (12 * (i >> 4)) -% 128 };
}

pub const ExtraGlyph = struct {
    character: []const u8,
    advance: u8,
    pixels: [8 * 12]Pixel,
};

pub fn compileExtraCharmapGlyphs(
    allocator: std.mem.Allocator,
    exe: ps1.Executables,
    layout: ps1.RoomLayout,
    spec: text.Charmap.Spec,
) ![]const ExtraGlyph {
    const source = try readSource(exe.boot.body, layout.ui_upload_pair);
    var out: std.ArrayList(ExtraGlyph) = .empty;
    for (spec.glyphs) |entry| {
        const uv = entry.uv orelse continue;
        try out.append(allocator, .{
            .character = entry.text,
            .advance = 8,
            .pixels = try source.crop(8, 12, .{ .u = uv[0], .v = uv[1] }, .binary),
        });
    }
    return out.toOwnedSlice(allocator);
}

pub fn placedExtendedFont(
    allocator: std.mem.Allocator,
    art: *const Contribution,
    glyph_rects: [73]?AtlasRect,
    extras: []const ExtraGlyph,
    extra_rects: []const AtlasRect,
    window_rects: [9]AtlasRect,
    atlas_width: u16,
    atlas_height: u16,
) !PlacedJapaneseFont {
    if (extras.len != extra_rects.len) return error.InvalidUiAtlasPlacement;
    const rows = try allocator.alloc(GlyphRow, art.glyphs.len + extras.len);
    for (&art.glyphs, glyph_rects, rows[0..art.glyphs.len]) |*glyph, rect, *row| {
        if ((glyph.pixels == null) != (rect == null)) return error.InvalidUiAtlasPlacement;
        if (rect) |r| try validatePlacement(r, 8, 12, atlas_width, atlas_height);
        row.* = .{ .character = try allocator.dupe(u8, &.{glyph.character}), .rect = rect, .advance = glyph.advance };
    }
    for (extras, extra_rects, rows[art.glyphs.len..]) |extra, rect, *row| {
        try validatePlacement(rect, 8, 12, atlas_width, atlas_height);
        row.* = .{ .character = extra.character, .rect = rect, .advance = extra.advance };
    }
    var window: [9]WindowRow = undefined;
    for (&art.window, window_rects, &window) |*piece, rect, *row| {
        try validatePlacement(rect, 12, 12, atlas_width, atlas_height);
        row.* = .{ .role = piece.role, .rect = rect };
    }
    return .{ .schema = "suikoden-ui-font/1", .glyphs = rows, .window = window };
}

pub fn compile(allocator: std.mem.Allocator, exe: ps1.Executables, layout: ps1.RoomLayout) !Contribution {
    const prev_map = text.active_charmap;
    text.active_charmap = null;
    defer text.active_charmap = prev_map;
    const slus = exe.boot;
    const main = exe.main.body;
    if (try catalog.readU32(slus.file, 0x18) != catalog.slus_base or try catalog.readU32(slus.file, 0x1c) != slus.body.len)
        return error.InvalidUiExeMapping;
    const source = try readSource(slus.body, layout.ui_upload_pair);
    var out: Contribution = undefined;
    var used: usize = 0;
    for (0x10..0x69) |number| {
        const code: u8 = @intCast(number);
        if (!text.isTextByte(code)) continue;
        // The canonical bitmap table includes only one-character
        // substitutions; toggles and digraphs remain text semantics.
        const decoded = try text.decodeText(allocator, &.{code}, 0);
        defer allocator.free(decoded);
        if (decoded.len != 1) continue;
        if (used == out.glyphs.len) return error.UiGlyphInventoryChanged;
        const glyph = &out.glyphs[used];
        used += 1;
        glyph.* = .{ .code = code, .character = decoded[0], .advance = 8 };
        if (code == 0x10) continue;
        const uv = glyphUv(code);
        glyph.uv = uv;
        glyph.pixels = try source.crop(8, 12, uv, .binary);
        if (code >= 0x11 and code <= 0x2a) {
            const trim = try catalog.vbyte(main, catalog.main_base, layout.window_uv + 0x3C + @as(u32, code) - 0x11);
            if (trim >= 8) return error.InvalidUiGlyphAdvance;
            glyph.advance -= trim;
        }
    }
    if (used != out.glyphs.len) return error.UiGlyphInventoryChanged;
    for (&out.window, std.enums.values(Role), 0..) |*piece, role, i| {
        const va = layout.window_uv + 2 * @as(u32, @intCast(i));
        const uv: Uv = .{
            .u = try catalog.vbyte(main, catalog.main_base, va),
            .v = try catalog.vbyte(main, catalog.main_base, va + 1),
        };
        if (@as(usize, uv.u) + 12 > 128) return error.InvalidUiTextureRect;
        piece.* = .{ .role = role, .uv = uv, .pixels = try source.crop(12, 12, uv, .psx_window) };
    }
    var uploads: [4]struct { role: UploadRole, va: u32, file_offset: usize, rect: VramRect, size: usize, sha256: []const u8 } = undefined;
    for (source.uploads, &uploads) |upload, *row| {
        row.* = .{
            .role = upload.role,
            .va = upload.va,
            .rect = upload.rect,
            .size = upload.payload.len,
            .file_offset = upload.va - catalog.slus_base + catalog.psx_header_size,
            .sha256 = try zon.sha256HexAlloc(allocator, upload.payload),
        };
    }
    out.provenance = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-ui-art-source/1",
        .source = exe.profile.boot_path,
        .lba = slus.lba,
        .size = slus.size,
        .uploads = uploads,
        .cluts = source.cluts,
        .window_uv_va = layout.window_uv,
        .glyph_trim_va = layout.window_uv + 0x3C,
    });
    return out;
}

test "glyph addressing keeps punctuation on the wrapped lower page" {
    try std.testing.expectEqual(Uv{ .u = 128, .v = 0 }, glyphUv(0x11));
    try std.testing.expectEqual(Uv{ .u = 232, .v = 36 }, glyphUv(0x4e));
    try std.testing.expectEqual(Uv{ .u = 192, .v = 188 }, glyphUv(0x4f));
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 128 }, pixels.rgba(0x8000, .psx_window));
}

test "atlas placement rejects altered dimensions and out-of-bounds crops" {
    try validatePlacement(.{ .x = 12, .y = 12, .w = 8, .h = 12 }, 8, 12, 20, 24);
    try std.testing.expectError(error.InvalidUiAtlasPlacement, validatePlacement(
        .{ .x = 12, .y = 12, .w = 9, .h = 12 },
        8,
        12,
        32,
        32,
    ));
    try std.testing.expectError(error.InvalidUiAtlasPlacement, validatePlacement(
        .{ .x = 13, .y = 12, .w = 8, .h = 12 },
        8,
        12,
        20,
        24,
    ));
}

pub fn mappedFont(a: std.mem.Allocator, exe: ps1.Executables, entries: []const text.Charmap.Glyph) ![]const @import("field_events").Localization.Glyph {
    const GlyphCell = @import("field_events").Localization.Glyph;
    const layout = try ps1.RoomLayout.forRelease(exe.profile.id);
    const source = try readSource(exe.boot.body, layout.ui_upload_pair);
    var result: std.ArrayList(GlyphCell) = .empty;
    for (entries) |entry| {
        const uv = entry.uv orelse continue;
        if (uv[0] < 128 or uv[0] > 248 or uv[1] > 244) return error.InvalidUiTextureRect;
        var cell = GlyphCell{ .character = entry.text, .ink = @splat(0), .shadow = @splat(0) };
        for (0..12) |y| for (0..8) |x| {
            const bit = @as(u16, 1) << @intCast(x);
            switch (source.sample(@as(usize, uv[0]) + x, @as(usize, uv[1]) + y)) {
                0 => {},
                0x7fff => cell.ink[y] |= bit,
                0x8000 => cell.shadow[y] |= bit,
                else => return error.UnexpectedPatchedFontColor,
            }
        };
        try result.append(a, cell);
    }
    return result.items;
}
