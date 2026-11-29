//! Disc-derived Viki destination rows and Blinking Mirror castle landings.
//! This module neither exposes services in rooms nor executes travel.
const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const items = @import("items.zig");
const points = @import("world_points.zig");
const text = @import("text.zig");
const nav = @import("world_navigation.zig");

const count = 37;
const overlay_base = 0x80010000;
const main_sha = "439a166609dab8cde26249bd7661a835e4d55e79bb37a964761c981524e89d95";
pub const stages = [_]struct { path: []const u8, sha256: []const u8, records: usize, labels: usize }{
    .{ .path = "DATA/02_AREA.B/VB5CG.BIN", .sha256 = "b63e405d4b6444e00ffd0b0b1401fbb0c1e1f760f1aa600b7d64d3804ba5e522", .records = 474108, .labels = 474796 },
    .{ .path = "DATA/02_AREA.B/VB5AG.BIN", .sha256 = "23713bd10a536e6ac0cbf0832e9bcd80af64fc27b690da973a216caa9f2dd52d", .records = 306560, .labels = 307248 },
    .{ .path = "DATA/02_AREA.B/VB5BG.BIN", .sha256 = "56d1141be45b06517f92d8f6da3c5db4a7d6b8f58a79c2c2444f26aaa190f8d9", .records = 303184, .labels = 303872 },
};

const Spawn = struct { x: u16, y: u16 };
pub const Arrival = struct {
    area: []const u8,
    area_lba: u64,
    area_size: u64,
    area_sha256: []const u8,
    room: u8,
    source_spawn: Spawn,
    spawn: Spawn,
};

pub const Viki = struct {
    source_order: u8,
    name: []const u8,
    scenario_byte: u8,
    mask: u8,
    region: u8,
    point: u8,
    world_camera: Spawn,
    arrival: Arrival,
};

pub const MirrorTier = struct {
    tier: u8,
    area_index: u8,
    region: u8,
    arrival: Arrival,
};

pub const Catalogue = struct {
    viki: [count]Viki,
    mirror_tiers: [5]MirrorTier,
    mirror_required_world_mode: u8,
};

const Record = struct { flag: u8, mask: u8, region: u8, point: u8 };

fn record(bytes: []const u8) !Record {
    if (bytes.len < 4) return error.TruncatedVikiRecord;
    if (bytes[0] >= 240 or @popCount(bytes[1]) != 1 or bytes[2] >= 12)
        return error.InvalidVikiRecord;
    return .{ .flag = bytes[0], .mask = bytes[1], .region = bytes[2], .point = bytes[3] };
}

fn label(arena: std.mem.Allocator, data: []const u8, pointer_offset: usize) ![]const u8 {
    const offset = try catalog.toOffset(overlay_base, try catalog.readU32(data, pointer_offset), data.len);
    if (data.len - offset < 128) return error.TruncatedVikiLabel;
    const bounded = data[offset..][0..128];
    const end = std.mem.indexOfScalar(u8, bounded, 0) orelse return error.UnterminatedVikiLabel;
    if (end == 0) return error.InvalidVikiLabel;
    for (bounded[0..end]) |byte| if (!text.isTextByte(byte)) return error.InvalidVikiLabel;
    return text.decodeText(arena, bounded[0..end], 0);
}

fn resolveArrival(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, arrivals: *std.StringHashMapUnmanaged([]const u8), file: catalog.CatalogEntry, room: u8, spawn: Spawn) !Arrival {
    const entry = try arrivals.getOrPut(arena, file.path);
    if (!entry.found_existing) {
        const raw = try image.extract(io, arena, file.lba, file.size);
        defer arena.free(raw);
        entry.value_ptr.* = try arena.dupe(u8, &catalog.sha256Hex(raw));
    }
    return .{
        .area = file.path,
        .area_lba = file.lba,
        .area_size = file.size,
        .area_sha256 = entry.value_ptr.*,
        .room = room,
        .source_spawn = spawn,
        .spawn = .{ .x = spawn.x * nav.package_cell_pixels, .y = spawn.y * nav.package_cell_pixels },
    };
}

pub fn compile(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) !Catalogue {
    const main = try catalog.loadMain(io, arena, image, entries);
    if (!std.mem.eql(u8, &main.file_sha256, main_sha)) return error.UnsupportedTeleportMain;
    const dirs = try points.decode(arena, main.body, entries);
    const primary_bytes = try loadStage(io, arena, image, entries, 0);
    const primary_table = primary_bytes[stages[0].records..][0 .. count * 4];
    var names: [count][]const u8 = undefined;
    for (&names, 0..) |*name, i| name.* = try label(arena, primary_bytes, stages[0].labels + 4 * i);
    for (1..stages.len) |i| {
        const witness = try loadStage(io, arena, image, entries, i);
        if (!std.mem.eql(u8, primary_table, witness[stages[i].records..][0 .. count * 4])) return error.VikiWitnessMismatch;
        for (names, 0..) |name, n| {
            if (!std.mem.eql(u8, name, try label(arena, witness, stages[i].labels + 4 * n))) return error.VikiWitnessMismatch;
        }
    }
    var hashes: std.StringHashMapUnmanaged([]const u8) = .empty;
    var result: Catalogue = undefined;
    for (&result.viki, names, 0..) |*output, name, i| {
        const raw = try record(primary_table[4 * i ..]);
        const directory = dirs[raw.region];
        if (raw.point >= directory.points.len or raw.point >= directory.field_sources.len) return error.InvalidVikiDestination;
        const file = directory.field_sources[raw.point] orelse return error.InvalidVikiDestination;
        const point = directory.points[raw.point];
        output.* = .{
            .source_order = @intCast(i),
            .name = name,
            .scenario_byte = raw.flag,
            .mask = raw.mask,
            .region = raw.region,
            .point = raw.point,
            .world_camera = .{ .x = point.camera.column, .y = point.camera.row + 2 },
            .arrival = try resolveArrival(io, arena, image, &hashes, file, point.room_number, .{
                .x = point.spawn_half_cells.x,
                .y = point.spawn_half_cells.y,
            }),
        };
    }

    const base = items.main_base;
    const mirror_region = try pinnedImmediate(main.body, 0x80128d40, 0x34020001);
    const x = try pinnedImmediate(main.body, 0x80128d80, 0x3402000e);
    const y = try pinnedImmediate(main.body, 0x80128d88, 0x3402000f);
    result.mirror_required_world_mode = try pinnedImmediate(main.body, 0x800d13c0, 0x34020001);
    // The castle return driver deliberately uses area index 128 for tier 0,
    // past the physical region-B walking-point table. Do not look it up as
    // an ordinary world-point slot.
    const region_table = try catalog.vword(main.body, base, 0x8016f67c + 4 * @as(u32, mirror_region));
    for (&result.mirror_tiers, 0..) |*tier, i| {
        const index = try catalog.vbyte(main.body, base, 0x8016f3af + @as(u32, @intCast(i)));
        const descriptor = try catalog.vword(main.body, base, region_table + 4 * @as(u32, index));
        const file = try points.resolveMasterDescriptor(main.body, entries, descriptor);
        tier.* = .{
            .tier = @intCast(i),
            .area_index = index,
            .region = mirror_region,
            .arrival = try resolveArrival(io, arena, image, &hashes, file, 2, .{ .x = x, .y = y }),
        };
    }
    return result;
}

fn loadStage(io: std.Io, arena: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry, index: usize) ![]const u8 {
    const stage = stages[index];
    const entry = try catalog.findEntry(entries, stage.path);
    const data = try image.extract(io, arena, entry.lba, entry.size);
    if (!std.mem.eql(u8, &catalog.sha256Hex(data), stage.sha256) or data.len < stage.labels + count * 4)
        return error.UnsupportedVikiStage;
    return data;
}

fn pinnedImmediate(main: []const u8, address: u32, expected: u32) !u8 {
    const word = try catalog.vword(main, items.main_base, address);
    if (word != expected) return error.UnsupportedMirrorInstruction;
    return @truncate(word);
}

test "Viki record requires a one-bit unlock mask and supported region" {
    try std.testing.expectError(error.TruncatedVikiRecord, record(&.{ 39, 1, 1 }));
    try std.testing.expectError(error.InvalidVikiRecord, record(&.{ 39, 3, 1, 0 }));
    try std.testing.expectError(error.InvalidVikiRecord, record(&.{ 39, 1, 12, 0 }));
    try std.testing.expectEqual(1, (try record(&.{ 39, 1, 1, 0 })).mask);
}
