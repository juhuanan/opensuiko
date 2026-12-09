//! Non-canonical ZON projection of native battle decodes for inspection.
//! Indexed bytes and composed RGBA stay available to Zig callers; the report
//! fingerprints them rather than embedding image payloads.
const std = @import("std");
const catalogue_witness = @import("compiler_provenance").sources.battle_report_catalogue;
const battle = @import("battle_sections.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const sort = @import("sort.zig");
const zon = @import("zon_fmt.zig");

pub const schema = "suikoden-battle-sections/2";
const party = @import("party_catalogue.zig");
const Character = struct {
    id: []const u8,
    resource: []const u8,
    resource_sha256: []const u8,
};

const Source = struct {
    file: []const u8,
    lba: u64,
    size: u64,
    sha256: []const u8,

    fn from(alloc: std.mem.Allocator, entry: catalog.CatalogEntry, bytes: []const u8) !Source {
        return .{ .file = entry.path, .lba = entry.lba, .size = entry.size, .sha256 = try zon.sha256HexAlloc(alloc, bytes) };
    }
};

const BlobSummary = struct {
    source_offset: usize,
    compressed_length: u32,
    sha256: []const u8,

    fn from(alloc: std.mem.Allocator, blob: battle.Blob) !BlobSummary {
        return .{
            .source_offset = blob.source_offset,
            .compressed_length = blob.compressed_length,
            .sha256 = try zon.sha256HexAlloc(alloc, blob.bytes),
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
    rgba_sha256: []const u8,
};

const CharacterReport = struct {
    id: []const u8,
    source: Source,
    layout: battle.Layout,
    footprint: battle.Footprint,
    pages: []const PageSummary,
    palettes: []const battle.Palette,
    poses: []const PoseSummary,
    animations: []const battle.Animation,
    script_table: ?usize,
    script_inspection: battle.ScriptInspection,
};

fn buildPlay(
    alloc: std.mem.Allocator,
    gpa: std.mem.Allocator,
    io: std.Io,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    row: Character,
) !CharacterReport {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const tmp = scratch.allocator();
    if (row.resource.len == 0 or std.mem.indexOfScalar(u8, row.resource, '/') != null) return error.InvalidPlayResource;
    const path = try std.fmt.allocPrint(tmp, "DATA/04_PLAY/{s}", .{row.resource});
    const entry = try catalog.findEntry(entries, path);
    const bytes = try image.extract(io, tmp, entry.lba, entry.size);
    const source = try Source.from(alloc, entry, bytes);
    if (!std.mem.eql(u8, row.resource_sha256, source.sha256)) return error.ResourceDigestMismatch;
    const section = try battle.decodePlay(alloc, bytes);
    const pages = try alloc.alloc(PageSummary, section.pages.len);
    for (section.pages, pages) |page, *out| out.* = .{
        .index = page.index,
        .slot = page.slot,
        .blob = try .from(alloc, page.blob),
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
        .rgba_sha256 = try zon.sha256HexAlloc(alloc, pose.rgba),
    };
    return .{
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
    };
}

pub fn write(
    writer: *std.Io.Writer,
    gpa: std.mem.Allocator,
    io: std.Io,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
) !void {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const alloc = scratch.allocator();
    const facts = try party.fromDisc(io, alloc, image, entries);
    const native = try party.emitZon(alloc, facts);
    if (!std.mem.eql(u8, &catalog.sha256Hex(native), catalogue_witness.zon_sha256)) return error.InvalidPartyCatalogue;
    const roster = try alloc.alloc(Character, facts.len);
    for (facts, roster) |row, *out| out.* = .{ .id = row.id, .resource = row.resource, .resource_sha256 = row.resource_sha256 };
    sort.byField(Character, "id", roster);
    for (roster, 0..) |row, i| {
        if (row.id.len == 0 or (i > 0 and std.mem.eql(u8, row.id, roster[i - 1].id))) return error.InvalidPartyCatalogue;
    }

    const entry = try catalog.findEntry(entries, battle.battle_bin_path);
    const bytes = try image.extract(io, alloc, entry.lba, entry.size);
    const inventory = try battle.inventoryBattle(alloc, bytes);
    const blobs = try alloc.alloc(BlobSummary, inventory.blobs.len);
    for (inventory.blobs, blobs) |blob, *out| out.* = try .from(alloc, blob);

    const characters = try alloc.alloc(CharacterReport, roster.len);
    for (roster, characters) |row, *out| {
        out.* = buildPlay(alloc, gpa, io, image, entries, row) catch |err| {
            std.log.err("battle section {s} ({s}): {s}", .{ row.id, row.resource, @errorName(err) });
            return err;
        };
    }

    const encoded = try zon.stringifyAlloc(alloc, .{
        .schema = schema,
        .catalogue_sha256 = catalogue_witness.historical_sha256,
        .battle_bin = .{
            .source = try Source.from(alloc, entry, bytes),
            .sections = inventory.sections,
            .blobs = blobs,
        },
        .characters = characters,
    });
    try writer.writeAll(encoded);
}
