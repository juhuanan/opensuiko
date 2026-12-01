//! Source geography used by canonical world scenery, navigation and crossings.
//! Offsets are compiler-only provenance; callers consume indexed pages, CLUT
//! words, per-tile palette bindings and row-major tile codes.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const lzss = @import("lzss.zig");
const ps1_reader = @import("ps1_reader.zig");

pub const decoder = "suikoden-world-map-resources/1";
const overlay_base = 0x80080000;
pub const cell_pixels = 16;
pub const page_pixels = 128;
pub const tiles_per_page = (page_pixels / cell_pixels) * (page_pixels / cell_pixels);
pub const colors_per_palette = 256;

pub const Region = enum {
    a,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    j,
    k,
    z,

    pub fn roomId(self: Region) []const u8 {
        return switch (self) {
            inline else => |region| "world_" ++ @tagName(region),
        };
    }

    pub fn sourcePath(self: Region) []const u8 {
        return switch (self) {
            .a => "DATA/01_AREA.A/A_DATA.BIN",
            .b => "DATA/02_AREA.B/B_DATA.BIN",
            .c => "DATA/06_AREA.C/C_DATA.BIN",
            .d => "DATA/07_AREA.D/D_DATA.BIN",
            .e => "DATA/08_AREA.E/E_DATA.BIN",
            .f => "DATA/09_AREA.F/F_DATA.BIN",
            .g => "DATA/10_AREA.G/G_DATA.BIN",
            .h => "DATA/11_AREA.H/H_DATA.BIN",
            .j => "DATA/02_AREA.B/J_DATA.BIN",
            .k => "DATA/07_AREA.D/K_DATA.BIN",
            .z => "DATA/15_AREA.Z/Z_DATA.BIN",
        };
    }
};

pub const Cell = struct { column: u16, row: u16 };

pub const Dimensions = struct {
    columns: u16,
    rows: u16,

    pub fn count(self: Dimensions) usize {
        return @as(usize, self.columns) * self.rows;
    }

    pub fn index(self: Dimensions, cell: Cell) ?usize {
        if (cell.column >= self.columns or cell.row >= self.rows) return null;
        return @as(usize, cell.row) * self.columns + cell.column;
    }
};

pub const Span = struct {
    offset: usize,
    bytes: usize,

    fn slice(self: Span, source: []const u8) ![]const u8 {
        if (self.offset > source.len or self.bytes > source.len - self.offset)
            return error.WorldResourceOutOfBounds;
        return source[self.offset..][0..self.bytes];
    }
};

pub const Header = struct {
    dimensions: Dimensions,
    page_count: u8,
    palette_count: u8,
    movement_threshold: u16,
    descriptor_offset: usize,
    header_offset: usize,
    page_table: Span,
    palette_table: Span,
    selector_table: Span,
    cells_container: Span,
};

/// Upper bits select the page; lower six bits select its 16×16 tile.
pub const TileCode = enum(u16) {
    _,

    pub fn page(self: TileCode) usize {
        return @backingInt(self) / tiles_per_page;
    }

    pub fn tile(self: TileCode) usize {
        return @backingInt(self) % tiles_per_page;
    }
};

pub const Page = struct {
    container: Span,
    selector_span: Span,
    texels: []const u8,
    palette_by_tile: [tiles_per_page]u8,
};

pub const Palette = struct {
    span: Span,
    words: [colors_per_palette]u16,
};

pub const Map = struct {
    header: Header,
    pages: []const Page,
    palettes: []const Palette,
    cells: []const TileCode,

    pub fn deinit(self: Map, allocator: std.mem.Allocator) void {
        for (self.pages) |page| allocator.free(page.texels);
        allocator.free(self.pages);
        allocator.free(self.palettes);
        allocator.free(self.cells);
    }
};

pub const Source = struct {
    path: []const u8,
    lba: u64,
    size: u64,
    sha256: [64]u8,
};

pub const Resource = struct {
    region: Region,
    source: Source,
    map: Map,
};

pub fn load(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, region: Region) !Resource {
    const entry = try catalog.findEntry(entries, region.sourcePath());
    const bytes = try image.extract(io, allocator, entry.lba, entry.size);
    defer allocator.free(bytes);
    return .{
        .region = region,
        .source = .{
            .path = region.sourcePath(),
            .lba = entry.lba,
            .size = entry.size,
            .sha256 = catalog.sha256Hex(bytes),
        },
        .map = try decode(allocator, bytes),
    };
}

fn ptr(source: []const u8, field_offset: usize) !usize {
    return ps1_reader.pointer(source, field_offset, overlay_base);
}

fn ptrSpan(source: []const u8, field_offset: usize, bytes: usize) !Span {
    const span: Span = .{ .offset = try ptr(source, field_offset), .bytes = bytes };
    _ = try span.slice(source);
    return span;
}

fn containerSpan(source: []const u8, offset: usize) !Span {
    const length = try catalog.readU32(source, offset);
    if (length == 0 or @as(u64, length) + 4 > source.len - offset)
        return error.InvalidWorldContainer;
    return .{ .offset = offset, .bytes = @as(usize, length) + 4 };
}

pub fn decodeHeader(source: []const u8) !Header {
    const descriptor = try ptrSpan(source, 0, 0x20);
    const scene = try ptrSpan(source, descriptor.offset, 0x18);
    const bytes = try scene.slice(source);
    const dimensions: Dimensions = .{
        .columns = try catalog.readU16(bytes, 0),
        .rows = try catalog.readU16(bytes, 2),
    };
    const pages = bytes[4];
    const palettes = bytes[5];
    // Read and check each source, rather than constructing the header from
    // presumed dimensions. These are the verified layouts for US v1.1.
    if (dimensions.columns != 160 or dimensions.rows != 120 or pages != 5 or
        (palettes != 3 and palettes != 16))
        return error.UnsupportedWorldLayout;
    return .{
        .dimensions = dimensions,
        .page_count = pages,
        .palette_count = palettes,
        .movement_threshold = try catalog.readU16(source, descriptor.offset + 4),
        .descriptor_offset = descriptor.offset,
        .header_offset = scene.offset,
        .page_table = try ptrSpan(source, scene.offset + 8, 4 * @as(usize, pages)),
        .palette_table = try ptrSpan(source, scene.offset + 0x0c, 4 * @as(usize, palettes)),
        .selector_table = try ptrSpan(source, scene.offset + 0x10, 4 * @as(usize, pages)),
        .cells_container = try containerSpan(source, try ptr(source, scene.offset + 0x14)),
    };
}

fn decodeSized(allocator: std.mem.Allocator, source: []const u8, span: Span, expected_len: usize) ![]u8 {
    const bytes = try lzss.decodeContainerStrict(allocator, try span.slice(source));
    errdefer allocator.free(bytes);
    if (bytes.len != expected_len) return error.InvalidWorldDecodedSize;
    return bytes;
}

fn decodePage(allocator: std.mem.Allocator, source: []const u8, header: Header, index: usize) !Page {
    const container = try containerSpan(source, try ptr(source, header.page_table.offset + 4 * index));
    const selectors = try ptrSpan(source, header.selector_table.offset + 4 * index, tiles_per_page);
    const tile_palettes = (try selectors.slice(source))[0..tiles_per_page].*;
    for (tile_palettes) |palette| if (palette >= header.palette_count)
        return error.InvalidWorldPaletteSelector;
    return .{
        .container = container,
        .selector_span = selectors,
        .texels = try decodeSized(allocator, source, container, page_pixels * page_pixels),
        .palette_by_tile = tile_palettes,
    };
}

pub fn decode(allocator: std.mem.Allocator, source: []const u8) !Map {
    const header = try decodeHeader(source);
    const pages = try allocator.alloc(Page, header.page_count);
    errdefer allocator.free(pages);
    var decoded_pages: usize = 0;
    errdefer for (pages[0..decoded_pages]) |page| allocator.free(page.texels);
    for (pages, 0..) |*page, i| {
        page.* = try decodePage(allocator, source, header, i);
        decoded_pages += 1;
    }

    const palettes = try allocator.alloc(Palette, header.palette_count);
    errdefer allocator.free(palettes);
    for (palettes, 0..) |*palette, i| {
        const span = try ptrSpan(source, header.palette_table.offset + 4 * i, colors_per_palette * 2);
        const bytes = try span.slice(source);
        palette.span = span;
        for (&palette.words, 0..) |*word, j| word.* = try catalog.readU16(bytes, 2 * j);
    }

    const cell_bytes = try decodeSized(allocator, source, header.cells_container, header.dimensions.count() * 2);
    defer allocator.free(cell_bytes);
    const cells = try allocator.alloc(TileCode, header.dimensions.count());
    errdefer allocator.free(cells);
    for (cells, 0..) |*cell, i| {
        cell.* = @fromBackingInt(@intCast(try catalog.readU16(cell_bytes, 2 * i)));
        // Current disc resources do not contain the renderer's 0xffff
        // empty sentinel. Match the reference's stricter source boundary.
        if (cell.page() >= pages.len) return error.InvalidWorldTileCode;
    }
    return .{ .header = header, .pages = pages, .palettes = palettes, .cells = cells };
}

test "world resource rejects invalid pointer spans and compressed lengths" {
    var source: [0x80]u8 = @splat(0);
    try std.testing.expectError(error.PointerOutsideSource, decodeHeader(&source));
    std.mem.writeInt(u32, source[0..4], overlay_base + 0x61, .little);
    try std.testing.expectError(error.WorldResourceOutOfBounds, decodeHeader(&source));
    std.mem.writeInt(u32, source[0..4], overlay_base + 4, .little);
    std.mem.writeInt(u32, source[4..8], overlay_base + 0x24, .little);
    try std.testing.expectError(error.UnsupportedWorldLayout, decodeHeader(&source));
    try std.testing.expectError(error.InvalidWorldContainer, containerSpan(&source, 0x78));
    std.mem.writeInt(u32, source[0x78..0x7c], 5, .little);
    try std.testing.expectError(error.InvalidWorldContainer, containerSpan(&source, 0x78));
    try std.testing.expectError(error.SourceShort, containerSpan(&source, 0x7f));
}

test "world resource rejects incomplete LZSS tokens and wrong decoded sizes" {
    const a = std.testing.allocator;
    const truncated = [_]u8{ 2, 0, 0, 0, 1, 0 };
    const literal = [_]u8{ 2, 0, 0, 0, 0, 0x5a };
    try std.testing.expectError(error.Truncation, decodeSized(a, &truncated, .{ .offset = 0, .bytes = truncated.len }, 1));
    try std.testing.expectError(error.InvalidWorldDecodedSize, decodeSized(a, &literal, .{ .offset = 0, .bytes = literal.len }, 2));
}
