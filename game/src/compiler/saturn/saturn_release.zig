//! Identify and verify a Sega Saturn Genso Suikoden disc image from its
//! IP.BIN header (LBA 0) and boot executable (`0`). Mirrors `ps1_release.zig`.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;

pub const Id = enum { japan_1_006 };

pub const IpHeader = struct {
    hardware_id: [16]u8,
    maker_id: [16]u8,
    product_version: [16]u8,
    release_info: [16]u8,
    title: [112]u8,
    first_read_addr: u32,
    first_read_size: u32,

    pub fn parse(sector0: []const u8) !IpHeader {
        if (sector0.len < 256) return error.InvalidSaturnIpHeader;
        if (!std.mem.eql(u8, sector0[0..16], "SEGA SEGASATURN ")) return error.NotSaturnDisc;
        return .{
            .hardware_id = sector0[0x00..0x10].*,
            .maker_id = sector0[0x10..0x20].*,
            .product_version = sector0[0x20..0x30].*,
            .release_info = sector0[0x30..0x40].*,
            .title = sector0[0x60..0xD0].*,
            .first_read_addr = std.mem.readInt(u32, sector0[0xF0..0xF4], .big),
            .first_read_size = std.mem.readInt(u32, sector0[0xF4..0xF8], .big),
        };
    }

    pub fn trimmedTitle(self: *const IpHeader) []const u8 {
        return std.mem.trim(u8, &self.title, " \x00");
    }

    pub fn trimmedProduct(self: *const IpHeader) []const u8 {
        return std.mem.trim(u8, &self.product_version, " \x00");
    }
};

pub const Profile = struct {
    id: Id,
    product_version: []const u8,
    boot_path: []const u8,
    boot_load_addr: u32,
    boot_size: u64,
    boot_sha256: ?*const [64]u8 = null,
};

pub const japan_1_006_profile: Profile = .{
    .id = .japan_1_006,
    .product_version = "T-9525G   V1.006",
    .boot_path = "0",
    .boot_load_addr = 0x06004000,
    .boot_size = 377356,
    .boot_sha256 = "c0e6a5451346d9aa2a1342c488b00b9f45590fda482c4c2a69e11d2c407586f5",
};

pub const Identified = struct {
    id: Id,
    ip: IpHeader,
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
    const sector0 = try image.extract(io, allocator, 0, disc.logical_payload_bytes);
    defer allocator.free(sector0);
    const ip = try IpHeader.parse(sector0);

    if (!std.mem.eql(u8, ip.trimmedProduct(), japan_1_006_profile.product_version)) {
        return error.UnsupportedSaturnRelease;
    }

    const boot_entry = try catalog.findEntry(entries, japan_1_006_profile.boot_path);
    if (boot_entry.size != japan_1_006_profile.boot_size) return error.SourceSizeMismatch;
    const boot_bytes = try image.extract(io, allocator, boot_entry.lba, boot_entry.size);
    defer allocator.free(boot_bytes);
    const digest = catalog.sha256Hex(boot_bytes);
    if (japan_1_006_profile.boot_sha256) |expected| {
        if (!std.mem.eql(u8, &digest, expected)) return error.SourceDigestMismatch;
    }

    var file_count: usize = 0;
    for (entries) |entry| if (!entry.dir) {
        file_count += 1;
    };

    return .{
        .id = .japan_1_006,
        .ip = ip,
        .boot_lba = boot_entry.lba,
        .boot_size = boot_entry.size,
        .boot_sha256 = digest,
        .file_count = file_count,
    };
}

pub fn readFile(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    name: []const u8,
) ![]u8 {
    const entry = try catalog.findEntry(entries, name);
    return image.extract(io, allocator, entry.lba, entry.size);
}

test "IpHeader parses valid Saturn header and rejects non-Saturn bytes" {
    var sector: [256]u8 = @splat(' ');
    @memcpy(sector[0..16], "SEGA SEGASATURN ");
    @memcpy(sector[0x10..0x20], "SEGA TP T-95    ");
    @memcpy(sector[0x20..0x30], "T-9525G   V1.006");
    @memcpy(sector[0x60..0x6E], "GENSO SUIKODEN");
    std.mem.writeInt(u32, sector[0xF0..0xF4], 0x06004000, .big);
    std.mem.writeInt(u32, sector[0xF4..0xF8], 0, .big);

    const ip = try IpHeader.parse(&sector);
    try std.testing.expectEqualStrings("GENSO SUIKODEN", ip.trimmedTitle());
    try std.testing.expectEqualStrings("T-9525G   V1.006", ip.trimmedProduct());
    try std.testing.expectEqual(@as(u32, 0x06004000), ip.first_read_addr);

    sector[0] = 'X';
    try std.testing.expectError(error.NotSaturnDisc, IpHeader.parse(&sector));
}
