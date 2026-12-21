//! Metrowerks CodeWarrior `MWo3` overlay parser, `BOOT.BIN` ELF32 header
//! inspector, `g1_main.bin` UTF-16LE label table extractor, and `g1mem_*.bin`
//! Event Viewer `0x1C00` game-state snapshot decoder for PSP
//! *Genso Suikoden I & II* (`ULJM-05086`).
//!
//! Verified statically against `ULJM-05086` v2.00:
//! - Every PSP dynamic overlay in `PSP_GAME/USRDIR/*.bin` (`g1_data.bin`,
//!   `g1_src.bin`, `g1_src_sub.bin`, `honprg.bin`, `shop.bin`, `war.bin`,
//!   `ikki.bin`, `unite.bin`, etc.) uses the 64-byte CodeWarrior `MWo3` header:
//!     `+0x00`: magic `"MWo3"`
//!     `+0x04`: overlay_id (`u32`)
//!     `+0x08`: load_va (`u32`, PSP MIPS RAM virtual address)
//!     `+0x0C`: img_size (`u32`, `.text`/`.rodata`/`.data` bytes starting at `+0x40`)
//!     `+0x10`: reloc_size (`u32`, relocation stream immediately after image)
//!     `+0x14`: bss_size (`u32`)
//!     `+0x18`: end_va (`u32`)
//!     `+0x20..0x3F`: NUL-terminated ASCII overlay filename
//!   Invariant: `0x40 + img_size + reloc_size == file.len`.
//! - `g1mem_000.bin`..`g1mem_003.bin` in `gsd1.bin` are exact `0x1C00`-byte
//!   (7,168 B) Suikoden I `GAME_STATE` snapshots used by the PSP Event Viewer.
const std = @import("std");
const psp_iso = @import("psp_iso.zig");
const psp_text = @import("psp_text.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const mwo3_magic = "MWo3";
pub const mwo3_header_bytes: usize = 0x40;
pub const g1mem_state_bytes: usize = 0x1C00;

pub const Mwo3Header = struct {
    overlay_id: u32,
    load_va: u32,
    img_size: u32,
    reloc_size: u32,
    bss_size: u32,
    end_va: u32,
    name: [32]u8,
    name_len: usize,

    pub fn nameSlice(self: *const Mwo3Header) []const u8 {
        return self.name[0..self.name_len];
    }

    pub fn imageSlice(self: Mwo3Header, raw: []const u8) ![]const u8 {
        const end = try std.math.add(usize, mwo3_header_bytes, self.img_size);
        if (end > raw.len) return error.Mwo3ImageOutOfBounds;
        return raw[mwo3_header_bytes..end];
    }
};

pub const Elf32Summary = struct {
    entry_va: u32,
    phoff: u32,
    phnum: u16,
    shoff: u32,
    shnum: u16,
    load_vaddr: u32,
    load_filesz: u32,
    load_memsz: u32,
};

pub const EventViewerSnapshot = struct {
    index: u8,
    member: []const u8,
    area_id: u16,
    room_id: u16,
    tile_x: u16,
    tile_y: u16,
    party_ids: [6]u8,
    potch: u32,
    raw_bytes: u32,
    sha256: [64]u8,
};

pub const OverlayReport = struct {
    path: []const u8,
    name: []const u8,
    overlay_id: u32,
    load_va: u32,
    img_size: u32,
    reloc_size: u32,
    bss_size: u32,
    sha256: [64]u8,
};

pub const s1_overlay_paths = [_][]const u8{
    "PSP_GAME/USRDIR/g1_data.bin",
    "PSP_GAME/USRDIR/g1_src.bin",
    "PSP_GAME/USRDIR/g1_src_sub.bin",
    "PSP_GAME/USRDIR/honprg.bin",
    "PSP_GAME/USRDIR/shop.bin",
    "PSP_GAME/USRDIR/war.bin",
    "PSP_GAME/USRDIR/ikki.bin",
    "PSP_GAME/USRDIR/unite.bin",
};

pub fn parseMwo3(raw: []const u8) !Mwo3Header {
    if (raw.len < mwo3_header_bytes or !std.mem.eql(u8, raw[0..4], mwo3_magic)) {
        return error.InvalidMwo3Magic;
    }
    const overlay_id = std.mem.readInt(u32, raw[4..8], .little);
    const load_va = std.mem.readInt(u32, raw[8..12], .little);
    const img_size = std.mem.readInt(u32, raw[12..16], .little);
    const reloc_size = std.mem.readInt(u32, raw[16..20], .little);
    const bss_size = std.mem.readInt(u32, raw[20..24], .little);
    const end_va = std.mem.readInt(u32, raw[24..28], .little);
    if (@as(u64, mwo3_header_bytes) + img_size + reloc_size != raw.len) {
        return error.InvalidMwo3Size;
    }
    var name: [32]u8 = @splat(0);
    @memcpy(&name, raw[0x20..0x40]);
    const name_len = std.mem.indexOfScalar(u8, &name, 0) orelse name.len;
    return .{
        .overlay_id = overlay_id,
        .load_va = load_va,
        .img_size = img_size,
        .reloc_size = reloc_size,
        .bss_size = bss_size,
        .end_va = end_va,
        .name = name,
        .name_len = name_len,
    };
}

pub fn parseBootElf(boot: []const u8) !Elf32Summary {
    if (boot.len < 52 or !std.mem.eql(u8, boot[0..4], "\x7FELF")) return error.InvalidElfMagic;
    if (boot[4] != 1 or boot[5] != 1) return error.UnsupportedElfClass;
    const machine = std.mem.readInt(u16, boot[18..20], .little);
    if (machine != 8) return error.UnexpectedElfMachine; // MIPS
    const entry_va = std.mem.readInt(u32, boot[24..28], .little);
    const phoff = std.mem.readInt(u32, boot[28..32], .little);
    const shoff = std.mem.readInt(u32, boot[32..36], .little);
    const phentsize = std.mem.readInt(u16, boot[42..44], .little);
    const phnum = std.mem.readInt(u16, boot[44..46], .little);
    const shnum = std.mem.readInt(u16, boot[48..50], .little);

    var load_vaddr: u32 = 0;
    var load_filesz: u32 = 0;
    var load_memsz: u32 = 0;
    for (0..phnum) |i| {
        const off = @as(usize, phoff) + i * @as(usize, phentsize);
        if (off + 32 > boot.len) break;
        const p_type = std.mem.readInt(u32, boot[off..][0..4], .little);
        if (p_type == 1) { // PT_LOAD
            load_vaddr = std.mem.readInt(u32, boot[off + 8 ..][0..4], .little);
            load_filesz = std.mem.readInt(u32, boot[off + 16 ..][0..4], .little);
            load_memsz = std.mem.readInt(u32, boot[off + 20 ..][0..4], .little);
            break;
        }
    }
    return .{
        .entry_va = entry_va,
        .phoff = phoff,
        .phnum = phnum,
        .shoff = shoff,
        .shnum = shnum,
        .load_vaddr = load_vaddr,
        .load_filesz = load_filesz,
        .load_memsz = load_memsz,
    };
}

pub fn parseEventViewerSnapshot(index: u8, member: []const u8, body: []const u8) !EventViewerSnapshot {
    if (body.len != g1mem_state_bytes) return error.InvalidSnapshotSize;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(body, &digest, .{});
    var party: [6]u8 = undefined;
    @memcpy(&party, body[14..20]);
    return .{
        .index = index,
        .member = member,
        .area_id = std.mem.readInt(u16, body[0..2], .little),
        .room_id = std.mem.readInt(u16, body[2..4], .little),
        .tile_x = std.mem.readInt(u16, body[4..6], .little),
        .tile_y = std.mem.readInt(u16, body[6..8], .little),
        .party_ids = party,
        .potch = std.mem.readInt(u32, body[28..32], .little),
        .raw_bytes = @intCast(body.len),
        .sha256 = std.fmt.bytesToHex(digest, .lower),
    };
}

pub const TablesSummary = struct {
    overlays_verified: usize,
    boot_phnum: u16,
    main_text_lines: usize,
    event_snapshots: usize,
    character_names: usize,
    item_names: usize,
    rune_names: usize,
    vb6_inn_price: u16,
};

fn inspectVb6InnPrice(vb6_sec1: []const u8) u16 {
    if (vb6_sec1.len < 24) return 0;
    const args_off = std.mem.readInt(u32, vb6_sec1[16..20], .little);
    if (args_off == 0 or args_off + 20 > vb6_sec1.len) return 0;
    const ctx_off = std.mem.readInt(u32, vb6_sec1[args_off + 16 ..][0..4], .little);
    if (ctx_off == 0 or ctx_off + 4 > vb6_sec1.len) return 0;
    const rate_off = std.mem.readInt(u32, vb6_sec1[ctx_off..][0..4], .little);
    if (rate_off == 0 or rate_off + 2 > vb6_sec1.len) return 0;
    return @as(u16, vb6_sec1[rate_off]) * @as(u16, vb6_sec1[rate_off + 1]);
}

pub fn exportTablesAndSnapshots(
    io: std.Io,
    allocator: std.mem.Allocator,
    iso: *psp_iso.PspIso,
    out_dir: []const u8,
) !TablesSummary {
    const cwd = std.Io.Dir.cwd();
    const tables_dir = try std.fmt.allocPrint(allocator, "{s}/tables", .{out_dir});
    defer allocator.free(tables_dir);
    try cwd.createDirPath(io, tables_dir);
    const snap_dir = try std.fmt.allocPrint(allocator, "{s}/gallery/event_snapshots", .{out_dir});
    defer allocator.free(snap_dir);
    try cwd.createDirPath(io, snap_dir);

    // 1. Parse BOOT.BIN ELF32 metadata.
    const boot_raw = try iso.readFile(io, allocator, "PSP_GAME/SYSDIR/BOOT.BIN");
    defer allocator.free(boot_raw);
    const boot_elf = try parseBootElf(boot_raw);

    // 2. Parse and verify all Suikoden I MWo3 overlays.
    var overlays: std.ArrayList(OverlayReport) = .empty;
    defer {
        for (overlays.items) |o| allocator.free(o.name);
        overlays.deinit(allocator);
    }
    for (s1_overlay_paths) |opath| {
        const raw = try iso.readFile(io, allocator, opath);
        defer allocator.free(raw);
        const hdr = try parseMwo3(raw);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
        try overlays.append(allocator, .{
            .path = opath,
            .name = try allocator.dupe(u8, hdr.nameSlice()),
            .overlay_id = hdr.overlay_id,
            .load_va = hdr.load_va,
            .img_size = hdr.img_size,
            .reloc_size = hdr.reloc_size,
            .bss_size = hdr.bss_size,
            .sha256 = std.fmt.bytesToHex(digest, .lower),
        });
    }

    // 3. Parse g1_main.bin UTF-16LE label table & g1mem_000..003 Event Viewer snapshots.
    var gsd1 = try iso.openGsd(io, allocator, "PSP_GAME/USRDIR/bin/gsd1.bin");
    defer gsd1.deinit();

    const gm_raw = try gsd1.extractNamed(io, allocator, &iso.image, "g1_main.bin");
    defer allocator.free(gm_raw);
    const gm_hdr = try psp_iso.parseBinHeader(gm_raw);
    const gm_utf8 = try psp_text.decodeUtf16LeToUtf8(allocator, try gm_hdr.text.slice(gm_raw));
    defer allocator.free(gm_utf8);

    var lines: std.ArrayList([]const u8) = .empty;
    defer lines.deinit(allocator);
    var it = std.mem.splitScalar(u8, gm_utf8, '\n');
    while (it.next()) |line| {
        try lines.append(allocator, line);
    }

    var snapshots: std.ArrayList(EventViewerSnapshot) = .empty;
    defer {
        for (snapshots.items) |s| allocator.free(s.member);
        snapshots.deinit(allocator);
    }
    for (0..4) |idx| {
        const member = try std.fmt.allocPrint(allocator, "g1mem_{d:0>3}.bin", .{idx});
        const raw = try gsd1.extractNamed(io, allocator, &iso.image, member);
        defer allocator.free(raw);
        const hdr = try psp_iso.parseBinHeader(raw);
        const body = try hdr.sec1.slice(raw);
        const snap = try parseEventViewerSnapshot(@intCast(idx), member, body);

        const out_snap = try std.fmt.allocPrint(allocator, "{s}/g1mem_{d:0>3}.state", .{ snap_dir, idx });
        defer allocator.free(out_snap);
        try cwd.writeFile(io, .{ .sub_path = out_snap, .data = body });
        try snapshots.append(allocator, snap);
    }

    const vb6_raw = try gsd1.extractNamed(io, allocator, &iso.image, "vb6.bin");
    defer allocator.free(vb6_raw);
    const vb6_hdr = try psp_iso.parseBinHeader(vb6_raw);
    const vb6_inn_price = inspectVb6InnPrice(try vb6_hdr.sec1.slice(vb6_raw));

    const char_end = @min(lines.items.len, 108);
    const char_names = lines.items[0..char_end];
    const item_start = @min(lines.items.len, 1569);
    const item_end = @min(lines.items.len, item_start + 179);
    const item_names = lines.items[item_start..item_end];
    const rune_start = @min(lines.items.len, 2517);
    const rune_end = @min(lines.items.len, rune_start + 48);
    const rune_names = lines.items[rune_start..rune_end];

    const catalog_path = try std.fmt.allocPrint(allocator, "{s}/s1_catalog.zon", .{tables_dir});
    defer allocator.free(catalog_path);
    const catalog_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-s1-catalog/1",
        .vb6_inn_price_per_member = vb6_inn_price,
        .characters = char_names,
        .items = item_names,
        .runes = rune_names,
    });
    defer allocator.free(catalog_bytes);
    try cwd.writeFile(io, .{ .sub_path = catalog_path, .data = catalog_bytes });

    const report_path = try std.fmt.allocPrint(allocator, "{s}/mwo3_manifest.zon", .{tables_dir});
    defer allocator.free(report_path);
    const report_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-psp-tables/1",
        .boot_elf = boot_elf,
        .overlays = overlays.items,
        .main_text_line_count = lines.items.len,
        .vb6_inn_price_per_member = vb6_inn_price,
        .event_viewer_snapshots = snapshots.items,
    });
    defer allocator.free(report_bytes);
    try cwd.writeFile(io, .{ .sub_path = report_path, .data = report_bytes });

    return .{
        .overlays_verified = overlays.items.len,
        .boot_phnum = boot_elf.phnum,
        .main_text_lines = lines.items.len,
        .event_snapshots = snapshots.items.len,
        .character_names = char_names.len,
        .item_names = item_names.len,
        .rune_names = rune_names.len,
        .vb6_inn_price = vb6_inn_price,
    };
}

test "parseMwo3 validates exact CodeWarrior overlay layout" {
    var buf: [0x90]u8 = @splat(0);
    buf[0..4].* = "MWo3".*;
    std.mem.writeInt(u32, buf[4..8], 0x28, .little);
    std.mem.writeInt(u32, buf[8..12], 0x09DE9780, .little);
    std.mem.writeInt(u32, buf[12..16], 0x40, .little);
    std.mem.writeInt(u32, buf[16..20], 0x10, .little);
    std.mem.writeInt(u32, buf[20..24], 0x100, .little);
    buf[0x20..0x2B].* = "g1_data.bin".*;

    const hdr = try parseMwo3(&buf);
    try std.testing.expectEqual(@as(u32, 0x28), hdr.overlay_id);
    try std.testing.expectEqual(@as(u32, 0x09DE9780), hdr.load_va);
    try std.testing.expectEqualStrings("g1_data.bin", hdr.nameSlice());
    try std.testing.expectEqual(@as(usize, 0x40), (try hdr.imageSlice(&buf)).len);
}

test "parseEventViewerSnapshot reads 0x1C00 GAME_STATE header fields" {
    var state: [g1mem_state_bytes]u8 = @splat(0);
    std.mem.writeInt(u16, state[0..2], 2, .little);
    std.mem.writeInt(u16, state[2..4], 4, .little);
    std.mem.writeInt(u16, state[4..6], 23, .little);
    std.mem.writeInt(u16, state[6..8], 12, .little);
    state[14..20].* = .{ 0, 1, 2, 3, 4, 0xFF };
    std.mem.writeInt(u32, state[28..32], 1500, .little);

    const snap = try parseEventViewerSnapshot(0, "g1mem_000.bin", &state);
    try std.testing.expectEqual(@as(u16, 2), snap.area_id);
    try std.testing.expectEqual(@as(u16, 4), snap.room_id);
    try std.testing.expectEqual(@as(u32, 1500), snap.potch);
    try std.testing.expectEqual(@as(u8, 0), snap.party_ids[0]);
    try std.testing.expectEqual(@as(u8, 0xFF), snap.party_ids[5]);
}
