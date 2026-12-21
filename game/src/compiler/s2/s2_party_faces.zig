//! Bounded original area portrait rows used by PARTYIN. No presentation
//! install, asset writing, or claim that a live request took this branch.
const std = @import("std");
const s2_area = @import("s2_area.zig");
const lzss = @import("compiler_shared").s2_lzss;
const play = @import("s2_play.zig");
const ui_pixels = @import("compiler_shared").ui_pixels;
pub const face = @import("s2_program_args").party_faces;

fn u32le(raw: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, raw[offset..][0..4], .little);
}
fn stamp(raw: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}
fn bound(raw: []const u8, offset: usize, n: usize) bool {
    return offset <= raw.len and n <= raw.len - offset;
}

pub fn readArea(a: std.mem.Allocator, bytes: []const u8) !face.Table {
    const base = try s2_area.detectLoadBase(bytes);
    const header = u32le(bytes, 0) - base;
    if (!bound(bytes, header, 24)) return error.InvalidS2PartyFaceTable;
    // Native lbu at 8015EA1C, not the containing word.
    const n = bytes[header + 16];
    if (n == 0) return .{ .rows = &.{} };
    const ptr = u32le(bytes, header + 20);
    if (ptr < base or !bound(bytes, ptr - base, 16 * @as(usize, n))) return error.InvalidS2PartyFaceTable;
    const rows = try a.alloc(face.Row, n);
    errdefer a.free(rows);
    for (rows, 0..) |*row, i| {
        const start = ptr - base + 16 * i;
        const key: u16 = @truncate(u32le(bytes, start));
        const address = u32le(bytes, start + 8);
        row.* = .{ .key = key, .face = .unknown };
        if (address == 0) {
            row.face = .absent;
            continue;
        }
        const palette = bytes[start + 12];
        if (address <= base or palette >= play.portrait_clut_count) continue;
        const offset = address - base;
        if (!bound(bytes, offset, 5)) continue;
        const packed_bytes = std.math.add(u32, u32le(bytes, offset), 5) catch continue;
        if (packed_bytes < 6 or !bound(bytes, offset, packed_bytes)) continue;
        const decoded = lzss.decodeContainer(a, bytes, offset) catch |e| switch (e) {
            error.OutOfMemory => return e,
            else => continue,
        };
        defer a.free(decoded.output);
        if (decoded.output.len != play.portrait_bytes or decoded.used != packed_bytes) continue;
        row.face = .{ .present = .{
            .offset = offset,
            .packed_bytes = packed_bytes,
            .sha256 = stamp(bytes[offset..][0..packed_bytes]),
            .palette = palette,
        } };
    }
    return .{ .rows = rows };
}

/// Project only an area already matched to the original SLUS registry.
pub fn readRegistered(a: std.mem.Allocator, bytes: []const u8, source: anytype) !?face.Area {
    if (!source.registered or source.id.len != 4 or source.sha256.len != 64) return null;
    const lba = std.math.cast(u32, source.lba) orelse return null;
    const size = std.math.cast(u32, source.bytes) orelse return null;
    if (size != bytes.len or !std.mem.eql(u8, source.sha256, &stamp(bytes))) return null;
    const table = readArea(a, bytes) catch |e| switch (e) {
        error.OutOfMemory => return e,
        else => return null,
    };
    const out: face.Area = .{
        .id = source.id[0..4].*,
        .region = source.region,
        .area = source.area,
        .lba = lba,
        .bytes = size,
        .sha256 = source.sha256[0..64].*,
        .table = table,
    };
    out.validate(source.region, source.area, source.id) catch {
        a.free(table.rows);
        return null;
    };
    return out;
}

/// Use the existing shared portrait CLUT and native area row's explicit
/// palette. PLAY's per-CID CLUT selector is not the area-table source.
pub fn decodeArea(a: std.mem.Allocator, bytes: []const u8, row: face.Material, bank: *const play.PortraitBank) ![play.portrait_bytes]play.Pixel {
    if (row.palette >= play.portrait_clut_count or !bound(bytes, row.offset, row.packed_bytes) or
        !std.mem.eql(u8, &row.sha256, &stamp(bytes[row.offset..][0..row.packed_bytes])))
        return error.InvalidS2PartyFaceMaterial;
    const decoded = try lzss.decodeContainer(a, bytes, row.offset);
    defer a.free(decoded.output);
    if (decoded.output.len != play.portrait_bytes or decoded.used != row.packed_bytes)
        return error.InvalidS2PartyFaceMaterial;
    var out: [play.portrait_bytes]play.Pixel = undefined;
    for (&out, decoded.output) |*dst, i| dst.* = if (i == 0) .{ 0, 0, 0, 0 } else ui_pixels.rgba(bank.cluts[row.palette][i], .binary);
    return out;
}

test "original VA01 and VC02 portraits, scoped indices, and malformed raw pointers" {
    const t = std.testing;
    const path = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_FACE_AREAS") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer t.allocator.free(path);
    const dir = try std.Io.Dir.cwd().openDir(t.io, path, .{});
    defer dir.close(t.io);
    const slus_path = try t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_SLUS");
    defer t.allocator.free(slus_path);
    const boot_path = try t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_EFFECT_BOOT");
    defer t.allocator.free(boot_path);
    const slus = try std.Io.Dir.cwd().readFileAlloc(t.io, slus_path, t.allocator, .limited(1024 * 1024));
    defer t.allocator.free(slus);
    const boot = try std.Io.Dir.cwd().readFileAlloc(t.io, boot_path, t.allocator, .limited(512 * 1024));
    defer t.allocator.free(boot);
    try t.expectEqual("7775119b84e9467a510a62f31543cc346b112a5b788943d535f28179b657f7d1".*, stamp(slus));
    try t.expectEqual("1cb9f738514f628277110668093d8126387342af72dcf2cfff29f58e986af870".*, stamp(boot));
    const bank = try play.PortraitBank.parseFromBytes(slus, boot);
    try t.expectError(error.InvalidPsExeHeader, play.PortraitBank.parseFromBytes(boot, boot));
    try t.expectError(error.InvalidPortraitBank, play.PortraitBank.parseFromBytes(slus, slus[0..2048]));
    const Probe = struct {
        file: []const u8,
        cid: u16,
        row: u8,
        offset: u32,
        pal: u8,
        table: usize,
        indices: [64]u8,
        rgba: [64]u8,
        wrong_palette: [64]u8,
    };
    for ([_]Probe{
        .{
            .file = "VA01.BIN",
            .cid = 80,
            .row = 0,
            .offset = 0x25e34,
            .pal = 2,
            .table = 0x5ee4,
            .indices = "fc2badc8daa37a2266e70a8e06ee7fff0016f92c76be95902dad8b24f36cdfbd".*,
            .rgba = "f67308d9c2fc82dcda88eccd95a98fd8ef7ff7ae69ec30a3db93135fc179a351".*,
            .wrong_palette = "5dd9fa45550c1ca3f45ccc330a45d3961213df2c9e4132cad5485196ee0a562d".*,
        },
        .{
            .file = "VC02.BIN",
            .cid = 18,
            .row = 2,
            .offset = 0x33230,
            .pal = 0,
            .table = 0x64c8,
            .indices = "3f2c23c0d25e40aa7dfd14adc60c3398f935f809e440a2eead4a98e2d88a5338".*,
            .rgba = "d51e88fb9bdf735aa3d58f1371edea6ac80e6f65243cb53f34918dad29b44056".*,
            .wrong_palette = "736198629222c3d7f16ee5e8b22c7ea4c44505886aa733e346b59dba66e29891".*,
        },
    }) |p| {
        const raw = try dir.readFileAlloc(t.io, p.file, t.allocator, .limited(512 * 1024));
        defer t.allocator.free(raw);
        const tab = try readArea(t.allocator, raw);
        defer t.allocator.free(tab.rows);
        const r = face.resolve(0xff, tab, null, p.cid);
        try t.expect(r == .area);
        try t.expectEqual(p.row, r.area.row);
        try t.expectEqual(p.offset, r.area.material.offset);
        try t.expectEqual(p.pal, r.area.material.palette);
        try t.expect(face.resolve(p.row, tab, null, p.cid) == .unknown);
        const decoded = try lzss.decodeContainer(t.allocator, raw, r.area.material.offset);
        defer t.allocator.free(decoded.output);
        try t.expectEqual(@as(usize, 4096), decoded.output.len);
        try t.expectEqual(p.indices, stamp(decoded.output));
        const pixels = try decodeArea(t.allocator, raw, r.area.material, &bank);
        try t.expectEqual(p.rgba, stamp(std.mem.asBytes(&pixels)));
        var misbound = r.area.material;
        misbound.palette = (p.pal + 1) % 7;
        const wrong_pixels = try decodeArea(t.allocator, raw, misbound, &bank);
        try t.expectEqual(p.wrong_palette, stamp(std.mem.asBytes(&wrong_pixels)));
        try t.expect(!std.mem.eql(u8, &p.rgba, &p.wrong_palette));
        misbound.palette = 7;
        try t.expectError(error.InvalidS2PartyFaceMaterial, decodeArea(t.allocator, raw, misbound, &bank));
        misbound = r.area.material;
        misbound.offset += 1;
        try t.expectError(error.InvalidS2PartyFaceMaterial, decodeArea(t.allocator, raw, misbound, &bank));
        try t.expect(face.resolve(0xff, tab, @splat(.empty), 253) == .absent);
        try t.expect(face.resolve(0xff, tab, null, 253) == .unknown);
        std.mem.writeInt(u32, raw[p.table + 16 * @as(usize, p.row) + 8 ..][0..4], 1, .little);
        const broken = try readArea(t.allocator, raw);
        defer t.allocator.free(broken.rows);
        try t.expect(face.resolve(0xff, broken, @splat(.empty), p.cid) == .unknown);
    }
}
