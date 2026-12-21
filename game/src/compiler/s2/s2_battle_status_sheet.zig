//! Normalize SEC's one status texture and two CLUTs, after the owning
//! continuation has checked the existing SLUS/FST/SEC read chain.
const std = @import("std");
const ps1 = @import("compiler_shared").ps1_reader;
const lz = @import("compiler_shared").s2_lzss;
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

/// Two independent one-page uploads in SEC's recorded-list handoff. This
/// does not project the neighboring status icon section or register CLUTs.
pub fn emitRecordPages(io: std.Io, scratch: std.mem.Allocator, battle_dir: std.Io.Dir, raw: []const u8, base: u32, exe: []const u8) !sheet.RecordManifest {
    if (exe.len < 2048) return error.UnboundS2RecordSource;
    const program = Image{ .bytes = raw, .base = base };
    const resident = Image{ .bytes = exe[2048..], .base = try ps1.readU32(exe, 24) };
    for ([_][2]u32{
        .{ 0x8003f378, 0x3c028007 }, .{ 0x8003f37c, 0x344263e0 }, .{ 0x8003f380, 0x2404004c },
        .{ 0x8003f3a4, 0x3c038005 }, .{ 0x8003f3bc, 0x8c651ab4 }, .{ 0x8003f3c4, 0x0040f809 },
        .{ 0x8003f440, 0x3c028007 }, .{ 0x8003f444, 0x344263e0 }, .{ 0x8003f450, 0x3c038005 },
        .{ 0x8003f454, 0x8c651ab8 }, .{ 0x8003f458, 0x2404004d }, .{ 0x8003f460, 0x0040f809 },
    }) |w| if (try program.word(w[0]) != w[1]) return error.UnboundS2RecordSource;
    for ([_][2]u32{
        .{ 0x8007627c, 0x8c42112c }, .{ 0x80076288, 0x14400007 }, .{ 0x800762a4, 0xac62112c },
        .{ 0x800763fc, 0x0c01d897 }, .{ 0x80076408, 0x14400020 }, .{ 0x8007641c, 0x24052000 },
        .{ 0x80076428, 0x0c01d741 }, .{ 0x8007643c, 0x24637f7c }, .{ 0x8007644c, 0x94630000 },
        .{ 0x80076450, 0x00021140 }, .{ 0x8007645c, 0x24427fcc }, .{ 0x8007646c, 0x24020020 },
        .{ 0x80076474, 0x24020080 }, .{ 0x8007647c, 0x0c035c6d },
    }) |w| if (try resident.word(w[0]) != w[1]) return error.UnboundS2RecordSource;

    const table = @as(u32, 0x80050000) | (try program.word(0x8003f3bc) & 0xffff);
    var manifest: sheet.RecordManifest = .{ .table = @intCast(try ps1.toOffset(base, table, raw.len)), .pages = undefined };
    const bytes = try scratch.alloc(u8, sheet.record_byte_count);
    defer scratch.free(bytes);
    for (&manifest.pages, 0..) |*page, i| {
        const slot: u8 = @truncate(try program.word(if (i == 0) 0x8003f380 else 0x8003f458));
        const source = try program.pointer(table + 4 * @as(u32, @intCast(i)));
        const off = try ps1.toOffset(base, source, raw.len);
        const input_bytes = try program.word(source);
        const decoded = try lz.decodeContainer(scratch, raw, off);
        defer scratch.free(decoded.output);
        if (decoded.mode != 0 or decoded.used != @as(usize, input_bytes) + 5 or decoded.output.len != sheet.record_page_bytes)
            return error.UnboundS2RecordSource;
        const index = @as(u32, slot & 0xfe);
        page.* = .{
            .slot = slot,
            .container = @intCast(off),
            .payload_bytes = input_bytes,
            .rect = .{
                .x = std.mem.readInt(u16, (try resident.at(0x800e7f7c + index, 2))[0..2], .little) + @as(u16, slot & 1) * 32,
                .y = std.mem.readInt(u16, (try resident.at(0x800e7fcc + index, 2))[0..2], .little),
                .w = 32,
                .h = 128,
            },
        };
        @memcpy(bytes[i * sheet.record_page_bytes ..][0..sheet.record_page_bytes], decoded.output);
    }
    _ = try sheet.RecordReady.open(&manifest, bytes);
    try battle_dir.writeFile(io, .{ .sub_path = sheet.record_filename, .data = bytes });
    return manifest;
}
