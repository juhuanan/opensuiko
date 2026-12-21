//! Authenticate the authored, flags-0x10 normal constructor and immutable
//! lighting descriptor. Runs only on the already-verified US SLUS family.
//! The overlay's GPU draw routine alone never proves who populated normals.
const std = @import("std");
const ps = @import("compiler_shared").ps1_reader;
const wire = @import("s2_ordinary_formations").backdrop;
const kind = enum { wrapper, builder, maximum };

fn jump(word: u32) u32 {
    return 0x80000000 | ((word & 0x03ffffff) << 2);
}
fn call(data: []const u8, at: usize) !u32 {
    const op = try ps.readU32(data, at);
    if (op >> 26 != 3) return error.UnboundS2TerrainLighting;
    return jump(op);
}
fn pointer(data: []const u8, base: u32, at: usize) !usize {
    const addr = try ps.readU32(data, at);
    if (addr & 3 != 0) return error.UnboundS2TerrainLighting;
    return ps.toOffset(base, addr, data.len);
}
fn signature(data: []const u8, base: u32, address: u32, part: kind, callee: u32) !bool {
    const start = try ps.toOffset(base, address, data.len);
    const size: usize = switch (part) {
        .wrapper => 0x128,
        .builder => 0x8a4,
        .maximum => 0x7c,
    };
    if (size > data.len - start) return false;
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    var relocated_cell: ?u16 = null;
    for (0..size / 4) |i| {
        const off = i * 4;
        var x = try ps.readU32(data, start + off);
        switch (part) {
            .wrapper => switch (off) {
                0xf8 => {
                    if (try call(data, start + off) != callee) return false;
                    x &= 0xfc000000;
                },
                0x100 => {
                    if (x >> 26 != 2 or jump(x) != address + 0x118) return false;
                    x &= 0xfc000000;
                },
                // Unselected flags-0x20 branch. Still require its real JAL
                // to an aligned in-overlay routine, never enable it here.
                0x110 => {
                    _ = try ps.toOffset(base, try call(data, start + off), data.len);
                    x &= 0xfc000000;
                },
                else => {},
            },
            .builder => switch (off) {
                0x184, 0x3dc, 0x678 => {
                    if (try call(data, start + off) != callee) return false;
                    x &= 0xfc000000;
                },
                // PIC helper calls store the loaded callback into the same
                // scratch cell before jalr. Keep all ORI/targets, bases and
                // operation words in the hash; only its relocation differs.
                0x174, 0x1a0, 0x25c, 0x3cc, 0x3f8, 0x4ac, 0x63c, 0x694, 0x748 => {
                    const low: u16 = @truncate(x);
                    if (relocated_cell) |old| {
                        if (old != low) return false;
                    } else relocated_cell = low;
                    x &= 0xffff0000;
                },
                else => {},
            },
            .maximum => switch (off) {
                0x38, 0x54 => {
                    if (x >> 26 != 2 or jump(x) != address + 0x74) return false;
                    x &= 0xfc000000;
                },
                else => {},
            },
        }
        var bytes: [4]u8 = undefined;
        std.mem.writeInt(u32, &bytes, x, .little);
        hash.update(&bytes);
    }
    const expected: []const u8 = switch (part) {
        .wrapper => "3608451857f579cad330118e2aa5cc2d50c77e12e3487a83e28109ddbe80b172",
        .builder => "2b8a50bf876935a3d1f9131771a93339630950293828a26d971e4fb5f2350082",
        .maximum => "758b85c97e13ff29b916fb296883b83cfbfde01ae7070100e61a4e455e474ed0",
    };
    return std.mem.eql(u8, &std.fmt.bytesToHex(hash.finalResult(), .lower), expected);
}
pub fn read(data: []const u8, base: u32, bg: u32, init: u32) !wire.light.Source {
    if (try ps.readU32(data, bg) != 0x51) return error.UnboundS2TerrainLighting;
    const init_pc = try ps.toOffset(base, init, data.len);
    const wrapper = try call(data, init_pc + 0x60);
    // The same wrapper is installed into battle+8576 before its initial
    // invocation. The installer signature masks the relocated low half.
    const hi = try ps.readU32(data, init_pc + 0x0c);
    const lo = try ps.readU32(data, init_pc + 0x20);
    const signed: i16 = @bitCast(@as(u16, @truncate(lo)));
    if ((hi << 16) +% @as(u32, @bitCast(@as(i32, signed))) != wrapper) return error.UnboundS2TerrainLighting;
    const w = try ps.toOffset(base, wrapper, data.len);
    const builder = try call(data, w + 0xf8);
    const b = try ps.toOffset(base, builder, data.len);
    const max_abs = try call(data, b + 0x184);
    if (!try signature(data, base, wrapper, .wrapper, builder) or !try signature(data, base, builder, .builder, max_abs) or !try signature(data, base, max_abs, .maximum, 0))
        return error.UnboundS2TerrainLighting;
    const table = try pointer(data, base, @as(usize, bg) + 20);
    const desc = try pointer(data, base, table + 12);
    if (data.len - desc < 36) return error.UnboundS2TerrainLighting;
    const s = data[desc..][0..36];
    const S = wire.light.Source{
        .wrapper = wrapper,
        .builder = builder,
        .max_abs = max_abs,
        .light_table = @intCast(table),
        .descriptor = @intCast(desc),
        .ambient_rg = .{ std.mem.readInt(i16, s[0..2], .little), std.mem.readInt(i16, s[4..6], .little) },
        .tilt = std.mem.readInt(i16, s[10..12], .little),
        .azimuth = std.mem.readInt(i16, s[12..14], .little),
        .color1 = s[16..19].*,
        .color0 = s[32..35].*,
        .direction0 = .{
            std.mem.readInt(i32, s[20..24], .little), std.mem.readInt(i32, s[24..28], .little), std.mem.readInt(i32, s[28..32], .little),
        },
    };
    try S.validate(init);
    return S;
}

test "normal constructor requires all original callees and follows two area-local lamp sources" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const path = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_ORDINARY_AREAS") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer a.free(path);
    var d = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer d.close(io);
    const Case = struct { name: []const u8, bg: u32, init: u32, desc: u32 };
    for ([_]Case{ .{ .name = "VB17.BIN", .bg = 0x294ec, .init = 0x8011109c, .desc = 0x29644 }, .{ .name = "VC02.BIN", .bg = 0x37d28, .init = 0x80110280, .desc = 0x37e80 } }) |c| {
        const bytes = try d.readFileAlloc(io, c.name, a, .limited(1024 * 1024));
        defer a.free(bytes);
        const base = 0x8010dc50;
        const s = try read(bytes, base, c.bg, c.init);
        try std.testing.expectEqual(c.desc, s.descriptor);
        try std.testing.expectEqual([3]i32{ 0, 50, -100 }, s.direction0);
        try std.testing.expectEqual([3]u8{ 64, 64, 64 }, s.color0);
        try std.testing.expectEqual([3]u8{ 255, 255, 255 }, s.color1);
        const loc = s.builder - base + 0x3dc;
        bytes[loc] ^= 1;
        try std.testing.expectError(error.UnboundS2TerrainLighting, read(bytes, base, c.bg, c.init));
        bytes[loc] ^= 1;
        const ptr = s.light_table + 12;
        std.mem.writeInt(u32, bytes[ptr..][0..4], base + c.bg + 1, .little);
        try std.testing.expectError(error.UnboundS2TerrainLighting, read(bytes, base, c.bg, c.init));
    }
}
