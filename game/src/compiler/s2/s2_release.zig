//! Identify and verify a PlayStation Suikoden II disc image from `SYSTEM.CNF`
//! and its boot executable. Mirrors `ps1_release.zig` and
//! `saturn_release.zig`.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;

pub const Id = enum { north_america_1_0, europe_english, france, germany, spain, italy, japan_rev_1 };

pub const TextEncoding = enum { english, european, japanese };

pub const Profile = struct {
    id: Id,
    boot_path: []const u8,
    boot_load_addr: u32,
    boot_size: u64,
    boot_sha256: *const [64]u8,
    boot_body_sha256: *const [64]u8,
    loader_table_ram: u32,
    area_table_ram: u32,
    bgm_table_ram: u32,
    portrait_clut_table_ram: u32,
    boot_clut_ptrs_ram: u32,
    war_table_ram: u32,
    opening_str_path: []const u8,
    text_encoding: TextEncoding,
};

pub const north_america_1_0_profile: Profile = .{
    .id = .north_america_1_0,
    .boot_path = "SLUS_009.58",
    .boot_load_addr = 0x8006B000,
    .boot_size = 651264,
    .boot_sha256 = "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1",
    .boot_body_sha256 = "e3737e85901443458a4eb395899ee4ea209aa6713b2a2b88b28ea7159aca67e0",
    .loader_table_ram = 0x800EB7E0,
    .area_table_ram = 0x800EBA70,
    .bgm_table_ram = 0x800EBAAC,
    .portrait_clut_table_ram = 0x800EC298,
    .boot_clut_ptrs_ram = 0x801A4D80,
    .war_table_ram = 0x800EC76C,
    .opening_str_path = "CDROM/300_MOVI/OP_US.STR",
    .text_encoding = .english,
};

const profiles = [_]Profile{
    north_america_1_0_profile,
    .{
        .id = .europe_english,
        .boot_path = "SLES_024.42",
        .boot_load_addr = 0x8006B000,
        .boot_size = 653312,
        .boot_sha256 = "b7628dac67c5d64ec8a4aea5cbb4fe655c7974db9cae3f5a483226f08096b874",
        .boot_body_sha256 = "5cc95940f4e7e99ec91f44a4ff3f7113df4435bce4a48df8750d83f4688f0840",
        .loader_table_ram = 0x800EB8C4,
        .area_table_ram = 0x800EBB54,
        .bgm_table_ram = 0x800EBB90,
        .portrait_clut_table_ram = 0x800EC37C,
        .boot_clut_ptrs_ram = 0x801A4D80,
        .war_table_ram = 0x800EC850,
        .opening_str_path = "CDROM/300_MOVI/OP_US.STR",
        .text_encoding = .english,
    },
    .{
        .id = .france,
        .boot_path = "SLES_024.43",
        .boot_load_addr = 0x8006B000,
        .boot_size = 653312,
        .boot_sha256 = "125b0d15d872182dc142cfac158ef4020b69eeacef92526c1b4b3b93af6f37a4",
        .boot_body_sha256 = "ef927db0792e0eb8bc2ff0ebb540ded182ff4224f10320bf7bfb599b3f3a62d9",
        .loader_table_ram = 0x800EBC18,
        .area_table_ram = 0x800EBEB8,
        .bgm_table_ram = 0x800EBEF4,
        .portrait_clut_table_ram = 0x800EC6F4,
        .boot_clut_ptrs_ram = 0x801A4F48,
        .war_table_ram = 0x800ECBDC,
        .opening_str_path = "CDROM/300_MOVI/OP_US.STR",
        .text_encoding = .european,
    },
    .{
        .id = .germany,
        .boot_path = "SLES_024.44",
        .boot_load_addr = 0x8006B000,
        .boot_size = 653312,
        .boot_sha256 = "5645d2ea123ddb015c4dcb491657671ec52fe0cfc2bb2bba1c1498e4400dab52",
        .boot_body_sha256 = "14db84db3cb4002bb470cba4fe1cdc18d2f6414123f7dc2f2f05992404e8d346",
        .loader_table_ram = 0x800EBC00,
        .area_table_ram = 0x800EBEA0,
        .bgm_table_ram = 0x800EBEDC,
        .portrait_clut_table_ram = 0x800EC708,
        .boot_clut_ptrs_ram = 0x801A4F3C,
        .war_table_ram = 0x800ECBF0,
        .opening_str_path = "CDROM/300_MOVI/OP_US.STR",
        .text_encoding = .european,
    },
    .{
        .id = .spain,
        .boot_path = "SLES_024.45",
        .boot_load_addr = 0x8006B000,
        .boot_size = 653312,
        .boot_sha256 = "7185fea38d2871c982cbde7e92c2a062d0f0b22982053cd34ceb2a017e99a96d",
        .boot_body_sha256 = "9b3d0e8c77ea40e1436f2fa97a965ceb5c453d4eb8e5314bf8c00a938fbdf2f8",
        .loader_table_ram = 0x800EBC20,
        .area_table_ram = 0x800EBEB0,
        .bgm_table_ram = 0x800EBEEC,
        .portrait_clut_table_ram = 0x800EC6F8,
        .boot_clut_ptrs_ram = 0x801A4F34,
        .war_table_ram = 0x800ECBE0,
        .opening_str_path = "CDROM/300_MOVI/OP_US.STR",
        .text_encoding = .european,
    },
    .{
        .id = .italy,
        .boot_path = "SLES_024.46",
        .boot_load_addr = 0x8006B000,
        .boot_size = 653312,
        .boot_sha256 = "feeb4e5febc08a02e95671a191b5d66c4436834dcdd008e9e390f929a7a48132",
        .boot_body_sha256 = "bde05c63a85276342c1cb259b32017d323d21f7f23c8c996dcb829dc5cb21df2",
        .loader_table_ram = 0x800EBC20,
        .area_table_ram = 0x800EBEB0,
        .bgm_table_ram = 0x800EBEEC,
        .portrait_clut_table_ram = 0x800EC700,
        .boot_clut_ptrs_ram = 0x801A4F24,
        .war_table_ram = 0x800ECBE8,
        .opening_str_path = "CDROM/300_MOVI/OP_US.STR",
        .text_encoding = .european,
    },
    .{
        .id = .japan_rev_1,
        .boot_path = "SLPM_861.68",
        .boot_load_addr = 0x8006B000,
        .boot_size = 653312,
        .boot_sha256 = "dee37e64f3b7ecf98cc5400dcb97d8981bf59b71d8ff0c2c984e704d2bd4f87b",
        .boot_body_sha256 = "64ca578263c910d9de87aeea59b08700f98f50b882f256433bc013da358cd881",
        .loader_table_ram = 0x800EBD1C,
        .area_table_ram = 0x800EBFAC,
        .bgm_table_ram = 0x800EBFE8,
        .portrait_clut_table_ram = 0x800EC6F0,
        .boot_clut_ptrs_ram = 0x801A330C,
        .war_table_ram = 0x800ECBA8,
        .opening_str_path = "CDROM/300_MOVI/OP0731.STR",
        .text_encoding = .japanese,
    },
};

pub const Identified = struct {
    id: Id,
    profile: *const Profile,
    boot_path: []const u8,
    boot_lba: u64,
    boot_size: u64,
    boot_sha256: [64]u8,
    file_count: usize,
    patched: bool = false,

    pub fn hasExtractionLayout(self: Identified) bool {
        _ = self;
        return true;
    }
};

pub fn identify(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
) !Identified {
    const release = try inspect(io, allocator, image, entries);
    if (!release.hasExtractionLayout()) return error.UnqualifiedSuikoden2Layout;
    return release;
}

pub fn inspect(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
) !Identified {
    const cnf_entry = try catalog.findEntry(entries, "SYSTEM.CNF");
    if (cnf_entry.size > disc.logical_payload_bytes) return error.InvalidSystemCnf;
    const cnf_bytes = try image.extract(io, allocator, cnf_entry.lba, cnf_entry.size);
    defer allocator.free(cnf_bytes);

    const boot_rel = try bootPath(cnf_bytes);
    const boot_entry = try catalog.findEntry(entries, boot_rel);
    const boot_digest = try fileDigest(io, allocator, image, boot_entry);
    var is_patched = false;
    const prof = matchProfile(boot_rel, boot_entry.size, boot_digest) catch |err| blk: {
        // Support bugfix-patched / fan-translated PS1 S2 discs (e.g. Pyriel bugfix, JP Rev 0, translations)
        // when the boot ID matches a known regional profile AND the disc carries `CDROM/010_ARA/VA01.BIN`.
        if (err == error.UnknownSuikoden2Release and (catalog.findEntry(entries, "CDROM/010_ARA/VA01.BIN") catch null) != null) {
            if (matchPatchedProfile(boot_rel, boot_entry.size)) |patched_prof| {
                is_patched = true;
                break :blk patched_prof;
            }
        }
        return err;
    };

    var file_count: usize = 0;
    for (entries) |entry| {
        if (!entry.dir) file_count += 1;
    }

    return .{
        .id = prof.id,
        .profile = prof,
        .boot_path = prof.boot_path,
        .boot_lba = boot_entry.lba,
        .boot_size = boot_entry.size,
        .boot_sha256 = boot_digest,
        .file_count = file_count,
        .patched = is_patched,
    };
}

pub fn bootPath(config: []const u8) ![]const u8 {
    const prefix = "cdrom:\\";
    var found: ?[]const u8 = null;
    var lines = std.mem.tokenizeAny(u8, config, "\r\n");
    while (lines.next()) |line| {
        const equals = std.mem.indexOfScalar(u8, line, '=') orelse continue;
        if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, line[0..equals], " \t"), "BOOT")) continue;
        const value = std.mem.trim(u8, line[equals + 1 ..], " \t");
        if (found != null or !std.ascii.startsWithIgnoreCase(value, prefix)) return error.InvalidSystemCnf;
        const target = value[prefix.len..];
        const name = std.mem.cutSuffix(u8, target, ";1") orelse target;
        if (name.len == 0 or std.mem.indexOfAny(u8, name, ";/\\\x00") != null) return error.InvalidSystemCnf;
        found = name;
    }
    return found orelse error.InvalidSystemCnf;
}

fn fileDigest(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entry: catalog.CatalogEntry) ![64]u8 {
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    var offset: u64 = 0;
    while (offset < entry.size) {
        const n = @min(entry.size - offset, 64 * disc.logical_payload_bytes);
        const bytes = try image.extract(io, allocator, entry.lba + offset / disc.logical_payload_bytes, n);
        defer allocator.free(bytes);
        hash.update(bytes);
        offset += n;
    }
    return std.fmt.bytesToHex(hash.finalResult(), .lower);
}

fn matchProfile(path: []const u8, size: u64, digest: [64]u8) !*const Profile {
    for (&profiles) |*profile| {
        if (std.mem.eql(u8, path, profile.boot_path) and
            size == profile.boot_size and
            std.mem.eql(u8, &digest, profile.boot_sha256)) return profile;
    }
    return error.UnknownSuikoden2Release;
}

pub fn matchPatchedProfile(path: []const u8, size: u64) ?*const Profile {
    if (size < 512 * 1024 or size > 2 * 1024 * 1024) return null;
    for (&profiles) |*profile| {
        if (std.ascii.eqlIgnoreCase(path, profile.boot_path)) return profile;
    }
    return null;
}

test "bootPath parses SLUS_009.58 SYSTEM.CNF and rejects malformed lines" {
    const cnf = "BOOT = cdrom:\\SLUS_009.58;1\r\nTCB = 4\r\nEVENT = 10\r\nSTACK = 801fff00\r\n";
    try std.testing.expectEqualStrings("SLUS_009.58", try bootPath(cnf));
    try std.testing.expectError(error.InvalidSystemCnf, bootPath("TCB = 4\r\n"));
    try std.testing.expectError(error.InvalidSystemCnf, bootPath("BOOT = cdrom:\\SLUS_009.58;1\nBOOT = cdrom:\\SLUS_009.58;1\n"));
}

test "matchProfile accepts pinned NA v1.0 digest and rejects mismatches" {
    const prof = try matchProfile(
        north_america_1_0_profile.boot_path,
        north_america_1_0_profile.boot_size,
        north_america_1_0_profile.boot_sha256.*,
    );
    try std.testing.expectEqual(Id.north_america_1_0, prof.id);

    var bad_digest = north_america_1_0_profile.boot_sha256.*;
    bad_digest[0] = if (bad_digest[0] == '0') '1' else '0';
    try std.testing.expectError(
        error.UnknownSuikoden2Release,
        matchProfile("SLUS_009.58", north_america_1_0_profile.boot_size, bad_digest),
    );
    const patched = matchPatchedProfile("SLUS_009.58", north_america_1_0_profile.boot_size) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(Id.north_america_1_0, patched.id);
    try std.testing.expect(matchPatchedProfile("SLUS_999.99", north_america_1_0_profile.boot_size) == null);
    try std.testing.expect(matchPatchedProfile("SLUS_009.58", 128) == null);
}

test "regional releases require their own boot size, serial and digest" {
    for (&profiles) |*p| {
        try std.testing.expectEqual(p.id, (try matchProfile(p.boot_path, p.boot_size, p.boot_sha256.*)).id);
        try std.testing.expect(p.loader_table_ram >= p.boot_load_addr);
        try std.testing.expect(p.area_table_ram >= p.boot_load_addr);
        try std.testing.expect(p.bgm_table_ram >= p.boot_load_addr);
        try std.testing.expect(p.portrait_clut_table_ram >= p.boot_load_addr);
        try std.testing.expect(p.boot_clut_ptrs_ram >= 0x8015DC50);
        try std.testing.expect(p.opening_str_path.len > 0);
        const ident = Identified{
            .id = p.id,
            .profile = p,
            .boot_path = p.boot_path,
            .boot_lba = 0,
            .boot_size = p.boot_size,
            .boot_sha256 = p.boot_sha256.*,
            .file_count = 1,
        };
        try std.testing.expect(ident.hasExtractionLayout());
        try std.testing.expectError(error.UnknownSuikoden2Release, matchProfile(p.boot_path, p.boot_size + 1, p.boot_sha256.*));
        try std.testing.expectError(error.UnknownSuikoden2Release, matchProfile("UNKNOWN", p.boot_size, p.boot_sha256.*));
    }
}
