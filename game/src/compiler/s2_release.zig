//! Identify and verify a PlayStation Suikoden II disc image from `SYSTEM.CNF`
//! and its boot executable (`SLUS_009.58`). Mirrors `ps1_release.zig` and
//! `saturn_release.zig`.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");

pub const Id = enum { north_america_1_0 };

pub const Profile = struct {
    id: Id,
    boot_path: []const u8,
    boot_load_addr: u32,
    boot_size: u64,
    boot_sha256: *const [64]u8,
    boot_body_sha256: *const [64]u8,
};

pub const north_america_1_0_profile: Profile = .{
    .id = .north_america_1_0,
    .boot_path = "SLUS_009.58",
    .boot_load_addr = 0x8006B000,
    .boot_size = 651264,
    .boot_sha256 = "7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1",
    .boot_body_sha256 = "e3737e85901443458a4eb395899ee4ea209aa6713b2a2b88b28ea7159aca67e0",
};

const profiles = [_]Profile{north_america_1_0_profile};

pub const Identified = struct {
    id: Id,
    profile: *const Profile,
    boot_path: []const u8,
    boot_lba: u64,
    boot_size: u64,
    boot_sha256: [64]u8,
    file_count: usize,
};

pub fn identify(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
) !Identified {
    const cnf_entry = try catalog.findEntry(entries, "SYSTEM.CNF");
    const cnf_bytes = try image.extract(io, allocator, cnf_entry.lba, cnf_entry.size);
    defer allocator.free(cnf_bytes);

    const boot_rel = try bootPath(cnf_bytes);
    const boot_entry = try catalog.findEntry(entries, boot_rel);
    const boot_digest = try fileDigest(io, allocator, image, boot_entry);
    const prof = try matchProfile(boot_rel, boot_entry.size, boot_digest);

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
}
