//! Master virtual file table embedded in Sega Saturn boot executable `0`.
//! Every entry is a 12-byte big-endian record at 0x0605947C..0x0605B270:
//!   { container_name_va: u32_be, sector_offset: u32_be, byte_size: u32_be }
//! giving all 639 sub-files across MENTS.BIN (78), VIL_PAL.BIN (17),
//! MURA_*1/2/3.BIN, SOTO.BIN (12), PUNI.BIN (12), MF_*.BIN, IKKI.BIN (3),
//! EF.BIN (51), Q_FACE.XXX (112), E_DATA.BIN (4), BATH_BG.BIN (5), etc.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const saturn_release = @import("saturn_release.zig");

pub const table_va: u32 = 0x0605947C;
pub const table_end_va: u32 = 0x0605B270;
pub const record_stride: usize = 12;
pub const expected_entry_count: usize = (table_end_va - table_va) / record_stride;

pub const Entry = struct {
    id: u16,
    container: []const u8,
    sector_offset: u32,
    byte_size: u32,
};

fn readCStringAtVa(boot: []const u8, base: u32, va: u32) ![]const u8 {
    if (va < base) return error.InvalidVfsNamePointer;
    const off: usize = @intCast(va - base);
    if (off >= boot.len) return error.InvalidVfsNamePointer;
    const end = std.mem.indexOfScalarPos(u8, boot, off, 0) orelse return error.InvalidVfsNamePointer;
    if (end == off or end - off > 24) return error.InvalidVfsNamePointer;
    return boot[off..end];
}

/// Parse all 639 virtual file records from boot executable `0`.
/// Returned container name slices borrow from `boot`.
pub fn parseTable(allocator: std.mem.Allocator, boot: []const u8) ![]Entry {
    const base = saturn_release.japan_1_006_profile.boot_load_addr;
    const start_off: usize = @intCast(table_va - base);
    const end_off: usize = @intCast(table_end_va - base);
    if (end_off > boot.len) return error.BootBinaryTooShort;

    const count = (end_off - start_off) / record_stride;
    const out = try allocator.alloc(Entry, count);
    errdefer allocator.free(out);

    for (0..count) |i| {
        const rec = boot[start_off + i * record_stride ..][0..record_stride];
        const name_va = std.mem.readInt(u32, rec[0..4], .big);
        const sector_off = std.mem.readInt(u32, rec[4..8], .big);
        const byte_size = std.mem.readInt(u32, rec[8..12], .big);
        out[i] = .{
            .id = @intCast(i),
            .container = try readCStringAtVa(boot, base, name_va),
            .sector_offset = sector_off,
            .byte_size = byte_size,
        };
    }
    return out;
}

/// Return all consecutive VFS entries belonging to `container_name`.
pub fn sliceForContainer(entries: []const Entry, container_name: []const u8) []const Entry {
    var start: ?usize = null;
    var end: usize = 0;
    for (entries, 0..) |entry, i| {
        if (std.mem.eql(u8, entry.container, container_name)) {
            if (start == null) start = i;
            end = i + 1;
        } else if (start != null) {
            break;
        }
    }
    return if (start) |s| entries[s..end] else &.{};
}

/// Read the exact byte slice of one VFS sub-file directly from the disc image.
pub fn extractEntry(
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    iso_entries: []const catalog.CatalogEntry,
    vfs_entry: Entry,
) ![]u8 {
    const file_entry = try catalog.findEntry(iso_entries, vfs_entry.container);
    const byte_off = @as(u64, vfs_entry.sector_offset) * disc.logical_payload_bytes;
    if (byte_off >= file_entry.size) return error.VfsEntryOutOfBounds;
    // Some standalone overlays record a padded load buffer size slightly larger
    // than the ISO file size; clamp only to the container's physical extent.
    const avail = file_entry.size - byte_off;
    const read_len = @min(@as(u64, vfs_entry.byte_size), avail);
    return image.extract(io, allocator, file_entry.lba + vfs_entry.sector_offset, read_len);
}

test "parseTable decodes synthetic 12-byte big-endian VFS records" {
    try std.testing.expectEqual(@as(usize, 639), expected_entry_count);

    var fake_boot: [0x60000]u8 = @splat(0);
    const name_off: usize = 0x100;
    @memcpy(fake_boot[name_off..][0..10], "Q_FACE.XXX");
    const name_va: u32 = saturn_release.japan_1_006_profile.boot_load_addr + @as(u32, name_off);
    const start_off: usize = @intCast(table_va - saturn_release.japan_1_006_profile.boot_load_addr);
    for (0..expected_entry_count) |i| {
        const rec = fake_boot[start_off + i * record_stride ..][0..record_stride];
        std.mem.writeInt(u32, rec[0..4], name_va, .big);
        std.mem.writeInt(u32, rec[4..8], @intCast(i * 2), .big);
        std.mem.writeInt(u32, rec[8..12], 2053, .big);
    }

    const parsed = try parseTable(std.testing.allocator, &fake_boot);
    defer std.testing.allocator.free(parsed);
    try std.testing.expectEqual(@as(usize, 639), parsed.len);
    try std.testing.expectEqualStrings("Q_FACE.XXX", parsed[0].container);
    try std.testing.expectEqual(@as(u32, 4), parsed[2].sector_offset);
    try std.testing.expectEqual(@as(u32, 2053), parsed[2].byte_size);
    try std.testing.expectEqual(@as(usize, 639), sliceForContainer(parsed, "Q_FACE.XXX").len);
}
