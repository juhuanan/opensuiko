//! Original static field draw-source observations. These do not represent
//! live actor readiness, a field callback, or permission to spend a draw.
const std = @import("std");

pub const descriptor_bytes: u32 = 24;
pub const actor_bytes: u32 = 20;
pub const first_area_slot: u16 = 8;

pub const Candidate = struct {
    slot: u16,
    descriptor_offset: u32,
    cid: u16,
    initial_active: u8,
    mode: u8,
    flags: u16, // original row+8, initial live actor+20
    facing_raw: u8, // original type1 row+4, initial live actor+6

    pub fn facing(self: Candidate) ?u2 {
        return std.math.cast(u2, self.facing_raw);
    }
};

pub const Room = struct {
    scene_index: u8,
    scene_offset: u32,
    actors_offset: ?u32,
    actor_count: u8,
    flags: u16,
    encounter_min: u16,
    encounter_threshold: u16,
    encounter_selector: u8,
    /// SHA of the 24 descriptor bytes followed by every original actor row
    /// in physical order. Overlay identity/qualification is separate.
    source_sha256: [64]u8,
    candidates: []const Candidate,

    pub fn validate(self: Room, overlay_bytes: u32) !void {
        if (self.scene_index >= 64 or self.scene_offset < 4 or self.scene_offset > overlay_bytes or
            descriptor_bytes > overlay_bytes - self.scene_offset)
            return error.InvalidS2FieldRandomSource;
        for (self.source_sha256) |c|
            if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return error.InvalidS2FieldRandomSource;
        if (self.actor_count == 0) {
            if (self.actors_offset != null or self.candidates.len != 0) return error.InvalidS2FieldRandomSource;
            return;
        }
        const start = self.actors_offset orelse return error.InvalidS2FieldRandomSource;
        const bytes: u32 = @as(u32, self.actor_count) * actor_bytes;
        if (start < 4 or start > overlay_bytes or bytes > overlay_bytes - start or self.candidates.len > self.actor_count)
            return error.InvalidS2FieldRandomSource;
        if (start < self.scene_offset + descriptor_bytes and self.scene_offset < start + bytes)
            return error.InvalidS2FieldRandomSource;
        var prev: u16 = first_area_slot - 1;
        for (self.candidates) |row| {
            if (row.slot <= prev or row.slot >= first_area_slot + @as(u16, self.actor_count) or
                (row.mode != 1 and row.mode != 2) or row.descriptor_offset != start + @as(u32, row.slot - first_area_slot) * actor_bytes)
                return error.InvalidS2FieldRandomSource;
            prev = row.slot;
        }
    }

    /// Canonical normalized contract for the original scene-source ledger.
    /// All integers are written explicitly in LE; slices and struct padding
    /// never contribute. The address is rechecked separately by the owner.
    pub fn bindingDigest(self: Room) [64]u8 {
        var h = Hash.init(.{});
        h.update("suikoden2-field-random-room/1\x00");
        int(&h, u8, self.scene_index);
        int(&h, u32, self.scene_offset);
        int(&h, u8, @intFromBool(self.actors_offset != null));
        int(&h, u32, self.actors_offset orelse 0);
        int(&h, u8, self.actor_count);
        int(&h, u16, self.flags);
        int(&h, u16, self.encounter_min);
        int(&h, u16, self.encounter_threshold);
        int(&h, u8, self.encounter_selector);
        h.update(&self.source_sha256);
        int(&h, u64, @intCast(self.candidates.len));
        for (self.candidates) |c| {
            int(&h, u16, c.slot);
            int(&h, u32, c.descriptor_offset);
            int(&h, u16, c.cid);
            int(&h, u8, c.initial_active);
            int(&h, u8, c.mode);
            int(&h, u16, c.flags);
            int(&h, u8, c.facing_raw);
        }
        return std.fmt.bytesToHex(h.finalResult(), .lower);
    }

    /// Missing here means only no matching *authored* type1/mode1-or-2
    /// row. Party slots, runtime changes, and absent source stay unknown.
    pub fn candidate(self: *const Room, slot: u16) ?*const Candidate {
        for (self.candidates) |*row| {
            if (row.slot == slot) return row;
            if (row.slot > slot) break;
        }
        return null;
    }
};

/// Verify the complete original area ledger, including physical scenes
/// whose geometry could not be emitted. A hash of a forged event packet
/// and a matching forged ledger still cannot change the built-in area seal.
pub fn verifyArea(region: u8, area: u8, scenes: anytype) !void {
    if (region >= 11 or area >= 64 or scenes.len > 64) return error.S2FieldRandomAreaSealMismatch;
    var hash = Hash.init(.{});
    hash.update("suikoden2-field-random-area/1\x00");
    for (scenes, 0..) |scene, i| {
        if (scene.logical != i) return error.S2FieldRandomAreaSealMismatch;
        const binding = scene.random_binding orelse return error.S2FieldRandomAreaSealMismatch;
        const ascii: []const u8 = binding[0..];
        if (ascii.len != 64) return error.S2FieldRandomAreaSealMismatch;
        for (ascii) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f'))
            return error.S2FieldRandomAreaSealMismatch;
        hash.update(ascii);
    }
    if (!@import("s2_field_random_seals.zig").matches(region, area, hash.finalResult()))
        return error.S2FieldRandomAreaSealMismatch;
}

const Hash = std.crypto.hash.sha2.Sha256;
fn int(hash: *Hash, comptime T: type, v: T) void {
    var bytes: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &bytes, v, .little);
    hash.update(&bytes);
}

test "full source count, sparse ordered native slots and wrong-row negatives" {
    const t = std.testing;
    var rows = [_]Candidate{ .{ .slot = 9, .descriptor_offset = 220, .cid = 3, .initial_active = 1, .mode = 1, .flags = 3, .facing_raw = 3 }, .{ .slot = 262, .descriptor_offset = 5280, .cid = 65000, .initial_active = 2, .mode = 2, .flags = 1, .facing_raw = 0xff } };
    const room: Room = .{
        .scene_index = 3,
        .scene_offset = 32,
        .actors_offset = 200,
        .actor_count = 255,
        .flags = 0x4000,
        .encounter_min = 0,
        .encounter_threshold = 0,
        .encounter_selector = 0,
        .source_sha256 = @splat('a'),
        .candidates = &rows,
    };
    try room.validate(5300);
    try t.expect(room.candidate(1) == null and room.candidate(8) == null);
    try t.expectEqual(@as(u16, 65000), room.candidate(262).?.cid);
    try t.expect(room.candidate(262).?.facing() == null);
    try t.expectError(error.InvalidS2FieldRandomSource, room.validate(5299));
    const stamp = room.bindingDigest();
    const copy = rows;
    var scoring = room;
    scoring.candidates = &copy;
    try t.expectEqual(stamp, scoring.bindingDigest());
    scoring.flags ^= 0x4000;
    try t.expect(!std.mem.eql(u8, &stamp, &scoring.bindingDigest()));
    rows[1].descriptor_offset += 1;
    try t.expectError(error.InvalidS2FieldRandomSource, room.validate(5300));
    try t.expect(!std.mem.eql(u8, &stamp, &room.bindingDigest()));
}

test "known VA01 area seal rejects changed, dropped, crossed or mixed scene bindings" {
    const t = std.testing;
    const row = struct { logical: u8, random_binding: ?[64]u8 };
    const actual = [_]row{
        .{ .logical = 0, .random_binding = "3e03791bf8878502fe00cc64956375858de4b11940f0ec7723d0c1eb276c4493".* },
        .{ .logical = 1, .random_binding = "72d236daec19cc29e6a1c5f3db81a9131765f8d62e11797fab2e6f111c6216fb".* },
        .{ .logical = 2, .random_binding = "d4fdb9512b5b14c2a62fdf951e98a7519ef24fcb9aa20852f7172caca033f597".* },
        .{ .logical = 3, .random_binding = "6bbbd13517ce014158e4ea64170183b37c8383d51dacb03842495a4cc9b8c78c".* },
    };
    try verifyArea(0, 0, &actual);
    try t.expectError(error.S2FieldRandomAreaSealMismatch, verifyArea(3, 4, &actual));
    try t.expectError(error.S2FieldRandomAreaSealMismatch, verifyArea(11, 0, &actual));
    try t.expectError(error.S2FieldRandomAreaSealMismatch, verifyArea(0, 0, actual[0..3]));
    var changed = actual;
    changed[2].random_binding = actual[1].random_binding;
    try t.expectError(error.S2FieldRandomAreaSealMismatch, verifyArea(0, 0, &changed));
    changed = actual;
    changed[1].random_binding = null;
    try t.expectError(error.S2FieldRandomAreaSealMismatch, verifyArea(0, 0, &changed));
    changed = actual;
    std.mem.swap(row, &changed[0], &changed[1]);
    try t.expectError(error.S2FieldRandomAreaSealMismatch, verifyArea(0, 0, &changed));
}
