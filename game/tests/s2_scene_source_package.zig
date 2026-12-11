//! Regular S2 producer outputs, read through the strict Journey consumer.
//! Inputs are privately generated packages and retained original overlays.
const std = @import("std");
const content = @import("journey_content");
const boot = @import("journey_boot");
const events = @import("s2_event_runtime");
const zon = @import("zon_load");
const io = std.testing.io;
const a = std.testing.allocator;

fn openInput(key: []const u8) !std.Io.Dir {
    const path = std.testing.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    return std.Io.Dir.cwd().openDir(io, path, .{});
}

const Hold = enum { unregistered_area, invalid_graphics, unbound_world_geometry };
const HeldEvent = struct {
    ordinal: u16,
    offset: usize,
    predicate_offset: usize,
    script_offset: usize,
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
};
const Scene = struct {
    logical: u8,
    graphics: u8,
    offset: usize,
    event_count: usize,
    room_id: ?[]const u8 = null,
    reason: ?Hold = null,
    withheld: []const HeldEvent = &.{},
};
const Overlay = struct {
    id: []const u8,
    registered: bool,
    declared_slots: u8,
    scenes: []const Scene,
};
const Ledger = struct {
    scope: []const u8,
    overlays: []const Overlay,

    fn find(self: Ledger, id: []const u8) !*const Overlay {
        for (self.overlays) |*row| if (std.mem.eql(u8, row.id, id)) return row;
        return error.MissingSourceOverlay;
    }
};

fn loadLedger(dir: std.Io.Dir) !zon.Parsed(Ledger) {
    const bytes = try dir.readFileAlloc(io, "s2_scene_sources.zon", a, .limited(64 * 1024 * 1024));
    defer a.free(bytes);
    // Evidence evolves independently. The actual player package below is
    // read through the strict production Bundle, never this partial wire.
    return zon.parseWire(Ledger, a, bytes, .{ .ignore_unknown_fields = true });
}

fn loadRuntime(dir: std.Io.Dir) !content.Bundle {
    var diagnostic: content.Diagnostic = .{};
    return content.Bundle.loadNative(a, io, dir, &diagnostic) catch |err| {
        std.debug.print("strict package reader: {s}: {s}\n", .{ diagnostic.path, @errorName(err) });
        return err;
    };
}

fn reconcile(registry: Ledger, runtime: *const content.Bundle) !void {
    const packet = runtime.s2_events orelse return error.MissingNativeEvents;
    try std.testing.expect(runtime.data.isSuikoden2());
    var ids: std.StringHashMapUnmanaged(void) = .empty;
    defer ids.deinit(a);
    for (registry.overlays) |overlay| {
        const entry = try ids.getOrPut(a, overlay.id);
        try std.testing.expect(!entry.found_existing);
        try std.testing.expect(overlay.scenes.len <= overlay.declared_slots);
        for (overlay.scenes, 0..) |scene, i| {
            try std.testing.expectEqual(i, scene.logical);
            try std.testing.expect(scene.offset != 0);
            if (scene.room_id) |id| {
                try std.testing.expect(overlay.registered and scene.reason == null and scene.withheld.len == 0);
                _ = runtime.package.roomIndex(id) orelse return error.MissingBoundRuntimeRoom;
                if (scene.event_count != 0) {
                    const room = packet.findRoom(id) orelse return error.MissingBoundRuntimeEvents;
                    try std.testing.expectEqualStrings(overlay.id, room.area_id);
                    try std.testing.expectEqual(scene.logical, room.scene_index);
                    try std.testing.expectEqual(scene.event_count, room.events.len);
                }
            } else {
                const reason = scene.reason orelse return error.MissingWithheldReason;
                if (!overlay.registered) try std.testing.expectEqual(Hold.unregistered_area, reason);
                try std.testing.expectEqual(scene.event_count, scene.withheld.len);
                for (scene.withheld, 0..) |row, ordinal| {
                    try std.testing.expectEqual(ordinal, row.ordinal);
                    try std.testing.expect(row.offset != 0);
                    try std.testing.expect(row.predicate_hex.len % 2 == 0 and row.script_hex.len % 2 == 0);
                }
                for (packet.rooms) |room| {
                    if (std.mem.eql(u8, overlay.id, room.area_id))
                        try std.testing.expect(scene.logical != room.scene_index);
                }
            }
        }
    }
}

fn readInt(comptime T: type, data: []const u8, offset: usize) !T {
    const n = @sizeOf(T);
    if (offset > data.len or data.len - offset < n) return error.BadOriginalWorldPointer;
    return std.mem.readInt(T, data[offset..][0..n], .little);
}
fn ptr(data: []const u8, base: u32, offset: usize) !usize {
    const addr = try readInt(u32, data, offset);
    if (addr < base or addr - base >= data.len) return error.BadOriginalWorldPointer;
    return addr - base;
}
fn hexEqual(encoded: []const u8, raw: []const u8) !void {
    var buffer: [64]u8 = undefined;
    if (encoded.len > buffer.len * 2) return error.ExpectedShortWitness;
    const decoded = try std.fmt.hexToBytes(&buffer, encoded);
    try std.testing.expectEqualSlices(u8, raw, decoded);
}

fn worldWitness(
    dir: std.Io.Dir,
    registry: Ledger,
    runtime: *const content.Bundle,
    name: []const u8,
    base: u32,
    stride: usize,
    ordinal: usize,
    predicate_len: usize,
    script_len: usize,
    dimensions: [2]i32,
) !void {
    var filename: [12]u8 = undefined;
    const source = try dir.readFileAlloc(io, try std.fmt.bufPrint(&filename, "{s}.BIN", .{name}), a, .limited(1024 * 1024));
    defer a.free(source);
    const overlay = try registry.find(name);
    try std.testing.expect(overlay.registered);
    try std.testing.expectEqual(@as(usize, 1), overlay.scenes.len);
    const scene = overlay.scenes[0];
    const hdr = try ptr(source, base, 0);
    const pair = try ptr(source, base, hdr);
    const start = try ptr(source, base, pair);
    try std.testing.expectEqual(stride, pair - start);
    try std.testing.expectEqual(start, scene.offset);
    try std.testing.expectEqual(source[start], scene.graphics);
    const count = try readInt(u16, source, start + @as(usize, if (stride == 20) 8 else 10));
    try std.testing.expectEqual(count, scene.event_count);
    try std.testing.expect(ordinal < count);
    const table = try ptr(source, base, start + stride - 4);
    const row = table + ordinal * 12;
    const pp = try ptr(source, base, row + 4);
    const sp = try ptr(source, base, row + 8);
    const room_id = scene.room_id orelse return error.MissingBoundWorldRoom;
    const room = runtime.package.rooms[runtime.package.roomIndex(room_id) orelse return error.MissingBoundWorldRoom];
    try std.testing.expectEqual(dimensions, [2]i32{ room.width, room.height });
    try std.testing.expectEqual(@as(usize, 0), room.exits.len); // portals remain source VM events
    try std.testing.expect(std.mem.indexOfScalar(u8, room.walkable, '0') != null);
    try std.testing.expect(std.mem.indexOfScalar(u8, room.walkable, '1') != null);
    const packet = runtime.s2_events orelse return error.MissingNativeEvents;
    const ev_room: *const events.RoomEvents = packet.findRoom(room_id) orelse return error.MissingBoundRuntimeEvents;
    try std.testing.expectEqual(@as(u8, 12), ev_room.region);
    const event = ev_room.events[ordinal];
    try std.testing.expectEqual(source[row], event.trigger_mask);
    try std.testing.expect(pp + predicate_len <= source.len and sp + script_len <= source.len);
    try hexEqual(event.predicate_hex, source[pp..][0..predicate_len]);
    try hexEqual(event.script_hex, source[sp..][0..script_len]);
}

test "source scene package: scoped strict runtime reader and source ledger agree" {
    var scoped = try openInput("SUIKODEN_TEST_S2_SCENE_SCOPED");
    defer scoped.close(io);
    var runtime = try loadRuntime(scoped);
    defer runtime.deinit();
    const ledger = try loadLedger(scoped);
    defer ledger.deinit();
    try std.testing.expect(ledger.value.overlays.len > 0 and ledger.value.overlays.len < 244);
    try reconcile(ledger.value, &runtime);
    const parsed_seed = try boot.loadSeedForJourney(a, io, scoped, runtime.package, runtime.data);
    defer parsed_seed.deinit();
}

test "source scene package: all native overlays, WA staging and facing-owned compact WF routes" {
    var full = try openInput("SUIKODEN_TEST_S2_SCENE_FULL");
    defer full.close(io);
    var originals = try openInput("SUIKODEN_TEST_S2_WORLD_ORIGINALS");
    defer originals.close(io);
    var runtime = try loadRuntime(full);
    defer runtime.deinit();
    const ledger = try loadLedger(full);
    defer ledger.deinit();
    try std.testing.expectEqualStrings("all", ledger.value.scope);
    try std.testing.expectEqual(@as(usize, 244), ledger.value.overlays.len);
    try reconcile(ledger.value, &runtime);

    for ([_][]const u8{ "VH13", "VH14", "VH15", "VH16", "VH17" }) |id| {
        const held = try ledger.value.find(id);
        try std.testing.expect(!held.registered and held.scenes.len > 0);
        for (held.scenes) |scene| try std.testing.expectEqual(@as(?Hold, .unregistered_area), scene.reason);
    }
    const short = try ledger.value.find("VJ14");
    try std.testing.expectEqual(@as(u8, 2), short.declared_slots);
    try std.testing.expectEqual(@as(usize, 1), short.scenes.len);
    const remap = try ledger.value.find("VE12");
    try std.testing.expectEqual(@as(u8, 0), remap.scenes[0].logical);
    try std.testing.expectEqual(@as(u8, 4), remap.scenes[0].graphics);
    try std.testing.expectEqualStrings("ve12_room_0", remap.scenes[0].room_id orelse return error.MissingBoundGeometry);
    const index = runtime.package.roomIndex("ve12_room_0") orelse return error.MissingBoundGeometry;
    try std.testing.expectEqualStrings("field/ve12_room_4.png", runtime.package.rooms[index].scenery_atlas orelse return error.MissingBoundGeometry);
    // WA row 7 stages a world portal in a parallel script; WF row 3
    // gates a distinct 20 transfer on original 09 facing. Both must be
    // bytes from the proper source rows, not synthesized room exits.
    try worldWitness(originals, ledger.value, &runtime, "WA", 0x8015dc50, 24, 7, 7, 6, .{ 1280, 1440 });
    try worldWitness(originals, ledger.value, &runtime, "WF", 0x80179800, 20, 3, 9, 7, .{ 1920, 1920 });
}

test "source scene package: canonical seed unchanged across regular export" {
    var full = try openInput("SUIKODEN_TEST_S2_SCENE_FULL");
    defer full.close(io);
    var prior = try openInput("SUIKODEN_TEST_S2_SCENE_PRIOR_RETAIL");
    defer prior.close(io);
    var runtime = try loadRuntime(full);
    defer runtime.deinit();
    try std.testing.expect(runtime.s2_retail_start_origin);
    const seed = try boot.loadSeedForJourney(a, io, full, runtime.package, runtime.data);
    defer seed.deinit();
    const actual = try full.readFileAlloc(io, "new_game.zon", a, .limited(256 * 1024));
    defer a.free(actual);
    const expected = try prior.readFileAlloc(io, "new_game.zon", a, .limited(256 * 1024));
    defer a.free(expected);
    try std.testing.expectEqualSlices(u8, expected, actual);
}
