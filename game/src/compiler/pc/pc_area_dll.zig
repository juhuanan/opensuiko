//! Pure-Zig PC area DLL visual tilemap, house interior, and NPC/dialogue extractor.
//!
//! Discovers:
//!   - Villages (`CVillage::Create`)
//!   - Multi-room & single-room dungeons (`CDanjon::Create` + `CreateNormalPart`
//!     / `CPart::CPart`, handling 12-byte tables `8b 04 85`, 8-byte tables
//!     `8b 04 c5`, and direct `push imm32` calls)
//!   - House & shop interiors (`CHouse` / `CShop`: `push layer1; push layer0;
//!     push dat_path`)
//!   - Town/dungeon NPCs & multi-page localized dialogue (`CExtraChara::CExtraChara`)
//! directly through each DLL's PE Import Address Table (zero hardcoded RVAs),
//! and composites room scenery PNGs from `.CBM` tilesets (`16x16` tiles, 8/row)
//! + `.DAT` `parts_cbm` objects (`8x8` tiles, 16/row, H/V flip, color key) +
//! merged 8px `walkable` collision grids.
const std = @import("std");
const pc_dat = @import("pc_dat.zig");
const pc_iso = @import("pc_iso.zig");
const pc_szdd = @import("pc_szdd.zig");
const pc_text = @import("pc_text.zig");
const rgba_png = @import("compiler_shared").rgba_png;
const Pixel = rgba_png.Pixel;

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
        for (self.sections) |s| {
            if (std.mem.startsWith(u8, &s.name, ".text")) return s;
        }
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

pub const AreaKind = enum { village, dungeon };

pub const RoomTileLayers = struct {
    room_index: usize,
    layer0_va: u32,
    layer1_va: u32,
    dist_va: u32,
};

pub const HouseBinding = struct {
    dat_path: []const u8,
    layer0_va: u32,
    layer1_va: u32,
    npcs: []NpcBinding = &.{},
};

pub const NpcBinding = struct {
    cell_x: u16,
    cell_y: u16,
    sprite_cbm: []const u8,
    pages: []const []const u8,
};

pub const AreaMapBinding = struct {
    dll_name: []const u8,
    kind: AreaKind,
    dat_path: []const u8,
    rooms: []RoomTileLayers,
    houses: []HouseBinding,
    npcs: []NpcBinding,
    inn_count: usize = 0,
    inn_price: ?u32 = null,
    shop_count: usize = 0,
    bgm_id: ?u8 = null,
    story_messages: []const []const u8 = &.{},
};

/// Convert a relative PC data path like `gregcast\va1a.cbm` into `DATA/GREGCAST/VA1A.CBM`.
pub fn normalizeDataPath(allocator: std.mem.Allocator, rel: []const u8) ![]u8 {
    var out = try allocator.alloc(u8, "DATA/".len + rel.len);
    @memcpy(out[0.."DATA/".len], "DATA/");
    for (rel, 0..) |c, i| {
        out["DATA/".len + i] = if (c == '\\') '/' else std.ascii.toUpper(c);
    }
    return out;
}

fn findCallSite(text: []const u8, iat_va: u32, start: usize) ?usize {
    var needle: [6]u8 = undefined;
    needle[0] = 0xFF;
    needle[1] = 0x15;
    std.mem.writeInt(u32, needle[2..6], iat_va, .little);
    return std.mem.indexOfPos(u8, text, start, &needle);
}

fn countSymbolCalls(pe: Pe, text: []const u8, symbols: []const []const u8) usize {
    var total: usize = 0;
    for (symbols) |sym| {
        const iat = pe.findImportIatVa(sym) orelse continue;
        var pos: usize = 0;
        while (findCallSite(text, iat, pos)) |hit| {
            total += 1;
            pos = hit + 1;
        }
    }
    return total;
}

fn collectHouseCtorPositions(allocator: std.mem.Allocator, pe: Pe, text: []const u8) ![]usize {
    var list: std.ArrayList(usize) = .empty;
    for ([_][]const u8{
        "??0CHouse@@QAE@PAVCNormalView@@PADPAG2@Z",
        "??0CShop@@QAE@PAVCNormalView@@PADPAG2@Z",
    }) |sym| {
        const iat = pe.findImportIatVa(sym) orelse continue;
        var pos: usize = 0;
        while (findCallSite(text, iat, pos)) |hit| {
            try list.append(allocator, hit);
            pos = hit + 1;
        }
    }
    std.mem.sort(usize, list.items, {}, std.sort.asc(usize));
    return list.toOwnedSlice(allocator);
}

fn attachHouseNpcs(
    allocator: std.mem.Allocator,
    pe: Pe,
    text: []const u8,
    houses: []HouseBinding,
    encoding: pc_text.Encoding,
) !void {
    const ctors = try collectHouseCtorPositions(allocator, pe, text);
    if (ctors.len == 0 or houses.len == 0) return;
    const count = @min(ctors.len, houses.len);
    for (0..count) |hi| {
        const start = ctors[hi];
        const end = if (hi + 1 < ctors.len) ctors[hi + 1] else text.len;
        houses[hi].npcs = try extractNpcs(allocator, pe, text, start, end, encoding);
    }
}

const hotel_symbols = [_][]const u8{
    "??0CHotelEvent@@QAE@PAVCNormalView@@PAD1H@Z",
    "??0CHotelEvent@@QAE@PAVCNormalView@@PAD1HPAVCChara@@@Z",
    "??0CHotelEvent@@QAE@PAVCNormalView@@PAD1HW4PERSON_ID@@@Z",
    "?HotelStay@CEventBase@@QAEHH@Z",
};

const shop_symbols = [_][]const u8{
    "??0CShopEvent@@QAE@IPAUTShopEventParam@@@Z",
    "??0CShopEvent@@QAE@PAVCNormalView@@IPAUTShopEventParam@@@Z",
    "??0CShopEvent@@QAE@PAVCNormalView@@IPAUTShopEventParam@@PAVCChara@@@Z",
    "??0CShopEvent@@QAE@PAVCNormalView@@IPAUTShopEventParam@@W4PERSON_ID@@@Z",
};

const bgm_play_symbols = [_][]const u8{
    "?Play@CSoundMan@@QAEPAXH@Z",
    "?Play@CSoundMan@@QAEPAXHK@Z",
    "?Play@CBGMMan@@QAEXHH@Z",
};

fn extractBgmId(pe: Pe, text: []const u8) ?u8 {
    for (bgm_play_symbols) |sym| {
        const iat = pe.findImportIatVa(sym) orelse continue;
        var pos: usize = 0;
        while (findCallSite(text, iat, pos)) |hit| {
            pos = hit + 1;
            const win = text[hit -| 16..hit];
            var j: usize = 0;
            while (j < win.len) {
                if (win[j] == 0x6A and j + 1 < win.len) {
                    const v = win[j + 1];
                    if (v >= 30 and v <= 109) return v;
                    j += 2;
                } else if (win[j] == 0x68 and j + 4 < win.len) {
                    const v = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                    if (v >= 30 and v <= 109) return @intCast(v);
                    j += 5;
                } else {
                    j += 1;
                }
            }
        }
    }
    return null;
}

const message_out_symbols = [_][]const u8{
    "?MessageOut@CEventBase@@QAEXPADH@Z",
    "?MessageOut@CEventBase@@QAEXPAVCChara@@PAD@Z",
    "?MessageOut@CEventBase@@QAEXW4PERSON_ID@@PAD@Z",
    "?SelectionMessageOut@CEventBase@@QAEHW4PERSON_ID@@PAD@Z",
};

fn extractInnPrice(pe: Pe, text: []const u8) ?u32 {
    for (hotel_symbols) |sym| {
        const iat = pe.findImportIatVa(sym) orelse continue;
        const hit = findCallSite(text, iat, 0) orelse continue;
        const win = text[hit -| 28..hit];
        // Collect immediate pushes before CHotelEvent / HotelStay.
        // Price is pushed as a small integer in 10..5000 (e.g. 30, 50, 100, 150, 200).
        var vals: [6]u32 = @splat(0);
        var nval: usize = 0;
        var j: usize = 0;
        while (j < win.len) {
            if (win[j] == 0x6A and j + 1 < win.len) {
                if (nval < vals.len) {
                    vals[nval] = win[j + 1];
                    nval += 1;
                }
                j += 2;
            } else if (win[j] == 0x68 and j + 4 < win.len) {
                const v = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                if (v < 5000 and nval < vals.len) {
                    vals[nval] = v;
                    nval += 1;
                }
                j += 5;
            } else {
                j += 1;
            }
        }
        // Scan backwards for the first plausible potch stay price (10..2000, multiple of 10 or 5).
        var k: usize = nval;
        while (k > 0) {
            k -= 1;
            const v = vals[k];
            if (v >= 10 and v <= 2000 and (v % 5 == 0)) return v;
        }
    }
    return null;
}

fn extractStoryMessages(allocator: std.mem.Allocator, pe: Pe, text: []const u8, encoding: pc_text.Encoding) ![]const []const u8 {
    var list: std.ArrayList([]const u8) = .empty;
    for (message_out_symbols) |sym| {
        const iat = pe.findImportIatVa(sym) orelse continue;
        var pos: usize = 0;
        while (findCallSite(text, iat, pos)) |hit| {
            pos = hit + 1;
            const win = text[hit -| 24..hit];
            var msg_raw: ?[]const u8 = null;
            var j: usize = 0;
            while (j + 5 <= win.len) {
                if (win[j] == 0x68) {
                    const v = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                    if (pe.readCstrVa(v)) |s| {
                        if (s.len >= 2 and s.len <= 2048 and !std.ascii.endsWithIgnoreCase(s, ".cbm") and !std.ascii.endsWithIgnoreCase(s, ".dat")) {
                            msg_raw = s;
                        }
                    }
                    j += 5;
                } else {
                    j += 1;
                }
            }
            const raw = msg_raw orelse continue;
            const pages = try cleanDialoguePages(allocator, raw, encoding);
            for (pages) |p| try list.append(allocator, p);
        }
    }
    return list.toOwnedSlice(allocator);
}

/// Extract house/shop interior `(dat_path, layer0_va, layer1_va)` push sites.
fn extractHouses(allocator: std.mem.Allocator, pe: Pe, text: []const u8, outer_dat: []const u8) ![]HouseBinding {
    var list: std.ArrayList(HouseBinding) = .empty;
    var i: usize = 6;
    while (i + 5 <= text.len) : (i += 1) {
        if (text[i] != 0x68) continue;
        const dat_va = std.mem.readInt(u32, text[i + 1 ..][0..4], .little);
        const s = pe.readCstrVa(dat_va) orelse continue;
        if (s.len < 5 or s.len > 48 or !std.ascii.endsWithIgnoreCase(s, ".dat")) continue;

        // Collect immediate pushes (`68 imm32`, `6a 00`) AND indirect loads (`a1 <ptr_va>; 50`)
        // in the 20 bytes preceding `push dat_va`.
        const win = text[i -| 20..i];
        var pushes: [6]u32 = @splat(0);
        var npush: usize = 0;
        var j: usize = 0;
        while (j < win.len) {
            if (win[j] == 0x6A and j + 1 < win.len and win[j + 1] == 0x00) {
                if (npush < pushes.len) {
                    pushes[npush] = 0;
                    npush += 1;
                }
                j += 2;
            } else if (win[j] == 0x68 and j + 4 < win.len) {
                const v = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                if (pe.vaToOff(v) != null and npush < pushes.len) {
                    pushes[npush] = v;
                    npush += 1;
                }
                j += 5;
            } else if (win[j] == 0xA1 and j + 5 < win.len and win[j + 5] == 0x50) {
                const pva = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                if (pe.vaToOff(pva)) |po| {
                    if (po + 4 <= pe.data.len) {
                        const target = std.mem.readInt(u32, pe.data[po..][0..4], .little);
                        if ((target == 0 or pe.vaToOff(target) != null) and npush < pushes.len) {
                            pushes[npush] = target;
                            npush += 1;
                        }
                    }
                }
                j += 6;
            } else {
                j += 1;
            }
        }
        if (npush < 2) continue;
        const l0 = pushes[npush - 1];
        const l1 = pushes[npush - 2];
        if (l0 == 0 or pe.vaToOff(l0) == null) continue;

        const norm = try normalizeDataPath(allocator, s);
        if (std.mem.eql(u8, norm, outer_dat)) continue;

        var dup = false;
        for (list.items) |h| {
            if (std.mem.eql(u8, h.dat_path, norm)) {
                dup = true;
                break;
            }
        }
        if (dup) continue;
        try list.append(allocator, .{ .dat_path = norm, .layer0_va = l0, .layer1_va = l1 });
    }
    return list.toOwnedSlice(allocator);
}

fn cleanDialoguePages(allocator: std.mem.Allocator, raw: []const u8, encoding: pc_text.Encoding) ![]const []const u8 {
    var pages: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, raw, 0x0C);
    while (it.next()) |chunk| {
        const utf8 = try pc_text.decodeToUtf8(allocator, chunk, encoding);
        defer allocator.free(utf8);
        // Strip CR and any stray control characters other than '\n'.
        var buf: std.ArrayList(u8) = .empty;
        defer buf.deinit(allocator);
        for (utf8) |b| {
            if (b == '\r') continue;
            if (b < 0x20 and b != '\n') continue;
            try buf.append(allocator, b);
        }
        const trimmed = std.mem.trim(u8, buf.items, " \n\t");
        if (trimmed.len > 0 and trimmed.len <= 4096) {
            try pages.append(allocator, try allocator.dupe(u8, trimmed));
        }
    }
    return pages.toOwnedSlice(allocator);
}

/// Extract outer-area `CExtraChara` NPCs with localized multi-page dialogue.
fn extractNpcs(
    allocator: std.mem.Allocator,
    pe: Pe,
    text: []const u8,
    min_pos: usize,
    max_pos: usize,
    encoding: pc_text.Encoding,
) ![]NpcBinding {
    const iat = pe.findImportIatVa("??0CExtraChara@@QAE@PAD0PAVCNormalView@@VCCell@@W4CHARADIR@@HHH@Z") orelse return &.{};
    var list: std.ArrayList(NpcBinding) = .empty;
    var pos: usize = min_pos;
    while (findCallSite(text, iat, pos)) |hit| {
        pos = hit + 1;
        if (hit >= max_pos) break;
        const win_start = hit -| 64;
        const win = text[win_start..hit];
        const call_idx = std.mem.lastIndexOfScalar(u8, win, 0xE8) orelse continue;
        if (call_idx < 4) continue;

        // Parse last two immediate pushes before `call CCell::CCell`: `push cell_y; push cell_x`.
        var coords: [8]u16 = @splat(0);
        var ncoord: usize = 0;
        var j: usize = call_idx -| 18;
        while (j < call_idx) {
            if (win[j] == 0x6A and j + 1 < call_idx) {
                if (ncoord < coords.len) {
                    coords[ncoord] = win[j + 1];
                    ncoord += 1;
                }
                j += 2;
            } else if (win[j] == 0x68 and j + 4 < call_idx) {
                const v = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                if (v < 512 and ncoord < coords.len) {
                    coords[ncoord] = @intCast(v);
                    ncoord += 1;
                }
                j += 5;
            } else {
                j += 1;
            }
        }
        if (ncoord < 2) continue;
        const cell_y = coords[ncoord - 2];
        const cell_x = coords[ncoord - 1];

        // After `call CCell::CCell`, read dialogue string (`push str_va`) and sprite (`mov eax, [ptr_va]` or `push str_va`).
        var sprite: []const u8 = "";
        var msg_raw: ?[]const u8 = null;
        j = call_idx + 5;
        while (j < win.len) {
            if (win[j] == 0x68 and j + 4 < win.len) {
                const v = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                if (pe.readCstrVa(v)) |s| {
                    if (s.len >= 5 and s.len <= 32 and std.ascii.endsWithIgnoreCase(s, ".cbm")) {
                        sprite = s;
                    } else if (s.len > 0) {
                        msg_raw = s;
                    }
                }
                j += 5;
            } else if (win[j] == 0xA1 and j + 4 < win.len) {
                const pva = std.mem.readInt(u32, win[j + 1 ..][0..4], .little);
                if (pe.vaToOff(pva)) |po| {
                    if (po + 4 <= pe.data.len) {
                        const sva = std.mem.readInt(u32, pe.data[po..][0..4], .little);
                        if (pe.readCstrVa(sva)) |s| {
                            if (s.len >= 5 and s.len <= 32 and std.ascii.endsWithIgnoreCase(s, ".cbm")) {
                                sprite = s;
                            }
                        }
                    }
                }
                j += 5;
            } else {
                j += 1;
            }
        }

        const raw_dlg = msg_raw orelse continue;
        const pages = try cleanDialoguePages(allocator, raw_dlg, encoding);
        if (pages.len == 0) continue;

        try list.append(allocator, .{
            .cell_x = cell_x,
            .cell_y = cell_y,
            .sprite_cbm = sprite,
            .pages = pages,
        });
    }
    return list.toOwnedSlice(allocator);
}

fn tryParseDungeonRoomsAtCall(
    allocator: std.mem.Allocator,
    pe: Pe,
    dll_bytes: []const u8,
    win: []const u8,
    expected_dat_rooms: ?usize,
) !?[]RoomTileLayers {
    const limit = expected_dat_rooms orelse 64;

    // Pattern A: 12-byte `{layer0, layer1, dist}` table (`8b 04 85 <table_va>`)
    var min_t12: u32 = std.math.maxInt(u32);
    var i: usize = 0;
    while (i + 7 <= win.len) : (i += 1) {
        if (win[i] == 0x8B and win[i + 1] == 0x04 and win[i + 2] == 0x85) {
            const va = std.mem.readInt(u32, win[i + 3 ..][0..4], .little);
            if (va >= pe.base and va < min_t12) min_t12 = va;
        }
    }
    if (min_t12 != std.math.maxInt(u32)) {
        if (pe.vaToOff(min_t12)) |to| {
            var list: std.ArrayList(RoomTileLayers) = .empty;
            for (0..limit) |ri| {
                if (to + (ri + 1) * 12 > dll_bytes.len) break;
                const p0 = std.mem.readInt(u32, dll_bytes[to + ri * 12 ..][0..4], .little);
                const p1 = std.mem.readInt(u32, dll_bytes[to + ri * 12 + 4 ..][0..4], .little);
                const p2 = std.mem.readInt(u32, dll_bytes[to + ri * 12 + 8 ..][0..4], .little);
                if (p0 == 0 or pe.vaToOff(p0) == null) break;
                try list.append(allocator, .{ .room_index = ri, .layer0_va = p0, .layer1_va = p1, .dist_va = p2 });
            }
            if (list.items.len > 0) return try list.toOwnedSlice(allocator);
        }
    }

    // Pattern B: 8-byte `{layer0, layer1}` or `{layer0, dist}` table (`8b 04 c5 <table_va>`)
    var t8_vas: [4]u32 = @splat(0);
    var t8_pos: [4]usize = @splat(0);
    var nt8: usize = 0;
    i = 0;
    while (i + 7 <= win.len) : (i += 1) {
        if (win[i] == 0x8B and win[i + 1] == 0x04 and win[i + 2] == 0xC5) {
            const va = std.mem.readInt(u32, win[i + 3 ..][0..4], .little);
            if (va >= pe.base and nt8 < t8_vas.len) {
                t8_vas[nt8] = va;
                t8_pos[nt8] = i;
                nt8 += 1;
            }
        }
    }
    if (nt8 >= 1) {
        var min_t8: u32 = t8_vas[0];
        for (t8_vas[1..nt8]) |v| if (v < min_t8) {
            min_t8 = v;
        };
        // If `push 0` (`6a 00`) appears between the two `8b 04 c5` loads, layer1=0 and slot1=dist; else dist=0 and slot1=layer1.
        var slot1_is_dist = false;
        if (nt8 >= 2) {
            const between = win[t8_pos[0]..t8_pos[1]];
            if (std.mem.indexOf(u8, between, &.{ 0x6A, 0x00 }) != null) slot1_is_dist = true;
        }
        if (pe.vaToOff(min_t8)) |to| {
            var list: std.ArrayList(RoomTileLayers) = .empty;
            for (0..limit) |ri| {
                if (to + (ri + 1) * 8 > dll_bytes.len) break;
                const p0 = std.mem.readInt(u32, dll_bytes[to + ri * 8 ..][0..4], .little);
                const p1 = std.mem.readInt(u32, dll_bytes[to + ri * 8 + 4 ..][0..4], .little);
                if (p0 == 0 or pe.vaToOff(p0) == null) break;
                try list.append(allocator, .{
                    .room_index = ri,
                    .layer0_va = p0,
                    .layer1_va = if (slot1_is_dist) 0 else p1,
                    .dist_va = if (slot1_is_dist) p1 else 0,
                });
            }
            if (list.items.len > 0) return try list.toOwnedSlice(allocator);
        }
    }

    // Pattern C: Direct `push dist; push layer1; push layer0` (`6a 00` / `68 <va>`)
    var pushes: [8]u32 = @splat(0);
    var npush: usize = 0;
    i = 0;
    while (i < win.len) {
        if (win[i] == 0x6A and i + 1 < win.len and win[i + 1] == 0x00) {
            if (npush < pushes.len) {
                pushes[npush] = 0;
                npush += 1;
            }
            i += 2;
        } else if (win[i] == 0x68 and i + 4 < win.len) {
            const v = std.mem.readInt(u32, win[i + 1 ..][0..4], .little);
            if (pe.vaToOff(v) != null and npush < pushes.len) {
                pushes[npush] = v;
                npush += 1;
            }
            i += 5;
        } else {
            i += 1;
        }
    }
    if (npush >= 3) {
        const l0 = pushes[npush - 1];
        const l1 = pushes[npush - 2];
        const dist = pushes[npush - 3];
        if (l0 != 0 and pe.vaToOff(l0) != null) {
            const rooms = try allocator.alloc(RoomTileLayers, 1);
            rooms[0] = .{ .room_index = 0, .layer0_va = l0, .layer1_va = l1, .dist_va = dist };
            return rooms;
        }
    }

    return null;
}

/// Extract `(dat_path, room_layers[], houses[], npcs[])` from any PC dungeon or village DLL.
pub fn extractAreaBinding(
    allocator: std.mem.Allocator,
    dll_name: []const u8,
    dll_bytes: []const u8,
    expected_dat_rooms: ?usize,
    encoding: pc_text.Encoding,
) !AreaMapBinding {
    const pe = try Pe.parse(allocator, dll_bytes);
    const text_sec = pe.textSection() orelse return error.MissingTextSection;
    const text = dll_bytes[text_sec.raw_ptr .. text_sec.raw_ptr + text_sec.raw_size];

    // Case 1: Village DLL (`?Create@CVillage@@QAEXPADPAG11@Z`)
    if (pe.findImportIatVa("?Create@CVillage@@QAEXPADPAG11@Z")) |iat_va| {
        if (findCallSite(text, iat_va, 0)) |call_pos| {
            const win_start = call_pos -| 48;
            const win = text[win_start..call_pos];
            var pushes: [8]u32 = @splat(0);
            var npush: usize = 0;
            var dat_str: ?[]const u8 = null;
            var i: usize = 0;
            while (i < win.len) {
                if (win[i] == 0x6A and i + 1 < win.len) {
                    if (npush < pushes.len) {
                        pushes[npush] = win[i + 1];
                        npush += 1;
                    }
                    i += 2;
                } else if (win[i] == 0x68 and i + 4 < win.len) {
                    const v = std.mem.readInt(u32, win[i + 1 ..][0..4], .little);
                    if (pe.readCstrVa(v)) |s| {
                        if (std.ascii.endsWithIgnoreCase(s, ".dat")) {
                            dat_str = s;
                            i += 5;
                            continue;
                        }
                    }
                    if (npush < pushes.len) {
                        pushes[npush] = v;
                        npush += 1;
                    }
                    i += 5;
                } else if (win[i] == 0xA1 and i + 4 < win.len) {
                    const ptr_va = std.mem.readInt(u32, win[i + 1 ..][0..4], .little);
                    if (pe.vaToOff(ptr_va)) |po| {
                        if (po + 4 <= dll_bytes.len) {
                            const str_va = std.mem.readInt(u32, dll_bytes[po..][0..4], .little);
                            if (pe.readCstrVa(str_va)) |s| {
                                if (std.ascii.endsWithIgnoreCase(s, ".dat")) dat_str = s;
                            }
                        }
                    }
                    i += 5;
                } else {
                    i += 1;
                }
            }
            if (npush >= 3) {
                const layer0_va = pushes[npush - 1];
                const layer1_va = pushes[npush - 2];
                const dist_va = pushes[npush - 3];
                const rooms = try allocator.alloc(RoomTileLayers, 1);
                rooms[0] = .{ .room_index = 0, .layer0_va = layer0_va, .layer1_va = layer1_va, .dist_va = dist_va };
                const dat_norm = if (dat_str) |s| try normalizeDataPath(allocator, s) else return error.MissingVillageDatPath;
                const houses = try extractHouses(allocator, pe, text, dat_norm);
                try attachHouseNpcs(allocator, pe, text, houses, encoding);
                const ctors = try collectHouseCtorPositions(allocator, pe, text);
                const max_outer = if (ctors.len > 0) ctors[0] else text.len;
                const npcs = try extractNpcs(allocator, pe, text, call_pos, max_outer, encoding);
                return .{
                    .dll_name = dll_name,
                    .kind = .village,
                    .dat_path = dat_norm,
                    .rooms = rooms,
                    .houses = houses,
                    .npcs = npcs,
                    .inn_count = countSymbolCalls(pe, text, &hotel_symbols),
                    .inn_price = extractInnPrice(pe, text),
                    .shop_count = countSymbolCalls(pe, text, &shop_symbols),
                    .bgm_id = extractBgmId(pe, text),
                    .story_messages = try extractStoryMessages(allocator, pe, text, encoding),
                };
            }
        }
    }

    // Case 2: Dungeon DLL (`?Create@CDanjon@@QAEXPAD@Z` + `CreateNormalPart` or `CPart::CPart`)
    if (pe.findImportIatVa("?Create@CDanjon@@QAEXPAD@Z")) |create_iat| {
        var dat_str: ?[]const u8 = null;
        var create_pos: usize = 0;
        if (findCallSite(text, create_iat, 0)) |call_pos| {
            create_pos = call_pos;
            const win = text[call_pos -| 40..call_pos];
            var i: usize = 0;
            while (i < win.len) : (i += 1) {
                if (win[i] == 0xA1 and i + 4 < win.len) {
                    const ptr_va = std.mem.readInt(u32, win[i + 1 ..][0..4], .little);
                    if (pe.vaToOff(ptr_va)) |po| {
                        if (po + 4 <= dll_bytes.len) {
                            const str_va = std.mem.readInt(u32, dll_bytes[po..][0..4], .little);
                            if (pe.readCstrVa(str_va)) |s| {
                                if (std.ascii.endsWithIgnoreCase(s, ".dat")) dat_str = s;
                            }
                        }
                    }
                } else if (win[i] == 0x68 and i + 4 < win.len) {
                    const str_va = std.mem.readInt(u32, win[i + 1 ..][0..4], .little);
                    if (pe.readCstrVa(str_va)) |s| {
                        if (std.ascii.endsWithIgnoreCase(s, ".dat")) dat_str = s;
                    }
                }
            }
        }
        const dat_norm = if (dat_str) |s| try normalizeDataPath(allocator, s) else return error.MissingDungeonDatPath;

        for ([_][]const u8{
            "?CreateNormalPart@CDanjon@@QAEXHPAG00@Z",
            "??0CPart@@QAE@PAVCDanjon@@PADKPAG22@Z",
        }) |sym| {
            const part_iat = pe.findImportIatVa(sym) orelse continue;
            var pos: usize = 0;
            while (findCallSite(text, part_iat, pos)) |call_pos| {
                pos = call_pos + 1;
                const win = text[call_pos -| 68..call_pos];
                if (try tryParseDungeonRoomsAtCall(allocator, pe, dll_bytes, win, expected_dat_rooms)) |rooms| {
                    const houses = try extractHouses(allocator, pe, text, dat_norm);
                    try attachHouseNpcs(allocator, pe, text, houses, encoding);
                    const ctors = try collectHouseCtorPositions(allocator, pe, text);
                    const max_outer = if (ctors.len > 0) ctors[0] else text.len;
                    const npcs = try extractNpcs(allocator, pe, text, create_pos, max_outer, encoding);
                    return .{
                        .dll_name = dll_name,
                        .kind = .dungeon,
                        .dat_path = dat_norm,
                        .rooms = rooms,
                        .houses = houses,
                        .npcs = npcs,
                        .inn_count = countSymbolCalls(pe, text, &hotel_symbols),
                        .inn_price = extractInnPrice(pe, text),
                        .shop_count = countSymbolCalls(pe, text, &shop_symbols),
                        .bgm_id = extractBgmId(pe, text),
                        .story_messages = try extractStoryMessages(allocator, pe, text, encoding),
                    };
                }
            }
        }
    }

    return error.UnsupportedAreaDllLayout;
}

pub const RenderedRoom = struct {
    width_px: u32,
    height_px: u32,
    title_utf8: []const u8,
    pixels: []Pixel,
    walkable: []u8,
};

fn blitTile16(
    dst: []Pixel,
    dst_w: usize,
    tileset: pc_szdd.BmpImage,
    tile_index: u16,
    dx: usize,
    dy: usize,
    color_key: ?[3]u8,
) void {
    const tiles_per_row: usize = tileset.width / 16;
    if (tiles_per_row == 0) return;
    const tx: usize = (@as(usize, tile_index) % tiles_per_row) * 16;
    const ty: usize = (@as(usize, tile_index) / tiles_per_row) * 16;
    if (tx + 16 > tileset.width or ty + 16 > tileset.height) return;
    for (0..16) |y| {
        const s_row = (ty + y) * tileset.width + tx;
        const d_row = (dy + y) * dst_w + dx;
        for (0..16) |x| {
            const px = tileset.pixels[s_row + x];
            if (color_key) |ck| {
                if (px[0] == ck[0] and px[1] == ck[1] and px[2] == ck[2]) continue;
            }
            dst[d_row + x] = px;
        }
    }
}

fn blitTile8(
    dst: []Pixel,
    dst_w: usize,
    dst_h: usize,
    sheet: pc_szdd.BmpImage,
    tile_index: usize,
    dx: usize,
    dy: usize,
    flip_x: bool,
    flip_y: bool,
    color_key: [3]u8,
) void {
    const tiles_per_row: usize = sheet.width / 8;
    if (tiles_per_row == 0) return;
    const tx: usize = (tile_index % tiles_per_row) * 8;
    const ty: usize = (tile_index / tiles_per_row) * 8;
    if (tx + 8 > sheet.width or ty + 8 > sheet.height) return;
    for (0..8) |y| {
        const py = dy + y;
        if (py >= dst_h) continue;
        const sy = if (flip_y) (7 - y) else y;
        const s_row = (ty + sy) * sheet.width + tx;
        const d_row = py * dst_w;
        for (0..8) |x| {
            const px_dst = dx + x;
            if (px_dst >= dst_w) continue;
            const sx = if (flip_x) (7 - x) else x;
            const px = sheet.pixels[s_row + sx];
            if (px[0] == color_key[0] and px[1] == color_key[1] and px[2] == color_key[2]) continue;
            dst[d_row + px_dst] = px;
        }
    }
}

fn drawObjectParts(
    dst: []Pixel,
    dst_w: usize,
    dst_h: usize,
    parts_sheet: pc_szdd.BmpImage,
    parts: []const pc_dat.ObjectPart,
    place_cell_x: usize,
    place_cell_y: usize,
    color_key: [3]u8,
) void {
    for (parts) |part| {
        const part_dx: usize = std.mem.readInt(u16, part.raw[0..2], .little);
        const part_dy: usize = std.mem.readInt(u16, part.raw[2..4], .little);
        const base_tile: usize = std.mem.readInt(u16, part.raw[4..6], .little);
        const span_w: usize = std.mem.readInt(u16, part.raw[6..8], .little);
        const span_h: usize = std.mem.readInt(u16, part.raw[8..10], .little);
        const flags: u16 = std.mem.readInt(u16, part.raw[10..12], .little);
        const flip_x = (flags & 1) != 0;
        const flip_y = (flags & 2) != 0;
        for (0..span_h) |ry| {
            const src_row_base = base_tile + ry * 16;
            const out_ry = if (flip_y) (span_h - 1 - ry) else ry;
            for (0..span_w) |rx| {
                const out_rx = if (flip_x) (span_w - 1 - rx) else rx;
                const dst_x = (place_cell_x + part_dx + out_rx) * 8;
                const dst_y = (place_cell_y + part_dy + out_ry) * 8;
                blitTile8(dst, dst_w, dst_h, parts_sheet, src_row_base + rx, dst_x, dst_y, flip_x, flip_y, color_key);
            }
        }
    }
}

/// Composite one PC room (`dat.rooms[room_index]`, or a `CHouse` room using its
/// parent area's `tileset`, `parts_sheet`, and `color_key`) into RGBA + walkable.
pub fn renderRoom(
    allocator: std.mem.Allocator,
    dll_bytes: []const u8,
    dat: pc_dat.DatFile,
    room_index: usize,
    layers: RoomTileLayers,
    tileset: pc_szdd.BmpImage,
    parts_sheet: ?pc_szdd.BmpImage,
    color_key: [3]u8,
    encoding: pc_text.Encoding,
) !RenderedRoom {
    if (room_index >= dat.rooms.len) return error.RoomIndexOutOfBounds;
    const pe = try Pe.parse(allocator, dll_bytes);
    const room = dat.rooms[room_index];
    const w_cells: usize = room.width;
    const h_cells: usize = room.height;
    const w_tiles: usize = w_cells / 2;
    const h_tiles: usize = h_cells / 2;
    const width_px: u32 = @intCast(w_cells * 8);
    const height_px: u32 = @intCast(h_cells * 8);

    const pixels = try allocator.alloc(Pixel, @as(usize, width_px) * height_px);
    errdefer allocator.free(pixels);
    @memset(pixels, .{ 0, 0, 0, 255 });

    // Optional distance layer first
    if (layers.dist_va != 0) {
        if (pe.vaToOff(layers.dist_va)) |do| {
            if (do + w_tiles * h_tiles * 2 <= dll_bytes.len) {
                for (0..h_tiles) |ty| for (0..w_tiles) |tx| {
                    const code = std.mem.readInt(u16, dll_bytes[do + (ty * w_tiles + tx) * 2 ..][0..2], .little);
                    blitTile16(pixels, width_px, tileset, code, tx * 16, ty * 16, null);
                };
            }
        }
    }

    // Layer 0 (base ground)
    const l0_off = pe.vaToOff(layers.layer0_va) orelse return error.InvalidLayer0Va;
    if (l0_off + w_tiles * h_tiles * 2 > dll_bytes.len) return error.TruncatedLayer0;
    for (0..h_tiles) |ty| for (0..w_tiles) |tx| {
        const code = std.mem.readInt(u16, dll_bytes[l0_off + (ty * w_tiles + tx) * 2 ..][0..2], .little);
        if (layers.dist_va != 0 and code == 0) continue;
        blitTile16(pixels, width_px, tileset, code, tx * 16, ty * 16, null);
    };

    // Layer 1 (overlay with color-key transparency; tile 0 is blank)
    if (layers.layer1_va != 0) {
        if (pe.vaToOff(layers.layer1_va)) |l1_off| {
            if (l1_off + w_tiles * h_tiles * 2 <= dll_bytes.len) {
                for (0..h_tiles) |ty| for (0..w_tiles) |tx| {
                    const code = std.mem.readInt(u16, dll_bytes[l1_off + (ty * w_tiles + tx) * 2 ..][0..2], .little);
                    if (code == 0) continue;
                    blitTile16(pixels, width_px, tileset, code, tx * 16, ty * 16, color_key);
                };
            }
        }
    }

    // Composite static objects and animated object frame 0 from `parts_cbm` (`CObj::SurfaceConstruct`
    // + `CObj::SetPosition` @ `0x1001136a`: top-left cell is `(pl.x, pl.y - (obj.height - 1))`,
    // depth-sorted by `sort_y_px = pl.y * 8 - obj.layer`).
    if (parts_sheet) |sheet| {
        const DrawItem = struct {
            sort_y_px: i32,
            top_x: usize,
            top_y: usize,
            parts: []const pc_dat.ObjectPart,
        };
        var items: std.ArrayList(DrawItem) = .empty;
        defer items.deinit(allocator);
        for (room.objects) |obj| {
            const dy_sub: usize = obj.height -| 1;
            for (obj.placements) |pl| {
                const top_y: usize = @as(usize, pl.y) -| dy_sub;
                try items.append(allocator, .{
                    .sort_y_px = @as(i32, pl.y) * 8 - @as(i32, obj.layer),
                    .top_x = pl.x,
                    .top_y = top_y,
                    .parts = obj.parts,
                });
            }
        }
        for (room.animations) |anim| {
            if (anim.frames.len == 0) continue;
            const dy_sub: usize = anim.frames[0].height -| 1;
            for (anim.placements) |pl| {
                const top_y: usize = @as(usize, pl.y) -| dy_sub;
                try items.append(allocator, .{
                    .sort_y_px = @as(i32, pl.y) * 8,
                    .top_x = pl.x,
                    .top_y = top_y,
                    .parts = anim.frames[0].parts,
                });
            }
        }
        std.mem.sort(DrawItem, items.items, {}, struct {
            fn lessThan(_: void, a: DrawItem, b: DrawItem) bool {
                return a.sort_y_px < b.sort_y_px;
            }
        }.lessThan);
        for (items.items) |it| {
            drawObjectParts(pixels, width_px, height_px, sheet, it.parts, it.top_x, it.top_y, color_key);
        }
    }

    // Convert `.DAT` 8px cell collision grid (`0x40` bit = blocked) into walkable '1'/'0' string,
    // merging static object footprints (`obj.collision` at `(pl.x, pl.y - (obj.height - 1))`).
    const walkable = try allocator.alloc(u8, w_cells * h_cells);
    for (room.grid, walkable) |cell, *dst| {
        dst.* = if ((cell & 0x40) == 0) '1' else '0';
    }
    for (room.objects) |obj| {
        const dy_sub: usize = obj.height -| 1;
        for (obj.placements) |pl| {
            const top_y: usize = @as(usize, pl.y) -| dy_sub;
            for (0..obj.height) |oy| {
                const gy = top_y + oy;
                if (gy >= h_cells) continue;
                for (0..obj.width) |ox| {
                    const gx = @as(usize, pl.x) + ox;
                    if (gx >= w_cells) continue;
                    if ((obj.collision[oy * obj.width + ox] & 0x40) != 0) {
                        walkable[gy * w_cells + gx] = '0';
                    }
                }
            }
        }
    }

    const title_utf8 = try pc_text.decodeToUtf8(allocator, dat.title_raw, encoding);
    return .{
        .width_px = width_px,
        .height_px = height_px,
        .title_utf8 = title_utf8,
        .pixels = pixels,
        .walkable = walkable,
    };
}

pub const WorldVerifyCounts = struct {
    dlls_matched: usize,
    villages: usize,
    dungeons: usize,
    rooms: usize,
    houses: usize,
    npcs: usize,
    house_npcs: usize,
    inns: usize,
    shops: usize,
    story_messages: usize,
};

pub fn isNonAreaDll(name: []const u8) bool {
    if (std.mem.indexOfScalar(u8, name, '/') != null) return true;
    if (!std.mem.endsWith(u8, name, ".DLL")) return true;
    if (std.mem.startsWith(u8, name, "FIELD_")) return true;
    for ([_][]const u8{
        "DATADLL.DLL", "GSDLL.DLL",  "GSWIN.DLL",    "ZDD.DLL",     "TKDXL100.DLL", "TKLIB21V.DLL",
        "MFC40D.DLL",  "MFC42D.DLL", "MSVCR40D.DLL", "MSVCRTD.DLL", "_ISREG32.DLL", "_SETUP.DLL",
        "CARD.DLL",    "COIN.DLL",   "DICE.DLL",     "DRAFLY.DLL",  "ENDING.DLL",   "IKKI.DLL",
        "STFROLL.DLL", "WAR.DLL",
    }) |skip| {
        if (std.mem.eql(u8, name, skip)) return true;
    }
    return false;
}

/// Verify area DLL extraction across every game area DLL on the PC ISO.
pub fn verifyAllAreas(io: std.Io, allocator: std.mem.Allocator, iso: *pc_iso.PcIso) !WorldVerifyCounts {
    const enc = pc_text.Encoding.fromRelease(iso.info.release);
    var out: WorldVerifyCounts = .{ .dlls_matched = 0, .villages = 0, .dungeons = 0, .rooms = 0, .houses = 0, .npcs = 0, .house_npcs = 0, .inns = 0, .shops = 0, .story_messages = 0 };
    for (iso.entries) |entry| {
        if (isNonAreaDll(entry.path)) continue;
        var arena = std.heap.ArenaAllocator.init(allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const dll_bytes = try iso.readEntry(io, a, entry);
        const binding = extractAreaBinding(a, entry.path, dll_bytes, null, enc) catch continue;
        out.dlls_matched += 1;
        switch (binding.kind) {
            .village => out.villages += 1,
            .dungeon => out.dungeons += 1,
        }
        out.rooms += binding.rooms.len;
        out.houses += binding.houses.len;
        out.npcs += binding.npcs.len;
        for (binding.houses) |h| out.house_npcs += h.npcs.len;
        out.inns += binding.inn_count;
        out.shops += binding.shop_count;
        out.story_messages += binding.story_messages.len;
    }
    return out;
}

test "normalizeDataPath converts Windows relative path to ISO uppercase path" {
    const allocator = std.testing.allocator;
    const p = try normalizeDataPath(allocator, "gregcast\\va1a.cbm");
    defer allocator.free(p);
    try std.testing.expectEqualStrings("DATA/GREGCAST/VA1A.CBM", p);
}

test "cleanDialoguePages splits form-feed pages and strips CR cleanly" {
    const allocator = std.testing.allocator;
    const pages = try cleanDialoguePages(allocator, "Hello\r\nWorld\x0cPage 2\n", .cp932);
    defer {
        for (pages) |p| allocator.free(p);
        allocator.free(pages);
    }
    try std.testing.expectEqual(@as(usize, 2), pages.len);
    try std.testing.expectEqualStrings("Hello\nWorld", pages[0]);
    try std.testing.expectEqualStrings("Page 2", pages[1]);
}
