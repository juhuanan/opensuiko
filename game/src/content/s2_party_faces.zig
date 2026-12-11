//! PARTYIN portrait material selection. A present material is not permission
//! to draw: the caller still owns the live worker and presentation.
const std = @import("std");

pub const Material = struct {
    offset: u32,
    packed_bytes: u32,
    sha256: [64]u8,
    palette: u8,
};
pub const Face = union(enum) {
    absent, // original pointer was zero
    unknown, // nonzero pointer could not be authenticated
    present: Material,
};
pub const Row = struct { key: u16, face: Face };
pub const Table = struct {
    rows: []const Row,

    pub fn validate(self: Table) !void {
        if (self.rows.len > 255) return error.InvalidS2PartyFace;
        for (self.rows) |r| switch (r.face) {
            .present => |p| {
                if (p.palette >= 7 or p.packed_bytes < 6 or p.offset == 0)
                    return error.InvalidS2PartyFace;
                if (!digestValid(&p.sha256)) return error.InvalidS2PartyFace;
            },
            .absent, .unknown => {},
        };
    }
};

fn digestValid(digest: []const u8) bool {
    if (digest.len != 64) return false;
    for (digest) |c| if (!std.ascii.isDigit(c) and !(c >= 'a' and c <= 'f')) return false;
    return true;
}

pub const Area = struct {
    id: [4]u8,
    region: u8,
    area: u8,
    lba: u32,
    bytes: u32,
    sha256: [64]u8,
    table: Table,

    pub fn validate(self: Area, region: u8, area: u8, id: []const u8) !void {
        if (region >= 11 or area >= 64 or self.region != region or self.area != area or
            !std.mem.eql(u8, &self.id, id) or !digestValid(&self.sha256) or self.lba == 0 or self.bytes < 24)
            return error.InvalidS2PartyFaceArea;
        const n: u8 = area + 1;
        if (!std.mem.eql(u8, &self.id, &.{ 'V', 'A' + region, '0' + n / 10, '0' + n % 10 }))
            return error.InvalidS2PartyFaceArea;
        try self.table.validate();
        for (self.table.rows) |row| if (row.face == .present) {
            const p = row.face.present;
            if (p.offset > self.bytes or p.packed_bytes > self.bytes - p.offset) return error.InvalidS2PartyFaceArea;
        };
    }

    pub fn matchesSource(self: Area, source: anytype) bool {
        return source.registered and source.region == self.region and source.area == self.area and
            source.lba == self.lba and source.bytes == self.bytes and
            std.mem.eql(u8, source.id, &self.id) and std.mem.eql(u8, source.sha256, &self.sha256);
    }
};

pub const PlayerSlot = union(enum) {
    unknown,
    empty,
    loaded: Row, // the resident object, not the saved active membership
};
pub const Slots = [8]PlayerSlot;
pub const Resolution = union(enum) {
    unknown,
    absent,
    area: struct { row: u8, material: Material },
    player: struct { slot: u3, material: Material },
};

/// Source 8015E7F4. An explicitly observed non-FF selector uses another
/// table and cannot borrow the area CID lookup. Unknown slots are decisive
/// only when reached before the first matching resident PLAY object.
pub fn resolve(override_index: ?u8, table: ?Table, resident: ?Slots, cid: u16) Resolution {
    if ((override_index orelse return .unknown) != 0xff) return .unknown;
    const area = table orelse return .unknown;
    area.validate() catch return .unknown;
    for (area.rows, 0..) |r, i| {
        if (r.key != cid) continue;
        switch (r.face) {
            .unknown => return .unknown,
            .absent => continue,
            .present => |m| return .{ .area = .{ .row = @intCast(i), .material = m } },
        }
    }
    if (cid > 255) return .absent; // PLAY fallback rejects before examining the slots
    for (resident orelse return .unknown, 0..) |slot, i| {
        switch (slot) {
            .unknown => return .unknown,
            .empty => continue,
            .loaded => |r| {
                if (r.key != cid) continue;
                return switch (r.face) {
                    .unknown => .unknown,
                    .absent => .absent, // first matching loaded object wins even with a null +28
                    .present => |m| .{ .player = .{ .slot = @intCast(i), .material = m } },
                };
            },
        }
    }
    return .absent;
}

test "area precedence skips null pointers but a resident PLAY match with null stops" {
    const m: Material = .{ .offset = 4, .packed_bytes = 6, .sha256 = @splat('a'), .palette = 2 };
    const rows = [_]Row{ .{ .key = 80, .face = .absent }, .{ .key = 80, .face = .{ .present = m } } };
    const t: Table = .{ .rows = &rows };
    try std.testing.expectEqual(@as(u8, 1), resolve(0xff, t, null, 80).area.row);
    try std.testing.expect(resolve(null, t, null, 80) == .unknown);
    try std.testing.expect(resolve(0, t, null, 80) == .unknown);
    try std.testing.expect(resolve(0xff, null, @splat(.empty), 80) == .unknown);
    try std.testing.expect(resolve(0xff, .{ .rows = &.{} }, null, 80) == .unknown);
    var slots: Slots = @splat(.empty);
    slots[2] = .{ .loaded = rows[0] };
    slots[4] = .{ .loaded = rows[1] };
    try std.testing.expect(resolve(0xff, .{ .rows = &.{} }, slots, 80) == .absent);
    slots[2] = .unknown;
    try std.testing.expect(resolve(0xff, .{ .rows = &.{} }, slots, 80) == .unknown);
    slots[2] = .empty;
    try std.testing.expectEqual(@as(u3, 4), resolve(0xff, .{ .rows = &.{} }, slots, 80).player.slot);
    try std.testing.expect(resolve(0xff, t, @splat(.empty), 81) == .absent);
}

test "face stamp rejects borrowed source and out-of-extent rows" {
    const Source = struct { id: []const u8, region: u8, area: u8, lba: u32, bytes: u32, registered: bool, sha256: []const u8 };
    var area: Area = .{ .id = "VA01".*, .region = 0, .area = 0, .lba = 42, .bytes = 30, .sha256 = @splat('a'), .table = .{ .rows = &.{} } };
    var source: Source = .{ .id = "VA01", .region = 0, .area = 0, .lba = 42, .bytes = 30, .registered = true, .sha256 = &area.sha256 };
    try area.validate(0, 0, "VA01");
    try std.testing.expect(area.matchesSource(source));
    try std.testing.expectError(error.InvalidS2PartyFaceArea, area.validate(2, 1, "VC02"));
    source.lba += 1;
    try std.testing.expect(!area.matchesSource(source));
    const rows = [_]Row{.{ .key = 80, .face = .{ .present = .{ .offset = 24, .packed_bytes = 7, .sha256 = @splat('a'), .palette = 2 } } }};
    area.table.rows = &rows;
    try std.testing.expectError(error.InvalidS2PartyFaceArea, area.validate(0, 0, "VA01"));
}
