//! Portrait and tablet layout constants, semantic atlas resolver, and HQ consumers.
//! Disc/RAM provenance tables live in `tests/package_host/frontiers_provenance.zig`.
const std = @import("std");
const hq = @import("hq");
const hq_services = hq.services;
const hq_tablet = hq.tablet;

pub const data = struct {
    pub const schema = "suikoden-frontiers/1";
    pub const version = "frontiers.1";

    pub const face_page_bytes: u32 = 16384;
    pub const face_quadrant: u16 = 64;
    pub const face_page_count: u8 = 27;
    pub const tablet_entry_count: u8 = 108;
    pub const tablet_cells_per_page: u8 = 4;
};

pub const entry = struct {
    pub const Resource = enum { tablet, warehouse };

    pub const Room = enum {
        castle_vb5b1,
        area_c_vc2,
        area_g_vg1,

        pub fn isCastle(self: Room) bool {
            return self == .castle_vb5b1;
        }
    };

    pub const FaceResource = struct {
        page: u8,
        cell: u8,
        x: u16,
        y: u16,
        width: u16,
        height: u16,
        portrait_index: u8,
    };

    /// Map a portrait index to its 27-page atlas page and 64x64 quadrant.
    pub fn faceResource(portrait_index: u8) ?FaceResource {
        const page = portrait_index >> 2;
        const cell = portrait_index & 3;
        if (page >= data.face_page_count) return null;
        return .{
            .page = page,
            .cell = cell,
            .x = @as(u16, cell & 1) * data.face_quadrant,
            .y = @as(u16, cell >> 1) * data.face_quadrant,
            .width = data.face_quadrant,
            .height = data.face_quadrant,
            .portrait_index = portrait_index,
        };
    }
};

pub const Portrait = entry.FaceResource;

pub const TabletSession = struct {
    view: hq_tablet.View,

    pub fn portrait(self: *const TabletSession, tablet_entry: u8) ?Portrait {
        const reveal = self.view.reveal(tablet_entry) orelse return null;
        return entry.faceResource(reveal.portrait_index);
    }

    pub fn listed(self: *const TabletSession) u16 {
        return self.view.listedCount();
    }
};

pub fn tablet(flags: [data.tablet_entry_count]u8) !TabletSession {
    return .{ .view = hq_tablet.loadView(flags) };
}

pub const WarehouseError = error{
    UnknownRoom,
    UnknownOverlay,
    WrongOverlay,
};

pub fn warehouse(
    packet: *const hq_services.Packet,
    room: entry.Room,
    access: hq_services.Access,
    revision: u64,
) WarehouseError!hq_services.OpenResult {
    if (room.isCastle()) return error.UnknownRoom;
    const overlay = findWarehouseOverlay(packet) orelse return error.UnknownOverlay;
    if (overlay.canonical) return error.WrongOverlay;
    return hq_services.openOverlay(packet, overlay.id, access, revision);
}

fn findWarehouseOverlay(packet: *const hq_services.Packet) ?hq_services.OverlayEntry {
    for (packet.overlay_entries) |row| {
        if (row.service == .warehouse) return row;
    }
    return null;
}

test "portrait identity resolves into the 27-page atlas" {
    const first = entry.faceResource(0).?;
    try std.testing.expectEqual(@as(u8, 0), first.page);
    try std.testing.expectEqual(@as(u8, 0), first.cell);
    try std.testing.expectEqual(@as(u16, 0), first.x);
    try std.testing.expectEqual(@as(u16, 0), first.y);
    const lower_left = entry.faceResource(6).?;
    try std.testing.expectEqual(@as(u8, 1), lower_left.page);
    try std.testing.expectEqual(@as(u8, 2), lower_left.cell);
    try std.testing.expectEqual(@as(u16, 0), lower_left.x);
    try std.testing.expectEqual(@as(u16, 64), lower_left.y);
    try std.testing.expectEqual(@as(u8, 6), lower_left.portrait_index);
    try std.testing.expect(entry.faceResource(108) == null);
}

test "tablet session joins hq_tablet reveal to the 27-page atlas" {
    var flags: [data.tablet_entry_count]u8 = @splat(0x01);
    const session = try tablet(flags);
    const hero = session.portrait(0).?;
    try std.testing.expectEqual(@as(u8, 0), hero.page);
    try std.testing.expectEqual(@as(u8, 0), hero.cell);
    try std.testing.expectEqual(@as(u8, 0), hero.portrait_index);
    try std.testing.expectEqual(@as(u16, 64), hero.width);
    // An unrecruited roster hides the row: hq_tablet's reveal gate, not this pack's.
    flags = @splat(0);
    const hidden = try tablet(flags);
    try std.testing.expect(hidden.portrait(0) == null);
}
