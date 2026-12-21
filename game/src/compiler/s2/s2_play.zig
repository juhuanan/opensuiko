//! Suikoden II (`CDROM/120_PLAY/*.BIN`) character sprite & portrait extractor.
//!
//! Proven from static disassembly of `SLUS_009.58` (base `0x8006B000`) and
//! `CDROM/270_BOOT/BOOT.BIN` (Buffer 2 base `0x8015DC50`):
//! - File header (36 B, 9 x u32):
//!     [0]=4, [1]=char_id, [2]=offset_table_ptr, [3]=S1_battle_sec,
//!     [7]=S2_field_sec, [8]=portrait_lzss_ptr.
//! - Section header (32 B at S1 / S2):
//!     +0x00 u16 a (e_count), +0x02 u16 b (f_count),
//!     +0x04 u8 c_count, +0x05 u8 d_flags (0x20=4bpp; count = d_flags & 0x1F),
//!     +0x10 u32 c_tab, +0x14 u32 d_tab, +0x18 u32 e_tab, +0x1C u32 f_tab.
//! - c_table entries: `[u32 len][u8 mode][payload]` -> 8,192 B (128x128 4bpp;
//!   low nibble = even X, high nibble = odd X; uploaded at `0x80076734` with
//!   `LoadImage(w=32 halfwords, h=128)`).
//! - d_table entries: 16 x u16 LE RGB555 (32 B each).
//! - e_table entries (20 B): `u16 sp_cnt, u16 w, u16 h, u16 pad, u32 sp_ptr,
//!   u32 aux_cnt, u32 aux_ptr` (`sp_ptr == 0` is an empty placeholder piece).
//! - Sub-pieces (12 B): `i16 dx, i16 dy, u8 u, u8 v, u8 w_m1, u8 h_m1,
//!   u8 page_idx, u8 clut_idx, u8 flags (bit 1 = HFLIP, bit 0 = VFLIP), u8 pad`.
//! - f_table entries (8 B): `u16 frame_cnt, u16 loop_flag, u32 frames_ptr`
//!   (`frames_ptr == 0` is a placeholder); each frame is 4 B:
//!   `u8 piece_idx, u8 duration_ticks, u8 pad0, u8 pad1`.
//! - Portraits (`hdr[8]`): `[u32 len][u8 mode][payload]` -> 4,096 B (64x64 8bpp,
//!   uploaded at `0x8007E04C` with `LoadImage(w=32 halfwords, h=64)`).
//!   CLUT index 0..6 selected by `SLUS_009.58 @0x80089F40` from 3-bit packed
//!   table at `0x800EC298`: `(u32[cid / 10] >> (3 * (cid % 10))) & 7`.
//!   The 7 x 256-color RGB555 CLUTs live in `CDROM/270_BOOT/BOOT.BIN` via the
//!   pointer table at `0x801A4D80` (`+0x47130`), uploaded to VRAM `(0, 504+i)`
//!   by `BOOT.BIN @0x8015F0B4..0x8015F128`.

const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_lzss = @import("compiler_shared").s2_lzss;
const s2_release = @import("s2_release.zig");
const ui_pixels = @import("compiler_shared").ui_pixels;
const zon_fmt = @import("compiler_shared").zon_fmt;

pub const Pixel = rgba_png.Pixel;

pub const page_dim: usize = 128;
pub const page_4bpp_bytes: usize = 8192;
pub const portrait_side: usize = 64;
pub const portrait_bytes: usize = portrait_side * portrait_side;
pub const portrait_clut_count: usize = 7;

const slus_clut_table_ram: u32 = 0x800EC298;
const slus_clut_table_words: usize = 26;
const boot_base_ram: u32 = 0x8015DC50;
const boot_clut_ptrs_ram: u32 = 0x801A4D80;

pub const Error = error{
    InvalidPsExeHeader,
    InvalidPortraitBank,
    InvalidPlayContainer,
    InvalidSectionHeader,
    UnexpectedPageSize,
    UnexpectedPortraitSize,
    InvalidSubpieceBounds,
    InvalidAnimationPieceIndex,
    InvalidCharClutIndex,
};

pub const PortraitBank = struct {
    clut_selector_words: [slus_clut_table_words]u32,
    cluts: [portrait_clut_count][256]u16,

    pub fn loadFromDisc(
        io: std.Io,
        allocator: std.mem.Allocator,
        image: *disc.Image,
        entries: []const catalog.CatalogEntry,
    ) !PortraitBank {
        return loadFromDiscForProfile(io, allocator, image, entries, &s2_release.north_america_1_0_profile);
    }

    pub fn loadFromDiscForProfile(
        io: std.Io,
        allocator: std.mem.Allocator,
        image: *disc.Image,
        entries: []const catalog.CatalogEntry,
        profile: *const s2_release.Profile,
    ) !PortraitBank {
        const slus_entry = try catalog.findEntry(entries, profile.boot_path);
        const slus_bytes = try image.extract(io, allocator, slus_entry.lba, slus_entry.size);
        defer allocator.free(slus_bytes);

        const boot_entry = try catalog.findEntry(entries, "CDROM/270_BOOT/BOOT.BIN");
        const boot_bytes = try image.extract(io, allocator, boot_entry.lba, boot_entry.size);
        defer allocator.free(boot_bytes);

        return parseFromBytesForProfile(slus_bytes, boot_bytes, profile.portrait_clut_table_ram, profile.boot_clut_ptrs_ram);
    }

    pub fn parseFromBytes(slus_exe: []const u8, boot_bin: []const u8) Error!PortraitBank {
        return parseFromBytesForProfile(slus_exe, boot_bin, slus_clut_table_ram, boot_clut_ptrs_ram);
    }

    pub fn parseFromBytesForProfile(
        slus_exe: []const u8,
        boot_bin: []const u8,
        clut_table_ram: u32,
        ptrs_ram: u32,
    ) Error!PortraitBank {
        if (slus_exe.len < 2048 or !std.mem.eql(u8, slus_exe[0..8], "PS-X EXE")) {
            return error.InvalidPsExeHeader;
        }
        const t_addr = std.mem.readInt(u32, slus_exe[0x18..0x1C], .little);
        if (clut_table_ram < t_addr) return error.InvalidPortraitBank;
        const tbl_off: usize = 2048 + @as(usize, clut_table_ram - t_addr);
        if (tbl_off + slus_clut_table_words * 4 > slus_exe.len) return error.InvalidPortraitBank;

        var bank: PortraitBank = undefined;
        for (0..slus_clut_table_words) |i| {
            bank.clut_selector_words[i] = std.mem.readInt(u32, slus_exe[tbl_off + i * 4 ..][0..4], .little);
        }

        if (ptrs_ram < boot_base_ram) return error.InvalidPortraitBank;
        const ptrs_off: usize = ptrs_ram - boot_base_ram;
        if (ptrs_off + portrait_clut_count * 4 > boot_bin.len) return error.InvalidPortraitBank;
        for (0..portrait_clut_count) |i| {
            const ram_ptr = std.mem.readInt(u32, boot_bin[ptrs_off + i * 4 ..][0..4], .little);
            if (ram_ptr < boot_base_ram) return error.InvalidPortraitBank;
            const clut_off: usize = ram_ptr - boot_base_ram;
            if (clut_off + 512 > boot_bin.len) return error.InvalidPortraitBank;
            for (0..256) |c| {
                bank.cluts[i][c] = std.mem.readInt(u16, boot_bin[clut_off + c * 2 ..][0..2], .little);
            }
        }
        return bank;
    }

    pub fn clutIndexForChar(self: *const PortraitBank, char_id: u8) Error!u3 {
        const word_idx: usize = @as(usize, char_id) / 10;
        const shift: u5 = @intCast((@as(usize, char_id) % 10) * 3);
        const idx: u3 = @intCast((self.clut_selector_words[word_idx] >> shift) & 7);
        if (idx >= portrait_clut_count) return error.InvalidCharClutIndex;
        return idx;
    }

    pub fn renderPortrait(self: *const PortraitBank, char_id: u8, indices: []const u8) Error![portrait_bytes]Pixel {
        if (indices.len != portrait_bytes) return error.UnexpectedPortraitSize;
        const clut_idx = try self.clutIndexForChar(char_id);
        const clut = &self.cluts[clut_idx];
        var out: [portrait_bytes]Pixel = undefined;
        for (&out, indices) |*dst, idx| {
            dst.* = if (idx == 0) .{ 0, 0, 0, 0 } else ui_pixels.rgba(clut[idx], .binary);
        }
        return out;
    }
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
};

pub const DrawPiece = struct {
    declared_w: u16,
    declared_h: u16,
    subpieces: []SubPiece,
};

pub const AnimFrame = struct {
    piece_idx: u8,
    duration: u8,
};

pub const AnimSequence = struct {
    loop_flag: u16,
    frames: []AnimFrame,
};

pub const RenderedImage = struct {
    width: u32,
    height: u32,
    origin_x: i32,
    origin_y: i32,
    pixels: []Pixel,

    pub fn deinit(self: *RenderedImage, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
    }
};

pub const Section = struct {
    pages: [][]u8,
    cluts: [][16]u16,
    pieces: []DrawPiece,
    anims: []AnimSequence,

    pub fn deinit(self: *Section, allocator: std.mem.Allocator) void {
        for (self.pages) |page| allocator.free(page);
        allocator.free(self.pages);
        allocator.free(self.cluts);
        for (self.pieces) |piece| allocator.free(piece.subpieces);
        allocator.free(self.pieces);
        for (self.anims) |anim| allocator.free(anim.frames);
        allocator.free(self.anims);
    }

    pub fn parse(allocator: std.mem.Allocator, data: []const u8, sec_off: usize) !Section {
        if (sec_off + 32 > data.len) return error.InvalidSectionHeader;
        const e_count: usize = std.mem.readInt(u16, data[sec_off + 0 ..][0..2], .little);
        const f_count: usize = std.mem.readInt(u16, data[sec_off + 2 ..][0..2], .little);
        const c_count: usize = data[sec_off + 4];
        const d_flags: u8 = data[sec_off + 5];
        if ((d_flags & 0x20) == 0) return error.InvalidSectionHeader;
        const d_count: usize = d_flags & 0x1F;

        const c_tab: usize = std.mem.readInt(u32, data[sec_off + 16 ..][0..4], .little);
        const d_tab: usize = std.mem.readInt(u32, data[sec_off + 20 ..][0..4], .little);
        const e_tab: usize = std.mem.readInt(u32, data[sec_off + 24 ..][0..4], .little);
        const f_tab: usize = std.mem.readInt(u32, data[sec_off + 28 ..][0..4], .little);

        if (c_tab + c_count * 4 > data.len or
            d_tab + d_count * 4 > data.len or
            e_tab + e_count * 20 > data.len or
            f_tab + f_count * 8 > data.len)
        {
            return error.InvalidSectionHeader;
        }

        const pages = try allocator.alloc([]u8, c_count);
        var pages_init: usize = 0;
        errdefer {
            for (pages[0..pages_init]) |p| allocator.free(p);
            allocator.free(pages);
        }
        for (0..c_count) |i| {
            const blob_off: usize = std.mem.readInt(u32, data[c_tab + i * 4 ..][0..4], .little);
            const dec = try s2_lzss.decodeContainer(allocator, data, blob_off);
            if (dec.output.len != page_4bpp_bytes) {
                allocator.free(dec.output);
                return error.UnexpectedPageSize;
            }
            pages[i] = dec.output;
            pages_init += 1;
        }

        const cluts = try allocator.alloc([16]u16, d_count);
        errdefer allocator.free(cluts);
        for (0..d_count) |i| {
            const ptr: usize = std.mem.readInt(u32, data[d_tab + i * 4 ..][0..4], .little);
            if (ptr + 32 > data.len) return error.InvalidSectionHeader;
            for (0..16) |c| {
                cluts[i][c] = std.mem.readInt(u16, data[ptr + c * 2 ..][0..2], .little);
            }
        }

        const pieces = try allocator.alloc(DrawPiece, e_count);
        var pieces_init: usize = 0;
        errdefer {
            for (pieces[0..pieces_init]) |p| allocator.free(p.subpieces);
            allocator.free(pieces);
        }
        for (0..e_count) |ei| {
            const eoff = e_tab + ei * 20;
            const sp_cnt: usize = std.mem.readInt(u16, data[eoff + 0 ..][0..2], .little);
            const decl_w: u16 = std.mem.readInt(u16, data[eoff + 2 ..][0..2], .little);
            const decl_h: u16 = std.mem.readInt(u16, data[eoff + 4 ..][0..2], .little);
            const sp_ptr: usize = std.mem.readInt(u32, data[eoff + 8 ..][0..4], .little);
            if (sp_ptr == 0 or sp_cnt == 0) {
                pieces[ei] = .{ .declared_w = decl_w, .declared_h = decl_h, .subpieces = &[_]SubPiece{} };
                pieces_init += 1;
                continue;
            }
            if (sp_ptr + sp_cnt * 12 > data.len) return error.InvalidSubpieceBounds;
            const sps = try allocator.alloc(SubPiece, sp_cnt);
            errdefer allocator.free(sps);
            for (0..sp_cnt) |si| {
                const so = sp_ptr + si * 12;
                const u = data[so + 4];
                const v = data[so + 5];
                const w: u16 = @as(u16, data[so + 6]) + 1;
                const h: u16 = @as(u16, data[so + 7]) + 1;
                const page_idx = data[so + 8];
                const clut_idx = data[so + 9];
                const flags = data[so + 10];
                if (page_idx >= c_count or clut_idx >= d_count) return error.InvalidSubpieceBounds;
                if (@as(usize, u) + w > page_dim or @as(usize, v) + h > page_dim) return error.InvalidSubpieceBounds;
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
                };
            }
            pieces[ei] = .{ .declared_w = decl_w, .declared_h = decl_h, .subpieces = sps };
            pieces_init += 1;
        }

        const anims = try allocator.alloc(AnimSequence, f_count);
        var anims_init: usize = 0;
        errdefer {
            for (anims[0..anims_init]) |a| allocator.free(a.frames);
            allocator.free(anims);
        }
        for (0..f_count) |fi| {
            const foff = f_tab + fi * 8;
            const frame_cnt: usize = std.mem.readInt(u16, data[foff + 0 ..][0..2], .little);
            const loop_flag: u16 = std.mem.readInt(u16, data[foff + 2 ..][0..2], .little);
            const frames_ptr: usize = std.mem.readInt(u32, data[foff + 4 ..][0..4], .little);
            if (frames_ptr == 0 or frame_cnt == 0) {
                anims[fi] = .{ .loop_flag = loop_flag, .frames = &[_]AnimFrame{} };
                anims_init += 1;
                continue;
            }
            if (frames_ptr + frame_cnt * 4 > data.len) return error.InvalidSectionHeader;
            const frames = try allocator.alloc(AnimFrame, frame_cnt);
            errdefer allocator.free(frames);
            for (0..frame_cnt) |k| {
                const ko = frames_ptr + k * 4;
                const piece_idx = data[ko];
                if (piece_idx >= e_count) return error.InvalidAnimationPieceIndex;
                frames[k] = .{ .piece_idx = piece_idx, .duration = data[ko + 1] };
            }
            anims[fi] = .{ .loop_flag = loop_flag, .frames = frames };
            anims_init += 1;
        }

        return .{ .pages = pages, .cluts = cluts, .pieces = pieces, .anims = anims };
    }

    pub fn renderPieceRgba(self: *const Section, allocator: std.mem.Allocator, piece_idx: usize) !?RenderedImage {
        const piece = self.pieces[piece_idx];
        if (piece.subpieces.len == 0) return null;

        var min_x: i32 = std.math.maxInt(i32);
        var min_y: i32 = std.math.maxInt(i32);
        var max_x: i32 = std.math.minInt(i32);
        var max_y: i32 = std.math.minInt(i32);
        for (piece.subpieces) |sp| {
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
        @memset(pixels, .{ 0, 0, 0, 0 });

        for (piece.subpieces) |sp| {
            const page = self.pages[sp.page_idx];
            const clut = &self.cluts[sp.clut_idx];
            const base_x: usize = @intCast(@as(i32, sp.dx) - min_x);
            const base_y: usize = @intCast(@as(i32, sp.dy) - min_y);
            for (0..sp.height) |py| {
                const sy: usize = @as(usize, sp.v) + (if (sp.vflip) (@as(usize, sp.height) - 1 - py) else py);
                for (0..sp.width) |px| {
                    const sx: usize = @as(usize, sp.u) + (if (sp.hflip) (@as(usize, sp.width) - 1 - px) else px);
                    const byte = page[sy * (page_dim / 2) + (sx / 2)];
                    const idx: usize = if ((sx & 1) == 0) (byte & 0x0F) else (byte >> 4);
                    if (idx == 0) continue;
                    const word = clut[idx];
                    if (word == 0) continue;
                    pixels[(base_y + py) * out_w + (base_x + px)] = ui_pixels.rgba(word, .binary);
                }
            }
        }
        return .{
            .width = out_w,
            .height = out_h,
            .origin_x = min_x,
            .origin_y = min_y,
            .pixels = pixels,
        };
    }
};

pub const PlayContainer = struct {
    char_id: u8,
    battle: ?Section,
    field: ?Section,
    portrait_indices: ?[]u8,

    pub fn deinit(self: *PlayContainer, allocator: std.mem.Allocator) void {
        if (self.battle) |*b| b.deinit(allocator);
        if (self.field) |*f| f.deinit(allocator);
        if (self.portrait_indices) |p| allocator.free(p);
    }

    /// Native identity can be read without decoding any sprite, portrait or pixel.
    pub fn characterId(data: []const u8) !u8 {
        if (data.len < 36) return error.InvalidPlayContainer;
        const version = std.mem.readInt(u32, data[0..4], .little);
        if (version != 4) return error.InvalidPlayContainer;
        const char_id_u32 = std.mem.readInt(u32, data[4..8], .little);
        if (char_id_u32 > 255) return error.InvalidPlayContainer;
        return @intCast(char_id_u32);
    }

    pub fn parse(allocator: std.mem.Allocator, data: []const u8) !PlayContainer {
        const cid = try characterId(data);
        const s1_off: usize = std.mem.readInt(u32, data[12..16], .little);
        const s2_off: usize = std.mem.readInt(u32, data[28..32], .little);
        const portrait_off: usize = std.mem.readInt(u32, data[32..36], .little);

        var battle: ?Section = if (s1_off != 0) try Section.parse(allocator, data, s1_off) else null;
        errdefer if (battle) |*b| b.deinit(allocator);

        var field: ?Section = if (s2_off != 0) try Section.parse(allocator, data, s2_off) else null;
        errdefer if (field) |*f| f.deinit(allocator);

        var portrait_indices: ?[]u8 = null;
        if (portrait_off != 0) {
            const dec = try s2_lzss.decodeContainer(allocator, data, portrait_off);
            if (dec.output.len != portrait_bytes) {
                allocator.free(dec.output);
                return error.UnexpectedPortraitSize;
            }
            portrait_indices = dec.output;
        }

        return .{
            .char_id = cid,
            .battle = battle,
            .field = field,
            .portrait_indices = portrait_indices,
        };
    }
};

pub const PlayRecord = struct {
    path: []const u8,
    char_id: u8,
    portrait_clut: u8,
    battle_pieces: usize,
    battle_anims: usize,
    field_pieces: usize,
    field_anims: usize,
};

pub const PlayManifest = struct {
    schema: []const u8 = "suikoden2-play/1",
    origin: []const u8 = "s2-extracted-play-art/1",
    files: usize,
    portraits: usize,
    pieces_rendered: usize,
    pieces_placeholder: usize,
    anims: usize,
    frames: usize,
    rgba_sha256: []const u8,
    records: []const PlayRecord,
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
) !PlayManifest {
    return extractToDirForProfile(io, arena, image, entries, &s2_release.north_america_1_0_profile, out_dir);
}

pub fn extractToDirForProfile(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    profile: *const s2_release.Profile,
    out_dir: std.Io.Dir,
) !PlayManifest {
    const bank = try PortraitBank.loadFromDiscForProfile(io, arena, image, entries, profile);

    var play_entries: std.ArrayList(catalog.CatalogEntry) = .empty;
    for (entries) |entry| {
        if (!entry.dir and std.mem.startsWith(u8, entry.path, "CDROM/120_PLAY/")) {
            try play_entries.append(arena, entry);
        }
    }
    std.mem.sort(catalog.CatalogEntry, play_entries.items, {}, entryPathLessThan);

    const cols: u32 = 12;
    const rows: u32 = @intCast((play_entries.items.len + cols - 1) / cols);
    const p_side: u32 = @intCast(portrait_side);
    const p_sheet_w: u32 = cols * p_side;
    const p_sheet_h: u32 = rows * p_side;
    const f_cell_w: u32 = 32;
    const f_cell_h: u32 = 56;
    const f_sheet_w: u32 = cols * f_cell_w;
    const f_sheet_h: u32 = rows * f_cell_h;

    const p_sheet = try arena.alloc(Pixel, @as(usize, p_sheet_w) * p_sheet_h);
    @memset(p_sheet, .{ 24, 24, 32, 255 });
    const f_sheet = try arena.alloc(Pixel, @as(usize, f_sheet_w) * f_sheet_h);
    @memset(f_sheet, .{ 24, 24, 32, 255 });

    const records = try arena.alloc(PlayRecord, play_entries.items.len);
    var portraits_rendered: usize = 0;
    var pieces_rendered: usize = 0;
    var pieces_placeholder: usize = 0;
    var anims_total: usize = 0;
    var frames_total: usize = 0;
    var combined = std.crypto.hash.sha2.Sha256.init(.{});

    for (play_entries.items, 0..) |entry, file_idx| {
        const data = try image.extract(io, arena, entry.lba, entry.size);
        var container = try PlayContainer.parse(arena, data);
        defer container.deinit(arena);

        const clut_idx = try bank.clutIndexForChar(container.char_id);
        records[file_idx] = .{
            .path = entry.path,
            .char_id = container.char_id,
            .portrait_clut = clut_idx,
            .battle_pieces = if (container.battle) |b| b.pieces.len else 0,
            .battle_anims = if (container.battle) |b| b.anims.len else 0,
            .field_pieces = if (container.field) |f| f.pieces.len else 0,
            .field_anims = if (container.field) |f| f.anims.len else 0,
        };

        if (container.portrait_indices) |pidx| {
            const portrait_rgba = try bank.renderPortrait(container.char_id, pidx);
            portraits_rendered += 1;
            combined.update(entry.path);
            combined.update(":portrait:");
            combined.update(std.mem.sliceAsBytes(&portrait_rgba));

            const gx: u32 = @intCast(file_idx % cols);
            const gy: u32 = @intCast(file_idx / cols);
            blitPixels(p_sheet, p_sheet_w, p_sheet_h, &portrait_rgba, p_side, p_side, gx * p_side, gy * p_side);
        }

        const secs = [_]struct { name: []const u8, sec: ?*const Section }{
            .{ .name = "S1", .sec = if (container.battle) |*b| b else null },
            .{ .name = "S2", .sec = if (container.field) |*f| f else null },
        };
        for (secs) |item| {
            const sec = item.sec orelse continue;
            anims_total += sec.anims.len;
            for (sec.anims) |anim| frames_total += anim.frames.len;
            for (0..sec.pieces.len) |pi| {
                var maybe_img = try sec.renderPieceRgba(arena, pi);
                if (maybe_img) |*img| {
                    defer img.deinit(arena);
                    pieces_rendered += 1;
                    var dims: [8]u8 = undefined;
                    std.mem.writeInt(u32, dims[0..4], img.width, .little);
                    std.mem.writeInt(u32, dims[4..8], img.height, .little);
                    combined.update(entry.path);
                    combined.update(":");
                    combined.update(item.name);
                    combined.update(":");
                    combined.update(&dims);
                    combined.update(std.mem.sliceAsBytes(img.pixels));

                    if (std.mem.eql(u8, item.name, "S2") and pi == 0) {
                        const gx: u32 = @intCast(file_idx % cols);
                        const gy: u32 = @intCast(file_idx / cols);
                        const ox: u32 = gx * f_cell_w + (if (img.width < f_cell_w) (f_cell_w - img.width) / 2 else 0);
                        const oy: u32 = gy * f_cell_h + (if (img.height < f_cell_h) (f_cell_h - img.height) else 0);
                        blitPixels(f_sheet, f_sheet_w, f_sheet_h, img.pixels, img.width, img.height, ox, oy);
                    }
                } else {
                    pieces_placeholder += 1;
                }
            }
        }
    }

    const manifest = PlayManifest{
        .files = play_entries.items.len,
        .portraits = portraits_rendered,
        .pieces_rendered = pieces_rendered,
        .pieces_placeholder = pieces_placeholder,
        .anims = anims_total,
        .frames = frames_total,
        .rgba_sha256 = try arena.dupe(u8, &std.fmt.bytesToHex(combined.finalResult(), .lower)),
        .records = records,
    };

    const p_png = try rgba_png.encode(arena, p_sheet_w, p_sheet_h, p_sheet);
    try out_dir.writeFile(io, .{ .sub_path = "portraits_contact.png", .data = p_png });
    const f_png = try rgba_png.encode(arena, f_sheet_w, f_sheet_h, f_sheet);
    try out_dir.writeFile(io, .{ .sub_path = "field_sprites_contact.png", .data = f_png });
    const zon_bytes = try zon_fmt.stringifyAlloc(arena, manifest);
    try out_dir.writeFile(io, .{ .sub_path = "play.zon", .data = zon_bytes });

    return manifest;
}

test "PortraitBank unpacks 10 x 3-bit CLUT indices per word like SLUS_009.58 @0x80089F40" {
    var bank: PortraitBank = undefined;
    @memset(&bank.clut_selector_words, 0);
    bank.clut_selector_words[0] = (0 << 0) | (3 << 3) | (2 << 6) | (4 << 27);
    bank.clut_selector_words[1] = (5 << 0) | (7 << 3);

    try std.testing.expectEqual(@as(u3, 0), try bank.clutIndexForChar(0));
    try std.testing.expectEqual(@as(u3, 3), try bank.clutIndexForChar(1));
    try std.testing.expectEqual(@as(u3, 2), try bank.clutIndexForChar(2));
    try std.testing.expectEqual(@as(u3, 4), try bank.clutIndexForChar(9));
    try std.testing.expectEqual(@as(u3, 5), try bank.clutIndexForChar(10));
    try std.testing.expectError(error.InvalidCharClutIndex, bank.clutIndexForChar(11));
}

test "Section.renderPieceRgba decodes 4bpp nibbles with HFLIP and VFLIP" {
    const allocator = std.testing.allocator;
    var page = try allocator.alloc(u8, page_4bpp_bytes);
    @memset(page, 0);
    page[0] = 0x21;
    page[64] = 0x03;

    var pages = try allocator.alloc([]u8, 1);
    pages[0] = page;
    var cluts = try allocator.alloc([16]u16, 1);
    @memset(&cluts[0], 0);
    cluts[0][1] = 0x001F;
    cluts[0][2] = 0x03E0;
    cluts[0][3] = 0x7C00;

    const sp_hvflip = try allocator.dupe(SubPiece, &.{.{
        .dx = 0,
        .dy = 0,
        .u = 0,
        .v = 0,
        .width = 2,
        .height = 2,
        .page_idx = 0,
        .clut_idx = 0,
        .hflip = true,
        .vflip = true,
    }});
    var pieces = try allocator.alloc(DrawPiece, 1);
    pieces[0] = .{ .declared_w = 2, .declared_h = 2, .subpieces = sp_hvflip };
    const anims = try allocator.alloc(AnimSequence, 0);

    var sec = Section{ .pages = pages, .cluts = cluts, .pieces = pieces, .anims = anims };
    defer sec.deinit(allocator);

    var img = (try sec.renderPieceRgba(allocator, 0)).?;
    defer img.deinit(allocator);
    try std.testing.expectEqual(Pixel{ 0, 0, 0, 0 }, img.pixels[0]);
    try std.testing.expectEqual(Pixel{ 0, 0, 255, 255 }, img.pixels[1]);
    try std.testing.expectEqual(Pixel{ 0, 255, 0, 255 }, img.pixels[2]);
    try std.testing.expectEqual(Pixel{ 255, 0, 0, 255 }, img.pixels[3]);
}
