//! Original US BOOT short-name table load and the title's named-character
//! override. This establishes a native layout, not a current character name.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const profile = @import("s2_release.zig").north_america_1_0_profile;
const boot_source = @import("s2_retail_start.zig");
const original = @import("s2_tablet_source.zig").names_source;
pub const Claim = @import("s2_start_party").names.Claim;

const boot_base: u32 = 0x8015dc50;
const getter: u32 = 0x80072fb4;
const descriptor: usize = 0x271bc;
const Check = struct { usize, u32 };

const boot_checks = [_]Check{
    // BOOT dynamic loader: s2 = 8007A67C, then NAME descriptor to GAME+7918.
    .{ 0x1838, 0x3c128007 }, .{ 0x183c, 0x3652a67c },
    .{ 0x1904, 0x3c048018 }, .{ 0x1908, 0x24844e0c },
    .{ 0x190c, 0x8e856270 }, .{ 0x1918, 0x0240f809 },
    .{ 0x191c, 0x24a57918 },
    // 80163720..3748 dispatches a nine-byte copy, mode 2 only.
    .{ 0x5ad0, 0x2c620005 },
    .{ 0x5ad4, 0x10400017 }, .{ 0x5ad8, 0x24060009 },
    .{ 0x5adc, 0x3c028016 }, .{ 0x5ae0, 0x2442e058 },
    .{ 0x5af4, 0x00400008 }, .{ 0x408, 0x80163784 },
    .{ 0x40c, 0x80163784 },  .{ 0x410, 0x8016374c },
    .{ 0x414, 0x80163784 },  .{ 0x418, 0x80163784 },
    // Each character goes to CID1, CID153, and the saved name at +9840.
    .{ 0x5afc, 0x34029840 }, .{ 0x5b00, 0x01022821 },
    .{ 0x5b04, 0x25047921 }, .{ 0x5b08, 0x25037e79 },
    .{ 0x5b0c, 0x90e20000 }, .{ 0x5b10, 0x24e70001 },
    .{ 0x5b14, 0x24c6ffff }, .{ 0x5b18, 0xa0620000 },
    .{ 0x5b1c, 0x24630001 }, .{ 0x5b20, 0xa0820000 },
    .{ 0x5b24, 0x24840001 }, .{ 0x5b28, 0xa0a20000 },
    .{ 0x5b2c, 0x1cc0fff7 }, .{ 0x5b30, 0x24a50001 },
    // Separate saved-name reapply reads +9840 and stores only CID1.
    .{ 0x7c90, 0x34069840 }, .{ 0x7c9c, 0x90420000 },
    .{ 0x7ca4, 0xa0627921 }, .{ 0x7ca8, 0x28820009 },
    .{ 0x7cac, 0x1440fff9 },
};

const slus_checks = [_]Check{
    // 8007A67C reads LBA at descriptor+4 and byte size at +0.
    .{ 0x8007a684, 0x00808821 }, .{ 0x8007a6c0, 0x8e240004 },
    .{ 0x8007a6c8, 0x0c037f2a }, .{ 0x8007a720, 0x8e240000 },
    .{ 0x800dfcb0, 0x24840096 }, // native BCD converter's +150 lead-in, not +1 LBA
    // Native getter: *(8010D6D0) + 7918 + (cid << 3) + cid.
    .{ getter + 0x00, 0x3c028011 },
    .{ getter + 0x04, 0x000418c0 },
    .{ getter + 0x08, 0x00641821 },
    .{ getter + 0x0c, 0x8c42d6d0 },
    .{ getter + 0x10, 0x24637918 },
    .{ getter + 0x14, 0x03e00008 },
    .{ getter + 0x18, 0x00431021 },
};

fn word(bytes: []const u8, off: usize) !u32 {
    if (off > bytes.len or bytes.len - off < 4) return error.UnrecognizedS2NameSource;
    return std.mem.readInt(u32, bytes[off..][0..4], .little);
}

fn exeOffset(address: usize) usize {
    return address - profile.boot_load_addr + 0x800;
}

fn inspect(exe: []const u8, boot: []const u8) !Claim {
    if (try word(exe, 0x18) != profile.boot_load_addr) return error.UnrecognizedS2NameSource;
    for (boot_checks) |c| if (try word(boot, c[0]) != c[1]) return error.UnrecognizedS2NameSource;
    for (slus_checks) |c| if (try word(exe, exeOffset(c[0])) != c[1]) return error.UnrecognizedS2NameSource;
    // Read the descriptor the actual call uses. The preceding word is the
    // previous file's LBA and is not a preincremented NAME sector number.
    const descriptor_addr = ((try word(boot, 0x1904) & 0xffff) << 16) + (try word(boot, 0x1908) & 0xffff);
    if (descriptor_addr != boot_base + @as(u32, @intCast(descriptor))) return error.UnrecognizedS2NameSource;
    const size = try word(boot, descriptor);
    const lba = try word(boot, descriptor + 4);
    const stride = try word(boot, 0x5ad8) & 0xffff;
    const offset = try word(boot, 0x191c) & 0xffff;
    const cid1 = ((try word(boot, 0x5b04) & 0xffff) - offset) / stride;
    const cid153 = ((try word(boot, 0x5b08) & 0xffff) - offset) / stride;
    if (size != original.bytes or lba != original.lba or size % stride != 0 or
        size / stride != 180 or cid1 != 1 or cid153 != 153)
        return error.UnrecognizedS2NameSource;
    return .{
        .table_offset = @intCast(offset),
        .row_count = @intCast(size / stride),
        .row_bytes = @intCast(stride),
        .chosen_rows = .{ @intCast(cid1), @intCast(cid153) },
        .saved_hero_offset = @truncate(try word(boot, 0x5afc)),
        .loader_descriptor_offset = @intCast(descriptor),
        .getter = getter,
        .source_lba = lba,
        .source_size = size,
    };
}

pub fn observe(exe: []const u8, boot: []const u8) !Claim {
    const claim = try inspect(exe, boot);
    if (exe.len != profile.boot_size or
        !std.mem.eql(u8, &catalog.sha256Hex(exe), profile.boot_sha256))
        return error.UnrecognizedS2NameSource;
    _ = boot_source.decode(boot) catch return error.UnrecognizedS2NameSource;
    return claim;
}

test "NAME descriptor, getter stride and distinct native title alias must agree" {
    const t = std.testing;
    const exe = try t.allocator.alloc(u8, exeOffset(0x800dfcb4));
    defer t.allocator.free(exe);
    const boot = try t.allocator.alloc(u8, descriptor + 8);
    defer t.allocator.free(boot);
    @memset(exe, 0);
    @memset(boot, 0);
    for (boot_checks) |c| std.mem.writeInt(u32, boot[c[0]..][0..4], c[1], .little);
    for (slus_checks) |c| std.mem.writeInt(u32, exe[exeOffset(c[0])..][0..4], c[1], .little);
    std.mem.writeInt(u32, exe[0x18..][0..4], profile.boot_load_addr, .little);
    std.mem.writeInt(u32, boot[descriptor..][0..4], @intCast(original.bytes), .little);
    std.mem.writeInt(u32, boot[descriptor + 4 ..][0..4], @intCast(original.lba), .little);
    const claim = try inspect(exe, boot);
    try t.expectEqual(@as(u16, 0x7918), claim.table_offset);
    try t.expectEqual(@as(u8, 180), claim.row_count);
    try t.expectEqual([2]u8{ 1, 153 }, claim.chosen_rows);
    try t.expectError(error.UnrecognizedS2NameSource, observe(exe, boot)); // plausible controls aren't retail
    try t.expectError(error.UnrecognizedS2NameSource, inspect(exe, boot[0 .. boot.len - 1]));
    boot[descriptor + 4] ^= 1;
    try t.expectError(error.UnrecognizedS2NameSource, inspect(exe, boot));
    boot[descriptor + 4] ^= 1;
    exe[exeOffset(getter + 4)] ^= 1;
    try t.expectError(error.UnrecognizedS2NameSource, inspect(exe, boot));
    exe[exeOffset(getter + 4)] ^= 1;
    boot[0x5b08] ^= 1;
    try t.expectError(error.UnrecognizedS2NameSource, inspect(exe, boot));
}
