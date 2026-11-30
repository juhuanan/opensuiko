//! Assemble the v2 runtime presentation packet and v4 rules candidate.
//! Stable resource IDs depend on first appearance in the source traversal;
//! the binary pool also shares identical byte spans across resource kinds.
const std = @import("std");
const source = @import("war_source.zig");
const visuals = @import("war_visual.zig");
const text = @import("war_text.zig");
const audio = @import("war_audio.zig");
const rules = @import("war_rules.zig");
const identity = @import("identity.zig");
const zon = @import("zon_fmt.zig");
const Allocator = std.mem.Allocator;
const Id = []const u8;

const Kind = enum { map_page, sprite_atlas, portrait, vab_header, adpcm_bank };
const Provenance = union(enum) {
    page: struct { file: []const u8, descriptor_offset: usize, block_offset: usize, clut_offset: usize },
    portrait: struct { file: []const u8, block_offset: usize, palette_offset: usize, portrait_index: usize },
    bank: source.Provenance,
};
const Identity = struct { kind: Kind, data: [64]u8, palette: ?[64]u8 };
const Entry = struct { id: Id, identity: Identity, data: []const u8, palette: ?[]const u8, provenance: Provenance };
const ResourceRow = struct { id: Id, kind: Kind, data_sha256: []const u8, palette_sha256: ?[]const u8, provenance: Provenance };
const Span = struct { start: usize, end: usize };

const Resources = struct {
    allocator: Allocator,
    entries: std.ArrayList(Entry) = .empty,

    fn add(self: *Resources, kind: Kind, data: []const u8, palette: ?[]const u8, provenance: Provenance) !Id {
        const key: Identity = .{ .kind = kind, .data = identity.sha256Hex(data), .palette = if (palette) |p| identity.sha256Hex(p) else null };
        for (self.entries.items) |entry| {
            if (std.meta.eql(entry.identity, key)) return entry.id;
        }
        const id = try std.fmt.allocPrint(self.allocator, "r{d:0>6}", .{self.entries.items.len + 1});
        try self.entries.append(self.allocator, .{ .id = id, .identity = key, .data = data, .palette = palette, .provenance = provenance });
        return id;
    }

    fn addPage(self: *Resources, kind: Kind, file: []const u8, descriptor: visuals.Descriptor, page: visuals.Page) !Id {
        return self.add(kind, page.indices, descriptor.palette, .{ .page = .{
            .file = file,
            .descriptor_offset = descriptor.offset,
            .block_offset = page.offset,
            .clut_offset = descriptor.clut_offset,
        } });
    }

    fn manifestRows(self: *const Resources) ![]ResourceRow {
        const rows = try self.allocator.alloc(ResourceRow, self.entries.items.len);
        for (self.entries.items, rows) |*entry, *row| row.* = .{
            .id = entry.id,
            .kind = entry.identity.kind,
            .data_sha256 = try self.allocator.dupe(u8, &entry.identity.data),
            .palette_sha256 = if (entry.identity.palette) |p| try self.allocator.dupe(u8, &p) else null,
            .provenance = entry.provenance,
        };
        return rows;
    }

    fn encode(self: *const Resources) !struct { index: []const u8, spans_zon: []const u8, binary: []const u8 } {
        const allocator = self.allocator;
        var packed_bytes: std.ArrayList(u8) = .empty;
        var spans = std.StringHashMap(Span).init(allocator);
        defer spans.deinit();
        var index: std.Io.Writer.Allocating = .init(allocator);
        defer index.deinit();
        const out = &index.writer;
        try out.writeAll(
            \\const raw = @embedFile("resources.bin");
            \\pub const Entry = struct { id: []const u8, kind: []const u8, data: []const u8, palette: ?[]const u8 };
            \\pub const entries = [_]Entry{
            \\
        );
        const IndexRow = struct { id: Id, kind: Id, data: Span, palette: ?Span };
        const rows = try allocator.alloc(IndexRow, self.entries.items.len);
        for (self.entries.items, rows) |entry, *row| {
            const data = try pack(allocator, &packed_bytes, &spans, entry.data);
            row.* = .{ .id = entry.id, .kind = @tagName(entry.identity.kind), .data = data, .palette = null };
            try out.print("    .{{ .id = \"{s}\", .kind = \"{s}\", .data = raw[{d}..{d}], .palette = ", .{
                entry.id, @tagName(entry.identity.kind), data.start, data.end,
            });
            if (entry.palette) |bytes| {
                const palette = try pack(allocator, &packed_bytes, &spans, bytes);
                row.palette = palette;
                try out.print("raw[{d}..{d}]", .{ palette.start, palette.end });
            } else try out.writeAll("null");
            try out.writeAll(" },\n");
        }
        try out.writeAll("};\n");
        return .{ .index = try index.toOwnedSlice(), .spans_zon = try zon.stringifyAlloc(allocator, rows), .binary = try packed_bytes.toOwnedSlice(allocator) };
    }
};

fn pack(allocator: Allocator, binary: *std.ArrayList(u8), spans: *std.StringHashMap(Span), data: []const u8) !Span {
    const slot = try spans.getOrPut(data);
    if (!slot.found_existing) {
        const start = binary.items.len;
        try binary.appendSlice(allocator, data);
        slot.value_ptr.* = .{ .start = start, .end = binary.items.len };
    }
    return slot.value_ptr.*;
}

const Map = struct {
    descriptor_offset: usize,
    width: u16,
    height: u16,
    cell_offset: usize,
    cells: []const u16,
    pages: []const Id,
    composition: struct {
        row_stride_cells: u16,
        page: []const u8 = "code >> 6",
        tile: []const u8 = "code & 63",
        tile_width: u8 = 32,
        tile_height: u8 = 32,
        source_tile_width: u8 = 16,
        source_tile_height: u8 = 16,
        page_width: u8 = 128,
        page_height: u8 = 128,
        pixel_width: u32,
        pixel_height: u32,
    },
};
const Atlas = struct { descriptor_offset: usize, width: u16, height: u16, poses: []const visuals.Pose, resource: Id };
const Terrain = struct { descriptor_offset: usize, block_offsets: []const usize, blocks_sha256: []const []const u8 };
const AttackName = struct { offset: usize, flags: u32, name: []const u8 };
const Scenario = struct {
    selector: usize,
    id: []const u8,
    source: source.Provenance,
    maps: [2]Map,
    atlases: [6]Atlas,
    portraits: []const Id,
    roster: [36]text.TeamName,
    quotes: [108]text.Line,
    attacks: []const AttackName,
    ui: []const text.Line,
    script: []const text.Line,
    terrain_code_pages: [1]Terrain,
};

fn scene(allocator: Allocator, overlay: source.Overlay, resources: *Resources) !Scenario {
    const file = overlay.source.file;
    const visual = try visuals.decode(allocator, overlay.raw);
    const strings = try text.decode(allocator, overlay);
    var result: Scenario = undefined;
    result.selector = overlay.selector;
    result.id = overlay.contract.id;
    result.source = overlay.source;
    for (visual.maps, &result.maps) |map, *row| {
        const desc = map.descriptor;
        const pages = try allocator.alloc(Id, desc.pages.len);
        for (desc.pages, pages) |page, *id| id.* = try resources.addPage(.map_page, file, desc, page);
        row.* = .{
            .descriptor_offset = desc.offset,
            .width = desc.width,
            .height = desc.height,
            .cell_offset = map.cell_offset,
            .cells = map.cells,
            .pages = pages,
            .composition = .{
                .row_stride_cells = desc.width,
                .pixel_width = @as(u32, desc.width) * 32,
                .pixel_height = @as(u32, desc.height) * 32,
            },
        };
    }
    for (visual.atlases, &result.atlases) |atlas, *row| {
        const desc = atlas.descriptor;
        row.* = .{
            .descriptor_offset = desc.offset,
            .width = desc.width,
            .height = desc.height,
            .poses = atlas.poses,
            .resource = try resources.addPage(.sprite_atlas, file, desc, desc.pages[0]),
        };
    }
    const portraits = try allocator.alloc(Id, visual.portraits.len);
    for (visual.portraits, portraits, 0..) |p, *id, index| {
        id.* = try resources.add(.portrait, p.page.indices, p.palette, .{ .portrait = .{
            .file = file,
            .block_offset = p.page.offset,
            .palette_offset = p.palette_offset,
            .portrait_index = index,
        } });
    }
    result.portraits = portraits;
    result.roster = strings.roster;
    result.quotes = strings.quotes;
    result.ui = try allocator.dupe(text.Line, &strings.ui);
    result.script = strings.script;
    const attacks = try allocator.alloc(AttackName, strings.attacks.len);
    for (strings.attacks, attacks) |a, *row| row.* = .{ .offset = a.offset, .flags = a.flags, .name = a.name };
    result.attacks = attacks;
    const terrain = visual.terrain;
    const offsets = try allocator.alloc(usize, terrain.pages.len);
    const hashes = try allocator.alloc([]const u8, terrain.pages.len);
    for (terrain.pages, offsets, hashes) |page, *offset, *hash| {
        offset.* = page.offset;
        const digest = identity.sha256Hex(page.indices);
        hash.* = try allocator.dupe(u8, &digest);
    }
    result.terrain_code_pages = .{.{ .descriptor_offset = terrain.offset, .block_offsets = offsets, .blocks_sha256 = hashes }};
    return result;
}

pub const Candidate = struct {
    content_manifest: []const u8,
    resource_index: []const u8,
    resource_spans: []const u8,
    resource_binary: []const u8,
    scenarios: []const u8,
};

pub fn compile(io: std.Io, allocator: Allocator, image: anytype) !Candidate {
    const overlays = try source.load(io, allocator, image);
    var resources: Resources = .{ .allocator = allocator };
    var scenarios: [source.selector_count]Scenario = undefined;
    for (overlays, &scenarios) |overlay, *scenario| scenario.* = try scene(allocator, overlay, &resources);
    var sound = try audio.load(io, allocator, image);
    sound.binding.header = try resources.add(.vab_header, sound.va.data, null, .{ .bank = sound.va.provenance });
    sound.binding.body = try resources.add(.adpcm_bank, sound.vb.data, null, .{ .bank = sound.vb.provenance });
    const manifest = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-war-content/2",
        .id = "war_content",
        .target = "Suikoden I US v1.1 SLUS_002.92",
        .scenarios = scenarios,
        .audio = sound.binding,
        .resources = try resources.manifestRows(),
    });
    const packed_bytes = try resources.encode();
    return .{
        .content_manifest = manifest,
        .resource_index = packed_bytes.index,
        .resource_spans = packed_bytes.spans_zon,
        .resource_binary = packed_bytes.binary,
        .scenarios = try rules.compileOverlays(allocator, overlays),
    };
}
