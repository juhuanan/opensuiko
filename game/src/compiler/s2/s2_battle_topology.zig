//! Qualify the common native scan/submission pair without area identifiers.
const std = @import("std");
const ps = @import("compiler_shared").ps1_reader;
const wire = @import("s2_ordinary_formations").backdrop;
const Proof = wire.topology.Proof;

fn target(word: u32) u32 {
    return 0x80000000 | ((word & 0x03ffffff) << 2);
}
fn match(data: []const u8, base: u32, code: u32, size: usize, scan: bool, expected: []const u8) !bool {
    const pc = try ps.toOffset(base, code, data.len);
    if (size > data.len - pc) return false;
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    for (0..size / 4) |i| {
        const offset = i * 4;
        var word = try ps.readU32(data, pc + offset);
        if (scan and (offset == 0x1b4 or offset == 0x2a8)) word &= 0xffff0000;
        if (word >> 26 == 2 or word >> 26 == 3)
            word = (word & 0xfc000000) | ((target(word) -% code) & 0x03ffffff);
        var encoded: [4]u8 = undefined;
        std.mem.writeInt(u32, &encoded, word, .little);
        hash.update(&encoded);
    }
    return std.mem.eql(u8, &std.fmt.bytesToHex(hash.finalResult(), .lower), expected);
}

pub fn certify(data: []const u8, base: u32, bg: u32, callback_code: u32, init: u32, width: u16, height: u16) !?Proof {
    // Matches the authored C6740 8-byte XYZ lane and the 2x2 draw wrapper.
    if (try ps.readU32(data, bg) != 0x51) return null;
    const initial_pc = try ps.toOffset(base, init, data.len);
    const vertex_source = try ps.toOffset(base, try ps.readU32(data, @as(usize, bg) + 12), data.len);
    const scan_code = base + @as(u32, @intCast(initial_pc + 0xb70));
    const submit_code = base + @as(u32, @intCast(initial_pc + 0xcc));
    const scan = try ps.toOffset(base, scan_code, data.len);
    const bbox_call = try ps.readU32(data, scan + 0x114);
    if (bbox_call >> 26 != 3 or target(bbox_call) +% 0x350 != scan_code or
        !try match(data, base, target(bbox_call), 0x350, false, "1603011bec276448e2f2e5226450dbb62cfff167cb5356d8adb77790ab57a991"))
        return null;

    const callback = try ps.toOffset(base, callback_code, data.len);
    for ([_]usize{ 0x50, 0x64 }) |slot| {
        const update = try installedUpdate(data, callback, slot) orelse continue;
        if (try callsPrimary(data, base, update, scan_code)) break;
    } else return null;

    const proof = Proof{ .vertex_source = @intCast(vertex_source), .scan_code = scan_code, .submit_code = submit_code };
    proof.validate(width, height, init) catch return null;
    if (!try match(data, base, scan_code, 0x2c4, true, "7b6fee445f0f4817a31c4737d5c6011821fec63171e58b0ddd7c9e909868d2e9") or
        !try match(data, base, submit_code, 0x754, false, "fde2549815e3244b3ea99b01f1fb94540d200a29d64df19d8674b786d22dd81d"))
        return null;
    return proof;
}

fn installedUpdate(data: []const u8, callback: usize, slot: usize) !?u32 {
    const hi = try ps.readU32(data, callback + slot);
    const lo = try ps.readU32(data, callback + slot + 4);
    if (hi & 0xffff0000 != 0x3c030000 or lo & 0xffff0000 != 0x24630000 or
        try ps.readU32(data, callback + slot + 20) != 0xae23219c) return null;
    const lo_signed: i16 = @bitCast(@as(u16, @truncate(lo)));
    return (hi << 16) +% @as(u32, @bitCast(@as(i32, lo_signed)));
}

fn callsPrimary(data: []const u8, base: u32, update: u32, scan_code: u32) !bool {
    const pc = try ps.toOffset(base, update, data.len);
    // Two scheduler layouts. Verify the +8608 gate and actual JAL,
    // including the native 1F800000 scratch operand in the delay slot.
    for ([_]usize{ 0x278, 0x288 }) |delta| {
        const off = pc + delta;
        const expected = [_]u32{ 0x926221a0, 0, 0x10400007, 0x3c02800d, 0x344234fc, 0x0040f809 };
        for (expected, 0..) |word, i| {
            if (try ps.readU32(data, off + i * 4) != word) break;
        } else {
            const saved = try ps.readU32(data, off + 24);
            const jal = try ps.readU32(data, off + 32);
            if (saved & 0xffff0000 == 0xae220000 and try ps.readU32(data, off + 28) == 0x02602021 and
                jal >> 26 == 3 and target(jal) == scan_code and try ps.readU32(data, off + 36) == 0x3c051f80)
                return true;
        }
    }
    return false;
}

/// Follow the callback's real +8604 replacement, then authenticate the
/// two relocation/scheduling variants of the same 800DA33C frame call.
pub fn certifySecondary(data: []const u8, base: u32, callback_code: u32, layout: wire.Texture) !?wire.secondary_projection.Proof {
    const callback = try ps.toOffset(base, callback_code, data.len);
    for ([_]usize{ 0x50, 0x64 }) |slot| {
        const update = try installedUpdate(data, callback, slot) orelse continue;
        for ([_]struct { delta: u32, size: usize, digest: []const u8 }{
            .{ .delta = 0x2b0, .size = 0x214, .digest = "39c8b7310873e2623e91c83c1f0826eabc93b527e273650ba5b1cef5e6a85b86" },
            .{ .delta = 0x2a0, .size = 0x210, .digest = "70430f7796caed1d8f91c1a6757d196e16bbc22bd91dcb5a32ec3bf393db9a2b" },
        }) |shape| {
            const setup = update +% shape.delta;
            const off = ps.toOffset(base, setup, data.len) catch continue;
            if (shape.size > data.len - off) continue;
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(data[off..][0..shape.size], &digest, .{});
            if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), shape.digest)) continue;
            const proof = wire.secondary_projection.Proof{ .update_code = update, .setup_code = setup };
            proof.validate(layout.width, layout.height, layout.flags) catch return null;
            return proof;
        }
    }
    return null;
}

test "original scan requires full bbox callee and current publisher gate" {
    const a = std.testing.allocator;
    const root = std.testing.environ.getAlloc(a, "SUIKODEN_TEST_S2_ORDINARY_AREAS") catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(root);
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, root, .{});
    defer dir.close(std.testing.io);
    const load = 0x8010dc50;
    const Case = struct { name: []const u8, bg: u32, cb: u32, init: u32, bbox: u32, gate: u32, w: u16, h: u16 };
    for ([_]Case{
        .{ .name = "VB17.BIN", .bg = 0x294ec, .cb = 0x8010f7a4, .init = 0x8011109c, .bbox = 0x801118bc, .gate = 0x8010fab0, .w = 16, .h = 16 },
        .{ .name = "VC02.BIN", .bg = 0x37d28, .cb = 0x8010dc68, .init = 0x80110280, .bbox = 0x80110aa0, .gate = 0x8010df78, .w = 20, .h = 24 },
    }) |c| {
        const bytes = try dir.readFileAlloc(std.testing.io, c.name, a, .limited(1024 * 1024));
        defer a.free(bytes);
        try std.testing.expect((try certify(bytes, load, c.bg, c.cb, c.init, c.w, c.h)) != null);
        const offset = c.bbox + 0x268 - load;
        try std.testing.expectEqual(@as(u32, 0x284200a1), try ps.readU32(bytes, offset));
        bytes[offset] = 0xa0; // +160 instead of the original inclusive +160 via <161
        try std.testing.expectEqual(@as(?Proof, null), try certify(bytes, load, c.bg, c.cb, c.init, c.w, c.h));
        bytes[offset] = 0xa1;
        const gate_offset = c.gate - load;
        try std.testing.expectEqual(@as(u32, 0x926221a0), try ps.readU32(bytes, gate_offset));
        bytes[gate_offset] = 0xa1; // read the adjacent prop bit instead
        try std.testing.expectEqual(@as(?Proof, null), try certify(bytes, load, c.bg, c.cb, c.init, c.w, c.h));
    }
}
