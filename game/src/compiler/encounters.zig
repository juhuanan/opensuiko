const std = @import("std");
const content = @import("encounter_content");
const identity = @import("identity.zig");
const zon = @import("zon_fmt.zig");

const base = 0x80080000;
const decoder_id = "suikoden-world-encounter-placement/1";
const source_paths = std.EnumArray(content.Region, []const u8).init(.{
    .a = "DATA/01_AREA.A/A_DATA.BIN",
    .b = "DATA/02_AREA.B/B_DATA.BIN",
    .c = "DATA/06_AREA.C/C_DATA.BIN",
    .d = "DATA/07_AREA.D/D_DATA.BIN",
    .e = "DATA/08_AREA.E/E_DATA.BIN",
    .f = "DATA/09_AREA.F/F_DATA.BIN",
    .g = "DATA/10_AREA.G/G_DATA.BIN",
    .h = "DATA/11_AREA.H/H_DATA.BIN",
    .z = "DATA/15_AREA.Z/Z_DATA.BIN",
});

const CatalogEntry = struct {
    path: []const u8,
    lba: u64,
    size: u64,
    dir: bool,
};

const Source = struct {
    region: content.Region,
    file: []const u8,
    lba: u64,
    size: u64,
    sha256: []const u8,
    selectors_offset: usize,
};

pub const Report = struct {
    content: content.Packet,
    decoder: []const u8 = decoder_id,
    sources: []const Source,
};

fn catalogEntry(entries: []const CatalogEntry, path: []const u8) !CatalogEntry {
    var result: ?CatalogEntry = null;
    for (entries) |entry| {
        if (!std.mem.eql(u8, entry.path, path)) continue;
        if (entry.dir or result != null or entry.size == 0) return error.InvalidEncounterSource;
        result = entry;
    }
    return result orelse error.MissingEncounterSource;
}

fn read(comptime T: type, data: []const u8, offset: usize) !T {
    const size = @sizeOf(T);
    if (offset > data.len or size > data.len - offset) return error.TruncatedEncounterSource;
    return std.mem.readInt(T, data[offset..][0..size], .little);
}

fn pointer(data: []const u8, offset: usize) !usize {
    const address = try read(u32, data, offset);
    if (address < base or address - base >= data.len) return error.InvalidEncounterPointer;
    return address - base;
}

fn decodeRecord(data: []const u8, record: usize, roster: usize, roster_count: u32, selector: u8) !content.Encounter {
    const auxiliary = try pointer(data, record + 0x14);
    const positions = try pointer(data, auxiliary);
    if (try read(u32, data, record + 0x0c) != 100 or try read(u32, data, record + 0x10) != 0)
        return error.InvalidEncounterConstants;

    var encounter: content.Encounter = .{ .selector = selector, .slots = @splat(null) };
    var active: u32 = 0;
    for (data[record + 4 ..][0..encounter.slots.len], &encounter.slots, 0..) |enemy_id, *slot, index| {
        if (enemy_id == 0) continue;
        if (enemy_id > roster_count) return error.InvalidEnemyId;
        const stats = try pointer(data, roster + 4 * @as(usize, enemy_id));
        const flags = try read(u16, data, stats + 0x26);
        const position = positions + 6 * index;
        slot.* = .{
            .enemy_id = enemy_id,
            .world = .{
                .x = @as(i32, try read(i16, data, position)) - 128,
                .y = try read(i16, data, position + 2),
                .z = @as(i32, try read(i16, data, position + 4)) - @as(i32, if (flags & 0x20 != 0) 10 else 0),
            },
        };
        active += 1;
    }
    if (active != try read(u32, data, record)) return error.InvalidEncounterActiveCount;
    return encounter;
}

fn decodeArea(allocator: std.mem.Allocator, data: []const u8) !struct { encounters: []content.Encounter, selectors_offset: usize } {
    const descriptor = try pointer(data, 0);
    const resources = try pointer(data, descriptor + 0x0c);
    const directory = try pointer(data, resources);
    const selectors = try pointer(data, directory + 8);
    const count = try read(u32, data, selectors);
    if (count == 0 or count > 64) return error.InvalidEncounterCount;
    const roster = try pointer(data, directory + 0x0c);
    const roster_count = try read(u32, data, roster);

    const encounters = try allocator.alloc(content.Encounter, count);
    errdefer allocator.free(encounters);
    for (encounters, 1..) |*encounter, selector| {
        const record = try pointer(data, selectors + 4 * selector);
        encounter.* = try decodeRecord(data, record, roster, roster_count, @intCast(selector));
    }
    return .{ .encounters = encounters, .selectors_offset = selectors };
}

pub fn compile(io: std.Io, arena: std.mem.Allocator, image: anytype, catalog_bytes: []const u8) !Report {
    const catalog = try std.json.parseFromSliceLeaky([]const CatalogEntry, arena, catalog_bytes, .{ .ignore_unknown_fields = true });
    const regions = std.enums.values(content.Region);
    const areas = try arena.alloc(content.Area, regions.len);
    const sources = try arena.alloc(Source, regions.len);
    for (regions, areas, sources) |region, *area, *source| {
        const entry = try catalogEntry(catalog, source_paths.get(region));
        const bytes = try image.extract(io, arena, entry.lba, entry.size);
        defer arena.free(bytes);
        const result = try decodeArea(arena, bytes);
        area.* = .{ .region = region, .encounters = result.encounters };
        source.* = .{
            .region = region,
            .file = entry.path,
            .lba = entry.lba,
            .size = entry.size,
            .sha256 = try arena.dupe(u8, &identity.sha256Hex(bytes)),
            .selectors_offset = result.selectors_offset,
        };
    }
    var packet: content.Packet = .{ .areas = areas };
    try packet.validate();
    const zon_bytes = try zon.stringifyAlloc(arena, packet);
    packet.content_sha256 = try zon.sha256HexAlloc(arena, zon_bytes);
    return .{ .content = packet, .sources = sources };
}

pub fn verifiedZon(arena: std.mem.Allocator, report: Report) ![]const u8 {
    try report.content.validate();
    if (!std.mem.eql(u8, report.decoder, decoder_id)) return error.UnsupportedEncounterDecoder;
    if (report.sources.len != report.content.areas.len) return error.InvalidEncounterSources;
    for (report.sources, report.content.areas) |source, area| {
        if (source.region != area.region or !std.mem.eql(u8, source.file, source_paths.get(area.region)) or
            source.selectors_offset >= source.size or source.sha256.len != 64 or
            std.mem.indexOfNone(u8, source.sha256, "0123456789abcdef") != null)
            return error.InvalidEncounterSources;
    }

    var probe = report.content;
    probe.content_sha256 = "";
    const digest = try zon.sha256HexAlloc(arena, try zon.stringifyAlloc(arena, probe));
    if (!std.mem.eql(u8, report.content.content_sha256, digest)) return error.EncounterFingerprintMismatch;
    return zon.stringifyAlloc(arena, report);
}

test "encounter decoding rejects a truncated record and an invalid position pointer" {
    var bytes: [0x30]u8 = @splat(0);
    try std.testing.expectError(error.TruncatedEncounterSource, decodeRecord(bytes[0..0x17], 0, 0, 1, 1));
    std.mem.writeInt(u32, bytes[0x14..][0..4], base + 0x18, .little);
    try std.testing.expectError(error.InvalidEncounterPointer, decodeRecord(&bytes, 0, 0, 1, 1));
}
