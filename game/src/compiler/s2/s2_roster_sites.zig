//! Native authored argument staging plus adjacent request. No recruit/slot
//! mutation, pending module owner, or saved-status inference.
const std = @import("std");
const wire = @import("s2_roster_sites");
const opcode = @import("s2_opcode_coverage.zig");
const identity = @import("compiler_shared").identity;

pub const Collector = struct {
    areas: std.ArrayList(wire.Area) = .empty,

    pub fn observe(self: *Collector, a: std.mem.Allocator, overlay: anytype, raw: []const u8, calls: []const opcode.RosterCall) !void {
        const sites = try a.alloc(wire.Site, calls.len);
        for (calls, sites) |c, *out| {
            const start = @as(usize, c.script_offset) + c.pc;
            if (start > raw.len or c.bytes > raw.len - start) return error.BadS2RosterScript;
            const bytes = raw[start..][0..c.bytes];
            if (!std.mem.eql(u8, &identity.sha256Hex(bytes), &c.sha256)) return error.BadS2RosterScript;
            const scene = for (overlay.scenes) |s| {
                if (s.logical == c.scene) break s;
            } else return error.BadS2RosterScript;
            if (c.event >= scene.event_count) return error.BadS2RosterScript;
            const hex = try a.alloc(u8, bytes.len * 2);
            for (bytes, 0..) |b, i| hex[i * 2 ..][0..2].* = std.fmt.bytesToHex([_]u8{b}, .lower);
            _ = try wire.decode(hex);
            out.* = .{ .scene = c.scene, .event = c.event, .pc = c.pc, .script_offset = c.script_offset, .room_id = scene.room_id, .instruction_hex = hex };
        }
        try self.areas.append(a, .{ .id = overlay.id, .region = overlay.region, .area = overlay.area, .lba = @intCast(overlay.lba), .bytes = @intCast(overlay.bytes), .sha256 = overlay.sha256, .sites = sites });
    }
};

/// A70's byte-copy and A46's staged pointer/state selection are resident
/// source authority. This says nothing about which module was in a buffer.
pub fn recognizes(exe: []const u8) bool {
    if (exe.len < 2048 or !std.mem.eql(u8, exe[0..8], "PS-X EXE")) return false;
    const load = std.mem.readInt(u32, exe[24..28], .little);
    for (checks) |c| {
        if (c[0] < load) return false;
        const off = 2048 + @as(usize, c[0] - load);
        if (off > exe.len or exe.len - off < 4 or std.mem.readInt(u32, exe[off..][0..4], .little) != c[1]) return false;
    }
    return true;
}

const checks = [_][2]u32{
    .{ 0x800ecbb0 + 0x70 * 4, 0x800a017c },
    .{ 0x800ecbb0 + 0x46 * 4, 0x800a0ac8 },
    .{ 0x800a01a0, 0x246812ca },
    .{ 0x800a01c4, 0xa0830000 },
    .{ 0x800a0b34, 0x3c078011 },
    .{ 0x800a0b38, 0x8ce7dc50 },
    .{ 0x800a0b54, 0x3c078016 },
    .{ 0x800a0b58, 0x8ce7dc50 },
    .{ 0x800a0b68, 0x14a20002 },
    .{ 0x800a0b6c, 0x24020038 },
    .{ 0x800a0b70, 0x24020032 },
    .{ 0x800a0b74, 0xa0c20000 },
};

test "US resident roster dispatch checks cover both stage addresses and state byte" {
    const a = std.testing.allocator;
    const load: u32 = 0x8006d800;
    const size = 2048 + 0x800ecd80 - load;
    const exe = try a.alloc(u8, size);
    defer a.free(exe);
    @memset(exe, 0);
    @memcpy(exe[0..8], "PS-X EXE");
    std.mem.writeInt(u32, exe[24..28], load, .little);
    for (checks) |c| {
        const off = 2048 + @as(usize, c[0] - load);
        std.mem.writeInt(u32, exe[off..][0..4], c[1], .little);
    }
    try std.testing.expect(recognizes(exe));
    exe[2048 + (0x800a0b70 - load)] ^= 1;
    try std.testing.expect(!recognizes(exe));
    try std.testing.expect(!recognizes(exe[0..2047]));
}
