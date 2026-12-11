//! US field A46 names a live address, not a module ID. A callsite, a
//! registered extent and a completed read are three different facts.
const std = @import("std");
const isa = @import("s2_field_isa");
const eq = std.mem.eql;

pub const material = @import("s2_program_material.zig");
pub const party_in = @import("s2_party_in.zig");

pub const Call = struct {
    room_id: []const u8,
    event: u16,
    pc: u32,
    buffer: u8, // keep the original 1 vs 2 even though they select the same bank
    mode: u8,

    pub fn bank(c: Call) !u1 {
        return switch (c.buffer) {
            0 => 0,
            1, 2 => 1,
            else => error.UnboundS2CallBank,
        };
    }
    /// B==1 selects phase 50; everything else selects phase 56. Both
    /// initialize a handle and later poll the *current* registered worker.
    pub fn phase(c: Call) u8 {
        return if (c.mode == 1) 0x32 else 0x38;
    }
    pub fn same(c: Call, b: Call) bool {
        return c.event == b.event and c.pc == b.pc and c.buffer == b.buffer and c.mode == b.mode and eq(u8, c.room_id, b.room_id);
    }
    pub fn matches(c: Call, script: []const u8) bool {
        const n = @as(usize, c.pc);
        if (script.len % 2 != 0 or n > script.len / 2 or script.len / 2 - n < 3) return false;
        var raw: [3]u8 = undefined;
        const op = std.fmt.hexToBytes(&raw, script[n * 2 ..][0..6]) catch return false;
        return op[0] == 0x46 and op[1] == c.buffer and op[2] == c.mode;
    }
};

/// Receives only a bounded site from the shared field ISA walker.
pub fn lower(room: []const u8, event: u16, raw: []const u8, pc: usize, w: isa.width.Width, edge: isa.Edge) ?Call {
    if (edge != .ordinary or w != .exact or w.exact != 2 or pc >= raw.len or raw.len - pc < 3 or raw[pc] != 0x46) return null;
    return .{ .room_id = room, .event = event, .pc = @intCast(pc), .buffer = raw[pc + 1], .mode = raw[pc + 2] };
}
/// Checked relocations, not callable machine code or a successful outcome.
/// Both PCs are byte offsets in this exact resource's selected load bank.
pub const PartyProgram = struct { bank: u1, constructor: u32, update: u32, handle_bytes: u16 };
pub const Resource = struct {
    selector: u8,
    file: []const u8,
    lba: u32,
    size: u32,
    sha256: [64]u8,
    first_word: u32,
    family: ?PartyProgram = null,
    pub fn verifiedBytes(r: *const Resource, lba: u32, raw: []const u8) bool {
        if (r.lba != lba or raw.len != r.size or raw.len < 4 or std.mem.readInt(u32, raw[0..4], .little) != r.first_word) return false;
        var out: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(raw, &out, .{});
        return eq(u8, &r.sha256, &std.fmt.bytesToHex(out, .lower));
    }
};
pub const Registry = struct {
    /// The entire 80-entry region-13 table also includes non-program data.
    /// A matching header word is not evidence that a resource is callable.
    resources: []const Resource,
    sites: []const Call,
    setup_sha256: ?[64]u8 = null,
    party_in: ?party_in.Packet = null,
    pub fn at(r: *const Registry, room: []const u8, event: u16, pc: usize) ?*const Call {
        for (r.sites) |*c| if (c.event == event and c.pc == pc and eq(u8, c.room_id, room)) return c;
        return null;
    }
    pub fn resource(r: *const Registry, selector: u8) ?*const Resource {
        return if (selector < r.resources.len and r.resources[selector].selector == selector) &r.resources[selector] else null;
    }
    pub fn validate(r: *const Registry) !void {
        if (r.sites.len == 0) return error.InvalidS2CallRegistry;
        if (r.setup_sha256) |claim| if (!eq(u8, &claim, material.retail_stamp)) return error.InvalidS2CallRegistry;
        try validateResources(r.resources);
        if (r.party_in) |*p| {
            if (r.setup_sha256 == null) return error.InvalidS2CallRegistry;
            try p.validate(r.resources);
        }
    }
};

pub fn validateResources(resources: []const Resource) !void {
    if (resources.len != 80) return error.InvalidS2CallRegistry;
    var h = std.crypto.hash.sha2.Sha256.init(.{});
    for (resources, 0..) |p, n| {
        if (p.selector != n or p.lba == 0 or p.size < 4 or p.file.len == 0 or p.file.len > 128) return error.InvalidS2CallRegistry;
        h.update(&.{p.selector});
        for ([_]u32{ p.lba, p.size, p.first_word }) |word| {
            var tmp: [4]u8 = undefined;
            std.mem.writeInt(u32, &tmp, word, .little);
            h.update(&tmp);
        }
        h.update(&p.sha256);
        h.update(p.file);
        h.update(&.{0});
        // The only authorized semantic projection is the independently
        // verified pair. No executable address can be promoted by editing
        // a name, recomputing an internal hash, or attaching a fake role.
        if (n == 27 or n == 28) {
            const f = p.family orelse return error.InvalidS2CallRegistry;
            if (f.bank != @intFromBool(n == 28) or f.constructor != 0x2c8 or f.update != 0x12d8 or f.handle_bytes != 172) return error.InvalidS2CallRegistry;
        } else if (p.family != null) return error.InvalidS2CallRegistry;
    }
    // All 80 independently re-read original ISO extents, in the SLUS table's order.
    if (!eq(u8, &std.fmt.bytesToHex(h.finalResult(), .lower), "0216cd9124eea92a0a4adbd4e2959cc80f43c7c69b9aee8d0feafefe950b1871")) return error.InvalidS2CallRegistry;
}

test "A46 physical bank, source operands, manager phase and dynamic effect are not interchangeable" {
    const t = std.testing;
    const src = [_]u8{ 0x46, 2, 0, 0xff, 0xfe };
    const c = lower("s", 1, &src, 0, .{ .exact = 2 }, .ordinary).?;
    try t.expect(try c.bank() == 1 and c.phase() == 0x38 and c.matches("460200fffe"));
    try t.expect(!c.matches("460100fffe") and !c.matches("4602") and lower("s", 1, &src, 0, .truncated, .ordinary) == null);
    var changed = c;
    changed.buffer = 0;
    changed.mode = 1;
    try t.expect(try changed.bank() == 0 and changed.phase() == 0x32 and !changed.same(c));
    changed.buffer = 255;
    changed.mode = 2;
    try t.expectError(error.UnboundS2CallBank, changed.bank());
    try t.expect(changed.phase() == 0x38);
}
