//! Normalize SEC's one status texture and two CLUTs, after the owning
//! continuation has checked the existing SLUS/FST/SEC read chain.
const std = @import("std");
const ps1 = @import("ps1_reader.zig");
const lz = @import("s2_lzss.zig");
const sheet = @import("s2_ordinary_formations").second_pilot.sheet;

const Image = struct {
    bytes: []const u8,
    base: u32,

    fn word(i: Image, address: u32) !u32 {
        if (address & 3 != 0) return error.UnboundS2StatusSource;
        return ps1.readU32(i.bytes, try ps1.toOffset(i.base, address, i.bytes.len));
    }

    fn pointer(i: Image, address: u32) !u32 {
        const ptr = try i.word(address);
        if (ptr & 3 != 0) return error.UnboundS2StatusSource;
        _ = try ps1.toOffset(i.base, ptr, i.bytes.len);
        return ptr;
    }

    fn at(i: Image, address: u32, count: usize) ![]const u8 {
        const off = try ps1.toOffset(i.base, address, i.bytes.len);
        if (count > i.bytes.len - off) return error.UnboundS2StatusSource;
        return i.bytes[off..][0..count];
    }
};

pub fn emit(io: std.Io, scratch: std.mem.Allocator, battle_dir: std.Io.Dir, raw: []const u8, base: u32, exe: []const u8) !sheet.Manifest {
    const program = Image{ .bytes = raw, .base = base };
    // BF18 stores the resource at work+3512 and takes start slot 76;
    // 4C024 polls the uploader, 4C190 disposes the same resource.
    const hi = try program.word(0x8004bf34);
    const lo = try program.word(0x8004bf38);
    const start = try program.word(0x8004bf80);
    if (hi >> 16 != 0x3c03 or lo >> 16 != 0x2463 or start >> 16 != 0x2404 or start & 65535 > 255 or
        try program.word(0x8004bf50) != 0xae630db8 or try program.word(0x8004c02c) != 0x34428eac or
        try program.word(0x8004c190) != 0x0040f809 or try program.word(0x8004c198) != 0xae600db8)
        return error.UnboundS2StatusSource;
    const relative: i16 = @bitCast(@as(u16, @truncate(lo)));
    const va = (hi << 16) +% @as(u32, @bitCast(@as(i32, relative)));
    const head = try program.at(va, 24);
    if (head[4] != 1 or head[5] != 0x42) return error.UnboundS2StatusSource;
    const ids = try program.at(try program.pointer(va + 8), 1);
    const clut_ids = try program.at(try program.pointer(va + 12), 2);
    if (ids[0] != 0 or clut_ids[0] != 0 or clut_ids[1] != 0) return error.UnboundS2StatusSource;
    const p0 = try program.pointer(try program.pointer(va + 16));
    const clut_table = try program.pointer(va + 20);
    const resident = Image{ .bytes = exe[2048..], .base = try ps1.readU32(exe, 24) };
    const slot: u8 = @truncate(start);
    const rect_index: u32 = @as(u32, slot / 2) * 2;
    var manifest = sheet.Manifest{
        .section = va - base,
        .flags = head[5],
        .pages = head[4],
        .slot = slot,
        .plane = p0 - base,
        .palettes = undefined,
        .rect = .{
            .x = std.mem.readInt(u16, (try resident.at(0x800e7f7c + rect_index, 2))[0..2], .little),
            .y = std.mem.readInt(u16, (try resident.at(0x800e7fcc + rect_index, 2))[0..2], .little),
            .w = 64,
            .h = 128,
        },
    };
    const decoded = try lz.decodeContainer(scratch, raw, manifest.plane);
    defer scratch.free(decoded.output);
    if (decoded.mode != 0 or decoded.output.len != 16_384) return error.UnboundS2StatusSource;

    const bytes = try scratch.alloc(u8, sheet.byte_count);
    defer scratch.free(bytes);
    @memcpy(bytes[0..16_384], decoded.output);
    for (&manifest.palettes, 0..) |*offset, i| {
        const ptr = try program.pointer(clut_table + 4 * @as(u32, @intCast(i)));
        offset.* = ptr - base;
        @memcpy(bytes[16_384 + i * 64 ..][0..64], try program.at(ptr, 64));
    }
    _ = try sheet.Ready.open(&manifest, bytes);
    try battle_dir.writeFile(io, .{ .sub_path = sheet.filename, .data = bytes });
    return manifest;
}
