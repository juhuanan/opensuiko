//! Standalone Sega Saturn Battle Unites (`FUKU.PCK @ 0x0606E874`) and
//! Encounter/Monster Bank Inventory (`MF_FLD`, `MF_VIL`, `MF_BOS`, `MF_TOG`,
//! including Saturn-exclusive Coliseum/Arena `MF_TOG.BIN`).
//!
//! Hardware-proven Unite table in decompressed `FUKU.PCK` (`0x0606E000` base):
//!   - `0x0606E874`: 35 u32 BE pointers (32 non-null Unite Attack records, 44 B each):
//!       [0..32)  Japanese Unite name (Saturn u16 BE compact glyph tokens)
//!       [32..34) target_flags (u16 BE)
//!       [34]     participant_count (2..5)
//!       [35]     unite_id (u8)
//!       [36..41) participant `04_PLAY` character IDs
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const lzss = @import("compiler_shared").lzss;
const saturn_gameplay = @import("saturn_gameplay.zig");
const saturn_release = @import("saturn_release.zig");
const saturn_vfs = @import("saturn_vfs.zig");
const zon = @import("compiler_shared").zon_fmt;

pub const fuku_base: u32 = 0x0606E000;
pub const unite_ptr_table_va: u32 = 0x0606E874;
pub const unite_ptr_count: usize = 35;
pub const mf_load_base: u32 = 0x060BD000;

pub const SaturnUnite = struct {
    slot: u8,
    unite_id: u8,
    name_jp: []const u8,
    target_flags: u16,
    participant_count: u8,
    participants: []const u16,
};

pub const EncounterBankRow = struct {
    container: []const u8,
    vfs_id: u16,
    bank_index: u16,
    byte_size: u32,
    sha256: []const u8,
    formation_table_va: u32,
    actor_table_va: u32,
    init_code_va: u32,
};

pub const BattleDataSummary = struct {
    unites: usize,
    encounter_banks: usize,
    coliseum_banks: usize,
};

pub fn exportAll(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs: []const saturn_vfs.Entry,
    release_name: []const u8,
    boot_sha256: *const [64]u8,
    out_dir: std.Io.Dir,
) !BattleDataSummary {
    // 1. Decompress FUKU.PCK and extract all 32 Unite Attacks (`unites.zon`).
    const fuku_comp = try saturn_release.readFile(io, allocator, image, iso_entries, "FUKU.PCK");
    defer allocator.free(fuku_comp);
    const fuku_dec = try lzss.decodeContainer(allocator, fuku_comp, 0);
    defer allocator.free(fuku_dec.output);
    const fuku = fuku_dec.output;

    const ptr_off: usize = @intCast(unite_ptr_table_va - fuku_base);
    if (ptr_off + unite_ptr_count * 4 > fuku.len) return error.FukuBinaryTooShort;

    var unites: std.ArrayList(SaturnUnite) = .empty;
    for (0..unite_ptr_count) |i| {
        const va = std.mem.readInt(u32, fuku[ptr_off + i * 4 ..][0..4], .big);
        if (va == 0 or va < fuku_base) continue;
        const roff: usize = @intCast(va - fuku_base);
        if (roff + 44 > fuku.len) continue;
        const rec = fuku[roff..][0..44];
        const pcount: usize = @min(rec[34], 5);
        const parts = try allocator.alloc(u16, pcount);
        for (rec[36..][0..pcount], parts) |b, *dst| dst.* = b;
        try unites.append(allocator, .{
            .slot = @intCast(i),
            .unite_id = rec[35],
            .name_jp = try saturn_gameplay.decodeSaturnWideName(allocator, rec[0..32]),
            .target_flags = std.mem.readInt(u16, rec[32..34], .big),
            .participant_count = rec[34],
            .participants = parts,
        });
    }

    const unites_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-unites/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .source_file = "FUKU.PCK",
        .unites = unites.items,
    });
    defer allocator.free(unites_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "unites.zon", .data = unites_bytes });

    // 2. Catalog all 54 Saturn encounter banks (`MF_FLD`, `MF_VIL`, `MF_BOS`, `MF_TOG`).
    const mf_containers = [4][]const u8{ "MF_FLD.BIN", "MF_VIL.BIN", "MF_BOS.BIN", "MF_TOG.BIN" };
    var banks: std.ArrayList(EncounterBankRow) = .empty;
    var coliseum_count: usize = 0;

    for (mf_containers) |cname| {
        const slice = saturn_vfs.sliceForContainer(vfs, cname);
        for (slice, 0..) |entry, bi| {
            const raw = try saturn_vfs.extractEntry(io, allocator, image, iso_entries, entry);
            defer allocator.free(raw);
            if (raw.len < 12) return error.EncounterBankTooShort;
            const sha = try allocator.dupe(u8, &catalog.sha256Hex(raw));
            try banks.append(allocator, .{
                .container = cname,
                .vfs_id = entry.id,
                .bank_index = @intCast(bi),
                .byte_size = entry.byte_size,
                .sha256 = sha,
                .formation_table_va = std.mem.readInt(u32, raw[0..4], .big),
                .actor_table_va = std.mem.readInt(u32, raw[4..8], .big),
                .init_code_va = std.mem.readInt(u32, raw[8..12], .big),
            });
            if (std.mem.eql(u8, cname, "MF_TOG.BIN")) coliseum_count += 1;
        }
    }

    const enc_bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-saturn-encounters/1",
        .release = release_name,
        .boot_sha256 = boot_sha256,
        .total_banks = banks.items.len,
        .coliseum_banks = coliseum_count,
        .banks = banks.items,
    });
    defer allocator.free(enc_bytes);
    try out_dir.writeFile(io, .{ .sub_path = "encounters.zon", .data = enc_bytes });

    return .{
        .unites = unites.items.len,
        .encounter_banks = banks.items.len,
        .coliseum_banks = coliseum_count,
    };
}

test "unite table constants match FUKU.PCK layout" {
    try std.testing.expectEqual(@as(u32, 0x0606E874), unite_ptr_table_va);
    try std.testing.expectEqual(@as(usize, 35), unite_ptr_count);
}
