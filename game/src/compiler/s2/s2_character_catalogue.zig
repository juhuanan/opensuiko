//! Normal-campaign source bundle: the same native numeric CID indexes a
//! dictionary, two role-specific PLAY lookups, and independent UI tables.
//! Record the file the original register selects, not a normalized filename.
const std = @import("std");
const catalog = @import("compiler_shared").catalog;
const release = @import("s2_release.zig").north_america_1_0_profile;
const play = @import("s2_play.zig").PlayContainer;
const tablet = @import("s2_tablet_source.zig");
const candidates = @import("s2_roster_sites.zig");
const wire = @import("s2_roster");

const Registry = struct {
    body: []const u8,

    fn open(exe: []const u8) !Registry {
        if (exe.len != release.boot_size or !std.mem.eql(u8, exe[0..8], "PS-X EXE") or try catalog.readU32(exe, 24) != release.boot_load_addr or try catalog.readU32(exe, 28) != exe.len - 2048 or !std.mem.eql(u8, &catalog.sha256Hex(exe), release.boot_sha256)) return error.UnrecognizedS2RosterExecutable;
        const r = Registry{ .body = exe[2048..] };
        // Six normal vs two guest slots. Both helpers walk eight-byte
        // CID/descriptor entries; the saved resource address points at file+4.
        for ([_][2]u32{
            .{ 0x8008f5d4, 0x2a420006 }, .{ 0x8008f5d8, 0x10400007 }, .{ 0x8008f5e0, 0x0c024094 }, .{ 0x8008f5f8, 0x0c0240a8 },
            .{ 0x8008f638, 0x24a30004 }, .{ 0x80090250, 0x3c02800f }, .{ 0x80090254, 0x2443c7b0 }, .{ 0x80090258, 0x8c620004 },
            .{ 0x80090270, 0x14820004 }, .{ 0x80090284, 0x24630008 }, .{ 0x800902a0, 0x3c02800f }, .{ 0x800902a4, 0x2443ca50 },
            .{ 0x800902a8, 0x8c620004 }, .{ 0x800902c0, 0x14820004 }, .{ 0x800902d4, 0x24630008 },
        }) |at| if (try r.word(at[0]) != at[1]) return error.InvalidS2PartyRegistration;
        if (!candidates.recognizes(exe)) return error.InvalidS2RosterDispatch;
        return r;
    }
    fn word(self: Registry, ptr: u32) !u32 {
        if (ptr & 3 != 0) return error.InvalidS2PartyRegistration;
        return catalog.vword(self.body, release.boot_load_addr, ptr);
    }

    fn tableAt(self: Registry, io: std.Io, a: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry, role: wire.Role, addr: u32, out: []wire.Bank) !void {
        var seen = std.StaticBitSet(256).empty;
        for (out, 0..) |*b, i| {
            const row = addr + @as(u32, @intCast(i)) * 8;
            const cid = try self.word(row);
            const descriptor = try self.word(row + 4);
            if (cid == 0 or cid >= 255 or descriptor == 0 or seen.isSet(cid)) return error.InvalidS2PartyRegistration;
            seen.set(cid);
            const size = try self.word(descriptor);
            const lba = try self.word(try std.math.add(u32, descriptor, 4));
            const file = try registeredFile(entries, lba, size);
            const raw = try image.extract(io, a, lba, 36);
            defer a.free(raw);
            if (try play.characterId(raw) != cid) return error.WrongS2PlayCharacter;
            b.* = .{ .role = role, .cid = @intCast(cid), .path = file, .lba = lba, .bytes = size };
        }
        const end = addr + @as(u32, @intCast(out.len)) * 8;
        if (try self.word(end) != 255 or try self.word(end + 4) != 0) return error.InvalidS2PartyRegistration;
    }

    fn table(self: Registry, io: std.Io, a: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry, role: wire.Role, out: []wire.Bank) !void {
        const addr: u32 = if (role == .active) 0x800ec7b0 else 0x800eca50;
        return self.tableAt(io, a, image, entries, role, addr, out);
    }
};

fn registeredFile(entries: []const catalog.CatalogEntry, lba: u32, size: u32) ![]const u8 {
    if (lba == 0 or size < 36) return error.InvalidS2PlayExtent;
    var found: ?[]const u8 = null;
    for (entries) |e| {
        if (e.dir or e.lba != lba or e.size != size) continue;
        if (found != null or !std.mem.startsWith(u8, e.path, "CDROM/120_PLAY/")) return error.InvalidS2PlayExtent;
        found = e.path;
    }
    return found orelse error.InvalidS2PlayExtent;
}
fn fromOriginal(comptime o: tablet.Original) wire.Source {
    return .{ .path = o.path, .lba = @intCast(o.lba), .bytes = @intCast(o.bytes), .sha256 = o.sha256 };
}
pub fn writeForProfile(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: anytype,
    entries: []const catalog.CatalogEntry,
    profile: *const @import("s2_release.zig").Profile,
    exe: []const u8,
    dir: std.Io.Dir,
    scope: []const u8,
    event_sha: []const u8,
    scene_sha: []const u8,
    areas: []const wire.sites.Area,
) ![64]u8 {
    if (profile.id == .north_america_1_0) {
        return write(io, gpa, image, entries, exe, dir, scope, event_sha, scene_sha, areas);
    }
    if (exe.len != profile.boot_size or !std.mem.eql(u8, exe[0..8], "PS-X EXE")) return error.UnrecognizedS2RosterExecutable;
    const reg = Registry{ .body = exe[2048..] };
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const name_entry = try catalog.findEntry(entries, "CDROM/280_GAME/NAME.BIN");
    const stone_entry = try catalog.findEntry(entries, "CDROM/140_HONP/STONE.BIN");
    const tantei_entry = try catalog.findEntry(entries, "CDROM/140_HONP/TANTEI.BIN");
    const name_raw = try image.extract(io, a, name_entry.lba, name_entry.size);
    const stone_raw = try image.extract(io, a, stone_entry.lba, stone_entry.size);
    const tantei_raw = try image.extract(io, a, tantei_entry.lba, tantei_entry.size);

    const row_w: usize = @max(@as(usize, 1), name_raw.len / 180);
    const enc: @import("s2_text.zig").Encoding = switch (profile.text_encoding) {
        .english => .english,
        .european => .european,
        .japanese => .japanese,
    };
    const raw_names = try @import("s2_tables.zig").parseFixedStringsWithEncoding(a, name_raw, row_w, enc);
    const names = try a.alloc([]const u8, 180);
    for (names, 0..) |*dst, idx| {
        if (idx < raw_names.len and raw_names[idx].len > 0) {
            dst.* = raw_names[idx];
        } else if (idx == 0) {
            dst.* = "";
        } else {
            dst.* = try std.fmt.allocPrint(a, "Char#{d}", .{idx});
        }
    }

    var banks: [111]wire.Bank = undefined;
    try reg.tableAt(io, gpa, image, entries, .active, profile.war_table_ram + 0x44, banks[0..83]);
    try reg.tableAt(io, gpa, image, entries, .guest, profile.war_table_ram + 0x2e4, banks[83..]);

    const p = wire.Packet{
        .schema = wire.schema,
        .scope = scope,
        .executable_sha256 = profile.boot_sha256,
        .event_packet_sha256 = event_sha,
        .scene_sources_sha256 = scene_sha,
        .source_files = .{
            .{ .path = name_entry.path, .lba = @intCast(name_entry.lba), .bytes = @intCast(name_entry.size), .sha256 = try a.dupe(u8, &catalog.sha256Hex(name_raw)) },
            .{ .path = stone_entry.path, .lba = @intCast(stone_entry.lba), .bytes = @intCast(stone_entry.size), .sha256 = try a.dupe(u8, &catalog.sha256Hex(stone_raw)) },
            .{ .path = tantei_entry.path, .lba = @intCast(tantei_entry.lba), .bytes = @intCast(tantei_entry.size), .sha256 = try a.dupe(u8, &catalog.sha256Hex(tantei_raw)) },
        },
        .identities = .{ .names = names, .stars = &.{}, .hints = &.{} },
        .play = &banks,
        .areas = areas,
        .coverage = wire.sites.measure(areas),
        .semantics = .source_only,
        .recruitment_conditions = .unbound,
    };
    const bytes = try p.encodeRegional(gpa);
    defer gpa.free(bytes);
    try dir.writeFile(io, .{ .sub_path = "s2_roster.zon", .data = bytes });
    return catalog.sha256Hex(bytes);
}

pub fn write(io: std.Io, gpa: std.mem.Allocator, image: anytype, entries: []const catalog.CatalogEntry, exe: []const u8, dir: std.Io.Dir, scope: []const u8, event_sha: []const u8, scene_sha: []const u8, areas: []const wire.sites.Area) ![64]u8 {
    const reg = try Registry.open(exe);
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const ids = try tablet.load(io, arena.allocator(), image, entries);
    var banks: [111]wire.Bank = undefined;
    try reg.table(io, gpa, image, entries, .active, banks[0..83]);
    try reg.table(io, gpa, image, entries, .guest, banks[83..]);
    const p = wire.Packet{
        .schema = wire.schema,
        .scope = scope,
        .executable_sha256 = release.boot_sha256,
        .event_packet_sha256 = event_sha,
        .scene_sources_sha256 = scene_sha,
        .source_files = .{ fromOriginal(tablet.names_source), fromOriginal(tablet.tablet_source), fromOriginal(tablet.detective_source) },
        .identities = ids,
        .play = &banks,
        .areas = areas,
        .coverage = wire.sites.measure(areas),
        .semantics = .source_only,
        .recruitment_conditions = .unbound,
    };
    const bytes = try p.encode(gpa);
    defer gpa.free(bytes);
    try dir.writeFile(io, .{ .sub_path = "s2_roster.zon", .data = bytes });
    return catalog.sha256Hex(bytes);
}

test "character registry rejects redirected same-size or aliased extents and out-of-range container CIDs" {
    var rows = [_]catalog.CatalogEntry{
        .{ .path = "CDROM/120_PLAY/A.BIN", .size = 120, .lba = 1 },
        .{ .path = "CDROM/120_PLAY/B.BIN", .size = 120, .lba = 2 },
    };
    try std.testing.expectEqualStrings(rows[1].path, try registeredFile(&rows, 2, 120));
    try std.testing.expectError(error.InvalidS2PlayExtent, registeredFile(&rows, 3, 120));
    rows[0].lba = 2;
    try std.testing.expectError(error.InvalidS2PlayExtent, registeredFile(&rows, 2, 120));
    rows[1].path = "CDROM/140_HONP/B.BIN";
    try std.testing.expectError(error.InvalidS2PlayExtent, registeredFile(rows[1..], 2, 120));
    var raw: [36]u8 = @splat(0);
    raw[0] = 4;
    raw[4] = 2;
    try std.testing.expectEqual(@as(u8, 2), try play.characterId(&raw));
    raw[5] = 1;
    try std.testing.expectError(error.InvalidPlayContainer, play.characterId(&raw));
}
