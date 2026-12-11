//! Map source item slots to the runtime's existing catalogue IDs.
//! The private pack contains display text and font cells from the selected disc.
const std = @import("std");
const disc = @import("disc.zig");
const catalog = @import("catalog.zig");
const ps1 = @import("ps1_release.zig");
const items = @import("items.zig");
const Charmap = @import("text.zig").Charmap;
const Pack = @import("field_events").Localization;
const Labels = @FieldType(Pack, "labels");
const Item = @import("field").items.Id;
const zon = @import("zon_load");

pub fn labels(a: std.mem.Allocator, exe: ps1.Executables, map: ?*const Charmap) !Labels {
    const ids = std.enums.values(Item);
    const rows = try a.alloc(std.meta.Child(Labels), ids.len);
    for (ids, rows) |id, *row| row.* = .{
        .domain = .item,
        .key = @tagName(id),
        .text = try items.mappedItemName(a, exe, id.sourceId(), map),
    };
    return rows;
}

pub fn write(ctx: disc.Context, base: []const u8, packet: @import("field_events").BattleRooms.Packet, reference: ?[]const u8, output: []const u8, spec_path: ?[]const u8) !void {
    const a = ctx.allocator;
    var image = try disc.resolve(ctx, null);
    defer image.close(ctx.io);
    const entries = try catalog.readCatalog(ctx.io, a, &image);
    const exe = try ps1.executables(ctx.io, a, &image, entries);
    defer exe.deinit(a);
    var map: ?Charmap = null;
    var spec_sha: ?[64]u8 = null;
    const font = if (spec_path) |path| font: {
        if (exe.profile.id == .japan_1_1) return error.WesternCharmapRequired;
        const raw = try std.Io.Dir.cwd().readFileAlloc(ctx.io, path, a, .limited(1024 * 1024));
        const spec = try zon.parseFromSliceLeaky(Charmap.Spec, a, raw, .{});
        if (spec.main_sha256) |sha| if (!std.mem.eql(u8, sha, &exe.main.file_sha256)) return error.CharmapSourceMismatch;
        if (spec.boot_sha256) |sha| if (!std.mem.eql(u8, sha, &exe.boot.file_sha256)) return error.CharmapSourceMismatch;
        map = try Charmap.init(a, spec, exe.main.body, catalog.main_base);
        spec_sha = catalog.sha256Hex(raw);
        break :font try @import("ui_art.zig").mappedFont(a, exe, spec.glyphs);
    } else if (exe.profile.id == .japan_1_1)
        try @import("japanese_field_binding.zig").sourceFont(a, exe.boot)
    else
        return error.ExpectedTranslationCharmap;
    const rows = try labels(a, exe, if (map) |*m| m else null);
    const sha = catalog.sha256Hex(base);
    const result: @import("field_events").Translation = .{
        .schema = "suikoden-translation/2",
        .field_sha256 = sha[0..],
        .source = .{ .release = @tagName(exe.profile.id), .main_sha256 = exe.main.file_sha256[0..], .boot_sha256 = exe.boot.file_sha256[0..], .charmap_sha256 = if (spec_sha) |*h| @as(?[]const u8, h[0..]) else null },
        .font = font,
        .labels = rows,
        .rooms = if (reference) |clean| try @import("patched_field_translation.zig").rooms(ctx, packet, clean, &image, entries, if (map) |*m| m else return error.ExpectedTranslationCharmap, font) else &.{},
    };
    _ = try @import("cli_paths.zig").writeFileIfChanged(ctx.io, output, try @import("zon_fmt.zig").stringifyCompactAlloc(a, result));
    std.log.info("Exported {d} item names and {d} font cells", .{ rows.len, font.len });
}
