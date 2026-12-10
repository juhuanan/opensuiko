//! Emit a live OpenSuiko runtime field package (`room.zon` schema
//! `suikoden-room/11`, `new_game.zon` schema `suikoden-new-game/1`,
//! `atlas.png`, and `field/va01_room_{0..3}.png`) directly from Suikoden II's
//! opening Highland Youth Brigade camp (`CDROM/010_ARA/VA01.BIN`,
//! `CDROM/120_PLAY/SHU.BIN`, and `CDROM/280_GAME/VARIA.BIN`).
//!
//! Pure compiler module (zero runtime imports; respects
//! `kit/tests/test_runtime_boundaries.py`). Consumed and executed headlessly
//! by `game/tests/s2_field_vertical_slice.zig` through the production `field`
//! and `new_game` runtime modules.

const std = @import("std");
const catalog = @import("catalog.zig");
const disc = @import("disc.zig");
const rgba_png = @import("rgba_png.zig");
const s2_area = @import("s2_area.zig");
const s2_play = @import("s2_play.zig");
const s2_release = @import("s2_release.zig");
const s2_tables = @import("s2_tables.zig");
const zon_fmt = @import("zon_fmt.zig");

const Pixel = rgba_png.Pixel;

const Direction = enum { down, up, left, right };
const Point = struct { x: i32, y: i32 };
const Rect = struct { x: i32, y: i32, w: i32, h: i32 };
const Frame = struct { rect: Rect, anchor_x: i32, anchor_y: i32, ticks: u16 };
const Clip = struct { direction: Direction, idle_frame: usize, frames: []const Frame };
const Draw = struct { rect: Rect, x: i32, y: i32, depth: i32 };
const Npc = struct { id: []const u8, name: []const u8, x: i32, y: i32, pages: []const []const u8 };
const Exit = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    room: []const u8,
    spawn_x: i32,
    spawn_y: i32,
    arrival_facing: ?Direction = null,
};
const Room = struct {
    id: []const u8,
    title: []const u8,
    width: i32,
    height: i32,
    walkable: []const u8,
    draws: []const Draw,
    npcs: []const Npc,
    exits: []const Exit,
    scenery_atlas: []const u8,
};
const FieldPackageZon = struct {
    schema: []const u8 = "suikoden-room/11",
    atlas: []const u8 = "atlas.png",
    cell_size: u8 = 8,
    start_room: []const u8,
    start_x: i32,
    start_y: i32,
    step_ticks: u16 = 8,
    interaction_offsets: [4]Point = .{
        .{ .x = 0, .y = 16 },
        .{ .x = 0, .y = -16 },
        .{ .x = -16, .y = 0 },
        .{ .x = 16, .y = 0 },
    },
    player_clips: [4]Clip,
    rooms: []const Room,
};

const BaseStatsZon = struct { power: u8, skill: u8, defense: u8, speed: u8, magic: u8, luck: u8 };
const EquipmentZon = struct {};
const MemberZon = struct {
    id: []const u8,
    name: []const u8,
    hp: u16,
    max_hp: u16,
    status: enum { healthy } = .healthy,
    rune_charges: [4]u16 = .{ 0, 0, 0, 0 },
    max_rune_charges: [4]u16 = .{ 0, 0, 0, 0 },
};
const HeroZon = struct {
    member: MemberZon,
    level: u8,
    experience: u16 = 0,
    base_stats: BaseStatsZon,
    weapon_level: u8,
    rune: ?[]const u8 = null,
    equipped: EquipmentZon = .{},
};
const NewGameZon = struct {
    schema: []const u8 = "suikoden-new-game/1",
    room: []const u8,
    spawn: Point,
    default_name: []const u8,
    money: u32,
    hero: HeroZon,
    story_defaults: enum { field_programs } = .field_programs,
};

pub const ExportSummary = struct {
    schema: []const u8 = "suikoden2-va01-field-package/1",
    release: []const u8,
    atlas_width: u32,
    atlas_height: u32,
    rooms: usize,
    room_zon_sha256: []const u8,
    new_game_zon_sha256: []const u8,
    atlas_sha256: []const u8,
};

fn blit(dst: []Pixel, dst_w: u32, dst_h: u32, src: []const Pixel, src_w: u32, src_h: u32, ox: u32, oy: u32) void {
    for (0..src_h) |y| {
        const dy = oy + @as(u32, @intCast(y));
        if (dy >= dst_h) continue;
        for (0..src_w) |x| {
            const dx = ox + @as(u32, @intCast(x));
            if (dx >= dst_w) continue;
            const px = src[y * src_w + x];
            if (px[3] != 0) dst[dy * dst_w + dx] = px;
        }
    }
}

fn findNearestWalkable(walkable: []const u8, width: i32, height: i32, want_x: i32, want_y: i32) Point {
    const cw: usize = @intCast(@divExact(width, 8));
    const ch: usize = @intCast(@divExact(height, 8));
    const wx: i32 = @divFloor(want_x, 8);
    const wy: i32 = @divFloor(want_y, 8);
    var radius: i32 = 0;
    while (radius < 16) : (radius += 1) {
        var dy: i32 = -radius;
        while (dy <= radius) : (dy += 1) {
            var dx: i32 = -radius;
            while (dx <= radius) : (dx += 1) {
                const cx = wx + dx;
                const cy = wy + dy;
                if (cx < 0 or cy < 0 or cx >= @as(i32, @intCast(cw)) or cy >= @as(i32, @intCast(ch))) continue;
                if (walkable[@as(usize, @intCast(cy)) * cw + @as(usize, @intCast(cx))] == '1') {
                    return .{ .x = cx * 8, .y = cy * 8 };
                }
            }
        }
    }
    return .{ .x = want_x, .y = want_y };
}

pub fn exportVa01FieldPackage(
    io: std.Io,
    arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    id: s2_release.Identified,
    out_dir: std.Io.Dir,
) !ExportSummary {
    // 1. Decode Riou's field walk sprite (SHU.BIN S2: 12 pieces, 4 directions x 4 frames).
    const shu_entry = try catalog.findEntry(entries, "CDROM/120_PLAY/SHU.BIN");
    const shu_bytes = try image.extract(io, arena, shu_entry.lba, shu_entry.size);
    var shu = try s2_play.PlayContainer.parse(arena, shu_bytes);
    defer shu.deinit(arena);
    const field_sec = &(shu.field orelse return error.MissingHeroFieldSprites);
    if (field_sec.pieces.len < 12 or field_sec.anims.len < 4) return error.InvalidHeroFieldSprites;

    const cell_w: u32 = 32;
    const cell_h: u32 = 56;
    const atlas_w: u32 = 12 * cell_w; // 384
    const atlas_h: u32 = cell_h; // 56
    const atlas_px = try arena.alloc(Pixel, @as(usize, atlas_w) * atlas_h);
    @memset(atlas_px, .{ 0, 0, 0, 0 });

    var piece_rects: [12]Rect = undefined;
    var piece_anchors: [12]Point = undefined;
    for (0..12) |pi| {
        var img = (try field_sec.renderPieceRgba(arena, pi)).?;
        defer img.deinit(arena);
        const ox: u32 = @as(u32, @intCast(pi)) * cell_w;
        const oy: u32 = 0;
        blit(atlas_px, atlas_w, atlas_h, img.pixels, img.width, img.height, ox, oy);
        piece_rects[pi] = .{
            .x = @intCast(ox),
            .y = @intCast(oy),
            .w = @intCast(img.width),
            .h = @intCast(img.height),
        };
        piece_anchors[pi] = .{
            .x = @intCast(img.width / 2),
            .y = @intCast(img.height),
        };
    }

    const dirs = [4]Direction{ .down, .up, .left, .right };
    var clips: [4]Clip = undefined;
    for (0..4) |di| {
        const anim = field_sec.anims[di];
        const frames = try arena.alloc(Frame, anim.frames.len);
        for (anim.frames, 0..) |af, fi| {
            const p = af.piece_idx;
            frames[fi] = .{
                .rect = piece_rects[p],
                .anchor_x = piece_anchors[p].x,
                .anchor_y = piece_anchors[p].y,
                .ticks = if (af.duration == 0) 8 else af.duration,
            };
        }
        clips[di] = .{ .direction = dirs[di], .idle_frame = 1, .frames = frames };
    }

    const atlas_png = try rgba_png.encode(arena, atlas_w, atlas_h, atlas_px);
    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });

    // 2. Decode VA01.BIN rooms (scenery PNGs under `field/` + 8px collision + dialogues).
    const va01_entry = try catalog.findEntry(entries, "CDROM/010_ARA/VA01.BIN");
    const va01_bytes = try image.extract(io, arena, va01_entry.lba, va01_entry.size);
    const area_meta = try s2_area.extractFromBytes(io, arena, va01_entry.path, va01_bytes, null);

    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);

    var renders: [4]s2_area.RoomRender = undefined;
    for (0..4) |ri| {
        renders[ri] = try s2_area.renderRoomByIndex(arena, va01_bytes, ri);
        const sub = try std.fmt.allocPrint(arena, "va01_room_{d}.png", .{ri});
        const png = try rgba_png.encode(arena, renders[ri].width, renders[ri].height, renders[ri].pixels);
        try field_dir.writeFile(io, .{ .sub_path = sub, .data = png });
    }

    // Verified walkable anchors across all 4 rooms.
    const r1_start = findNearestWalkable(renders[1].walkable, renders[1].width, renders[1].height, 144, 144);
    const r1_return = findNearestWalkable(renders[1].walkable, renders[1].width, renders[1].height, 144, 200);
    const r0_camp = findNearestWalkable(renders[0].walkable, renders[0].width, renders[0].height, 416, 384);
    const r2_entry = findNearestWalkable(renders[2].walkable, renders[2].width, renders[2].height, 144, 136);
    const r3_entry = findNearestWalkable(renders[3].walkable, renders[3].width, renders[3].height, 40, 104);

    // Build room dialogue pages from real VA01.BIN strings.
    const jowy_tent_pages = try arena.dupe([]const u8, &.{
        area_meta.dialogues[0],
        area_meta.dialogues[1],
        area_meta.dialogues[2],
    });
    const rowd_camp_pages = try arena.dupe([]const u8, &.{
        area_meta.dialogues[7],
        area_meta.dialogues[10],
        area_meta.dialogues[11],
    });
    const jowy_camp_pages = try arena.dupe([]const u8, &.{
        area_meta.dialogues[8],
    });

    const r0_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[0].width, .h = renders[0].height }, .x = 0, .y = 0, .depth = 0 }});
    const r1_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[1].width, .h = renders[1].height }, .x = 0, .y = 0, .depth = 0 }});
    const r2_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[2].width, .h = renders[2].height }, .x = 0, .y = 0, .depth = 0 }});
    const r3_draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = renders[3].width, .h = renders[3].height }, .x = 0, .y = 0, .depth = 0 }});

    const r1_npcs = try arena.dupe(Npc, &.{.{
        .id = "jowy_tent",
        .name = "Jowy",
        .x = r1_start.x,
        .y = r1_start.y - 16,
        .pages = jowy_tent_pages,
    }});
    const r0_npcs = try arena.dupe(Npc, &.{
        .{
            .id = "captain_rowd",
            .name = "Captain Rowd",
            .x = r0_camp.x + 16,
            .y = r0_camp.y,
            .pages = rowd_camp_pages,
        },
        .{
            .id = "jowy_camp",
            .name = "Jowy",
            .x = r0_camp.x - 16,
            .y = r0_camp.y,
            .pages = jowy_camp_pages,
        },
    });

    const r1_exits = try arena.dupe(Exit, &.{.{
        .x = 128,
        .y = 224,
        .w = 48,
        .h = 16,
        .room = "va01_room_0",
        .spawn_x = r0_camp.x,
        .spawn_y = r0_camp.y,
        .arrival_facing = .down,
    }});
    const r0_exits = try arena.dupe(Exit, &.{
        .{
            .x = r0_camp.x - 8,
            .y = r0_camp.y - 32,
            .w = 24,
            .h = 16,
            .room = "va01_room_1",
            .spawn_x = r1_return.x,
            .spawn_y = r1_return.y,
            .arrival_facing = .up,
        },
        .{
            .x = r0_camp.x + 48,
            .y = r0_camp.y - 8,
            .w = 16,
            .h = 32,
            .room = "va01_room_2",
            .spawn_x = r2_entry.x,
            .spawn_y = r2_entry.y,
            .arrival_facing = .right,
        },
    });
    const r2_exits = try arena.dupe(Exit, &.{
        .{
            .x = r2_entry.x - 24,
            .y = r2_entry.y - 8,
            .w = 16,
            .h = 32,
            .room = "va01_room_0",
            .spawn_x = r0_camp.x,
            .spawn_y = r0_camp.y,
            .arrival_facing = .left,
        },
        .{
            .x = r2_entry.x + 24,
            .y = r2_entry.y - 8,
            .w = 16,
            .h = 32,
            .room = "va01_room_3",
            .spawn_x = r3_entry.x,
            .spawn_y = r3_entry.y,
            .arrival_facing = .right,
        },
    });
    const r3_exits = try arena.dupe(Exit, &.{.{
        .x = 0,
        .y = r3_entry.y - 8,
        .w = 16,
        .h = 32,
        .room = "va01_room_2",
        .spawn_x = r2_entry.x,
        .spawn_y = r2_entry.y,
        .arrival_facing = .left,
    }});

    const rooms = try arena.dupe(Room, &.{
        .{
            .id = "va01_room_1",
            .title = "Youth Brigade Tent",
            .width = renders[1].width,
            .height = renders[1].height,
            .walkable = renders[1].walkable,
            .draws = r1_draws,
            .npcs = r1_npcs,
            .exits = r1_exits,
            .scenery_atlas = "field/va01_room_1.png",
        },
        .{
            .id = "va01_room_0",
            .title = "Highland Camp",
            .width = renders[0].width,
            .height = renders[0].height,
            .walkable = renders[0].walkable,
            .draws = r0_draws,
            .npcs = r0_npcs,
            .exits = r0_exits,
            .scenery_atlas = "field/va01_room_0.png",
        },
        .{
            .id = "va01_room_2",
            .title = "Mountain Escape Path",
            .width = renders[2].width,
            .height = renders[2].height,
            .walkable = renders[2].walkable,
            .draws = r2_draws,
            .npcs = &.{},
            .exits = r2_exits,
            .scenery_atlas = "field/va01_room_2.png",
        },
        .{
            .id = "va01_room_3",
            .title = "East Cliff Path",
            .width = renders[3].width,
            .height = renders[3].height,
            .walkable = renders[3].walkable,
            .draws = r3_draws,
            .npcs = &.{},
            .exits = r3_exits,
            .scenery_atlas = "field/va01_room_3.png",
        },
    });

    const pkg = FieldPackageZon{
        .start_room = "va01_room_1",
        .start_x = r1_start.x,
        .start_y = r1_start.y,
        .player_clips = clips,
        .rooms = rooms,
    };
    const room_zon = try zon_fmt.stringifyAlloc(arena, pkg);
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_zon });

    // 3. Emit `new_game.zon` from Riou's real CDROM/280_GAME/VARIA.BIN record[1].
    const varia_entry = try catalog.findEntry(entries, "CDROM/280_GAME/VARIA.BIN");
    const varia_bytes = try image.extract(io, arena, varia_entry.lba, varia_entry.size);
    const varia = try s2_tables.parseVariaInitial(arena, varia_bytes);
    const riou = varia[1];
    const seed = NewGameZon{
        .room = "va01_room_1",
        .spawn = r1_start,
        .default_name = "Riou",
        .money = 0,
        .hero = .{
            .member = .{
                .id = "hero",
                .name = "Riou",
                .hp = riou.cur_hp,
                .max_hp = riou.max_hp,
            },
            .level = riou.level,
            .base_stats = .{
                .power = riou.stats[0],
                .skill = riou.stats[2],
                .defense = riou.stats[3],
                .speed = riou.stats[5],
                .magic = riou.stats[1],
                .luck = riou.stats[6],
            },
            .weapon_level = riou.weapon_level,
        },
    };
    const new_game_zon = try zon_fmt.stringifyAlloc(arena, seed);
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = new_game_zon });

    const summary = ExportSummary{
        .release = @tagName(id.id),
        .atlas_width = atlas_w,
        .atlas_height = atlas_h,
        .rooms = rooms.len,
        .room_zon_sha256 = try arena.dupe(u8, &catalog.sha256Hex(room_zon)),
        .new_game_zon_sha256 = try arena.dupe(u8, &catalog.sha256Hex(new_game_zon)),
        .atlas_sha256 = try arena.dupe(u8, &catalog.sha256Hex(atlas_png)),
    };
    const prov_zon = try zon_fmt.stringifyAlloc(arena, summary);
    try out_dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov_zon });

    // 4. Emit self-contained `-Dpackage-content` binding files so OpenSuiko's
    // production `field` + `new_game` runtime can compile & execute directly
    // against this S2 package without any Suikoden I disc files.
    const disc_source_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-disc-source/1",
        .release = @tagName(id.id),
        .boot_path = id.boot_path,
        .boot_sha256 = @as([]const u8, &id.boot_sha256),
    });
    try out_dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc_source_zon });

    var services_dir = try out_dir.createDirPathOpen(io, "services", .{});
    defer services_dir.close(io);
    const inn_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-inn/1",
        .room = "va01_room_1",
        .npc = "jowy_tent",
        .price_per_member = 10,
        .choices = .{ "Rest", "Cancel" },
        .insufficient_funds = "Not enough potch.",
    });
    try services_dir.writeFile(io, .{ .sub_path = "inn.zon", .data = inn_zon });
    try services_dir.writeFile(io, .{ .sub_path = "items.zon", .data = ".{}\n" });

    var duel_dir = try out_dir.createDirPathOpen(io, "duel", .{});
    defer duel_dir.close(io);
    try duel_dir.writeFile(io, .{ .sub_path = "duels.zon", .data = ".{}\n" });

    return summary;
}

test "findNearestWalkable picks the exact cell when open or steps onto the closest open cell" {
    const grid = "0000" ++ "0100" ++ "0000" ++ "0000";
    try std.testing.expectEqual(Point{ .x = 8, .y = 8 }, findNearestWalkable(grid, 32, 32, 8, 8));
    try std.testing.expectEqual(Point{ .x = 8, .y = 8 }, findNearestWalkable(grid, 32, 32, 0, 0));
}
