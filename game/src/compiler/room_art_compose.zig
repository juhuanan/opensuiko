//! Native P4 room art, scenery, and shared atlas composer.
//!
//! Replaces `export_opening_scene.py` + `compose_canonical_art.py` (room art,
//! scenery models, world terrain PNGs, crossing atlas, shared `atlas.png`,
//! `ui.zon`, `room.zon`, and `canonical_field_art.zon`).
const std = @import("std");
const ps1 = @import("ps1_release.zig");
const zon_fmt = @import("zon_fmt.zig");
const area_art = @import("area_art.zig");
const catalog = @import("catalog.zig");
const collision = @import("field_collision.zig");
const disc = @import("disc.zig");
const identity = @import("identity.zig");
const items = @import("items.zig");
const png = @import("rgba_png.zig");
const portrait_art = @import("portrait_art.zig");
const region = @import("region.zig");
const text = @import("text.zig");
const ui_art = @import("ui_art.zig");
const world_crossing = @import("world_crossing.zig");
const world_maps = @import("world_maps.zig");
const world_navigation = @import("world_navigation.zig");
const world_points = @import("world_points.zig");
const world_terrain = @import("world_terrain_art.zig");

const TitleOverride = struct { room: u8, title: []const u8 };
const AreaTitleSpec = struct {
    fname: []const u8,
    default_title: []const u8,
    overrides: []const TitleOverride = &.{},
};

const area_title_specs = [_]AreaTitleSpec{
    .{ .fname = "/VAA.BIN", .default_title = "Imperial Palace", .overrides = &.{
        .{ .room = 0, .title = "Imperial Palace" },
        .{ .room = 1, .title = "Gregminster Outskirts" },
        .{ .room = 2, .title = "Imperial Palace" },
    } },
    .{ .fname = "/VA1.BIN", .default_title = "Gregminster", .overrides = &.{
        .{ .room = 3, .title = "Inn" },
        .{ .room = 4, .title = "Inn 2F" },
        .{ .room = 5, .title = "Inn room" },
        .{ .room = 6, .title = "Gregminster Shops" },
        .{ .room = 7, .title = "Sonya's House" },
        .{ .room = 8, .title = "Gregminster Rune Shop" },
        .{ .room = 9, .title = "Milich's Mansion" },
        .{ .room = 10, .title = "Milich's Room" },
        .{ .room = 11, .title = "Gregminster Appraisal Shop" },
        .{ .room = 16, .title = "Kraze's mansion" },
        .{ .room = 17, .title = "Gregminster gate" },
    } },
    .{ .fname = "/VA2.BIN", .default_title = "Rockland", .overrides = &.{
        .{ .room = 3, .title = "Grady's mansion" },
        .{ .room = 4, .title = "Rockland Inn" },
        .{ .room = 5, .title = "Rockland Item Shop" },
        .{ .room = 6, .title = "Rockland Armory" },
        .{ .room = 7, .title = "Grady's mansion" },
        .{ .room = 8, .title = "Grady's mansion" },
        .{ .room = 9, .title = "Grady's mansion" },
        .{ .room = 10, .title = "Grady's dungeon" },
    } },
    .{ .fname = "/VA4.BIN", .default_title = "Magician's Island" },
    .{ .fname = "/VA7.BIN", .default_title = "Mt. Seifu", .overrides = &.{.{ .room = 0, .title = "Mt. Seifu Entrance" }} },
    .{ .fname = "/VA6.BIN", .default_title = "Kwaba Fortress" },
    .{ .fname = "/VB6.BIN", .default_title = "Great Forest", .overrides = &.{
        .{ .room = 0, .title = "Great Forest Entrance" },
        .{ .room = 6, .title = "Kobold Village" },
        .{ .room = 10, .title = "Great Forest Inn" },
    } },
    .{ .fname = "/VA3.BIN", .default_title = "Lenankamp", .overrides = &.{
        .{ .room = 1, .title = "Liberation Army Hideout" },
        .{ .room = 2, .title = "Keyaki Inn" },
        .{ .room = 3, .title = "Keyaki Inn" },
    } },
    .{ .fname = "/VA8.BIN", .default_title = "Mt. Tigerwolf", .overrides = &.{.{ .room = 10, .title = "Ledon's Inn" }} },
    .{ .fname = "/VA5.BIN", .default_title = "Sarady", .overrides = &.{
        .{ .room = 1, .title = "Sarady Inn" },
        .{ .room = 2, .title = "Sarady Shop" },
        .{ .room = 3, .title = "Sarady Back Room" },
    } },
    .{ .fname = "/VB1.BIN", .default_title = "Seika", .overrides = &.{.{ .room = 5, .title = "Seika School" }} },
    .{ .fname = "/VB2.BIN", .default_title = "Kaku", .overrides = &.{
        .{ .room = 5, .title = "Kaku Tavern" },
        .{ .room = 6, .title = "Kaku Tavern Basement" },
    } },
    .{ .fname = "/VB3.BIN", .default_title = "Kouan", .overrides = &.{
        .{ .room = 2, .title = "Kouan Inn" },
        .{ .room = 11, .title = "Lepant's Mansion" },
        .{ .room = 12, .title = "Lepant's Mansion" },
        .{ .room = 13, .title = "Lepant's Mansion" },
        .{ .room = 14, .title = "Lepant's Mansion" },
        .{ .room = 15, .title = "Lepant's Mansion" },
        .{ .room = 20, .title = "Lepant's Mansion" },
    } },
    .{ .fname = "/VB5.BIN", .default_title = "Toran Ruins" },
    .{ .fname = "/VAAD.BIN", .default_title = "Imperial Palace" },
    .{ .fname = "/VB5G.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB7D.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB8.BIN", .default_title = "Pirates' Hideout" },
    .{ .fname = "/VC1.BIN", .default_title = "Dwarves' Trail" },
    .{ .fname = "/VC2.BIN", .default_title = "Dwarves' Village" },
    .{ .fname = "/VC3.BIN", .default_title = "Dwarves' Vault" },
    .{ .fname = "/VC4.BIN", .default_title = "Pannu Yakuta" },
    .{ .fname = "/VC5.BIN", .default_title = "Great Forest" },
    .{ .fname = "/VC6.BIN", .default_title = "Neclord's Castle" },
    .{ .fname = "/VCD.BIN", .default_title = "Pannu Yakuta" },
    .{ .fname = "/VAC.BIN", .default_title = "Gregminster" },
    .{ .fname = "/VAD.BIN", .default_title = "Imperial Palace" },
    .{ .fname = "/VZ2.BIN", .default_title = "Rockland" },
    .{ .fname = "/VZ3.BIN", .default_title = "Lenankamp" },
    .{ .fname = "/VA4B.BIN", .default_title = "Magician's Island" },
    .{ .fname = "/VA9.BIN", .default_title = "Mt. Tigerwolf" },
    .{ .fname = "/VB4.BIN", .default_title = "Kouan Harbor" },
    .{ .fname = "/VB5A1.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5A2.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5AB.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5AG.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5B1.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5B2.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5B3.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5B4.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5BA.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5BB.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5BG.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5C1.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5C2.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5C3.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5C4.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5CA.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5CB.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5CC.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5CG.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB5I0.BIN", .default_title = "Lake Toran" },
    .{ .fname = "/VB5I2.BIN", .default_title = "Lake Toran" },
    .{ .fname = "/VB5I3.BIN", .default_title = "Lake Toran" },
    .{ .fname = "/VB5I4.BIN", .default_title = "Lake Toran" },
    .{ .fname = "/VB7.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB7A.BIN", .default_title = "Toran Castle" },
    .{ .fname = "/VB9.BIN", .default_title = "Lake Toran" },
    .{ .fname = "/VD1.BIN", .default_title = "Antei" },
    .{ .fname = "/VD2.BIN", .default_title = "Teien" },
    .{ .fname = "/VD3.BIN", .default_title = "Rikon" },
    .{ .fname = "/VD4.BIN", .default_title = "Liukan's Hermitage" },
    .{ .fname = "/VD5.BIN", .default_title = "Soniere Prison" },
    .{ .fname = "/VD6.BIN", .default_title = "Qlon" },
    .{ .fname = "/VD7.BIN", .default_title = "Cave of the Past" },
    .{ .fname = "/VE1.BIN", .default_title = "Kirov" },
    .{ .fname = "/VE2.BIN", .default_title = "Kalekka" },
    .{ .fname = "/VE3.BIN", .default_title = "Secret Factory" },
    .{ .fname = "/VE4.BIN", .default_title = "Lorimar" },
    .{ .fname = "/VE5.BIN", .default_title = "Warrior's Village" },
    .{ .fname = "/VE6.BIN", .default_title = "Neclord's Castle" },
    .{ .fname = "/VF1.BIN", .default_title = "Seek Valley" },
    .{ .fname = "/VF2.BIN", .default_title = "Dragon's Den" },
    .{ .fname = "/VF3.BIN", .default_title = "Dragon Knights' Fortress" },
    .{ .fname = "/VF4.BIN", .default_title = "Dragon Knights' Fortress" },
    .{ .fname = "/VG1.BIN", .default_title = "Northern Swallow Pass" },
    .{ .fname = "/VG2.BIN", .default_title = "Moravia Castle" },
    .{ .fname = "/VG3.BIN", .default_title = "Moravia" },
    .{ .fname = "/VH1.BIN", .default_title = "Shasarazade" },
    .{ .fname = "/VH2.BIN", .default_title = "Shasarazade" },
    .{ .fname = "/VI1.BIN", .default_title = "Gregminster Siege" },
    .{ .fname = "/VI2.BIN", .default_title = "Imperial Palace" },
    .{ .fname = "/VS1.BIN", .default_title = "Ending Scene" },
    .{ .fname = "/VS2.BIN", .default_title = "Ending Scene" },
    .{ .fname = "/VZ1.BIN", .default_title = "Gregminster" },
    .{ .fname = "/VZ5.BIN", .default_title = "Sarady" },
};

fn roomTitle(fname: []const u8, room_num: u8) []const u8 {
    for (area_title_specs) |spec| {
        if (!std.mem.eql(u8, spec.fname, fname)) continue;
        for (spec.overrides) |ov| if (ov.room == room_num) return ov.title;
        return spec.default_title;
    }
    return "Unknown";
}

pub fn portraitName(cid: u8) ?[]const u8 {
    return switch (cid) {
        1 => "cleo",
        2 => "gremio",
        3 => "camille",
        4 => "kirkis",
        6 => "pahn",
        9 => "sylvina",
        10 => "sonya",
        12 => "varkas",
        14 => "kuromimi",
        16 => "kasim",
        19 => "futch",
        21 => "humphrey",
        25 => "kwanda",
        26 => "luc",
        27 => "mathiu",
        28 => "milich",
        31 => "sydonia",
        32 => "tai_ho",
        35 => "viktor",
        36 => "valeria",
        38 => "yam_koo",
        46 => "marie",
        70 => "maas",
        75 => "stallion",
        103 => "marco",
        105 => "chandler",
        108 => "ted",
        109 => "odessa",
        110 => "teo",
        111 => "barbarosa",
        112 => "windy",
        113 => "kraze",
        114 => "kanaan",
        117 => "ain_gide",
        118 => "leknaat",
        else => null,
    };
}

const opening_room_order = [_][]const u8{
    "vaa_room_0", "vaa_room_1", "vaa_room_2", "vaa_room_10",
    "va1_room_0", "va1_room_1", "va1_room_2",
};

const world_room_order = [_]world_maps.Region{ .a, .b, .c, .d, .e, .f, .g, .h, .k, .z, .j };

fn worldTitle(reg: world_maps.Region) []const u8 {
    return switch (reg) {
        .a => "World map",
        .b => "Toran region",
        .c => "Region C",
        .d => "Region D",
        .e => "Region E",
        .f => "Region F",
        .g => "Region G",
        .h => "Region H",
        .j => "Lake Toran",
        .k => "Region K",
        .z => "Region Z",
    };
}

const AreaCacheEntry = struct {
    entry: catalog.CatalogEntry,
    data: []const u8,
    lzss: area_art.LzssCache,
};

const AreaCache = struct {
    io: std.Io,
    allocator: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    map: std.StringHashMap(AreaCacheEntry),

    fn init(io: std.Io, allocator: std.mem.Allocator, image: *disc.Image, entries: []const catalog.CatalogEntry) AreaCache {
        return .{
            .io = io,
            .allocator = allocator,
            .image = image,
            .entries = entries,
            .map = std.StringHashMap(AreaCacheEntry).init(allocator),
        };
    }

    fn deinit(self: *AreaCache) void {
        var it = self.map.valueIterator();
        while (it.next()) |v| {
            v.lzss.deinit();
            self.allocator.free(v.data);
        }
        self.map.deinit();
    }

    fn get(self: *AreaCache, path: []const u8) !*AreaCacheEntry {
        const gop = try self.map.getOrPut(path);
        if (!gop.found_existing) {
            const entry = try catalog.findEntry(self.entries, path);
            const data = try self.image.extract(self.io, self.allocator, entry.lba, entry.size);
            gop.value_ptr.* = .{
                .entry = entry,
                .data = data,
                .lzss = area_art.LzssCache.init(self.allocator),
            };
        }
        return gop.value_ptr;
    }
};

fn portraitRgbaImage(allocator: std.mem.Allocator, payload: portrait_art.Payload) !area_art.RgbaImage {
    const img = try area_art.RgbaImage.init(allocator, portrait_art.side, portrait_art.side, .{ 0, 0, 0, 0 });
    const px = payload.pixels();
    @memcpy(img.pixels, &px);
    return img;
}

/// Facing order used by the player clip table. `area_art` names the
/// directions with the same lowercase words, so the ZON payload can carry the
/// enum literal the runtime `field.Direction` expects.
pub const Direction = enum { down, up, left, right };

/// One textured room quad. Field names and meaning match the runtime
/// `field.Draw`; optional fields are omitted from ZON when unset.
pub const RoomDraw = struct {
    rect: area_art.Rect,
    x: i32,
    y: i32,
    depth: i32,
    scenery_object: ?usize = null,
    hidden_by: ?u32 = null,
    frames: ?[]const area_art.DrawFrame = null,
};

pub const Room = struct {
    id: []const u8,
    title: []const u8,
    width: u32,
    height: u32,
    walkable: []const u8,
    boat_walkable: ?[]const u8 = null,
    boat_rapids: ?world_navigation.Rapids = null,
    draws: []const RoomDraw,
    npcs: [0]u32,
    exits: []const world_points.Exit,
    events: [0]u32,
    scenery_atlas: ?[]const u8 = null,
    scenery_model: ?area_art.SceneryModel = null,
    wheel_map: ?u32 = null,
    source_area: ?[]const u8 = null,
};

/// One direction's player clip (`room.zon.player_clips`).
pub const CharacterClip = struct {
    direction: Direction,
    idle_frame: usize,
    flags: ?u8 = null,
    frames: []const area_art.ClipFrame,
};

/// One packed portrait. `id` is the previous map key ("8", ...) so runtime
/// lookup keeps the same identity.
pub const Portrait = struct {
    id: []const u8,
    character: u8,
    width: u16,
    height: u16,
    plane_sha256: [64]u8,
    palette_sha256: [64]u8,
    rect: area_art.Rect,
};

pub const FieldArtClip = struct {
    rect: area_art.Rect,
    anchor_x: u8,
    anchor_y: u8,
    ticks: u16,
};

/// The four idle poses for one NPC binding. `id` is the previous map key
/// (`{room}_character_{id}`), retained verbatim.
pub const CharacterClips = struct {
    id: []const u8,
    clips: [4]FieldArtClip,
    walking: ?[4]CharacterClip = null,
    resting: ?[4]FieldArtClip = null,
    direction_count: u3 = 4,
    party_graphic: bool = false,
};

fn restingPoses(scratch: std.mem.Allocator, data: []const u8, bind: area_art.NpcBinding, vram: *const area_art.PsxVram, packer: *area_art.RectPacker) !?[4]FieldArtClip {
    const idle = area_art.descriptorSheet(data, bind.context, 0, 1) orelse return error.MissingWalkingFrame;
    if (data[idle.sheet + 3] >= 48) return null;
    var result: [4]FieldArtClip = undefined;
    for (&result, 4..) |*frame, variant| {
        const d: u8 = @intCast(variant);
        const clip = area_art.descriptorSheet(data, bind.context, d, 0) orelse return error.MissingWalkingFrame;
        if (data[clip.descriptor] != 1) return error.InvalidWalkingClip;
        var pose = try area_art.renderNpcFrame(scratch, data, bind, vram, d, 0) orelse return error.MissingWalkingFrame;
        defer pose.image.deinit(scratch);
        frame.* = .{ .rect = try packer.add(pose.image, true), .anchor_x = pose.anchor_x, .anchor_y = pose.anchor_y, .ticks = pose.ticks };
    }
    return result;
}

fn walkingClips(allocator: std.mem.Allocator, scratch: std.mem.Allocator, data: []const u8, bind: area_art.NpcBinding, vram: *const area_art.PsxVram, packer: *area_art.RectPacker, poses: [4]FieldArtClip, direction_count: u3) ![4]CharacterClip {
    var result: [4]CharacterClip = undefined;
    for (&result, poses, 0..) |*clip, idle, variant| {
        const d: u8 = @intCast(variant);
        if (variant >= direction_count) {
            clip.* = result[0];
            clip.direction = @fromBackingInt(@intCast(variant));
            continue;
        }
        const first = area_art.descriptorSheet(data, bind.context, d, 0) orelse return error.MissingWalkingFrame;
        const count = data[first.descriptor];
        if (count == 0 or count > 64) return error.InvalidWalkingClip;
        const idle_frame: usize = @intFromBool(count > 1);
        const frames = try allocator.alloc(area_art.ClipFrame, count);
        for (frames, 0..) |*frame, i| {
            if (i == idle_frame) {
                frame.* = .{ .rect = idle.rect, .anchor_x = idle.anchor_x, .anchor_y = idle.anchor_y, .ticks = idle.ticks };
            } else {
                var pose = try area_art.renderNpcFrame(scratch, data, bind, vram, d, i) orelse return error.MissingWalkingFrame;
                defer pose.image.deinit(scratch);
                frame.* = .{ .rect = try packer.add(pose.image, true), .anchor_x = pose.anchor_x, .anchor_y = pose.anchor_y, .ticks = pose.ticks };
            }
        }
        clip.* = .{ .direction = @fromBackingInt(@intCast(variant)), .idle_frame = idle_frame, .flags = data[first.descriptor + 1], .frames = frames };
    }
    return result;
}

/// Top-level `room.zon`. Required fields have no defaults: a default would
/// make `stringifyCompactAlloc` drop the field, and it would also let an
/// anonymous all-comptime literal collapse to `.{}`.
pub const RoomDocument = struct {
    schema: []const u8,
    atlas: []const u8,
    cell_size: u32,
    start_room: []const u8,
    start_x: u32,
    start_y: u32,
    step_ticks: u32,
    interaction_offsets: [4]InteractionOffset,
    player_clips: [4]CharacterClip,
    rooms: []const Room,
    world_entries: []const world_points.Entry,
    initial_world_entry: ?[]const u8,
};

pub const InteractionOffset = struct { x: i32, y: i32 };

/// Top-level `canonical_field_art.zon`, with typed deterministic slices in
/// place of the previous string-keyed maps.
pub const FieldArtDocument = struct {
    schema: []const u8,
    decoder: []const u8,
    portraits: []const Portrait,
    character_clips: []const CharacterClips,
};

fn portraitOrder(_: void, a: Portrait, b: Portrait) bool {
    if (a.character != b.character) return a.character < b.character;
    return std.mem.order(u8, a.id, b.id) == .lt;
}

fn characterClipsOrder(_: void, a: CharacterClips, b: CharacterClips) bool {
    return std.mem.order(u8, a.id, b.id) == .lt;
}

fn sortPortraits(list: []Portrait) void {
    std.mem.sort(Portrait, list, {}, portraitOrder);
}

fn sortCharacterClips(list: []CharacterClips) void {
    std.mem.sort(CharacterClips, list, {}, characterClipsOrder);
}

pub fn compileToDir(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    out_dir_path: []const u8,
    art_out_path: ?[]const u8,
) !void {
    if (std.mem.indexOf(u8, out_dir_path, "kit/work/accepted") != null or
        std.mem.indexOf(u8, out_dir_path, "assets_zig") != null)
    {
        return error.RefusedStagingWrite;
    }
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const exe = try ps1.executables(io, arena, image, entries);
    const layout = try ps1.RoomLayout.forRelease(exe.profile.id);

    var area_cache = AreaCache.init(io, gpa, image, entries);
    defer area_cache.deinit();

    var out_dir = try std.Io.Dir.cwd().createDirPathOpen(io, out_dir_path, .{});
    defer out_dir.close(io);
    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);
    var travel_dir = try out_dir.createDirPathOpen(io, "travel", .{});
    defer travel_dir.close(io);

    // 1. Opening base atlas (4096-wide shelf) matching fresh export_opening_scene.py
    var opening_atlas = try area_art.ShelfAtlas.init(gpa, 4096, 4096);
    defer opening_atlas.deinit(gpa);
    // The first opening shelf contains a tall map beside short sprites.
    // Check every allocation against the space beneath those sprites.
    const idle_region: area_art.PackRegion = .{ .x0 = 2048, .y0 = 128, .x1 = 4096, .y1 = 800 };
    opening_atlas.reserved = idle_region;

    const shu_entry = try catalog.findEntry(entries, "DATA/04_PLAY/SHU.BIN");
    const shu_data = try image.extract(io, arena, shu_entry.lba, shu_entry.size);
    const raw_player_clips = try area_art.playFieldClips(arena, shu_data, &opening_atlas);
    var player_clips: [4]CharacterClip = undefined;
    for (raw_player_clips, &player_clips) |c, *dst| {
        dst.* = .{
            .direction = std.meta.stringToEnum(Direction, c.direction.?) orelse return error.UnknownHeroDirection,
            .idle_frame = c.idle_frame,
            .flags = c.flags,
            .frames = c.frames,
        };
    }

    const vaa_cache = try area_cache.get("DATA/01_AREA.A/VAA.BIN");
    var known_opening_npcs: [256]bool = @splat(false);
    for ([2]u8{ 2, 1 }) |rn| {
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();
        const draws = try area_art.roomDraws(sa, vaa_cache.data, rn, &opening_atlas, false, &vaa_cache.lzss);
        _ = draws;
        const rec = area_art.roomRecord(vaa_cache.data, rn).?;
        const sec = area_art.sectionOffset(vaa_cache.data, rec.section).?;
        var mat = try area_art.loadSceneMaterials(vaa_cache.data, sec, &vaa_cache.lzss);
        defer mat.vram.deinit(vaa_cache.lzss.allocator);
        const binds = try area_art.loadNpcContexts(sa, vaa_cache.data, sec, &mat.vram, mat.slot_start, &vaa_cache.lzss);
        for (binds) |bind| {
            if (known_opening_npcs[bind.cid]) continue;
            known_opening_npcs[bind.cid] = true;
            _ = try area_art.characterClips(sa, vaa_cache.data, bind, &mat.vram, &opening_atlas);
        }
    }

    // Opening dialogue portraits (8, 110, 111, 112)
    {
        const vaa_r2_rec = area_art.roomRecord(vaa_cache.data, 2).?;
        const vaa_r2_sec = area_art.sectionOffset(vaa_cache.data, vaa_r2_rec.section).?;
        var mat = try area_art.loadSceneMaterials(vaa_cache.data, vaa_r2_sec, &vaa_cache.lzss);
        defer mat.vram.deinit(vaa_cache.lzss.allocator);
        const r2_binds = try area_art.loadNpcContexts(arena, vaa_cache.data, vaa_r2_sec, &mat.vram, mat.slot_start, &vaa_cache.lzss);
        for ([4]u8{ 8, 110, 111, 112 }) |code| {
            var payload: portrait_art.Payload = undefined;
            if (code == 8) {
                const ioff = std.mem.readInt(u32, shu_data[44..48], .little);
                const poff = std.mem.readInt(u32, shu_data[48..52], .little);
                payload = try portrait_art.decodePayload(arena, shu_data, ioff, poff);
            } else {
                const bind = for (r2_binds) |b| {
                    if (b.cid == code) break b;
                } else return error.MissingOpeningPortrait;
                const ioff = area_art.ptrAt(vaa_cache.data, bind.record + 4) orelse return error.MissingOpeningPortrait;
                const poff = area_art.ptrAt(vaa_cache.data, bind.record + 8) orelse return error.MissingOpeningPortrait;
                payload = try portrait_art.decodePayload(arena, vaa_cache.data, ioff, poff);
            }
            var pimg = try portraitRgbaImage(arena, payload);
            defer pimg.deinit(arena);
            _ = try opening_atlas.add(pimg);
        }
    }

    // UI glyphs and window pieces (9)
    const ui_bytes = if (exe.profile.id == .japan_1_1) jp_ui: {
        const ui_contrib = try ui_art.compileJapanese(arena, exe, layout);
        const glyph_rects = try arena.alloc(?ui_art.AtlasRect, ui_contrib.glyphs.len);
        for (ui_contrib.glyphs, glyph_rects) |g, *gr| {
            if (g.pixels) |px| {
                var gimg = try area_art.RgbaImage.init(arena, 12, 12, .{ 0, 0, 0, 0 });
                defer gimg.deinit(arena);
                @memcpy(gimg.pixels, &px);
                const r = try opening_atlas.add(gimg);
                gr.* = .{ .x = @intCast(r.x), .y = @intCast(r.y), .w = @intCast(r.w), .h = @intCast(r.h) };
            } else {
                gr.* = null;
            }
        }
        var window_rects: [9]ui_art.AtlasRect = undefined;
        for (ui_contrib.window, &window_rects) |wpiece, *wr| {
            var wimg = try area_art.RgbaImage.init(arena, 12, 12, .{ 0, 0, 0, 0 });
            defer wimg.deinit(arena);
            @memcpy(wimg.pixels, &wpiece.pixels);
            const r = try opening_atlas.add(wimg);
            wr.* = .{ .x = @intCast(r.x), .y = @intCast(r.y), .w = @intCast(r.w), .h = @intCast(r.h) };
        }
        const cropped = opening_atlas.croppedPixels();
        const placed_ui = try ui_art.placedJapaneseFont(arena, &ui_contrib, glyph_rects, window_rects, @intCast(cropped.width), @intCast(cropped.height));
        break :jp_ui try zon_fmt.stringifyCompactAlloc(arena, placed_ui);
    } else western_ui: {
        const ui_contrib = try ui_art.compile(arena, exe, layout);
        var glyph_rects: [73]?ui_art.AtlasRect = undefined;
        for (ui_contrib.glyphs, &glyph_rects) |g, *gr| {
            if (g.pixels) |px| {
                var gimg = try area_art.RgbaImage.init(arena, 8, 12, .{ 0, 0, 0, 0 });
                defer gimg.deinit(arena);
                @memcpy(gimg.pixels, &px);
                const r = try opening_atlas.add(gimg);
                gr.* = .{ .x = @intCast(r.x), .y = @intCast(r.y), .w = @intCast(r.w), .h = @intCast(r.h) };
            } else {
                gr.* = null;
            }
        }
        const cropped_w_only = if (text.active_charmap_spec) |spec| ext_ui: {
            const extras = try ui_art.compileExtraCharmapGlyphs(arena, exe, layout, spec);
            const extra_rects = try arena.alloc(ui_art.AtlasRect, extras.len);
            for (extras, extra_rects) |eg, *er| {
                var eimg = try area_art.RgbaImage.init(arena, 8, 12, .{ 0, 0, 0, 0 });
                defer eimg.deinit(arena);
                @memcpy(eimg.pixels, &eg.pixels);
                const r = try opening_atlas.add(eimg);
                er.* = .{ .x = @intCast(r.x), .y = @intCast(r.y), .w = @intCast(r.w), .h = @intCast(r.h) };
            }
            var window_rects: [9]ui_art.AtlasRect = undefined;
            for (ui_contrib.window, &window_rects) |wpiece, *wr| {
                var wimg = try area_art.RgbaImage.init(arena, 12, 12, .{ 0, 0, 0, 0 });
                defer wimg.deinit(arena);
                @memcpy(wimg.pixels, &wpiece.pixels);
                const r = try opening_atlas.add(wimg);
                wr.* = .{ .x = @intCast(r.x), .y = @intCast(r.y), .w = @intCast(r.w), .h = @intCast(r.h) };
            }
            const cropped = opening_atlas.croppedPixels();
            const placed_ui = try ui_art.placedExtendedFont(arena, &ui_contrib, glyph_rects, extras, extra_rects, window_rects, @intCast(cropped.width), @intCast(cropped.height));
            break :ext_ui try zon_fmt.stringifyCompactAlloc(arena, placed_ui);
        } else std_ui: {
            var window_rects: [9]ui_art.AtlasRect = undefined;
            for (ui_contrib.window, &window_rects) |wpiece, *wr| {
                var wimg = try area_art.RgbaImage.init(arena, 12, 12, .{ 0, 0, 0, 0 });
                defer wimg.deinit(arena);
                @memcpy(wimg.pixels, &wpiece.pixels);
                const r = try opening_atlas.add(wimg);
                wr.* = .{ .x = @intCast(r.x), .y = @intCast(r.y), .w = @intCast(r.w), .h = @intCast(r.h) };
            }
            const cropped = opening_atlas.croppedPixels();
            const placed_ui = try ui_art.placedFont(arena, &ui_contrib, glyph_rects, window_rects, @intCast(cropped.width), @intCast(cropped.height));
            break :std_ui try zon_fmt.stringifyCompactAlloc(arena, placed_ui);
        };
        break :western_ui cropped_w_only;
    };
    const cropped_open = opening_atlas.croppedPixels();
    try out_dir.writeFile(io, .{ .sub_path = "ui.zon", .data = ui_bytes });

    // Retain the original shared rectangles. Walking frames occupy the bottom band.
    var canonical_atlas = try area_art.RgbaImage.init(gpa, 4096, 4096, .{ 0, 0, 0, 0 });
    defer canonical_atlas.deinit(gpa);
    canonical_atlas.paste(.{
        .width = cropped_open.width,
        .height = cropped_open.height,
        .pixels = @constCast(cropped_open.pixels),
    }, 0, 0);

    // 3. Preserve existing room indices and atlas rectangles when adding scripted entrances.
    const discovered = try region.discoverAreaRooms(arena, image, io, entries);

    std.sort.block(region.RoomRef, discovered, {}, struct {
        fn less(_: void, left: region.RoomRef, right: region.RoomRef) bool {
            return !left.scripted_entry and right.scripted_entry;
        }
    }.less);

    // The opening and world rooms precede the rest of the field rooms.
    var room_list: std.ArrayList(Room) = .empty;
    var room_index_by_id = std.StringHashMap(usize).init(arena);
    for (opening_room_order) |oid| {
        try room_index_by_id.put(oid, room_list.items.len);
        try room_list.append(arena, undefined);
    }

    // World rooms & static world PNGs + crossing
    for (world_room_order) |reg| {
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();
        const res = try world_maps.load(io, sa, image, entries, reg);
        const nav_proj = try world_navigation.projectForLayout(arena, reg, res.map, exe.main.body, layout);

        var draws: []const RoomDraw = &.{};
        var scenery_atlas: ?[]const u8 = null;
        if (world_terrain.placement(reg)) |target| {
            const scenery_image = try world_terrain.compileStatic(sa, res);
            const wdraw = world_terrain.drawFor(reg, scenery_image).?;
            switch (target) {
                .shared_atlas => |origin| {
                    canonical_atlas.paste(.{
                        .width = scenery_image.width,
                        .height = scenery_image.height,
                        .pixels = @constCast(scenery_image.pixels),
                    }, origin.x, origin.y);
                },
                .scenery_atlas => |rel_path| {
                    scenery_atlas = rel_path;
                    const encoded = try scenery_image.encode(sa);
                    try out_dir.writeFile(io, .{ .sub_path = rel_path, .data = encoded });
                },
            }
            const dslice = try arena.alloc(RoomDraw, 1);
            dslice[0] = .{
                .rect = .{ .x = wdraw.rect.x, .y = wdraw.rect.y, .w = wdraw.rect.w, .h = wdraw.rect.h },
                .x = wdraw.x,
                .y = wdraw.y,
                .depth = wdraw.depth,
                .hidden_by = null,
                .frames = &.{},
            };
            draws = dslice;
        }
        const rid = reg.roomId();
        try room_index_by_id.put(rid, room_list.items.len);
        try room_list.append(arena, .{
            .id = rid,
            .title = worldTitle(reg),
            .width = nav_proj.width,
            .height = nav_proj.height,
            .walkable = nav_proj.walkable,
            .boat_walkable = nav_proj.boat_walkable,
            .boat_rapids = nav_proj.boat_rapids,
            .draws = draws,
            .npcs = .{},
            .exits = &.{},
            .events = .{},
            .scenery_atlas = scenery_atlas,
        });
    }

    const boat = try world_crossing.compileForLayout(io, arena, image, entries, exe.main, layout);
    try travel_dir.writeFile(io, .{ .sub_path = "crossing.png", .data = boat.png_bytes });
    try travel_dir.writeFile(io, .{ .sub_path = std.fs.path.basename(world_crossing.zon_path), .data = try boat.zon(arena) });

    // 4. Compile all discovered field rooms (room PNGs, walkable grids, draws, scenery_model)
    for (discovered) |ref| {
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();

        const ac = try area_cache.get(ref.file);
        const rec = area_art.roomRecord(ac.data, ref.room) orelse return error.MissingRoomRecord;
        const sec = area_art.sectionOffset(ac.data, rec.section) orelse return error.MissingSection;

        const grid = try collision.loadAreaRoomWalkableGrid(sa, ac.data, sec, ref.fname, ref.room);
        const walkable_str = try arena.alloc(u8, grid.cells.len);
        for (grid.cells, walkable_str) |c, *ch| ch.* = if (c == 1) '1' else '0';

        var room_atlas = try area_art.ShelfAtlas.init(sa, 2048, 4096);
        const raw_draws = try area_art.roomDraws(sa, ac.data, ref.room, &room_atlas, true, &ac.lzss);
        var draws_list: std.ArrayList(area_art.DrawEntry) = .empty;
        try draws_list.appendSlice(sa, raw_draws);

        const templates = try area_art.roomTemplates(sa, ac.data, ref.room);
        const relocations = try area_art.roomRelocations(sa, ac.data, ref.room);
        const scenery_model = try area_art.exportSceneryModel(arena, ac.data, ref.room, templates, relocations);
        try area_art.bindExistingTemplateDraws(sa, ac.data, ref.room, templates, relocations, &draws_list);

        const room_draws = try arena.alloc(RoomDraw, draws_list.items.len);
        for (draws_list.items, room_draws) |d, *rd| {
            rd.* = .{
                .rect = d.rect,
                .x = d.x,
                .y = d.y,
                .depth = d.depth,
                .scenery_object = d.scenery_object,
                .frames = if (d.frames.len > 0) try arena.dupe(area_art.DrawFrame, d.frames) else null,
            };
        }

        const rel_png = try std.fmt.allocPrint(arena, "field/{s}.png", .{ref.id});
        const cropped = room_atlas.croppedPixels();
        const png_bytes = try png.encode(sa, cropped.width, cropped.height, cropped.pixels);
        try out_dir.writeFile(io, .{ .sub_path = rel_png, .data = png_bytes });

        const wheel_map: ?u32 = if (std.mem.eql(u8, ref.id, "vb3_room_28")) 1 else null;
        const room_obj: Room = .{
            .id = ref.id,
            .title = roomTitle(ref.fname, ref.room),
            .width = @intCast(grid.width * 8),
            .height = @intCast(grid.height * 8),
            .walkable = walkable_str,
            .draws = room_draws,
            .npcs = .{},
            .exits = &.{},
            .events = .{},
            .scenery_atlas = rel_png,
            .scenery_model = scenery_model,
            .wheel_map = wheel_map,
        };

        if (room_index_by_id.get(ref.id)) |slot| {
            room_list.items[slot] = room_obj;
        } else {
            try room_index_by_id.put(ref.id, room_list.items.len);
            try room_list.append(arena, room_obj);
        }
    }

    // 5. Pack portraits (36) + idle NPC clips across the discovered rooms into canonical_atlas
    var packer = area_art.RectPacker.init(gpa, &canonical_atlas, &.{
        .{ .x0 = 1664, .y0 = 2869, .x1 = 4096, .y1 = 3572 },
        .{ .x0 = 2240, .y0 = 1940, .x1 = 2816, .y1 = 2804 },
    });
    defer packer.deinit();
    var walk_packer = area_art.RectPacker.init(gpa, &canonical_atlas, &.{.{ .x0 = 0, .y0 = 3572, .x1 = 4096, .y1 = 4096 }});
    defer walk_packer.deinit();
    // Keep walking frame rectangles stable for resident snapshots from older packages.
    var idle_packer = area_art.RectPacker.init(gpa, &canonical_atlas, &.{idle_region});
    defer idle_packer.deinit();

    var portraits_list: std.ArrayList(Portrait) = .empty;
    var clips_list: std.ArrayList(CharacterClips) = .empty;

    // Pack Hero portrait ("8") first
    {
        const ioff = std.mem.readInt(u32, shu_data[44..48], .little);
        const poff = std.mem.readInt(u32, shu_data[48..52], .little);
        const payload = try portrait_art.decodePayload(arena, shu_data, ioff, poff);
        var pimg = try portraitRgbaImage(arena, payload);
        defer pimg.deinit(arena);
        try portraits_list.append(arena, .{
            .id = "8",
            .character = 8,
            .width = portrait_art.side,
            .height = portrait_art.side,
            .plane_sha256 = identity.sha256Hex(payload.indices),
            .palette_sha256 = identity.sha256Hex(payload.palette_le),
            .rect = try packer.add(pimg, true),
        });
    }

    var packed_portraits: [256]bool = @splat(false);
    packed_portraits[8] = true;
    var play_sources: [256]?catalog.PlayResource = @splat(null);
    for (try catalog.loadPlayResourcesForRelease(io, arena, image, entries, exe.profile.id)) |resource| play_sources[resource.character_id] = resource;
    var play_art: [256]?CharacterClips = @splat(null);

    for (discovered) |ref| {
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const sa = scratch.allocator();

        const ac = try area_cache.get(ref.file);
        const rec = area_art.roomRecord(ac.data, ref.room).?;
        const sec = area_art.sectionOffset(ac.data, rec.section).?;
        var mat = try area_art.loadSceneMaterials(ac.data, sec, &ac.lzss);
        defer mat.vram.deinit(ac.lzss.allocator);
        const binds = try area_art.loadNpcContexts(sa, ac.data, sec, &mat.vram, mat.slot_start, &ac.lzss);
        const room_record = (try region.roomRecord(ac.data, ref.room)) orelse return error.MissingRoomRecord;
        const width = try catalog.readU16(ac.data, sec) * 2;
        const height = try catalog.readU16(ac.data, sec + 2) * 2;
        var placed: std.StaticBitSet(256) = .empty;
        var walkers: std.StaticBitSet(256) = .empty;
        var animated: std.StaticBitSet(256) = .empty;
        var proximity_walkers: std.StaticBitSet(256) = .empty;
        for (try region.roomEntities(sa, ac.data, room_record)) |entity| {
            if (entity.id >= 256) continue;
            if (entity.constructsActor() and entity.x_half > 0 and entity.x_half < width and
                entity.y_half > 0 and entity.y_half < height) placed.set(entity.id);
            if (entity.animatesAtRest()) animated.set(entity.id);
            if (!entity.wanderingResident()) continue;
            walkers.set(entity.id);
            if (entity.flags & 0x100 != 0) proximity_walkers.set(entity.id);
        }
        const SortCid = struct {
            fn less(_: void, a: area_art.NpcBinding, b: area_art.NpcBinding) bool {
                return a.cid < b.cid;
            }
        };
        std.mem.sort(area_art.NpcBinding, binds, {}, SortCid.less);

        var missing = placed;
        for (binds) |original_bind| {
            var bind = original_bind;
            missing.unset(bind.cid);
            if (!packed_portraits[bind.cid]) {
                if (portraitName(bind.cid)) |_| {
                    const ioff_opt = area_art.ptrAt(ac.data, bind.record + 4);
                    const poff_opt = area_art.ptrAt(ac.data, bind.record + 8);
                    if (ioff_opt != null and poff_opt != null) {
                        const payload = try portrait_art.decodePayload(sa, ac.data, ioff_opt.?, poff_opt.?);
                        var pimg = try portraitRgbaImage(sa, payload);
                        defer pimg.deinit(sa);
                        try portraits_list.append(arena, .{
                            .id = try std.fmt.allocPrint(arena, "{d}", .{bind.cid}),
                            .character = bind.cid,
                            .width = portrait_art.side,
                            .height = portrait_art.side,
                            .plane_sha256 = identity.sha256Hex(payload.indices),
                            .palette_sha256 = identity.sha256Hex(payload.palette_le),
                            .rect = try packer.add(pimg, true),
                        });
                        packed_portraits[bind.cid] = true;
                    }
                }
            }

            if (bind.context == 0) continue;
            var poses: [4]FieldArtClip = undefined;
            var ok = true;
            for (0..4) |variant| {
                const pose_opt = try area_art.renderIdlePose(sa, ac.data, bind, &mat.vram, @intCast(variant));
                if (pose_opt) |pose| {
                    var pimg = pose.image;
                    defer pimg.deinit(sa);
                    poses[variant] = .{
                        .rect = try packer.add(pimg, true),
                        .anchor_x = pose.anchor_x,
                        .anchor_y = pose.anchor_y,
                        .ticks = pose.ticks,
                    };
                } else {
                    ok = false;
                    break;
                }
            }
            const directions: u3 = @intCast(@min(4, try catalog.readU16(ac.data, bind.context + 2)));
            // Some stationary banks only define the poses their actors use.
            // Keep the older atlas allocations stable, including any poses
            // packed before an incomplete four-direction lookup stopped.
            if (!ok and placed.isSet(bind.cid) and directions > 0 and directions < 4) {
                bind.preserve_anchor = true;
                for (0..directions) |d| {
                    var pose = try area_art.renderIdlePose(sa, ac.data, bind, &mat.vram, @intCast(d)) orelse return error.MissingResidentPose;
                    defer pose.image.deinit(sa);
                    poses[d] = .{ .rect = try idle_packer.add(pose.image, true), .anchor_x = pose.anchor_x, .anchor_y = pose.anchor_y, .ticks = pose.ticks };
                }
                @memset(poses[directions..], poses[0]);
                ok = true;
            }
            if (ok) {
                try clips_list.append(arena, .{
                    .id = try std.fmt.allocPrint(arena, "{s}_character_{d:0>3}", .{ ref.id, bind.cid }),
                    .clips = poses,
                    .walking = if (walkers.isSet(bind.cid) or animated.isSet(bind.cid))
                        try walkingClips(arena, sa, ac.data, bind, &mat.vram, if (walkers.isSet(bind.cid)) &walk_packer else &idle_packer, poses, directions)
                    else
                        null,
                    .resting = if (proximity_walkers.isSet(bind.cid)) try restingPoses(sa, ac.data, bind, &mat.vram, &walk_packer) else null,
                    .direction_count = directions,
                });
            }
        }
        // The source searches the loaded party only after the area lookup misses.
        var omitted = missing.iterator(.{});
        while (omitted.next()) |cid| {
            const resource = play_sources[cid] orelse continue;
            if (play_art[cid] == null) {
                const bytes = try image.extract(io, sa, resource.lba, resource.size);
                const clips = try area_art.playFieldClips(arena, bytes, &idle_packer);
                var art: CharacterClips = .{ .id = "", .clips = undefined, .party_graphic = true };
                var walking: [4]CharacterClip = undefined;
                for (clips, 0..) |clip, d| {
                    const idle = clip.frames[clip.idle_frame];
                    art.clips[d] = .{ .rect = idle.rect, .anchor_x = idle.anchor_x, .anchor_y = idle.anchor_y, .ticks = idle.ticks };
                    walking[d] = .{ .direction = @fromBackingInt(@intCast(d)), .idle_frame = clip.idle_frame, .flags = clip.flags orelse 3, .frames = clip.frames };
                }
                art.walking = walking;
                play_art[cid] = art;
            }
            var art = play_art[cid].?;
            art.id = try std.fmt.allocPrint(arena, "{s}_character_{d:0>3}", .{ ref.id, cid });
            try clips_list.append(arena, art);
        }
    }

    // Deterministic document order: portraits by character/id, clips by id.
    sortPortraits(portraits_list.items);
    sortCharacterClips(clips_list.items);
    const portraits = try portraits_list.toOwnedSlice(arena);
    const character_clips = try clips_list.toOwnedSlice(arena);

    // Write the shared atlas.
    {
        const atlas_png = try png.encode(gpa, canonical_atlas.width, canonical_atlas.height, canonical_atlas.pixels);
        defer gpa.free(atlas_png);
        try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });
    }

    // 6. Bind world entrances (world_points.zig) onto room.zon
    const dirs = try world_points.decodeForLayout(arena, exe.main.body, entries, layout);
    const point_rooms = try arena.alloc(world_points.Room, room_list.items.len);
    for (room_list.items, point_rooms) |r, *pr| {
        pr.* = .{ .id = r.id, .width = r.width, .height = r.height, .walkable = r.walkable };
    }
    const projected = try world_points.project(arena, dirs, point_rooms);
    const start_area = world_points.sourceArea(dirs, "vaa_room_2");
    const initial_entry = try world_points.initialEntry(exe.boot, start_area, projected);

    for (room_list.items) |*r| {
        r.source_area = world_points.sourceArea(dirs, r.id);
        for (projected.entries) |entry| {
            if (!std.mem.eql(u8, r.id, entry.world_room)) continue;
            var exits: std.ArrayList(world_points.Exit) = .empty;
            for (projected.placements) |placement| {
                if (std.mem.eql(u8, r.id, placement.world_room)) try exits.append(arena, placement.exit);
            }
            r.exits = try exits.toOwnedSlice(arena);
            break;
        }
    }

    const room_doc: RoomDocument = .{
        .schema = "suikoden-room/18",
        .atlas = "atlas.png",
        .cell_size = 8,
        .start_room = "vaa_room_2",
        .start_x = 512,
        .start_y = 584,
        .step_ticks = 4,
        .interaction_offsets = [4]InteractionOffset{
            .{ .x = 0, .y = 16 },
            .{ .x = 0, .y = -8 },
            .{ .x = -16, .y = 0 },
            .{ .x = 16, .y = 0 },
        },
        .player_clips = player_clips,
        .rooms = room_list.items,
        .world_entries = projected.entries,
        .initial_world_entry = initial_entry,
    };
    const room_bytes = try zon_fmt.stringifyCompactAlloc(arena, room_doc);
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_bytes });

    // 7. Write canonical_field_art.zon
    const art_doc: FieldArtDocument = .{
        .schema = "suikoden-canonical-field-art/3",
        .decoder = "room_art_compose.zig/2; area_art.zig",
        .portraits = portraits,
        .character_clips = character_clips,
    };
    const art_bytes = try zon_fmt.stringifyCompactAlloc(arena, art_doc);
    if (art_out_path) |ap| {
        if (std.fs.path.dirname(ap)) |parent| {
            var pdir = try std.Io.Dir.cwd().createDirPathOpen(io, parent, .{});
            pdir.close(io);
        }
        var f = try std.Io.Dir.cwd().createFile(io, ap, .{});
        defer f.close(io);
        try f.writeStreamingAll(io, art_bytes);
    } else {
        try out_dir.writeFile(io, .{ .sub_path = "canonical_field_art.zon", .data = art_bytes });
    }
}

test "opening room order matches canonical baseline" {
    try std.testing.expectEqual(@as(usize, 7), opening_room_order.len);
    try std.testing.expectEqual(@as(usize, 86), area_title_specs.len);
    try std.testing.expectEqualStrings("Kobold Village", roomTitle("/VB6.BIN", 6));
    try std.testing.expectEqualStrings("Great Forest", roomTitle("/VB6.BIN", 1));
    try std.testing.expectEqualStrings("teo", portraitName(110).?);
}

test "RoomDocument emits a named default-free top level and parses back" {
    const clip: CharacterClip = .{ .direction = .down, .idle_frame = 0, .frames = &.{} };
    const draw: RoomDraw = .{
        .rect = .{ .x = 0, .y = 0, .w = 16, .h = 16 },
        .x = 8,
        .y = 16,
        .depth = 0,
        .frames = &.{.{ .rect = .{ .x = 0, .y = 0, .w = 16, .h = 16 }, .x = 8, .y = 16, .ticks = 4 }},
    };
    const exits = [_]world_points.Exit{.{
        .x = 32,
        .y = 32,
        .w = 32,
        .h = 32,
        .room = "vaa_room_0",
        .spawn_x = 64,
        .spawn_y = 64,
        .world_entry = "world_a_point_1",
        .conditions = .{.{ .kind = .story_mask_clear, .flag = .{ .id = "scenario_0017", .mask = 1 } }},
        .source_arrival = true,
    }};
    const rooms = [_]Room{.{
        .id = "vaa_room_2",
        .title = "Test room",
        .width = 16,
        .height = 16,
        .walkable = "11",
        .draws = &.{draw},
        .npcs = .{},
        .exits = &exits,
        .events = .{},
    }};
    const doc: RoomDocument = .{
        .schema = "suikoden-room/18",
        .atlas = "atlas.png",
        .cell_size = 8,
        .start_room = "vaa_room_2",
        .start_x = 512,
        .start_y = 584,
        .step_ticks = 4,
        .interaction_offsets = .{
            .{ .x = 0, .y = 16 },
            .{ .x = 0, .y = -8 },
            .{ .x = -16, .y = 0 },
            .{ .x = 16, .y = 0 },
        },
        .player_clips = .{ clip, clip, clip, clip },
        .rooms = &rooms,
        .world_entries = &.{},
        .initial_world_entry = null,
    };
    const bytes = try zon_fmt.stringifyCompactAlloc(std.testing.allocator, doc);
    defer std.testing.allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".schema = \"suikoden-room/18\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".atlas = \"atlas.png\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".cell_size = 8") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".direction = .down") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".npcs = .{}") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".events = .{}") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "&.{") == null);

    const parsed = try zon_fmt.parseFromSlice(RoomDocument, std.testing.allocator, bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqualStrings("suikoden-room/18", parsed.value.schema);
    try std.testing.expectEqualStrings("atlas.png", parsed.value.atlas);
    try std.testing.expectEqual(@as(u32, 4), parsed.value.step_ticks);
    try std.testing.expectEqual(Direction.down, parsed.value.player_clips[0].direction);
    try std.testing.expect(parsed.value.initial_world_entry == null);
    try std.testing.expectEqual(@as(usize, 1), parsed.value.rooms.len);
    try std.testing.expectEqual(@as(usize, 0), parsed.value.rooms[0].npcs.len);
    try std.testing.expectEqual(@as(usize, 0), parsed.value.rooms[0].events.len);
    try std.testing.expectEqual(@as(usize, 1), parsed.value.rooms[0].exits.len);
    try std.testing.expectEqual(@as(usize, 1), parsed.value.rooms[0].draws[0].frames.?.len);
}

test "FieldArtDocument sorts typed slices and keeps previous map keys" {
    const a: [64]u8 = @splat('a');
    const b: [64]u8 = @splat('b');
    var portraits = [_]Portrait{
        .{
            .id = "110",
            .character = 110,
            .width = portrait_art.side,
            .height = portrait_art.side,
            .plane_sha256 = a,
            .palette_sha256 = b,
            .rect = .{ .x = 0, .y = 0, .w = 64, .h = 64 },
        },
        .{
            .id = "8",
            .character = 8,
            .width = portrait_art.side,
            .height = portrait_art.side,
            .plane_sha256 = b,
            .palette_sha256 = a,
            .rect = .{ .x = 64, .y = 0, .w = 64, .h = 64 },
        },
    };
    sortPortraits(&portraits);
    try std.testing.expectEqualStrings("8", portraits[0].id);
    try std.testing.expectEqual(@as(u8, 8), portraits[0].character);

    const pose: FieldArtClip = .{
        .rect = .{ .x = 1, .y = 2, .w = 16, .h = 32 },
        .anchor_x = 8,
        .anchor_y = 24,
        .ticks = 12,
    };
    var clips = [_]CharacterClips{
        .{ .id = "world_a_character_012", .clips = .{ pose, pose, pose, pose } },
        .{ .id = "room_character_012", .clips = .{ pose, pose, pose, pose } },
    };
    sortCharacterClips(&clips);
    try std.testing.expectEqualStrings("room_character_012", clips[0].id);

    const doc: FieldArtDocument = .{
        .schema = "suikoden-canonical-field-art/1",
        .decoder = "room_art_compose.zig/1; area_art.zig",
        .portraits = &portraits,
        .character_clips = &clips,
    };
    const bytes = try zon_fmt.stringifyCompactAlloc(std.testing.allocator, doc);
    defer std.testing.allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".schema = \"suikoden-canonical-field-art/1\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".portraits = .{") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".character_clips = .{") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".id = \"8\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "&.{") == null);

    const parsed = try zon_fmt.parseFromSlice(FieldArtDocument, std.testing.allocator, bytes, .{});
    defer parsed.deinit();
    try std.testing.expectEqual(@as(usize, 2), parsed.value.portraits.len);
    try std.testing.expectEqualStrings("8", parsed.value.portraits[0].id);
    try std.testing.expectEqual(@as(u8, 'b'), parsed.value.portraits[0].plane_sha256[0]);
    try std.testing.expectEqual(@as(usize, 2), parsed.value.character_clips.len);
    try std.testing.expectEqualStrings("room_character_012", parsed.value.character_clips[0].id);
    try std.testing.expectEqual(@as(u16, 12), parsed.value.character_clips[0].clips[0].ticks);
}
