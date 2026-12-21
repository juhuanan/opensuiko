//! Suikoden II (`CDROM/260_IKKI/IDAT_*.BIN`) duel sprite & backdrop extractor.
//!
//! All seven `IDAT_*.BIN` overlays (`IDAT_A3`, `IDAT_A4`, `IDAT_B2`, `IDAT_D`,
//! `IDAT_D2`, `IDAT_D3`, `IDAT_J`) load at fixed RAM base `0x8002B000` and
//! embed the same 32-byte `c/d/e/f` section headers as `CDROM/120_PLAY/*.BIN`:
//! - Fighter sections: `b == 45` animations, `d_flags == 0x21` (4bpp 8,192 B
//!   pages, 16-color RGB555 CLUTs), `a = 45..79` draw pieces, `c_cnt = 9..15`.
//! - Backdrop / effect sections: `0x81xx` (8bpp 16,384 B pages, 256-color
//!   RGB555 CLUTs) and `0x22xx` / `0x23xx` (4bpp multi-palette sections).

const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_lzss = @import("compiler_shared").s2_lzss;
const ui_pixels = @import("compiler_shared").ui_pixels;
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const Pixel = rgba_png.Pixel;
pub const idat_base: u32 = 0x8002B000;
pub const page_dim: usize = 128;

pub const Error = error{
    InvalidDuelOverlay,
    InvalidDuelSection,
    UnexpectedPageSize,
};

pub const SubPiece = struct {
    dx: i16,
    dy: i16,
    u: u8,
    v: u8,
    width: u16,
    height: u16,
    page_idx: u8,
    clut_idx: u8,
    hflip: bool,
    vflip: bool,
    source_flags: u8 = 0,
};

pub const DuelSection = struct {
    file_offset: usize,
    is_8bpp: bool,
    c_count: u8,
    d_count: u8,
    pages: [][]u8,
    cluts_16: [][16]u16,
    cluts_256: [][256]u16,
    cluts_32: [][32]u16 = &.{}, // 0x40: 8bpp 128×128, 32 usable indices
    pieces: [][]SubPiece,
    anim_count: u16,

    pub fn deinit(self: *DuelSection, allocator: std.mem.Allocator) void {
        for (self.pages) |p| allocator.free(p);
        allocator.free(self.pages);
        allocator.free(self.cluts_16);
        allocator.free(self.cluts_256);
        allocator.free(self.cluts_32);
        for (self.pieces) |sps| allocator.free(sps);
        allocator.free(self.pieces);
    }

    /// Original per-part texel word. Keep STP and part order for scene
    /// composition. No guessed color when a 32-entry palette is exceeded.
    pub fn samplePartWord(self: *const DuelSection, sp: SubPiece, px: usize, py: usize) !u16 {
        if (px >= sp.width or py >= sp.height or sp.page_idx >= self.pages.len)
            return error.InvalidDuelSection;
        const page = self.pages[sp.page_idx];
        const sy: usize = @as(usize, sp.v) + (if (sp.vflip) (@as(usize, sp.height) - 1 - py) else py);
        const sx: usize = @as(usize, sp.u) + (if (sp.hflip) (@as(usize, sp.width) - 1 - px) else px);
        if (sx >= page_dim or sy >= page_dim) return error.InvalidDuelSection;
        if (self.is_8bpp) {
            if (page.len != page_dim * page_dim) return error.UnexpectedPageSize;
            const index = page[sy * page_dim + sx];
            if (self.cluts_32.len != 0) {
                if (sp.clut_idx >= self.cluts_32.len or index >= 32) return error.InvalidDuelSection;
                return self.cluts_32[sp.clut_idx][index];
            }
            if (sp.clut_idx >= self.cluts_256.len) return error.InvalidDuelSection;
            return self.cluts_256[sp.clut_idx][index];
        }
        if (page.len != page_dim * page_dim / 2 or sp.clut_idx >= self.cluts_16.len) return error.InvalidDuelSection;
        const byte = page[sy * (page_dim / 2) + (sx / 2)];
        const index: usize = if ((sx & 1) == 0) (byte & 0x0f) else (byte >> 4);
        return self.cluts_16[sp.clut_idx][index];
    }

    pub fn renderPieceRgba(self: *const DuelSection, allocator: std.mem.Allocator, piece_idx: usize) !?struct {
        width: u32,
        height: u32,
        pixels: []Pixel,
    } {
        const sps = self.pieces[piece_idx];
        if (sps.len == 0) return null;

        var min_x: i32 = std.math.maxInt(i32);
        var min_y: i32 = std.math.maxInt(i32);
        var max_x: i32 = std.math.minInt(i32);
        var max_y: i32 = std.math.minInt(i32);
        for (sps) |sp| {
            const x0: i32 = sp.dx;
            const y0: i32 = sp.dy;
            const x1: i32 = x0 + @as(i32, sp.width);
            const y1: i32 = y0 + @as(i32, sp.height);
            if (x0 < min_x) min_x = x0;
            if (y0 < min_y) min_y = y0;
            if (x1 > max_x) max_x = x1;
            if (y1 > max_y) max_y = y1;
        }
        const out_w: u32 = @intCast(max_x - min_x);
        const out_h: u32 = @intCast(max_y - min_y);
        const pixels = try allocator.alloc(Pixel, @as(usize, out_w) * out_h);
        errdefer allocator.free(pixels);
        @memset(pixels, .{ 0, 0, 0, 0 });

        for (sps) |sp| {
            const page = self.pages[sp.page_idx];
            const bx: usize = @intCast(@as(i32, sp.dx) - min_x);
            const by: usize = @intCast(@as(i32, sp.dy) - min_y);
            for (0..sp.height) |py| {
                const sy: usize = @as(usize, sp.v) + (if (sp.vflip) (@as(usize, sp.height) - 1 - py) else py);
                for (0..sp.width) |px| {
                    const sx: usize = @as(usize, sp.u) + (if (sp.hflip) (@as(usize, sp.width) - 1 - px) else px);
                    const word: u16 = if (self.is_8bpp) blk: {
                        const idx = page[sy * page_dim + sx];
                        if (idx == 0) continue;
                        if (self.cluts_32.len != 0) {
                            if (idx >= 32) return error.InvalidDuelSection;
                            break :blk self.cluts_32[sp.clut_idx][idx];
                        }
                        break :blk self.cluts_256[sp.clut_idx][idx];
                    } else blk: {
                        const byte = page[sy * (page_dim / 2) + (sx / 2)];
                        const idx: usize = if ((sx & 1) == 0) (byte & 0x0F) else (byte >> 4);
                        if (idx == 0) continue;
                        break :blk self.cluts_16[sp.clut_idx][idx];
                    };
                    if (word == 0) continue;
                    pixels[(by + py) * out_w + (bx + px)] = ui_pixels.rgba(word, .binary);
                }
            }
        }
        return .{ .width = out_w, .height = out_h, .pixels = pixels };
    }
};

fn ramToOff(data: []const u8, base: u32, ram: u32) !usize {
    if (ram < base) return error.InvalidDuelSection;
    const off: usize = ram - base;
    if (off >= data.len) return error.InvalidDuelSection;
    return off;
}

/// Parse a relocated 32-byte `c/d/e/f` section header at `sec_off` inside an
/// overlay loaded at `base`.
pub fn parseRelocatedSection(allocator: std.mem.Allocator, data: []const u8, base: u32, sec_off: usize) !DuelSection {
    if (sec_off + 32 > data.len) return error.InvalidDuelSection;
    const e_count: usize = std.mem.readInt(u16, data[sec_off + 0 ..][0..2], .little);
    const f_count: u16 = std.mem.readInt(u16, data[sec_off + 2 ..][0..2], .little);
    const c_count: u8 = data[sec_off + 4];
    const d_flags: u8 = data[sec_off + 5];
    // SLUS C8D70/C8DD8/C8DE0 select 16/32/256 CLUT widths;
    // C8F98->76310 loads the 0x40 bank as 8bpp.
    const is_32color = d_flags & 0xe0 == 0x40;
    const is_8bpp = is_32color or (d_flags & 0x80) != 0;
    const is_4bpp = (d_flags & 0x20) != 0;
    if (!is_8bpp and !is_4bpp) return error.InvalidDuelSection;
    const d_count: u8 = d_flags & 0x1F;
    if (c_count == 0 or d_count == 0) return error.InvalidDuelSection;

    const c_tab = try ramToOff(data, base, std.mem.readInt(u32, data[sec_off + 16 ..][0..4], .little));
    const d_tab = try ramToOff(data, base, std.mem.readInt(u32, data[sec_off + 20 ..][0..4], .little));
    const e_tab_ram = std.mem.readInt(u32, data[sec_off + 24 ..][0..4], .little);
    const f_tab_ram = std.mem.readInt(u32, data[sec_off + 28 ..][0..4], .little);
    const has_sprite_pieces = (!is_8bpp or f_tab_ram != 0) and e_tab_ram >= base and e_tab_ram - base + e_count * 20 <= data.len;
    const e_tab: usize = if (has_sprite_pieces) @as(usize, e_tab_ram - base) else 0;
    if (c_tab + @as(usize, c_count) * 4 > data.len or
        d_tab + @as(usize, d_count) * 4 > data.len)
    {
        return error.InvalidDuelSection;
    }

    const expected_page_bytes: usize = if (is_8bpp) 16384 else 8192;
    const pages = try allocator.alloc([]u8, c_count);
    var pages_init: usize = 0;
    errdefer {
        for (pages[0..pages_init]) |p| allocator.free(p);
        allocator.free(pages);
    }
    for (0..c_count) |i| {
        const boff = try ramToOff(data, base, std.mem.readInt(u32, data[c_tab + i * 4 ..][0..4], .little));
        const dec = try s2_lzss.decodeContainer(allocator, data, boff);
        if (dec.output.len != expected_page_bytes) {
            allocator.free(dec.output);
            return error.UnexpectedPageSize;
        }
        pages[i] = dec.output;
        pages_init += 1;
    }

    const cluts_16 = if (!is_8bpp) try allocator.alloc([16]u16, d_count) else try allocator.alloc([16]u16, 0);
    errdefer allocator.free(cluts_16);
    const cluts_256 = if (is_8bpp and !is_32color) try allocator.alloc([256]u16, d_count) else try allocator.alloc([256]u16, 0);
    errdefer allocator.free(cluts_256);
    const cluts_32 = if (is_32color) try allocator.alloc([32]u16, d_count) else try allocator.alloc([32]u16, 0);
    errdefer allocator.free(cluts_32);
    for (0..d_count) |i| {
        const coff = try ramToOff(data, base, std.mem.readInt(u32, data[d_tab + i * 4 ..][0..4], .little));
        if (is_32color) {
            if (coff + 64 > data.len) return error.InvalidDuelSection;
            for (0..32) |c| cluts_32[i][c] = std.mem.readInt(u16, data[coff + c * 2 ..][0..2], .little);
        } else if (is_8bpp) {
            if (coff + 512 > data.len) return error.InvalidDuelSection;
            for (0..256) |c| cluts_256[i][c] = std.mem.readInt(u16, data[coff + c * 2 ..][0..2], .little);
        } else {
            if (coff + 32 > data.len) return error.InvalidDuelSection;
            for (0..16) |c| cluts_16[i][c] = std.mem.readInt(u16, data[coff + c * 2 ..][0..2], .little);
        }
    }

    const pieces = try allocator.alloc([]SubPiece, if (has_sprite_pieces) e_count else 0);
    var pieces_init: usize = 0;
    errdefer {
        for (pieces[0..pieces_init]) |sps| allocator.free(sps);
        allocator.free(pieces);
    }
    for (0..pieces.len) |ei| {
        const eoff = e_tab + ei * 20;
        const sp_cnt: usize = std.mem.readInt(u16, data[eoff + 0 ..][0..2], .little);
        const sp_ram: u32 = std.mem.readInt(u32, data[eoff + 8 ..][0..4], .little);
        if (sp_ram == 0 or sp_cnt == 0) {
            pieces[ei] = &[_]SubPiece{};
            pieces_init += 1;
            continue;
        }
        const sp_off = try ramToOff(data, base, sp_ram);
        if (sp_off + sp_cnt * 12 > data.len) return error.InvalidDuelSection;
        const sps = try allocator.alloc(SubPiece, sp_cnt);
        errdefer allocator.free(sps);
        for (0..sp_cnt) |si| {
            const so = sp_off + si * 12;
            const u = data[so + 4];
            const v = data[so + 5];
            const w: u16 = @as(u16, data[so + 6]) + 1;
            const h: u16 = @as(u16, data[so + 7]) + 1;
            const page_idx = data[so + 8];
            const clut_idx = data[so + 9];
            const flags = data[so + 10];
            if (page_idx >= c_count or clut_idx >= d_count) return error.InvalidDuelSection;
            if (@as(usize, u) + w > page_dim or @as(usize, v) + h > page_dim) return error.InvalidDuelSection;
            sps[si] = .{
                .dx = std.mem.readInt(i16, data[so + 0 ..][0..2], .little),
                .dy = std.mem.readInt(i16, data[so + 2 ..][0..2], .little),
                .u = u,
                .v = v,
                .width = w,
                .height = h,
                .page_idx = page_idx,
                .clut_idx = clut_idx,
                .hflip = (flags & 0x02) != 0,
                .vflip = (flags & 0x01) != 0,
                .source_flags = flags,
            };
        }
        pieces[ei] = sps;
        pieces_init += 1;
    }

    return .{
        .file_offset = sec_off,
        .is_8bpp = is_8bpp,
        .c_count = c_count,
        .d_count = d_count,
        .pages = pages,
        .cluts_16 = cluts_16,
        .cluts_256 = cluts_256,
        .cluts_32 = cluts_32,
        .pieces = pieces,
        .anim_count = f_count,
    };
}

/// Locate the embedded 32-byte `c/d/e/f` section headers inside an `IDAT_*.BIN`
/// duel overlay loaded at `idat_base`.
pub fn findSectionOffsets(allocator: std.mem.Allocator, data: []const u8, base: u32) ![]usize {
    var found: std.ArrayList(usize) = .empty;
    errdefer found.deinit(allocator);
    var off: usize = 4;
    while (off + 28 <= data.len) : (off += 4) {
        const magic = std.mem.readInt(u32, data[off..][0..4], .little);
        if ((magic & 0xFFFF0000) != 0) continue;
        const c_cnt: u8 = @intCast(magic & 0xFF);
        const d_flg: u8 = @intCast((magic >> 8) & 0xFF);
        if (c_cnt == 0 or c_cnt > 20) continue;
        if (d_flg != 0x21 and d_flg != 0x22 and d_flg != 0x23 and d_flg != 0x81) continue;
        const so = off - 4;
        const a = std.mem.readInt(u16, data[so + 0 ..][0..2], .little);
        const b = std.mem.readInt(u16, data[so + 2 ..][0..2], .little);
        if (a == 0 or a > 200 or b == 0 or b > 200) continue;
        const w2 = std.mem.readInt(u32, data[so + 8 ..][0..4], .little);
        const w3 = std.mem.readInt(u32, data[so + 12 ..][0..4], .little);
        const c_tab = std.mem.readInt(u32, data[so + 16 ..][0..4], .little);
        const d_tab = std.mem.readInt(u32, data[so + 20 ..][0..4], .little);
        if (c_tab < base or c_tab - base >= data.len) continue;
        if (d_tab < base or d_tab - base >= data.len) continue;
        // Verify relocated w2/w3 sit right before the section header (w2 = 1 byte per page padded to 4B, w3 = 4B).
        const sec_ram: u32 = base + @as(u32, @intCast(so));
        if (w2 >= sec_ram or sec_ram - w2 > 32) continue;
        if (w3 >= sec_ram or sec_ram - w3 > 16) continue;
        try found.append(allocator, so);
    }
    return found.toOwnedSlice(allocator);
}

pub const DuelSectionRecord = struct {
    offset: usize,
    bpp: u8,
    pages: u8,
    cluts: u8,
    pieces: usize,
    anims: u16,
    is_fighter: bool,
};

pub const DuelFileRecord = struct {
    path: []const u8,
    sections: []const DuelSectionRecord,
    pieces_rendered: usize,
};

pub const DuelsManifest = struct {
    schema: []const u8 = "suikoden2-duels/1",
    origin: []const u8 = "s2-extracted-duel-art/1",
    files: usize,
    sections_total: usize,
    fighter_sections: usize,
    pieces_rendered: usize,
    rgba_sha256: []const u8,
    records: []const DuelFileRecord,
};

fn entryPathLessThan(_: void, a: catalog.CatalogEntry, b: catalog.CatalogEntry) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

fn blitPixels(dst: []Pixel, dst_w: u32, dst_h: u32, src: []const Pixel, src_w: u32, src_h: u32, ox: u32, oy: u32) void {
    for (0..src_h) |y| {
        const dy = oy + @as(u32, @intCast(y));
        if (dy >= dst_h) continue;
        for (0..src_w) |x| {
            const dx = ox + @as(u32, @intCast(x));
            if (dx >= dst_w) continue;
            const px = src[y * src_w + x];
            if (px[3] != 0) dst[dy * dst_w + dx] = px;
        }
    }
}

pub fn extractToDir(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
) !DuelsManifest {
    var idats: std.ArrayList(catalog.CatalogEntry) = .empty;
    for (entries) |entry| {
        if (!entry.dir and std.mem.startsWith(u8, entry.path, "CDROM/260_IKKI/IDAT_")) {
            try idats.append(arena, entry);
        }
    }
    std.mem.sort(catalog.CatalogEntry, idats.items, {}, entryPathLessThan);

    const records = try arena.alloc(DuelFileRecord, idats.items.len);
    var sections_total: usize = 0;
    var fighter_sections: usize = 0;
    var pieces_rendered_total: usize = 0;
    var combined = std.crypto.hash.sha2.Sha256.init(.{});

    // Contact sheet of all 14 fighter idle poses (7 duels x 2 fighters) in a 7x2 grid of 96x112 cells.
    const cell_w: u32 = 96;
    const cell_h: u32 = 112;
    const sheet_w: u32 = 7 * cell_w;
    const sheet_h: u32 = 2 * cell_h;
    const sheet = try arena.alloc(Pixel, @as(usize, sheet_w) * sheet_h);
    @memset(sheet, .{ 20, 24, 34, 255 });

    for (idats.items, 0..) |entry, file_idx| {
        const data = try image.extract(io, arena, entry.lba, entry.size);
        const offsets = try findSectionOffsets(arena, data, idat_base);
        const sec_recs = try arena.alloc(DuelSectionRecord, offsets.len);
        var file_rendered: usize = 0;
        var fighter_slot: u32 = 0;

        for (offsets, 0..) |so, si| {
            var sec = try parseRelocatedSection(arena, data, idat_base, so);
            defer sec.deinit(arena);
            const is_fighter = (!sec.is_8bpp and sec.anim_count == 45 and sec.pieces.len >= 40);
            if (is_fighter) fighter_sections += 1;
            sections_total += 1;

            sec_recs[si] = .{
                .offset = so,
                .bpp = if (sec.is_8bpp) 8 else 4,
                .pages = sec.c_count,
                .cluts = sec.d_count,
                .pieces = sec.pieces.len,
                .anims = sec.anim_count,
                .is_fighter = is_fighter,
            };

            for (0..sec.pieces.len) |pi| {
                if (try sec.renderPieceRgba(arena, pi)) |img| {
                    defer arena.free(img.pixels);
                    file_rendered += 1;
                    pieces_rendered_total += 1;
                    var dims: [8]u8 = undefined;
                    std.mem.writeInt(u32, dims[0..4], img.width, .little);
                    std.mem.writeInt(u32, dims[4..8], img.height, .little);
                    combined.update(entry.path);
                    combined.update(&dims);
                    combined.update(std.mem.sliceAsBytes(img.pixels));

                    if (is_fighter and pi == 0 and file_idx < 7 and fighter_slot < 2) {
                        const ox: u32 = @as(u32, @intCast(file_idx)) * cell_w + (if (img.width < cell_w) (cell_w - img.width) / 2 else 0);
                        const oy: u32 = fighter_slot * cell_h + (if (img.height < cell_h) (cell_h - img.height) else 0);
                        blitPixels(sheet, sheet_w, sheet_h, img.pixels, img.width, img.height, ox, oy);
                        fighter_slot += 1;
                    }
                }
            }
        }
        records[file_idx] = .{
            .path = entry.path,
            .sections = sec_recs,
            .pieces_rendered = file_rendered,
        };
    }

    const manifest = DuelsManifest{
        .files = idats.items.len,
        .sections_total = sections_total,
        .fighter_sections = fighter_sections,
        .pieces_rendered = pieces_rendered_total,
        .rgba_sha256 = try arena.dupe(u8, &std.fmt.bytesToHex(combined.finalResult(), .lower)),
        .records = records,
    };

    const png = try rgba_png.encode(arena, sheet_w, sheet_h, sheet);
    try out_dir.writeFile(io, .{ .sub_path = "duel_fighters_contact.png", .data = png });
    const zon_bytes = try zon_fmt.stringifyAlloc(arena, manifest);
    try out_dir.writeFile(io, .{ .sub_path = "duels.zon", .data = zon_bytes });

    return manifest;
}

test "DuelSection renders 8bpp backdrop pieces cleanly" {
    const allocator = std.testing.allocator;
    var page = try allocator.alloc(u8, 16384);
    @memset(page, 0);
    page[0] = 1;
    page[1] = 2;

    var pages = try allocator.alloc([]u8, 1);
    pages[0] = page;
    const cluts_16 = try allocator.alloc([16]u16, 0);
    var cluts_256 = try allocator.alloc([256]u16, 1);
    @memset(&cluts_256[0], 0);
    cluts_256[0][1] = 0x001F;
    cluts_256[0][2] = 0x7C00;

    const sps = try allocator.dupe(SubPiece, &.{.{
        .dx = 0,
        .dy = 0,
        .u = 0,
        .v = 0,
        .width = 2,
        .height = 1,
        .page_idx = 0,
        .clut_idx = 0,
        .hflip = false,
        .vflip = false,
    }});
    var pieces = try allocator.alloc([]SubPiece, 1);
    pieces[0] = sps;

    var sec = DuelSection{
        .file_offset = 0,
        .is_8bpp = true,
        .c_count = 1,
        .d_count = 1,
        .pages = pages,
        .cluts_16 = cluts_16,
        .cluts_256 = cluts_256,
        .pieces = pieces,
        .anim_count = 1,
    };
    defer sec.deinit(allocator);

    const img = (try sec.renderPieceRgba(allocator, 0)).?;
    defer allocator.free(img.pixels);
    try std.testing.expectEqual(Pixel{ 255, 0, 0, 255 }, img.pixels[0]);
    try std.testing.expectEqual(Pixel{ 0, 0, 255, 255 }, img.pixels[1]);
}
