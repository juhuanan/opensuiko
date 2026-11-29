//! Atlas metadata indexes for field-event lowering.
const std = @import("std");
const zon_load = @import("zon_load");
const schema = @import("room_art_compose.zig");
const wire = @import("field_wire.zig");

pub const Index = struct {
    clips: std.json.ObjectMap,
    portraits: std.json.ObjectMap,
};

pub fn load(allocator: std.mem.Allocator, bytes: []const u8, native: bool) !Index {
    if (!native) {
        const art = try std.json.parseFromSliceLeaky(struct {
            character_clips: std.json.Value,
            portraits: std.json.Value,
        }, allocator, bytes, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
        if (art.character_clips != .object) return error.ArtClipMissing;
        if (art.portraits != .object) return error.PortraitMissing;
        return .{ .clips = art.character_clips.object, .portraits = art.portraits.object };
    }
    const art = try zon_load.parseFromSliceLeaky(schema.FieldArtDocument, allocator, bytes, .{});
    if (!std.mem.eql(u8, art.schema, "suikoden-canonical-field-art/1")) return error.UnsupportedFieldArt;
    var result: Index = .{ .clips = .empty, .portraits = .empty };
    for (art.character_clips) |entry| {
        if (result.clips.contains(entry.id)) return error.DuplicateFieldArtClip;
        var poses = wire.array(allocator);
        for (entry.clips) |clip| {
            var value = wire.object(allocator);
            try wire.put(allocator, &value, "rect", try rectangle(allocator, clip.rect));
            try wire.put(allocator, &value, "anchor_x", wire.integer(clip.anchor_x));
            try wire.put(allocator, &value, "anchor_y", wire.integer(clip.anchor_y));
            try wire.put(allocator, &value, "ticks", wire.integer(clip.ticks));
            try poses.append(.{ .object = value });
        }
        try result.clips.put(allocator, entry.id, .{ .array = poses });
    }
    for (art.portraits) |entry| {
        const key = try std.fmt.allocPrint(allocator, "{d}", .{entry.character});
        if (!std.mem.eql(u8, entry.id, key) or result.portraits.contains(key)) return error.InvalidFieldArtPortrait;
        const name = if (entry.character == 8) "hero" else schema.portraitName(entry.character) orelse return error.InvalidFieldArtPortrait;
        var value = wire.object(allocator);
        try wire.put(allocator, &value, "id", .{ .string = try std.fmt.allocPrint(allocator, "portrait_{d:0>3}_{s}", .{ entry.character, name }) });
        try wire.put(allocator, &value, "character", wire.integer(entry.character));
        try wire.put(allocator, &value, "width", wire.integer(entry.width));
        try wire.put(allocator, &value, "height", wire.integer(entry.height));
        try wire.put(allocator, &value, "plane_sha256", try wire.str(allocator, &entry.plane_sha256));
        try wire.put(allocator, &value, "palette_sha256", try wire.str(allocator, &entry.palette_sha256));
        try wire.put(allocator, &value, "rect", try rectangle(allocator, entry.rect));
        try result.portraits.put(allocator, key, .{ .object = value });
    }
    return result;
}

fn rectangle(allocator: std.mem.Allocator, rect: @FieldType(schema.Portrait, "rect")) !std.json.Value {
    var value = wire.object(allocator);
    try wire.put(allocator, &value, "x", wire.integer(rect.x));
    try wire.put(allocator, &value, "y", wire.integer(rect.y));
    try wire.put(allocator, &value, "w", wire.integer(rect.w));
    try wire.put(allocator, &value, "h", wire.integer(rect.h));
    return .{ .object = value };
}

test "field art ZON preserves portrait identity and ordered actor poses" {
    const portraits = [_]schema.Portrait{.{
        .id = "8",
        .character = 8,
        .width = 64,
        .height = 64,
        .plane_sha256 = @splat('a'),
        .palette_sha256 = @splat('b'),
        .rect = .{ .x = 3, .y = 4, .w = 64, .h = 64 },
    }};
    const pose: schema.FieldArtClip = .{ .rect = .{ .x = 1, .y = 2, .w = 16, .h = 32 }, .anchor_x = 8, .anchor_y = 24, .ticks = 12 };
    var second = pose;
    second.ticks = 13;
    const clips = [_]schema.CharacterClips{.{ .id = "room_character_008", .clips = .{ pose, second, pose, pose } }};
    const document: schema.FieldArtDocument = .{
        .schema = "suikoden-canonical-field-art/1",
        .decoder = "test",
        .portraits = &portraits,
        .character_clips = &clips,
    };
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const bytes = try @import("zon_fmt.zig").stringifyCompactAlloc(allocator, document);
    const index = try load(allocator, bytes, true);
    const portrait = index.portraits.get("8").?.object;
    try std.testing.expectEqualStrings("portrait_008_hero", portrait.get("id").?.string);
    try std.testing.expectEqualStrings(&portraits[0].plane_sha256, portrait.get("plane_sha256").?.string);
    const poses = index.clips.get("room_character_008").?.array.items;
    try std.testing.expectEqual(@as(usize, 4), poses.len);
    try std.testing.expectEqual(@as(i64, 12), poses[0].object.get("ticks").?.integer);
    try std.testing.expectEqual(@as(i64, 13), poses[1].object.get("ticks").?.integer);
}
