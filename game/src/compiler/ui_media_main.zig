//! Standalone candidate driver for title, UI and cinematic contributions.
const std = @import("std");
const audio = @import("audio.zig");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const ending_source = @import("ending_source.zig");
const items = @import("items.zig");
const str = @import("str_stream.zig");
const str_package = @import("str_package.zig");
const title = @import("title_art.zig");
const ui = @import("ui_art.zig");
const png = @import("rgba_png.zig");
const portraits = @import("portrait_art.zig");
const characters = @import("characters.zig");
const zon = @import("zon_fmt.zig");

fn sameOrChild(path: []const u8, dir: []const u8) bool {
    return std.mem.eql(u8, path, dir) or
        (std.mem.startsWith(u8, path, dir) and path[dir.len] == std.fs.path.sep);
}

fn candidatePath(io: std.Io, allocator: std.mem.Allocator, requested: []const u8) ![]const u8 {
    const cwd = std.Io.Dir.cwd();
    const parent = try cwd.realPathFileAlloc(io, std.fs.path.dirname(requested) orelse ".", allocator);
    const leaf = std.fs.path.basename(requested);
    if (leaf.len == 0 or std.mem.eql(u8, leaf, ".") or std.mem.eql(u8, leaf, "..")) return error.InvalidCandidatePath;
    const path = try std.fs.path.join(allocator, &.{ parent, leaf });
    for ([_][]const u8{ "../kit/work/accepted", "../kit/work/build/canonical" }) |protected| {
        const resolved = cwd.realPathFileAlloc(io, protected, allocator) catch |err| switch (err) {
            error.FileNotFound => blk: {
                // Still prevent creating the protected directory itself if its parent exists.
                const ancestor = cwd.realPathFileAlloc(io, std.fs.path.dirname(protected).?, allocator) catch |parent_err| switch (parent_err) {
                    error.FileNotFound => continue,
                    else => return parent_err,
                };
                break :blk try std.fs.path.join(allocator, &.{ ancestor, std.fs.path.basename(protected) });
            },
            else => return err,
        };
        if (sameOrChild(path, resolved)) return error.ProtectedCandidatePath;
    }
    return path;
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len < 3 or args.len > 4) return error.ExpectedModeNewCandidateDirectoryAndOptionalDisc;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();
    const output = try candidatePath(io, allocator, args[2]);
    const cat = try cwd.readFileAlloc(io, "../kit/data/catalogs/extracted/iso_files.json", allocator, .limited(16 * 1024 * 1024));
    const entries = try catalog.parseCatalog(allocator, cat);
    const ctx: disc.Context = .{ .io = io, .allocator = allocator, .environ = init.environ_map };
    const source = if (args.len == 4) args[3] else null;
    const mode = std.meta.stringToEnum(enum { title, str, str_attract, movies, ui, portraits, faces, ending }, args[1]) orelse return error.UnknownUiMediaMode;
    var image = if (mode == .str or mode == .movies) try disc.resolveRaw(ctx, source) else try disc.resolve(ctx, source);
    defer image.close(io);
    if (mode == .movies) {
        try cwd.createDir(io, output, .default_dir);
        var root = try cwd.openDir(io, output, .{});
        defer root.close(io);
        return str_package.compile(io, allocator, root, &image, entries);
    }
    if (mode == .ui) return writeUi(io, allocator, output, &image, entries);
    if (mode == .portraits or mode == .faces) return writePortraits(io, allocator, output, &image, entries, mode == .faces);
    if (mode == .ending) {
        const result = try ending_source.compile(io, allocator, &image, entries);
        try cwd.createDir(io, output, .default_dir);
        var root = try cwd.openDir(io, output, .{});
        defer root.close(io);
        const bytes = try zon.stringifyAlloc(allocator, result);
        return root.writeFile(io, .{ .sub_path = "ending-source.zon", .data = bytes });
    }
    if (mode != .title) return writeStreams(io, allocator, output, &image, entries, mode == .str_attract);
    const art = try title.compile(allocator, try catalog.loadSlus(io, allocator, &image, entries));
    // The audio compiler owns all .8 extraction, PCM, WAV and loop metadata.
    const body = try items.mainBody(io, allocator, &image);
    const rows = try audio.resources(allocator, body, cat);
    const track = try audio.rowByIndex(rows, 1);
    if (!std.mem.eql(u8, track.path, "DATA/03_SHIRO/TITLE.8")) return error.UnexpectedTitleAudioSource;
    const music = try audio.exportResource(io, allocator, &image, "title", track);
    const manifest = try title.manifest(allocator, art, music);

    try cwd.createDir(io, output, .default_dir);
    var root = try cwd.openDir(io, output, .{});
    defer root.close(io);
    try root.createDir(io, "title", .default_dir);
    try root.writeFile(io, .{ .sub_path = "title/water.png", .data = art.water });
    try root.writeFile(io, .{ .sub_path = "title/clouds.png", .data = art.clouds });
    try root.writeFile(io, .{ .sub_path = "title/hero_spin.png", .data = art.hero_spin });
    try root.writeFile(io, .{ .sub_path = "title/logo.png", .data = art.logo });
    try root.writeFile(io, .{ .sub_path = "title/push_start.png", .data = art.push_start });
    try root.writeFile(io, .{ .sub_path = "title/copyright.png", .data = art.copyright });
    try root.writeFile(io, .{ .sub_path = "title/title.wav", .data = music.wav_bytes });
    try root.writeFile(io, .{ .sub_path = "title/title.zon", .data = manifest });
    try root.writeFile(io, .{ .sub_path = "title-source.zon", .data = art.provenance });
}

const PortraitRow = struct {
    image_code: u8,
    id: []const u8,
    width: u16 = portraits.side,
    height: u16 = portraits.side,
    image: []const u8,
    plane_sha256: []const u8,
    palette_sha256: []const u8,
    source: catalog.CatalogEntry,
    room: ?u8,
    image_offset: usize,
    palette_offset: usize,
    compressed_bytes: usize,
};

fn writeRoomPortraits(io: std.Io, allocator: std.mem.Allocator, root: std.Io.Dir, subdir: []const u8, resources: []const portraits.RoomPortrait, rows: []PortraitRow) !void {
    try root.createDir(io, subdir, .default_dir);
    for (resources, rows) |portrait, *row| {
        const data = portrait.data;
        const path = try std.fmt.allocPrint(allocator, "{s}/{s}.png", .{ subdir, portrait.id });
        try root.writeFile(io, .{ .sub_path = path, .data = try png.encode(allocator, portraits.side, portraits.side, &data.pixels()) });
        row.* = .{
            .image_code = @backingInt(portrait.image_code),
            .id = portrait.id,
            .image = path,
            .plane_sha256 = try zon.sha256HexAlloc(allocator, data.indices),
            .palette_sha256 = try zon.sha256HexAlloc(allocator, data.palette_le),
            .source = portrait.source,
            .room = portrait.room,
            .image_offset = data.image_offset,
            .palette_offset = data.palette_offset,
            .compressed_bytes = data.compressed_bytes,
        };
    }
}

fn writePortraits(io: std.Io, allocator: std.mem.Allocator, output: []const u8, image: *disc.Image, entries: []const catalog.CatalogEntry, faces_only: bool) !void {
    const cwd = std.Io.Dir.cwd();
    try cwd.createDir(io, output, .default_dir);
    var root = try cwd.openDir(io, output, .{});
    defer root.close(io);
    if (faces_only) {
        const body = try items.mainBody(io, allocator, image);
        const names = try characters.readMainCharacterNames(allocator, body);
        const faces = try portraits.compileFace(io, allocator, image, entries, names);
        try root.createDir(io, "faces", .default_dir);
        var rows: [108]struct {
            face_index: u8,
            character_name: []const u8,
            quadrant: u8,
            source: catalog.CatalogEntry,
            compressed_bytes: usize,
            clut_source: catalog.CatalogEntry,
            clut_offset: usize,
            plane_sha256: []const u8,
            palette_sha256: []const u8,
            image: []const u8,
        } = undefined;
        for (faces, &rows) |face, *row| {
            const path = try std.fmt.allocPrint(allocator, "faces/FACE_{d:0>3}.png", .{@backingInt(face.index)});
            try root.writeFile(io, .{ .sub_path = path, .data = try png.encode(allocator, portraits.side, portraits.side, &face.data.pixels()) });
            row.* = .{
                .face_index = @backingInt(face.index),
                .character_name = face.name,
                .quadrant = face.quadrant,
                .source = face.source,
                .compressed_bytes = face.data.compressed_bytes,
                .clut_source = face.war_source,
                .clut_offset = face.data.palette_offset,
                .plane_sha256 = try zon.sha256HexAlloc(allocator, face.data.indices),
                .palette_sha256 = try zon.sha256HexAlloc(allocator, face.data.palette_le),
                .image = path,
            };
        }
        const bytes = try zon.stringifyAlloc(allocator, .{
            .schema = "suikoden-face-contribution/1",
            .media_accepted = false,
            .faces = rows,
        });
        try root.writeFile(io, .{ .sub_path = "face-contribution.zon", .data = bytes });
        return;
    }
    const art = try portraits.compileRooms(io, allocator, image, entries);
    var canonical: [art.canonical.len]PortraitRow = undefined;
    var opening: [art.opening.len]PortraitRow = undefined;
    var crossing: [art.crossing.len]PortraitRow = undefined;
    try writeRoomPortraits(io, allocator, root, "canonical", &art.canonical, &canonical);
    try writeRoomPortraits(io, allocator, root, "opening", &art.opening, &opening);
    try writeRoomPortraits(io, allocator, root, "crossing", &art.crossing, &crossing);
    const bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-room-portrait-contribution/1",
        .canonical = canonical,
        .opening = opening,
        .opening_missing = @backingInt(art.opening_missing),
        .crossing = crossing,
    });
    try root.writeFile(io, .{ .sub_path = "portrait-contribution.zon", .data = bytes });
}

fn writeUi(io: std.Io, allocator: std.mem.Allocator, output: []const u8, image: *disc.Image, entries: []const catalog.CatalogEntry) !void {
    const exe = try catalog.loadSlus(io, allocator, image, entries);
    const body = try items.mainBody(io, allocator, image);
    const art = try ui.compile(allocator, exe, body);
    const cwd = std.Io.Dir.cwd();
    try cwd.createDir(io, output, .default_dir);
    var root = try cwd.openDir(io, output, .{});
    defer root.close(io);
    try root.createDir(io, "glyph", .default_dir);
    try root.createDir(io, "window", .default_dir);
    var glyphs: [73]struct { code: u8, character: []const u8, advance: u8, source_uv: ?[2]u16, image: ?[]const u8 } = undefined;
    for (art.glyphs, &glyphs) |glyph, *row| {
        const name = if (glyph.pixels != null)
            try std.fmt.allocPrint(allocator, "glyph/{x:0>2}.png", .{glyph.code})
        else
            null;
        if (glyph.pixels) |pixels| try root.writeFile(io, .{ .sub_path = name.?, .data = try png.encode(allocator, 8, 12, &pixels) });
        row.* = .{
            .code = glyph.code,
            .character = try allocator.dupe(u8, &.{glyph.character}),
            .advance = glyph.advance,
            .source_uv = if (glyph.uv) |uv| .{ uv.u, uv.v } else null,
            .image = name,
        };
    }
    var window: [9]struct { role: ui.Role, source_uv: [2]u16, image: []const u8 } = undefined;
    for (art.window, &window) |piece, *row| {
        const name = try std.fmt.allocPrint(allocator, "window/{s}.png", .{@tagName(piece.role)});
        try root.writeFile(io, .{ .sub_path = name, .data = try png.encode(allocator, 12, 12, &piece.pixels) });
        row.* = .{ .role = piece.role, .source_uv = .{ piece.uv.u, piece.uv.v }, .image = name };
    }
    const bytes = try zon.stringifyAlloc(allocator, .{
        .schema = "suikoden-ui-atlas-contribution/1",
        .glyphs = glyphs,
        .window = window,
    });
    try root.writeFile(io, .{ .sub_path = "ui-contribution.zon", .data = bytes });
    try root.writeFile(io, .{ .sub_path = "ui-source.zon", .data = art.provenance });
}

fn writeStreams(io: std.Io, allocator: std.mem.Allocator, output: []const u8, image: *disc.Image, entries: []const catalog.CatalogEntry, attract_only: bool) !void {
    const cwd = std.Io.Dir.cwd();
    try cwd.createDir(io, output, .default_dir);
    var root = try cwd.openDir(io, output, .{});
    defer root.close(io);
    for (str.movies) |spec| {
        if (attract_only and spec.id != .attract) continue;
        const stream = try str.extract(io, allocator, image, entries, spec);
        defer allocator.free(stream.sectors);
        const basename = @tagName(spec.id);
        const name = try std.fmt.allocPrint(allocator, "{s}.str", .{basename});
        const provenance_name = try std.fmt.allocPrint(allocator, "{s}-source.zon", .{basename});
        const bytes = try zon.stringifyAlloc(allocator, .{
            .schema = "suikoden-str-source/1",
            .source = spec.path,
            .lba = spec.lba,
            .catalog_bytes = spec.catalog_bytes,
            .sector_count = spec.sectors,
            .sha256 = try zon.sha256HexAlloc(allocator, stream.sectors),
            .inventory = stream.inventory,
        });
        try root.writeFile(io, .{ .sub_path = name, .data = stream.sectors });
        try root.writeFile(io, .{ .sub_path = provenance_name, .data = bytes });
    }
}
