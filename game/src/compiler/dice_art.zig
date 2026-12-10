//! Build dice presentation from the qualified model witness and pinned disc pixels.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const png = @import("rgba_png.zig");
const portrait = @import("portrait_art.zig");
const ps1 = @import("ps1_release.zig");
const rgba = @import("ui_pixels.zig").rgba;
const model = @import("dice_presentation");
const zon = @import("zon_fmt.zig");

const Origin = struct { file: []const u8, lba: u64, size: u64, sha256: []const u8 };
const PortraitProof = struct {
    role: enum { opponent, hero },
    image_offset: usize,
    compressed_bytes: usize,
    palette_offset: usize,
    plane_sha256: []const u8,
    rgba_sha256: []const u8,
};
pub const Evidence = struct {
    source: Origin,
    main_source: Origin,
    pixels: struct { offset: usize, bytes: usize, width: usize, height: usize, bits_per_pixel: usize },
    palette: struct { offset: usize, entries: usize, format: []const u8 },
    rgba_sha256: []const u8,
    portrait_evidence: struct { hero_source: Origin, images: [2]PortraitProof, rgba_sha256: []const u8 },
};

fn checkDigest(bytes: []const u8, expected: []const u8) !void {
    if (!std.mem.eql(u8, &identity.sha256Hex(bytes), expected)) return error.DiceSourceDigestMismatch;
}

fn extract(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, proof: Origin, release: ps1.Id) ![]const u8 {
    const extent = try catalog.findEntry(entries, proof.file);
    if ((release == .north_america_1_1 and extent.lba != proof.lba) or extent.size != proof.size) return error.InvalidDiceSourceExtent;
    const bytes = try image.extract(io, allocator, extent.lba, extent.size);
    try checkDigest(bytes, proof.sha256);
    return bytes;
}

fn span(raw: []const u8, offset: usize, length: usize) ![]const u8 {
    if (offset > raw.len or length > raw.len - offset) return error.InvalidDiceSourceSpan;
    return raw[offset..][0..length];
}

pub fn compile(io: std.Io, a: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, witness: []const u8, output: std.Io.Dir) !void {
    const proof = try zon.parseFromSliceLeaky(Evidence, a, witness, .{ .ignore_unknown_fields = true });
    const parsed = try model.load(a, witness);
    defer parsed.deinit();
    const profile = try ps1.identify(io, a, image, entries);
    _ = try ps1.MainLayout.forRelease(profile.id);
    const vb2 = try extract(io, a, image, entries, proof.source, profile.id);
    if (profile.id == .north_america_1_1) {
        _ = try extract(io, a, image, entries, proof.main_source, profile.id);
    }
    const shu = try extract(io, a, image, entries, proof.portrait_evidence.hero_source, profile.id);
    if (proof.pixels.bytes != 4096 or proof.pixels.width != 128 or proof.pixels.height != 64 or proof.pixels.bits_per_pixel != 4 or
        proof.palette.entries != 16 or !std.mem.eql(u8, proof.palette.format, "rgb555")) return error.InvalidDiceSourceSpan;
    const plane = try span(vb2, proof.pixels.offset, 4096);
    const palette = try span(vb2, proof.palette.offset, 32);
    var colors: [16]png.Pixel = undefined;
    for (&colors, 0..) |*color, i| {
        const word = std.mem.readInt(u16, palette[i * 2 ..][0..2], .little);
        if ((word == 0) != (i == 0)) return error.InvalidDicePalette;
        color.* = rgba(word, .binary);
    }
    var faces: [96 * 16]png.Pixel = undefined;
    for (&faces, 0..) |*pixel, i| {
        const x = i % 96;
        const packed_byte = plane[i / 96 * 64 + x / 2];
        pixel.* = colors[(packed_byte >> @as(u3, @intCast(4 * (x & 1)))) & 15];
    }
    try checkDigest(std.mem.sliceAsBytes(&faces), proof.rgba_sha256);
    var portraits: [128 * 64]png.Pixel = undefined;
    for (proof.portrait_evidence.images, [_][]const u8{ vb2, shu }, 0..) |pin, raw, i| {
        if (@backingInt(pin.role) != i) return error.InvalidDicePortraitOrder;
        const image_data = try portrait.decodePayload(a, raw, pin.image_offset, pin.palette_offset);
        if (image_data.compressed_bytes != pin.compressed_bytes) return error.InvalidDicePortraitSize;
        try checkDigest(image_data.indices, pin.plane_sha256);
        const pixels = image_data.pixels();
        try checkDigest(std.mem.sliceAsBytes(&pixels), pin.rgba_sha256);
        for (0..64) |y| @memcpy(portraits[y * 128 + i * 64 ..][0..64], pixels[y * 64 ..][0..64]);
    }
    try checkDigest(std.mem.sliceAsBytes(&portraits), proof.portrait_evidence.rgba_sha256);
    const packet = try zon.stringifyDenseAlloc(a, parsed.value);
    const checked = try model.load(a, packet);
    defer checked.deinit();
    try output.writeFile(io, .{ .sub_path = "presentation.zon", .data = packet });
    try output.writeFile(io, .{ .sub_path = "faces.png", .data = try png.encode(a, 96, 16, &faces) });
    try output.writeFile(io, .{ .sub_path = "portraits.png", .data = try png.encode(a, 128, 64, &portraits) });
}
