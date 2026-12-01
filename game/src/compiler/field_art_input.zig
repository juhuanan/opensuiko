//! Atlas metadata indexes for field-event lowering.
const std = @import("std");
const zon_load = @import("zon_load");
const schema = @import("room_art_compose.zig");
const field = @import("field");

const ActorArt = struct {
    poses: [4]field.Frame,
    walking: ?[4]field.Clip = null,
    resting: ?[4]field.Frame = null,
    legacy_idle_only: bool = false,
    resident_animations: bool = false,
    direction_count: u3 = 4,
    party_graphic: bool = false,
};
pub const ClipIndex = std.StringHashMapUnmanaged(ActorArt);
pub const Portrait = struct {
    id: []const u8,
    character: u8,
    width: u8,
    height: u8,
    plane_sha256: []const u8,
    palette_sha256: []const u8,
    rect: field.Rect,
};
pub const PortraitIndex = std.AutoHashMapUnmanaged(u8, Portrait);

pub const Index = struct {
    clips: ClipIndex,
    portraits: PortraitIndex,
};

fn atlasFrame(src: anytype) !field.Frame {
    return .{ .rect = .{
        .x = std.math.cast(i32, src.rect.x) orelse return error.ArtClipMissing,
        .y = std.math.cast(i32, src.rect.y) orelse return error.ArtClipMissing,
        .w = std.math.cast(i32, src.rect.w) orelse return error.ArtClipMissing,
        .h = std.math.cast(i32, src.rect.h) orelse return error.ArtClipMissing,
    }, .anchor_x = src.anchor_x, .anchor_y = src.anchor_y, .ticks = src.ticks };
}

pub fn load(allocator: std.mem.Allocator, bytes: []const u8, native: bool) !Index {
    if (!native) {
        const art = try std.json.parseFromSliceLeaky(struct {
            character_clips: std.json.Value,
            portraits: std.json.Value,
        }, allocator, bytes, .{ .ignore_unknown_fields = true, .allocate = .alloc_always });
        if (art.character_clips != .object) return error.ArtClipMissing;
        if (art.portraits != .object) return error.PortraitMissing;
        var clips: ClipIndex = .empty;
        for (art.character_clips.object.keys(), art.character_clips.object.values()) |id, value| {
            try clips.put(allocator, id, .{ .poses = try std.json.innerParseFromValue([4]field.Frame, allocator, value, .{}), .legacy_idle_only = true });
        }
        var portraits: PortraitIndex = .empty;
        for (art.portraits.object.keys(), art.portraits.object.values()) |key, value| {
            const code = std.fmt.parseInt(u8, key, 10) catch return error.InvalidFieldArtPortrait;
            const portrait = try std.json.innerParseFromValue(Portrait, allocator, value, .{ .ignore_unknown_fields = true });
            if (portrait.character != code or portraits.contains(code)) return error.InvalidFieldArtPortrait;
            try portraits.put(allocator, code, portrait);
        }
        return .{ .clips = clips, .portraits = portraits };
    }
    const art = try zon_load.parseFromSliceLeaky(schema.FieldArtDocument, allocator, bytes, .{});
    const resident_animations = std.mem.eql(u8, art.schema, "suikoden-canonical-field-art/3");
    const walking_art = resident_animations or std.mem.eql(u8, art.schema, "suikoden-canonical-field-art/2");
    if (!walking_art and !std.mem.eql(u8, art.schema, "suikoden-canonical-field-art/1")) return error.UnsupportedFieldArt;
    var result: Index = .{ .clips = .empty, .portraits = .empty };
    for (art.character_clips) |entry| {
        if (result.clips.contains(entry.id)) return error.DuplicateFieldArtClip;
        var poses: [4]field.Frame = undefined;
        for (entry.clips, &poses) |clip, *pose| pose.* = try atlasFrame(clip);
        if (entry.direction_count == 0 or entry.direction_count > 4 or
            (!resident_animations and (entry.direction_count != 4 or entry.party_graphic))) return error.InvalidFieldArt;
        var actor: ActorArt = .{ .poses = poses, .legacy_idle_only = !walking_art, .resident_animations = resident_animations, .direction_count = entry.direction_count, .party_graphic = entry.party_graphic };
        if (entry.walking) |directions| {
            if (!walking_art) return error.UnsupportedFieldArt;
            var walking: [4]field.Clip = undefined;
            for (directions, &walking, poses, 0..) |direction, *clip, idle, index| {
                if (@backingInt(direction.direction) != index or direction.frames.len == 0 or direction.frames.len > 64 or
                    direction.idle_frame >= direction.frames.len) return error.ArtClipMissing;
                const flags = std.math.cast(u2, direction.flags orelse return error.ArtClipMissing) orelse return error.ArtClipMissing;
                const frames = try allocator.alloc(field.Frame, direction.frames.len);
                for (direction.frames, frames) |src, *dst| dst.* = try atlasFrame(src);
                if (!std.meta.eql(frames[direction.idle_frame], idle)) return error.ArtClipMissing;
                clip.* = .{ .direction = @fromBackingInt(@intCast(index)), .flags = flags, .idle_frame = direction.idle_frame, .frames = frames };
            }
            actor.walking = walking;
        }
        if (entry.resting) |directions| {
            if (actor.walking == null) return error.InvalidWalkingClip;
            var resting: [4]field.Frame = undefined;
            for (directions, &resting) |src, *dst| dst.* = try atlasFrame(src);
            actor.resting = resting;
        }
        try result.clips.put(allocator, entry.id, actor);
    }
    for (art.portraits) |entry| {
        const key = try std.fmt.allocPrint(allocator, "{d}", .{entry.character});
        if (!std.mem.eql(u8, entry.id, key) or result.portraits.contains(entry.character)) return error.InvalidFieldArtPortrait;
        const name = if (entry.character == 8) "hero" else schema.portraitName(entry.character) orelse return error.InvalidFieldArtPortrait;
        try result.portraits.put(allocator, entry.character, .{
            .id = try std.fmt.allocPrint(allocator, "portrait_{d:0>3}_{s}", .{ entry.character, name }),
            .character = entry.character,
            .width = std.math.cast(u8, entry.width) orelse return error.InvalidFieldArtPortrait,
            .height = std.math.cast(u8, entry.height) orelse return error.InvalidFieldArtPortrait,
            .plane_sha256 = try allocator.dupe(u8, &entry.plane_sha256),
            .palette_sha256 = try allocator.dupe(u8, &entry.palette_sha256),
            .rect = .{
                .x = std.math.cast(i32, entry.rect.x) orelse return error.InvalidFieldArtPortrait,
                .y = std.math.cast(i32, entry.rect.y) orelse return error.InvalidFieldArtPortrait,
                .w = std.math.cast(i32, entry.rect.w) orelse return error.InvalidFieldArtPortrait,
                .h = std.math.cast(i32, entry.rect.h) orelse return error.InvalidFieldArtPortrait,
            },
        });
    }
    return result;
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
    const portrait = index.portraits.get(8).?;
    try std.testing.expectEqualStrings("portrait_008_hero", portrait.id);
    try std.testing.expectEqualStrings(&portraits[0].plane_sha256, portrait.plane_sha256);
    const poses = index.clips.get("room_character_008").?.poses;
    try std.testing.expectEqual(@as(usize, 4), poses.len);
    try std.testing.expectEqual(@as(u16, 12), poses[0].ticks);
    try std.testing.expectEqual(@as(u16, 13), poses[1].ticks);
}
