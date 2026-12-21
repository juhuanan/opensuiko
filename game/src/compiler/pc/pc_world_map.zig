//! Pure-Zig overworld map extractor for Suikoden PC `FIELD_A..K.DLL` (10 regions).
//!
//! Hardware-proven from `GSDLL.DLL` (`CFieldView::Create @ 0x10029ca6`,
//! `CFieldView::VillageCheck @ 0x1002a354`) and `FIELD_A.DLL` (`0x10001173..0x1000131b`):
//! - Each `FIELD_*.DLL` calls `CFieldView::Create(cbm_path, ..., u16* tilemap)`
//!   with a `160 x 120` `u16` tilemap (`16x16` tiles -> `2560 x 1920` px) and a
//!   `128px`-wide tileset `.CBM` (`DATA/FIELD/FIELD_*.CBM`, 8 tiles/row).
//! - Overworld tile passability (`FIELD_A.DLL @ 0x10001200..0x100012b3`):
//!   `tile != 0 and tile != 4 and (tile <= 0x14 or tile >= 0xD7 or tile == 0x4C or tile == 0xA1)`.
//! - `vtable[8](i)` returns 24-byte location triggers `{ x, y, w, h, target_id, flags }`
//!   in `16px` tile coordinates, where `target_id` maps into the `GSWIN.DLL`
//!   village (`0..23`) and dungeon (`1001..1036`) DLL tables.
const std = @import("std");
const pc_area_dll = @import("pc_area_dll.zig");
const pc_iso = @import("pc_iso.zig");
const pc_szdd = @import("pc_szdd.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const Pixel = rgba_png.Pixel;

pub const map_tiles_w: usize = 160;
pub const map_tiles_h: usize = 120;
pub const map_px_w: u32 = map_tiles_w * 16; // 2560
pub const map_px_h: u32 = map_tiles_h * 16; // 1920

/// Exact `target_id` -> area prefix mapping from `GSWIN.DLL` (`0xea500..0xea81c`).
pub const village_prefixes = [_][]const u8{
    "sarady",   "gregtown", "rockland", "renacump", "seika",   "kaku",
    "kouan",    "daisinvi", "koboruto", "dowerfu2", "elfu",    "elfu2",
    "elfu3",    "anti",     "teien",    "rikon",    "ryuukan", "sensi",
    "ryukishi", "keyrof",   "carecca",  "monvil",   "monvil2", "gtown2",
};

pub const dungeon_prefixes = [_][]const u8{
    "rectower", "seifuzan", "korouzan", "syara",   "kuwaba",   "graden",
    "garan",    "toran",    "honkyo",   "kozoku",  "dowerfu1", "dowerfu3",
    "pannu",    "soniale",  "scarle",   "north",   "cron",     "neclaude",
    "rorimer",  "ryuudou",  "seektani", "koujyou", "morabiri", "gregcast",
    "daisinda", "toran2",   "toran3",   "toran4",  "toran5",   "gcast2",
    "youber",   "rensyuti", "teoevent", "base1",   "base2",    "base3",
};

pub fn targetIdToAreaPrefix(target_id: i32) ?[]const u8 {
    if (target_id >= 0 and target_id < village_prefixes.len) {
        return village_prefixes[@intCast(target_id)];
    }
    if (target_id >= 1001 and target_id < 1001 + @as(i32, dungeon_prefixes.len)) {
        return dungeon_prefixes[@intCast(target_id - 1001)];
    }
    return null;
}

pub const LocationTrigger = struct {
    tile_x: i32,
    tile_y: i32,
    tile_w: i32,
    tile_h: i32,
    target_id: i32,
    flags: i32,
};

pub const WorldMapBinding = struct {
    dll_name: []const u8,
    id: []const u8,
    tileset_path: []const u8,
    tilemap_off: usize,
    locations: []LocationTrigger,
};

const PeSection = struct {
    name: [8]u8,
    va: u32,
    vsize: u32,
    raw_ptr: u32,
    raw_size: u32,
};

const Pe = struct {
    data: []const u8,
    base: u32,
    sections: []PeSection,

    fn parse(allocator: std.mem.Allocator, data: []const u8) !Pe {
        if (data.len < 0x40 or !std.mem.eql(u8, data[0..2], "MZ")) return error.InvalidPeMagic;
        const pe_off = std.mem.readInt(u32, data[0x3C..0x40], .little);
        if (pe_off + 24 + 112 > data.len or !std.mem.eql(u8, data[pe_off .. pe_off + 4], "PE\x00\x00")) return error.InvalidPeSignature;
        const nsec = std.mem.readInt(u16, data[pe_off + 6 ..][0..2], .little);
        const opt_sz = std.mem.readInt(u16, data[pe_off + 20 ..][0..2], .little);
        const base = std.mem.readInt(u32, data[pe_off + 24 + 28 ..][0..4], .little);
        const sec_off: usize = pe_off + 24 + opt_sz;
        const sections = try allocator.alloc(PeSection, nsec);
        for (0..nsec) |i| {
            const s = data[sec_off + i * 40 ..][0..40];
            sections[i] = .{
                .name = s[0..8].*,
                .vsize = std.mem.readInt(u32, s[8..12], .little),
                .va = std.mem.readInt(u32, s[12..16], .little),
                .raw_size = std.mem.readInt(u32, s[16..20], .little),
                .raw_ptr = std.mem.readInt(u32, s[20..24], .little),
            };
        }
        return .{ .data = data, .base = base, .sections = sections };
    }

    fn rvaToOff(self: Pe, rva: u32) ?usize {
        for (self.sections) |s| {
            const span = @max(s.vsize, s.raw_size);
            if (rva >= s.va and rva < s.va + span) {
                const off = @as(usize, s.raw_ptr) + (rva - s.va);
                if (off < self.data.len) return off;
            }
        }
        return null;
    }

    fn vaToOff(self: Pe, va: u32) ?usize {
        if (va < self.base) return null;
        return self.rvaToOff(va - self.base);
    }

    fn readCstrVa(self: Pe, va: u32) ?[]const u8 {
        const off = self.vaToOff(va) orelse return null;
        const end = std.mem.indexOfScalarPos(u8, self.data, off, 0) orelse return null;
        return self.data[off..end];
    }

    fn textSection(self: Pe) ?PeSection {
        for (self.sections) |s| if (std.mem.startsWith(u8, &s.name, ".text")) return s;
        return null;
    }

    fn findImportIatVa(self: Pe, symbol: []const u8) ?u32 {
        const pe_off = std.mem.readInt(u32, self.data[0x3C..0x40], .little);
        const imp_rva = std.mem.readInt(u32, self.data[pe_off + 24 + 104 ..][0..4], .little);
        if (imp_rva == 0) return null;
        var io = self.rvaToOff(imp_rva) orelse return null;
        while (io + 20 <= self.data.len) : (io += 20) {
            const orig_first = std.mem.readInt(u32, self.data[io..][0..4], .little);
            const name_rva = std.mem.readInt(u32, self.data[io + 12 ..][0..4], .little);
            const first_thunk = std.mem.readInt(u32, self.data[io + 16 ..][0..4], .little);
            if (name_rva == 0) break;
            const thunk_rva = if (orig_first != 0) orig_first else first_thunk;
            const to = self.rvaToOff(thunk_rva) orelse continue;
            var idx: usize = 0;
            while (to + (idx + 1) * 4 <= self.data.len) : (idx += 1) {
                const val = std.mem.readInt(u32, self.data[to + idx * 4 ..][0..4], .little);
                if (val == 0) break;
                if ((val & 0x80000000) != 0) continue;
                const ho = self.rvaToOff(val) orelse continue;
                if (ho + 2 >= self.data.len) continue;
                const end = std.mem.indexOfScalarPos(u8, self.data, ho + 2, 0) orelse continue;
                if (std.mem.eql(u8, self.data[ho + 2 .. end], symbol)) {
                    return self.base + first_thunk + @as(u32, @intCast(idx * 4));
                }
            }
        }
        return null;
    }
};

fn extractLocations(allocator: std.mem.Allocator, pe: Pe, dll_bytes: []const u8, text: []const u8) ![]LocationTrigger {
    // Match `cmpl $count, 0x8(%ebp)` (`83 7d 08 <u8>`) followed within 24 bytes by
    // `leal table(,%eax,8), %eax` (`8d 04 c5 <va>`).
    var i: usize = 0;
    while (i + 16 < text.len) : (i += 1) {
        if (text[i] == 0x83 and text[i + 1] == 0x7D and text[i + 2] == 0x08) {
            const count: usize = text[i + 3];
            if (count == 0 or count > 64) continue;
            const scan_end = @min(i + 32, text.len - 7);
            var j: usize = i + 4;
            while (j < scan_end) : (j += 1) {
                if (text[j] == 0x8D and text[j + 1] == 0x04 and text[j + 2] == 0xC5) {
                    const table_va = std.mem.readInt(u32, text[j + 3 ..][0..4], .little);
                    const to = pe.vaToOff(table_va) orelse continue;
                    if (to + count * 24 > dll_bytes.len) continue;
                    var list: std.ArrayList(LocationTrigger) = .empty;
                    for (0..count) |k| {
                        const base_o = to + k * 24;
                        const x = std.mem.readInt(i32, dll_bytes[base_o..][0..4], .little);
                        const y = std.mem.readInt(i32, dll_bytes[base_o + 4 ..][0..4], .little);
                        const w = std.mem.readInt(i32, dll_bytes[base_o + 8 ..][0..4], .little);
                        const h = std.mem.readInt(i32, dll_bytes[base_o + 12 ..][0..4], .little);
                        const tid = std.mem.readInt(i32, dll_bytes[base_o + 16 ..][0..4], .little);
                        const flg = std.mem.readInt(i32, dll_bytes[base_o + 20 ..][0..4], .little);
                        if (x < 0 or y < 0 or x >= map_tiles_w or y >= map_tiles_h or w <= 0 or h <= 0) continue;
                        try list.append(allocator, .{ .tile_x = x, .tile_y = y, .tile_w = w, .tile_h = h, .target_id = tid, .flags = flg });
                    }
                    if (list.items.len > 0) return list.toOwnedSlice(allocator);
                }
            }
        }
    }
    return &.{};
}

/// Extract tilemap offset, tileset path, and location triggers from a `FIELD_*.DLL`.
pub fn extractWorldMap(allocator: std.mem.Allocator, dll_name: []const u8, dll_bytes: []const u8) !WorldMapBinding {
    const pe = try Pe.parse(allocator, dll_bytes);
    const text_sec = pe.textSection() orelse return error.MissingTextSection;
    const text = dll_bytes[text_sec.raw_ptr .. text_sec.raw_ptr + text_sec.raw_size];

    const create_iat = pe.findImportIatVa("?Create@CFieldView@@UAEXPADVCCell@@1HPAG@Z") orelse return error.MissingFieldCreateImport;
    var needle: [6]u8 = undefined;
    needle[0] = 0xFF;
    needle[1] = 0x15;
    std.mem.writeInt(u32, needle[2..6], create_iat, .little);
    const call_pos = std.mem.indexOf(u8, text, &needle) orelse return error.MissingFieldCreateCall;

    const win = text[call_pos -| 72..call_pos];
    var tilemap_va: ?u32 = null;
    var cbm_str: ?[]const u8 = null;
    var i: usize = 0;
    while (i + 5 <= win.len) {
        if (win[i] == 0x68) {
            const v = std.mem.readInt(u32, win[i + 1 ..][0..4], .little);
            if (pe.readCstrVa(v)) |s| {
                if (s.len >= 5 and s.len <= 40 and std.ascii.endsWithIgnoreCase(s, ".cbm")) {
                    cbm_str = s;
                    i += 5;
                    continue;
                }
            }
            if (tilemap_va == null) {
                if (pe.vaToOff(v)) |off| {
                    if (off + map_tiles_w * map_tiles_h * 2 <= dll_bytes.len) tilemap_va = v;
                }
            }
            i += 5;
        } else {
            i += 1;
        }
    }

    const tva = tilemap_va orelse return error.MissingWorldTilemap;
    const toff = pe.vaToOff(tva) orelse return error.MissingWorldTilemap;
    const cbm = cbm_str orelse return error.MissingWorldTileset;
    const tileset_path = try pc_area_dll.normalizeDataPath(allocator, cbm);

    const stem = dll_name[0 .. dll_name.len - 4];
    const id = try allocator.alloc(u8, stem.len);
    for (stem, id) |c, *dst| dst.* = std.ascii.toLower(c);

    const locations = try extractLocations(allocator, pe, dll_bytes, text);
    return .{
        .dll_name = dll_name,
        .id = id,
        .tileset_path = tileset_path,
        .tilemap_off = toff,
        .locations = locations,
    };
}

pub const RenderedWorldMap = struct {
    width_px: u32,
    height_px: u32,
    pixels: []Pixel,
    walkable: []u8,
};

fn isWorldTilePassable(code: u16) bool {
    if (code == 0 or code == 4) return false;
    return code <= 0x14 or code >= 0xD7 or code == 0x4C or code == 0xA1;
}

/// Composite a `160 x 120` overworld map (`2560 x 1920` px) + `320 x 240` 8px walkable grid.
pub fn renderWorldMap(
    allocator: std.mem.Allocator,
    dll_bytes: []const u8,
    binding: WorldMapBinding,
    tileset: pc_szdd.BmpImage,
) !RenderedWorldMap {
    const tiles_per_row: usize = tileset.width / 16;
    if (tiles_per_row == 0) return error.InvalidWorldTileset;

    const pixels = try allocator.alloc(Pixel, @as(usize, map_px_w) * map_px_h);
    errdefer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 255 });

    const w_cells = map_tiles_w * 2;
    const h_cells = map_tiles_h * 2;
    const walkable = try allocator.alloc(u8, w_cells * h_cells);
    errdefer allocator.free(walkable);
    @memset(walkable, '0');

    for (0..map_tiles_h) |ty| {
        for (0..map_tiles_w) |tx| {
            const code = std.mem.readInt(u16, dll_bytes[binding.tilemap_off + (ty * map_tiles_w + tx) * 2 ..][0..2], .little);
            const sx: usize = (@as(usize, code) % tiles_per_row) * 16;
            const sy: usize = (@as(usize, code) / tiles_per_row) * 16;
            if (sx + 16 <= tileset.width and sy + 16 <= tileset.height) {
                for (0..16) |py| {
                    const s_row = (sy + py) * tileset.width + sx;
                    const d_row = (ty * 16 + py) * map_px_w + tx * 16;
                    @memcpy(pixels[d_row .. d_row + 16], tileset.pixels[s_row .. s_row + 16]);
                }
            }
            if (isWorldTilePassable(code)) {
                const cx = tx * 2;
                const cy = ty * 2;
                walkable[cy * w_cells + cx] = '1';
                walkable[cy * w_cells + cx + 1] = '1';
                walkable[(cy + 1) * w_cells + cx] = '1';
                walkable[(cy + 1) * w_cells + cx + 1] = '1';
            }
        }
    }

    return .{
        .width_px = map_px_w,
        .height_px = map_px_h,
        .pixels = pixels,
        .walkable = walkable,
    };
}

pub const WorldMapCounts = struct {
    regions: usize,
    locations: usize,
};

pub fn verifyAllWorldMaps(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso) !WorldMapCounts {
    var out: WorldMapCounts = .{ .regions = 0, .locations = 0 };
    for (iso.entries) |entry| {
        if (std.mem.indexOfScalar(u8, entry.path, '/') != null) continue;
        if (!std.mem.startsWith(u8, entry.path, "FIELD_") or !std.mem.endsWith(u8, entry.path, ".DLL")) continue;
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const raw = try iso.readEntry(io, a, entry);
        const b = try extractWorldMap(a, entry.path, raw);
        out.regions += 1;
        out.locations += b.locations.len;
    }
    return out;
}

test "targetIdToAreaPrefix maps proven GSWIN.DLL village and dungeon IDs" {
    try std.testing.expectEqualStrings("gregtown", targetIdToAreaPrefix(1).?);
    try std.testing.expectEqualStrings("rockland", targetIdToAreaPrefix(2).?);
    try std.testing.expectEqualStrings("koboruto", targetIdToAreaPrefix(8).?);
    try std.testing.expectEqualStrings("rectower", targetIdToAreaPrefix(1001).?);
    try std.testing.expectEqualStrings("seifuzan", targetIdToAreaPrefix(1002).?);
    try std.testing.expectEqualStrings("gregcast", targetIdToAreaPrefix(1024).?);
    try std.testing.expectEqual(@as(?[]const u8, null), targetIdToAreaPrefix(9999));
}
