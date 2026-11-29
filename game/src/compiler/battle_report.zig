//! Non-canonical projection of native battle decodes for the Python parity gate.
//! Indexed bytes and composed RGBA stay available to Zig callers; the report
//! fingerprints them rather than embedding image payloads.
const std = @import("std");
const battle = @import("battle_sections.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");

pub const schema = "suikoden-battle-sections/2";
const catalogue_schema = "suikoden-party-source-facts/1";
const Character = struct {
    id: []const u8,
    resource: []const u8,
    resource_sha256: []const u8,
};
const Catalogue = struct { schema: []const u8, characters: []Character };

const Source = struct {
    file: []const u8,
    lba: u64,
    size: u64,
    sha256: [64]u8,

    fn from(entry: catalog.CatalogEntry, bytes: []const u8) Source {
        return .{ .file = entry.path, .lba = entry.lba, .size = entry.size, .sha256 = catalog.sha256Hex(bytes) };
    }
};

const BlobSummary = struct {
    source_offset: usize,
    compressed_length: u32,
    sha256: [64]u8,

    fn from(blob: battle.Blob) BlobSummary {
        return .{
            .source_offset = blob.source_offset,
            .compressed_length = blob.compressed_length,
            .sha256 = catalog.sha256Hex(blob.bytes),
        };
    }
};

const PageSummary = struct {
    index: usize,
    slot: u8,
    blob: BlobSummary,
    vram_x_words: u16,
    vram_y: u16,
};

const PoseSummary = struct {
    index: usize,
    source_offset: usize,
    header_width: u8,
    header_height: u8,
    anchor_x: u8,
    anchor_y: u8,
    width: u16,
    height: u16,
    pieces: []const battle.Piece,
    rgba_sha256: [64]u8,
};

fn writePlay(
    json: *std.json.Stringify,
    gpa: std.mem.Allocator,
    io: std.Io,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    row: Character,
) !void {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    if (row.resource.len == 0 or std.mem.indexOfScalar(u8, row.resource, '/') != null) return error.InvalidPlayResource;
    const path = try std.fmt.allocPrint(alloc, "DATA/04_PLAY/{s}", .{row.resource});
    const entry = try catalog.findEntry(entries, path);
    const bytes = try image.extract(io, alloc, entry.lba, entry.size);
    const source = Source.from(entry, bytes);
    if (!std.mem.eql(u8, row.resource_sha256, &source.sha256)) return error.ResourceDigestMismatch;
    const section = try battle.decodePlay(alloc, bytes);
    const pages = try alloc.alloc(PageSummary, section.pages.len);
    for (section.pages, pages) |page, *out| out.* = .{
        .index = page.index,
        .slot = page.slot,
        .blob = .from(page.blob),
        .vram_x_words = page.vram_x_words,
        .vram_y = page.vram_y,
    };
    const poses = try alloc.alloc(PoseSummary, section.poses.len);
    for (section.poses, poses) |pose, *out| out.* = .{
        .index = pose.index,
        .source_offset = pose.source_offset,
        .header_width = pose.header_width,
        .header_height = pose.header_height,
        .anchor_x = pose.anchor_x,
        .anchor_y = pose.anchor_y,
        .width = pose.width,
        .height = pose.height,
        .pieces = pose.pieces,
        .rgba_sha256 = catalog.sha256Hex(pose.rgba),
    };
    try json.write(.{
        .id = row.id,
        .source = source,
        .layout = section.layout,
        .footprint = section.footprint,
        .pages = pages,
        .palettes = section.palettes,
        .poses = poses,
        .animations = section.animations,
        .script_table = section.script_table,
        .script_inspection = section.script_inspection,
    });
}

pub fn write(
    writer: *std.Io.Writer,
    gpa: std.mem.Allocator,
    io: std.Io,
    image: *disc.Image,
    catalog_bytes: []const u8,
    catalogue_bytes: []const u8,
) !void {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    const entries = try catalog.parseCatalog(alloc, catalog_bytes);
    const roster = try std.json.parseFromSliceLeaky(Catalogue, alloc, catalogue_bytes, .{ .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, roster.schema, catalogue_schema) or roster.characters.len != 78) return error.InvalidPartyCatalogue;
    const Order = struct {
        fn less(_: void, a: Character, b: Character) bool {
            return std.mem.lessThan(u8, a.id, b.id);
        }
    };
    std.mem.sort(Character, roster.characters, {}, Order.less);
    for (roster.characters, 0..) |row, i| {
        if (row.id.len == 0 or (i > 0 and std.mem.eql(u8, row.id, roster.characters[i - 1].id))) return error.InvalidPartyCatalogue;
    }

    const entry = try catalog.findEntry(entries, battle.battle_bin_path);
    const bytes = try image.extract(io, alloc, entry.lba, entry.size);
    const inventory = try battle.inventoryBattle(alloc, bytes);
    const blobs = try alloc.alloc(BlobSummary, inventory.blobs.len);
    for (inventory.blobs, blobs) |blob, *out| out.* = .from(blob);

    var json: std.json.Stringify = .{ .writer = writer, .options = .{} };
    try json.beginObject();
    try json.objectField("schema");
    try json.write(schema);
    try json.objectField("catalogue_sha256");
    try json.write(catalog.sha256Hex(catalogue_bytes));
    try json.objectField("battle_bin");
    try json.write(.{ .source = Source.from(entry, bytes), .sections = inventory.sections, .blobs = blobs });
    try json.objectField("characters");
    try json.beginArray();
    for (roster.characters) |row| {
        writePlay(&json, gpa, io, image, entries, row) catch |err| {
            std.log.err("battle section {s} ({s}): {s}", .{ row.id, row.resource, @errorName(err) });
            return err;
        };
    }
    try json.endArray();
    try json.endObject();
    try writer.writeByte('\n');
}
