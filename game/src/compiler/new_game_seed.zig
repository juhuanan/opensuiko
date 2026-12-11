//! Follow the boot routine that copies the initial game state into RAM.
const std = @import("std");
const mips = @import("mips_reference.zig");

pub const size = 0x1D60;
// The game indexes the character records at this offset within the copied state.
pub const roster_field = 0x294;

pub const Location = struct { copy_offset: usize, data_offset: usize };

pub fn locate(body: []const u8, image_base: u32) !Location {
    // Destination $a3, source $a2, alignment test, transfer to GS, copy length.
    // Original Japan (SLPS_000.97) schedules the $a2 load immediately before `lui $a3, 0x801B`.
    const ref = mips.findAddress(body, 6, &.{0x3C07801B}, &.{ 0x30C20003, 0x10400017, 0x34E78000, 0x24C81D60, 0x88C20003 }) catch |err| switch (err) {
        error.AddressReferenceMissing => try mips.findAddress(body, 6, &.{ 0x27BDFFF8, 0x00804821 }, &.{ 0x3C07801B, 0x30C20003, 0x10400017, 0x34E78000, 0x24C81D60, 0x88C20003 }),
        else => return err,
    };
    if (ref.address < image_base) return error.NewGameSeedOutsideImage;
    const offset: usize = ref.address - image_base;
    if (offset % 4 != 0 or offset > body.len or size > body.len - offset) return error.NewGameSeedOutsideImage;
    return .{ .copy_offset = ref.offset, .data_offset = offset };
}

test "new game copy follows a relocated signed pointer and rejects ambiguity and truncation" {
    const base = 0x80010000;
    var body: [0x8030 + size]u8 = @splat(0);
    const instructions = [_]u32{ 0x3C07801B, 0x3C068002, 0x24C68030, 0x30C20003, 0x10400017, 0x34E78000, 0x24C81D60, 0x88C20003 };
    try std.testing.expectError(error.AddressReferenceMissing, locate(&body, base));
    for (instructions, 0..) |value, i| std.mem.writeInt(u32, body[64 + i * 4 ..][0..4], value, .little);
    try std.testing.expectEqual(Location{ .copy_offset = 64, .data_offset = 0x8030 }, try locate(&body, base));
    try std.testing.expectError(error.NewGameSeedOutsideImage, locate(body[0 .. body.len - 1], base));
    @memcpy(body[0..32], body[64..96]);
    try std.testing.expectError(error.AmbiguousAddressReference, locate(&body, base));
}
