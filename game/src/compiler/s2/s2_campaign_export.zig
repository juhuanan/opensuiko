//! Multi-area Suikoden II playable campaign exporter (`export-s2-campaign`).
//!
//! Scales `s2_field_package.zig` cleanly across any requested scope:
//!   - `--scope opening`  : VA01, VA09, VA05 (Highland Camp -> Cliff -> Kyaro)
//!   - `--scope chapter1` : Region A (`010_ARA`: all VA* areas + WA.BIN overworld)
//!   - `--scope all`      : All 11 regions (`010_ARA..110_ARK`: all V*.BIN areas + W*.BIN world maps)
//!   - `--scope VA01,...` : Explicit comma-separated area IDs
//!
//! Enforces every `suikoden-journey --check-content` invariant:
//!   - 2D shelf-packed `atlas.png` (`<= 4096x4096`)
//!   - Safe `<= 4096x4096` room scenery PNGs and `<= 16` draw frames per prop
//!   - Per-area `ArenaAllocator` hygiene so full-game exports stay fast & bounded
//!   - Original logical V/W scenes, with source-bounded events and qualified direct exits
//!   - Deduplicated KDT1/pBAV `.SDD` BGM tracks in `audio/region_bgm.zon`
//!   - Valid `battle/trial.zon` `.systems` block (so multi-encounter campaigns
//!     never hit `TrialRequiresLevelUp`) + S2 party roster (`Riou`, `Jowy`,
//!     `Nanami`, `Viktor`, `Flik`)
//!
//! Pure compiler module (zero runtime imports; respects
//! `kit/tests/test_runtime_boundaries.py`).

const std = @import("std");
const s2_battle_sources = @import("s2_battle_sources.zig");
const catalog = @import("compiler_shared").catalog;
const disc = @import("compiler_shared").disc;
const rgba_png = @import("compiler_shared").rgba_png;
const s2_area = @import("s2_area.zig");
const s2_audio = @import("s2_audio.zig");
const s2_campaign_compiler = @import("s2_campaign_compiler.zig");
const s2_field_package = @import("s2_field_package.zig");
const s2_kdt2 = @import("s2_kdt2.zig");
const s2_play = @import("s2_play.zig");
const s2_release = @import("s2_release.zig");
const s2_tables = @import("s2_tables.zig");
const s2_text = @import("s2_text.zig");
const s2_world = @import("s2_world.zig");
const zon_fmt = @import("compiler_shared").zon_fmt;

const Pixel = rgba_png.Pixel;
const Direction = s2_field_package.Direction;
const Point = s2_field_package.Point;
const Rect = s2_field_package.Rect;
const Frame = s2_field_package.Frame;
const Clip = s2_field_package.Clip;
const Draw = s2_field_package.Draw;
const Npc = s2_field_package.Npc;
const Exit = s2_field_package.Exit;
const Room = s2_field_package.Room;

pub const CampaignScope = union(enum) {
    opening,
    chapter1,
    all,
    area_list: []const []const u8,
};

pub fn parseScope(arena: std.mem.Allocator, raw: []const u8) !CampaignScope {
    if (std.ascii.eqlIgnoreCase(raw, "opening")) return .opening;
    if (std.ascii.eqlIgnoreCase(raw, "chapter1")) return .chapter1;
    if (std.ascii.eqlIgnoreCase(raw, "all")) return .all;
    var list: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, raw, ',');
    while (it.next()) |tok| {
        const trimmed = std.mem.trim(u8, tok, " \t\r\n");
        if (trimmed.len > 0) try list.append(arena, trimmed);
    }
    if (list.items.len == 0) return error.InvalidArguments;
    return .{ .area_list = try list.toOwnedSlice(arena) };
}

fn scopeIncludesArea(scope: CampaignScope, area: s2_campaign_compiler.AreaRegistryEntry) bool {
    return switch (scope) {
        .opening => std.ascii.eqlIgnoreCase(area.area_id, "VA01") or
            std.ascii.eqlIgnoreCase(area.area_id, "VA09") or
            std.ascii.eqlIgnoreCase(area.area_id, "VA05"),
        .chapter1 => area.region == 0,
        .all => true,
        .area_list => |ids| blk: {
            for (ids) |wanted| {
                if (std.ascii.eqlIgnoreCase(area.area_id, wanted)) break :blk true;
            }
            break :blk false;
        },
    };
}

// For the one supported disc, an explicit list excluding VA01 is only a
// development preview. It must neither depend on a BOOT overlay nor claim
// its authority. A canonical scope instead decodes the actual source tuple.
fn requestsRetailStart(scope: CampaignScope) bool {
    return switch (scope) {
        .area_list => |ids| for (ids) |id| {
            if (std.ascii.eqlIgnoreCase(id, "VA01")) break true;
        } else false,
        .opening, .chapter1, .all => true,
    };
}

/// 2D shelf atlas packer strictly bounded to `4096 x 4096`.
const ShelfAtlas = struct {
    const max_dim: u32 = 4096;
    const Item = struct {
        x: u32,
        y: u32,
        w: u32,
        h: u32,
        pixels: []const Pixel,
    };

    items: std.ArrayList(Item) = .empty,
    cur_x: u32 = 0,
    cur_y: u32 = 0,
    row_h: u32 = 0,
    used_w: u32 = 1,
    used_h: u32 = 1,

    fn place(self: *ShelfAtlas, allocator: std.mem.Allocator, pixels: []const Pixel, w: u32, h: u32) !?Rect {
        if (w == 0 or h == 0 or w > max_dim or h > max_dim) return null;
        if (self.cur_x + w > max_dim) {
            if (self.cur_y + self.row_h + h > max_dim) return null;
            self.cur_y += self.row_h;
            self.cur_x = 0;
            self.row_h = 0;
        }
        if (self.cur_y + h > max_dim) return null;
        const rect: Rect = .{
            .x = @intCast(self.cur_x),
            .y = @intCast(self.cur_y),
            .w = @intCast(w),
            .h = @intCast(h),
        };
        const owned = try allocator.dupe(Pixel, pixels);
        try self.items.append(allocator, .{ .x = self.cur_x, .y = self.cur_y, .w = w, .h = h, .pixels = owned });
        self.cur_x += w;
        if (h > self.row_h) self.row_h = h;
        if (self.cur_x > self.used_w) self.used_w = self.cur_x;
        if (self.cur_y + self.row_h > self.used_h) self.used_h = self.cur_y + self.row_h;
        return rect;
    }

    fn renderPng(self: ShelfAtlas, allocator: std.mem.Allocator) ![]u8 {
        const px = try allocator.alloc(Pixel, @as(usize, self.used_w) * self.used_h);
        defer allocator.free(px);
        @memset(px, .{ 0, 0, 0, 0 });
        for (self.items.items) |it| {
            s2_field_package.blit(px, self.used_w, self.used_h, it.pixels, it.w, it.h, it.x, it.y);
        }
        return rgba_png.encode(allocator, self.used_w, self.used_h, px);
    }
};

pub const CampaignExportSummary = struct {
    schema: []const u8 = "suikoden2-campaign-package/1",
    release: []const u8,
    scope: []const u8,
    start_origin: enum { retail_new_game, selected_area_preview },
    atlas_width: u32,
    atlas_height: u32,
    areas_exported: usize,
    rooms_exported: usize,
    world_maps_exported: usize,
    event_rooms_exported: usize,
    source_event_ordinals: usize = 0,
    bound_event_ordinals: usize = 0,
    withheld_event_ordinals: usize = 0,
    scene_sources_sha256: []const u8 = "",
    opcode_coverage_sha256: []const u8 = "",
    // Semantic digest of the verified S2 deployment plans, not S1 war art or live state.
    war_deployment_sha256: ?[]const u8 = null,
    duel_programs_sha256: ?[]const u8 = null,
    item_catalogue_sha256: ?[]const u8 = null,
    merchant_calls_sha256: ?[]const u8 = null,
    roster_sources_sha256: ?[]const u8 = null,
    initial_party_sha256: ?[]const u8 = null,
    route_graph_sha256: ?[]const u8 = null,
    bgm_tracks: usize,
    room_zon_sha256: []const u8,
    new_game_zon_sha256: []const u8,
    journey_zon_sha256: []const u8,
    battle_trial_sha256: []const u8,
    region_bgm_sha256: []const u8,
    atlas_sha256: []const u8,
};

fn psxDirToField(code: u8) Direction {
    return switch (code & 3) {
        0 => .down,
        1 => .up,
        2 => .left,
        else => .right,
    };
}

fn requireCanonicalAnchor(room: Room, start: Point) !void {
    if (start.x < 0 or start.y < 0 or start.x >= room.width or start.y >= room.height or @mod(start.x, 8) != 0 or @mod(start.y, 8) != 0)
        return error.InvalidCanonicalStart;
    const cell: usize = @intCast(@divExact(start.y, 8) * @divExact(room.width, 8) + @divExact(start.x, 8));
    if (cell >= room.walkable.len or room.walkable[cell] != '1') return error.CanonicalStartBlocked;
}

fn clampWalkableSpot(walkable: []const u8, w: i32, h: i32, want_x: i32, want_y: i32) Point {
    const cx = std.math.clamp(@divFloor(want_x, 8) * 8, 0, @max(@as(i32, 0), w - 8));
    const cy = std.math.clamp(@divFloor(want_y, 8) * 8, 0, @max(@as(i32, 0), h - 8));
    const spot = s2_field_package.findNearestWalkable(walkable, w, h, cx, cy);
    const cols: usize = @intCast(@divExact(w, 8));
    const sx: usize = @intCast(@divFloor(std.math.clamp(spot.x, 0, @max(@as(i32, 0), w - 8)), 8));
    const sy: usize = @intCast(@divFloor(std.math.clamp(spot.y, 0, @max(@as(i32, 0), h - 8)), 8));
    if (walkable[sy * cols + sx] == '1') return .{ .x = @intCast(sx * 8), .y = @intCast(sy * 8) };
    // Full-grid fallback if nearest radius 32 missed.
    for (walkable, 0..) |cell, idx| {
        if (cell == '1') {
            return .{
                .x = @intCast((idx % cols) * 8),
                .y = @intCast((idx / cols) * 8),
            };
        }
    }
    return .{ .x = 0, .y = 0 };
}

fn findRegionSddPath(entries: []const catalog.CatalogEntry, region: u8) ?[]const u8 {
    // Prefer iconic per-region themes when available, otherwise pick the first valid .SDD in that region directory.
    const preferred = [_]struct { reg: u8, path: []const u8 }{
        .{ .reg = 0, .path = "CDROM/010_ARA/CYUTON.SDD" },
        .{ .reg = 1, .path = "CDROM/020_ARB/MUSE.SDD" },
        .{ .reg = 2, .path = "CDROM/030_ARC/KUSAKO.SDD" },
        .{ .reg = 3, .path = "CDROM/040_ARD/TWO.SDD" },
        .{ .reg = 4, .path = "CDROM/050_ARE/GREEN.SDD" },
    };
    for (preferred) |p| {
        if (p.reg == region) {
            if (catalog.findEntry(entries, p.path)) |_| return p.path else |_| {}
        }
    }
    var dir_buf: [24]u8 = undefined;
    const letter: u8 = @intCast('A' + region);
    const prefix = std.fmt.bufPrint(&dir_buf, "CDROM/{d:0>3}_AR{c}/", .{ (@as(usize, region) + 1) * 10, letter }) catch return null;
    for (entries) |e| {
        if (std.mem.startsWith(u8, e.path, prefix) and std.mem.endsWith(u8, e.path, ".SDD")) {
            return e.path;
        }
    }
    return null;
}

const S2EventsAreaZon = struct {
    region: u8,
    area: u8,
    area_id: []const u8,
    default_room: u8 = 0,
    default_x: u16 = 0,
    default_y: u16 = 0,
    bgm_id: u16 = 0,
    party_faces: ?@import("s2_program_args").party_faces.Area = null,
};
const S2EventsActorZon = struct {
    slot: u8,
    char_id: u16,
    name: []const u8,
    x: i32,
    y: i32,
    facing: Direction = .down,
    visible: bool = false,
    sprite: ?Frame = null,
    portrait: ?Rect = null,
    native_motion: ?s2_campaign_compiler.ActorMotionSeed = null,
};
const S2EventsEntryZon = struct {
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
};
const S2EventsRoomZon = struct {
    room_id: []const u8,
    area_id: []const u8,
    region: u8,
    area: u8,
    scene_index: u8,
    crop_x: i32 = 0,
    crop_w: i32 = 0,
    actor_ground: ?@import("s2_program_args").actor_paths.Ground = null,
    encounter_gate: ?u16 = null,
    random_source: ?@import("s2_program_args").random_room.Room = null,
    dialogues: []const []const u8 = &.{},
    dialogue_banks: []const []const []const u8 = &.{},
    actors: []const S2EventsActorZon,
    events: []const S2EventsEntryZon,
};

const BuiltRoom = struct {
    disc_region: u8,
    region: u8,
    area: u8,
    scene_index: u8,
    area_bgm_id: u16 = 0,
    is_world: bool = false,
    room: Room,
    spawn: Point,
    exits_buf: std.ArrayList(Exit) = .empty,
    warps: []const s2_campaign_compiler.WarpZone = &.{},
    cross_warps: []const s2_campaign_compiler.CrossWarpZone = &.{},
};

const sources = @import("s2_scene_sources.zig");
const routes = @import("s2_campaign_routes.zig");

const ActorArt = struct {
    char_id: u16,
    name: []const u8,
    sprite: ?Frame,
    portrait: ?Rect,
};

/// Source scene key and geometry key have different domains. Only graphics
/// are shared; events, actor initialization and lookup always use scene_index.
const Geometry = struct {
    width: i32,
    height: i32,
    walkable: []const u8,
    draws: []const Draw,
    atlas: []const u8,
    actor_ground: ?@import("s2_program_args").actor_paths.Ground = null,
};

fn fieldName(a: std.mem.Allocator, overlay: []const u8, index: u8) ![]const u8 {
    const lower = try std.ascii.allocLowerString(a, overlay);
    return std.fmt.allocPrint(a, "{s}_room_{d}", .{ lower, index });
}

fn fieldGeometry(io: std.Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, field_dir: std.Io.Dir, area: []const u8, raw: []const u8, graphics: u8, canonical: bool, native: bool) !?Geometry {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const a = scratch.allocator();
    const render = s2_area.renderCampaignScene(a, raw, graphics, canonical, native) catch |err| {
        if (err == error.OutOfMemory or canonical) return err;
        return null;
    };
    if (render.width < 16 or render.height < 16 or render.width > 4096 or render.height > 4096 or (render.width | render.height) % 8 != 0)
        return null;
    const png = try std.fmt.allocPrint(a, "{s}.png", .{try fieldName(a, area, graphics)});
    const drawn = try s2_field_package.writeStackedScenery(io, a, field_dir, png, render);
    const draws = try arena.dupe(Draw, drawn);
    for (draws) |*d| d.frames = try arena.dupe(s2_field_package.DrawFrame, d.frames);
    const actor_ground: ?@import("s2_program_args").actor_paths.Ground = if (render.ordinary_actor_anchors) |anchors| .{
        .width = render.width,
        .height = render.height,
        .anchors = try arena.dupe(u8, anchors),
    } else null;
    return .{ .width = render.width, .height = render.height, .walkable = try arena.dupe(u8, render.walkable), .draws = draws, .atlas = try std.fmt.allocPrint(arena, "field/{s}", .{png}), .actor_ground = actor_ground };
}

fn eventRoom(a: std.mem.Allocator, room_id: []const u8, overlay: sources.Overlay, scene: s2_campaign_compiler.ExtractedScene, art: []const ActorArt, banks: []const []const []const u8, native: bool) !S2EventsRoomZon {
    const actors = try a.alloc(S2EventsActorZon, scene.actors.len);
    for (scene.actors, actors) |init, *out| {
        out.* = .{ .slot = init.slot, .char_id = init.char_id, .name = "", .x = init.x, .y = init.y, .facing = psxDirToField(init.facing), .visible = init.visible, .native_motion = if (native) init.native_motion else null };
        for (art) |actor| {
            if (actor.char_id != init.char_id) continue;
            out.name = actor.name;
            out.sprite = actor.sprite;
            out.portrait = actor.portrait;
            break;
        }
    }
    const events = try a.alloc(S2EventsEntryZon, scene.events.len);
    for (scene.events, events, 0..) |ev, *out, idx| {
        if (idx != ev.source_index) return error.InvalidSceneCoverage;
        out.* = .{ .trigger_mask = ev.trigger_mask, .predicate_hex = try a.dupe(u8, ev.predicate_hex), .script_hex = try a.dupe(u8, ev.script_hex) };
    }
    return .{ .room_id = room_id, .area_id = overlay.id, .region = overlay.region, .area = overlay.area, .scene_index = scene.scene_index, .dialogue_banks = banks, .actors = actors, .events = events };
}

const Collected = struct {
    built: std.ArrayList(BuiltRoom) = .empty,
    packets: std.ArrayList(S2EventsRoomZon) = .empty,

    fn add(c: *Collected, a: std.mem.Allocator, overlay: sources.Overlay, scene: s2_campaign_compiler.ExtractedScene, geometry: Geometry, room_id: []const u8, title: []const u8, art: []const ActorArt, banks: []const []const []const u8, disc_region: u8, area_bgm_id: u16, is_world: bool, native: bool) !void {
        if (c.built.items.len == 2048) return error.TooManyRooms;
        var wz: std.ArrayList(s2_campaign_compiler.WarpZone) = .empty;
        var cw: std.ArrayList(s2_campaign_compiler.CrossWarpZone) = .empty;
        for (scene.events) |e| {
            // Two inclusive X/Y ranges plus terminator only. Additional gates
            // and direct-looking prefixes with scripted tails belong to the VM.
            if (e.predicate_hex.len != 14) continue;
            if (e.warp_zone) |v| try wz.append(a, v);
            if (e.cross_warp) |v| try cw.append(a, v);
        }
        try c.built.append(a, .{ .disc_region = disc_region, .region = overlay.region, .area = overlay.area, .scene_index = scene.scene_index, .area_bgm_id = area_bgm_id, .is_world = is_world, .room = .{ .id = room_id, .title = title, .width = geometry.width, .height = geometry.height, .walkable = geometry.walkable, .draws = geometry.draws, .npcs = &.{}, .exits = &.{}, .scenery_atlas = geometry.atlas }, .spawn = clampWalkableSpot(geometry.walkable, geometry.width, geometry.height, @divTrunc(geometry.width, 2), @divTrunc(geometry.height, 2)), .warps = try wz.toOwnedSlice(a), .cross_warps = try cw.toOwnedSlice(a) });
        var room_events = try eventRoom(a, room_id, overlay, scene, art, banks, native);
        room_events.actor_ground = if (native and !is_world) geometry.actor_ground else null;
        room_events.encounter_gate = if (native and !is_world) scene.encounter_gate else null;
        try c.packets.append(a, room_events);
    }
};

fn bindExit(a: std.mem.Allocator, list: []BuiltRoom, index: usize, region: u8, area: u8, warp: anytype) !void {
    const from = &list[index];
    for (list, 0..) |*dest, other| {
        if (dest.region != region or dest.area != area or dest.scene_index != warp.target_scene) continue;
        if (other == index) return; // keep same-scene reset in its original event
        const exit = routes.directRect(warp, from.room, dest.room) catch return;
        try from.exits_buf.append(a, exit);
        return;
    }
    // Not a real in-scope recipient. Never jump to its first room instead.
}

const RegionBgmTrackZon = struct {
    id: []const u8,
    path: []const u8,
    title: []const u8,
    sample_rate: u32,
    frames: u32,
    loop_start_frame: u32,
    volume: u8,
};

const RegionBgmRoomZon = struct {
    room: []const u8,
    track: []const u8,
};

const slus_bgm_table_ram: u32 = 0x800EBAAC;
const slus_bgm_table_len: usize = 162;

/// Resolve a release executable's 162-entry SDD/TKD pointer table
/// (mapping native `bgm_id` 1..161 -> ISO disc path).
fn resolveSlusBgmTable(slus_exe: []const u8, bgm_table_ram: u32, entries: []const catalog.CatalogEntry) [slus_bgm_table_len]?[]const u8 {
    var out: [slus_bgm_table_len]?[]const u8 = @splat(null);
    if (slus_exe.len < 2048 or !std.mem.eql(u8, slus_exe[0..8], "PS-X EXE")) return out;
    const t_addr = std.mem.readInt(u32, slus_exe[0x18..0x1c], .little);
    if (bgm_table_ram < t_addr) return out;
    const tbl_off: usize = 2048 + @as(usize, bgm_table_ram - t_addr);
    if (tbl_off + slus_bgm_table_len * 4 > slus_exe.len) return out;

    for (0..slus_bgm_table_len) |idx| {
        const ptr = std.mem.readInt(u32, slus_exe[tbl_off + idx * 4 ..][0..4], .little);
        if (ptr < t_addr) continue;
        const rec_off: usize = 2048 + @as(usize, ptr - t_addr);
        if (rec_off + 8 > slus_exe.len) continue;
        const size = std.mem.readInt(u32, slus_exe[rec_off..][0..4], .little);
        const lba = std.mem.readInt(u32, slus_exe[rec_off + 4 ..][0..4], .little);
        for (entries) |entry| {
            if (!entry.dir and entry.size == size and entry.lba == lba and
                (std.mem.endsWith(u8, entry.path, ".SDD") or std.mem.endsWith(u8, entry.path, ".TKD")))
            {
                out[idx] = entry.path;
                break;
            }
        }
    }
    return out;
}

fn sddTitleStem(path: []const u8) []const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, path, '/');
    const base = if (slash) |i| path[i + 1 ..] else path;
    const dot = std.mem.lastIndexOfScalar(u8, base, '.');
    const stem = if (dot) |i| base[0..i] else base;
    return stem[0..@min(stem.len, 24)];
}

fn wavFrames(wav: []const u8) u32 {
    const data_bytes: u32 = if (wav.len > 44) @intCast(wav.len - 44) else 0;
    return @max(@as(u32, 1), data_bytes / 4);
}

fn hasBgmTrack(tracks: []const RegionBgmTrackZon, id: []const u8) bool {
    for (tracks) |t| if (std.mem.eql(u8, t.id, id)) return true;
    return false;
}

fn synthSddSequenceRendered(
    io: std.Io,
    gpa: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    path: []const u8,
    seq_idx: usize,
    fallback_vab_sdd: ?[]const u8,
    sample_rate: u32,
    max_seconds: u32,
) ?s2_kdt2.RenderedWav {
    const entry = catalog.findEntry(entries, path) catch return null;
    var tmp = std.heap.ArenaAllocator.init(gpa);
    defer tmp.deinit();
    const ta = tmp.allocator();
    const sdd_bytes = image.extract(io, ta, entry.lba, entry.size) catch return null;
    const seqs = s2_kdt2.parseAllSequences(ta, sdd_bytes) catch return null;
    if (seqs.len == 0) return null;
    const chosen = &seqs[if (seq_idx < seqs.len) seq_idx else 0];
    return s2_kdt2.synthesizeRenderedWithBank(gpa, sdd_bytes, fallback_vab_sdd, chosen, sample_rate, max_seconds) catch null;
}

const S2AudioSummary = struct {
    track_count: usize,
    region_bgm_sha256: [64]u8,
};

fn emitS2Audio(
    io: std.Io,
    gpa: std.mem.Allocator,
    arena: std.mem.Allocator,
    image: *disc.Image,
    slus_bytes: []const u8,
    bgm_table_ram: u32,
    entries: []const catalog.CatalogEntry,
    out_dir: std.Io.Dir,
    areas: []const S2EventsAreaZon,
    seen_regions: *const [11]bool,
    built_rooms: []const BuiltRoom,
    audit_bgm_ids: *const [256]bool,
) !S2AudioSummary {
    var audio_dir = try out_dir.createDirPathOpen(io, "audio", .{});
    defer audio_dir.close(io);
    var bgm_dir = try audio_dir.createDirPathOpen(io, "bgm", .{});
    defer bgm_dir.close(io);

    // Full-length 32 kHz stereo SPU-looped synthesis (naturally stops on sequence end; 120s safety cap).
    const bgm_sample_rate: u32 = 32000;
    const bgm_max_seconds: u32 = 120;
    const bgm_table = resolveSlusBgmTable(slus_bytes, bgm_table_ram, entries);

    const fallback_vab_sdd: ?[]const u8 = if (catalog.findEntry(entries, "CDROM/010_ARA/BGM.SDD") catch null) |e|
        image.extract(io, arena, e.lba, e.size) catch null
    else
        null;

    var needed_bgm: [slus_bgm_table_len]bool = @splat(false);
    for (areas) |area| {
        if (area.bgm_id > 0 and area.bgm_id < slus_bgm_table_len) needed_bgm[area.bgm_id] = true;
    }
    for (audit_bgm_ids, 0..) |used, id| {
        if (used and id > 0 and id < slus_bgm_table_len) needed_bgm[id] = true;
    }
    for ([_]u16{ 2, 8, 11, 13, 14, 15, 25, 130, 153, 156, 157 }) |core_id| {
        if (core_id < slus_bgm_table_len) needed_bgm[core_id] = true;
    }

    const CachedWav = struct { path: []const u8, frames: u32, loop_start_frame: u32 };
    var sdd_cache = std.StringHashMap(CachedWav).init(arena);
    var bgm_tracks: std.ArrayList(RegionBgmTrackZon) = .empty;

    for (1..slus_bgm_table_len) |bgm_id| {
        if (!needed_bgm[bgm_id]) continue;
        const sdd_path = bgm_table[bgm_id] orelse continue;
        const cached = if (sdd_cache.get(sdd_path)) |hit|
            hit
        else blk: {
            const ren = synthSddSequenceRendered(io, gpa, image, entries, sdd_path, 0, fallback_vab_sdd, bgm_sample_rate, bgm_max_seconds) orelse continue;
            defer gpa.free(ren.wav);
            const wav_name = try std.fmt.allocPrint(arena, "s2_bgm_{d}.wav", .{bgm_id});
            try bgm_dir.writeFile(io, .{ .sub_path = wav_name, .data = ren.wav });
            const entry = CachedWav{
                .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wav_name}),
                .frames = ren.frames,
                .loop_start_frame = ren.loop_start_frame,
            };
            try sdd_cache.put(sdd_path, entry);
            break :blk entry;
        };
        try bgm_tracks.append(arena, .{
            .id = try std.fmt.allocPrint(arena, "s2_bgm_{d}", .{bgm_id}),
            .path = cached.path,
            .title = try std.fmt.allocPrint(arena, "Suikoden II - {s} (#{d})", .{ sddTitleStem(sdd_path), bgm_id }),
            .sample_rate = bgm_sample_rate,
            .frames = cached.frames,
            .loop_start_frame = cached.loop_start_frame,
            .volume = 112,
        });
    }

    var reg_track_id: [11]?[]const u8 = @splat(null);
    for (0..11) |reg| {
        if (!seen_regions[reg]) continue;
        const sdd_path = findRegionSddPath(entries, @intCast(reg)) orelse continue;
        const letter: u8 = @intCast('a' + reg);
        const tid = try std.fmt.allocPrint(arena, "s2_region_{c}", .{letter});
        const cached = if (sdd_cache.get(sdd_path)) |hit|
            hit
        else blk: {
            const ren = synthSddSequenceRendered(io, gpa, image, entries, sdd_path, 0, fallback_vab_sdd, bgm_sample_rate, bgm_max_seconds) orelse continue;
            defer gpa.free(ren.wav);
            const wav_name = try std.fmt.allocPrint(arena, "region_{c}.wav", .{letter});
            try bgm_dir.writeFile(io, .{ .sub_path = wav_name, .data = ren.wav });
            const entry = CachedWav{
                .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wav_name}),
                .frames = ren.frames,
                .loop_start_frame = ren.loop_start_frame,
            };
            try sdd_cache.put(sdd_path, entry);
            break :blk entry;
        };
        try bgm_tracks.append(arena, .{
            .id = tid,
            .path = cached.path,
            .title = try std.fmt.allocPrint(arena, "Suikoden II Region {c}", .{std.ascii.toUpper(letter)}),
            .sample_rate = bgm_sample_rate,
            .frames = cached.frames,
            .loop_start_frame = cached.loop_start_frame,
            .volume = 112,
        });
        reg_track_id[reg] = tid;
    }

    // War battle theme (`s2_war`) from BGM2.SDD seq 2 (fallback BGM.SDD seq 2).
    if (synthSddSequenceRendered(io, gpa, image, entries, "CDROM/010_ARA/BGM2.SDD", 2, fallback_vab_sdd, bgm_sample_rate, bgm_max_seconds) orelse
        synthSddSequenceRendered(io, gpa, image, entries, "CDROM/010_ARA/BGM.SDD", 2, fallback_vab_sdd, bgm_sample_rate, bgm_max_seconds)) |war_ren|
    {
        defer gpa.free(war_ren.wav);
        try bgm_dir.writeFile(io, .{ .sub_path = "s2_war.wav", .data = war_ren.wav });
        try bgm_tracks.append(arena, .{
            .id = "s2_war",
            .path = "bgm/s2_war.wav",
            .title = "Suikoden II - War Battle",
            .sample_rate = bgm_sample_rate,
            .frames = war_ren.frames,
            .loop_start_frame = war_ren.loop_start_frame,
            .volume = 112,
        });
    }

    // CDROM/BGM.XA 8-channel 37.8 kHz stereo CD-XA tracks (`s2_xa_0`..`s2_xa_7`).
    if (image.geometry.isRaw2352()) {
        if (catalog.findEntry(entries, "CDROM/BGM.XA") catch null) |xa_entry| {
            var xa_arena = std.heap.ArenaAllocator.init(gpa);
            defer xa_arena.deinit();
            if (s2_audio.decodeBgmXaChannels(io, xa_arena.allocator(), image, xa_entry, 2400)) |xa_wavs| {
                for (xa_wavs, 0..) |wav, ch| {
                    const wav_name = try std.fmt.allocPrint(arena, "s2_xa_{d}.wav", .{ch});
                    try bgm_dir.writeFile(io, .{ .sub_path = wav_name, .data = wav });
                    try bgm_tracks.append(arena, .{
                        .id = try std.fmt.allocPrint(arena, "s2_xa_{d}", .{ch}),
                        .path = try std.fmt.allocPrint(arena, "bgm/{s}", .{wav_name}),
                        .title = try std.fmt.allocPrint(arena, "Suikoden II CD-XA Track {d}", .{ch + 1}),
                        .sample_rate = 37800,
                        .frames = wavFrames(wav),
                        .loop_start_frame = 0,
                        .volume = 112,
                    });
                }
            } else |_| {}
        }
    }

    // Per-room BGM routing: prefer exact `area_bgm_id` (`s2_bgm_{id}`), fall back to region track or `s2_bgm_2`.
    var bgm_rooms: std.ArrayList(RegionBgmRoomZon) = .empty;
    for (built_rooms) |br| {
        var chosen: ?[]const u8 = null;
        if (br.area_bgm_id > 0) {
            const candidate = try std.fmt.allocPrint(arena, "s2_bgm_{d}", .{br.area_bgm_id});
            if (hasBgmTrack(bgm_tracks.items, candidate)) chosen = candidate;
        }
        if (chosen == null and br.disc_region < reg_track_id.len) chosen = reg_track_id[br.disc_region];
        if (chosen == null and hasBgmTrack(bgm_tracks.items, "s2_bgm_2")) chosen = "s2_bgm_2";
        if (chosen) |tid| try bgm_rooms.append(arena, .{ .room = br.room.id, .track = tid });
    }

    // 16-track Kasios Jukebox when >= 16 tracks exist (up to 8 SDD/War + up to 8 CD-XA + fill).
    var jukebox: std.ArrayList([]const u8) = .empty;
    if (bgm_tracks.items.len >= 16) {
        for (bgm_tracks.items) |track| {
            if (jukebox.items.len >= 8) break;
            if (!std.mem.startsWith(u8, track.id, "s2_xa_")) try jukebox.append(arena, track.id);
        }
        for (bgm_tracks.items) |track| {
            if (jukebox.items.len >= 16) break;
            if (std.mem.startsWith(u8, track.id, "s2_xa_")) try jukebox.append(arena, track.id);
        }
        for (bgm_tracks.items) |track| {
            if (jukebox.items.len >= 16) break;
            var dup = false;
            for (jukebox.items) |existing| if (std.mem.eql(u8, existing, track.id)) {
                dup = true;
                break;
            };
            if (!dup) try jukebox.append(arena, track.id);
        }
    }

    const region_bgm_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-region-bgm/1",
        .tracks = bgm_tracks.items,
        .rooms = bgm_rooms.items,
        .jukebox = jukebox.items,
    });
    try audio_dir.writeFile(io, .{ .sub_path = "region_bgm.zon", .data = region_bgm_zon });

    // Battle, Boss/Duel, Victory -> `audio/battle.zon`; Defeat -> `audio/defeat.zon`.
    const BattleTrackZon = struct {
        id: enum { battle, boss, victory },
        path: []const u8,
        sample_rate: u32,
        frames: u32,
        loop_start_frame: u32,
        volume: u8,
        sha256: []const u8,
    };
    const battle_ren = synthSddSequenceRendered(io, gpa, image, entries, "CDROM/010_ARA/BGM.SDD", 0, fallback_vab_sdd, bgm_sample_rate, 90);
    const boss_ren = synthSddSequenceRendered(io, gpa, image, entries, "CDROM/020_ARB/IKKI.SDD", 0, fallback_vab_sdd, bgm_sample_rate, 90) orelse
        synthSddSequenceRendered(io, gpa, image, entries, "CDROM/010_ARA/BGM.SDD", 2, fallback_vab_sdd, bgm_sample_rate, 90);
    const victory_ren = synthSddSequenceRendered(io, gpa, image, entries, "CDROM/010_ARA/BGM.SDD", 1, fallback_vab_sdd, bgm_sample_rate, 30);
    if (battle_ren != null and boss_ren != null and victory_ren != null) {
        defer gpa.free(battle_ren.?.wav);
        defer gpa.free(boss_ren.?.wav);
        defer gpa.free(victory_ren.?.wav);
        try audio_dir.writeFile(io, .{ .sub_path = "battle.wav", .data = battle_ren.?.wav });
        try audio_dir.writeFile(io, .{ .sub_path = "boss.wav", .data = boss_ren.?.wav });
        try audio_dir.writeFile(io, .{ .sub_path = "victory.wav", .data = victory_ren.?.wav });
        const battle_tracks = [_]BattleTrackZon{
            .{ .id = .battle, .path = "battle.wav", .sample_rate = bgm_sample_rate, .frames = battle_ren.?.frames, .loop_start_frame = battle_ren.?.loop_start_frame, .volume = 112, .sha256 = try arena.dupe(u8, &catalog.sha256Hex(battle_ren.?.wav)) },
            .{ .id = .boss, .path = "boss.wav", .sample_rate = bgm_sample_rate, .frames = boss_ren.?.frames, .loop_start_frame = boss_ren.?.loop_start_frame, .volume = 112, .sha256 = try arena.dupe(u8, &catalog.sha256Hex(boss_ren.?.wav)) },
            .{ .id = .victory, .path = "victory.wav", .sample_rate = bgm_sample_rate, .frames = victory_ren.?.frames, .loop_start_frame = victory_ren.?.loop_start_frame, .volume = 112, .sha256 = try arena.dupe(u8, &catalog.sha256Hex(victory_ren.?.wav)) },
        };
        try audio_dir.writeFile(io, .{ .sub_path = "battle.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
            .schema = "suikoden-battle-audio/1",
            .tracks = &battle_tracks,
        }) });
    } else {
        if (battle_ren) |r| gpa.free(r.wav);
        if (boss_ren) |r| gpa.free(r.wav);
        if (victory_ren) |r| gpa.free(r.wav);
    }

    if (synthSddSequenceRendered(io, gpa, image, entries, "CDROM/010_ARA/ROUYA.SDD", 0, fallback_vab_sdd, bgm_sample_rate, 30) orelse
        synthSddSequenceRendered(io, gpa, image, entries, "CDROM/010_ARA/BGM.SDD", 2, fallback_vab_sdd, bgm_sample_rate, 30)) |defeat_ren|
    {
        defer gpa.free(defeat_ren.wav);
        try audio_dir.writeFile(io, .{ .sub_path = "defeat.wav", .data = defeat_ren.wav });
        try audio_dir.writeFile(io, .{ .sub_path = "defeat.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
            .schema = "suikoden-defeat-audio/1",
            .id = @as(enum { defeat }, .defeat),
            .path = "defeat.wav",
            .sample_rate = bgm_sample_rate,
            .frames = defeat_ren.frames,
            .volume = 112,
            .repeat = false,
            .sha256 = try arena.dupe(u8, &catalog.sha256Hex(defeat_ren.wav)),
        }) });
    }

    // Resident SFX cues (`CDROM/010_ARA/STAY.VAB`) -> `audio/sfx/battle_sfx.zon`.
    if (catalog.findEntry(entries, "CDROM/010_ARA/STAY.VAB") catch null) |stay_entry| {
        const stay_bytes = try image.extract(io, arena, stay_entry.lba, stay_entry.size);
        const stay_banks = try s2_audio.parseVabChain(arena, stay_bytes);
        const bank = stay_banks[0];

        var sfx_dir = try audio_dir.createDirPathOpen(io, "sfx", .{});
        defer sfx_dir.close(io);

        const SoundCueZon = struct {
            id: u16,
            path: []const u8,
            frames: u32,
            sha256: []const u8,
            bank: u8,
            program: u8,
            note: u8,
            retrigger: bool,
            restore_stream: bool,
        };
        const SfxMap = struct { id: u16, vag: u16, restore_stream: bool = false };
        const cue_map = [_]SfxMap{
            .{ .id = 0x501, .vag = 1 },
            .{ .id = 0x502, .vag = 2 },
            .{ .id = 0x503, .vag = 9 },
            .{ .id = 0x504, .vag = 4 },
            .{ .id = 0x505, .vag = 3 },
            .{ .id = 0x506, .vag = 5 },
            .{ .id = 0x507, .vag = 6 },
            .{ .id = 0x508, .vag = 7 },
            .{ .id = 0x509, .vag = 8 },
            .{ .id = 0x50a, .vag = 10 },
            .{ .id = 0x50b, .vag = 11 },
            .{ .id = 0x50c, .vag = 12 },
            .{ .id = 0x50d, .vag = 13 },
            .{ .id = 0x50e, .vag = 14 },
            .{ .id = 0x50f, .vag = 15 },
            .{ .id = 0x510, .vag = 16 },
            .{ .id = 0x511, .vag = 17 },
            .{ .id = 0x512, .vag = 18 },
            .{ .id = 0x513, .vag = 19 },
            .{ .id = 0x514, .vag = 20 },
            .{ .id = 0x515, .vag = 21 },
            .{ .id = 0x516, .vag = 22 },
            .{ .id = 0x517, .vag = 23 },
            .{ .id = 0x518, .vag = 24 },
            .{ .id = 0x52a, .vag = 25, .restore_stream = true },
        };

        var sfx_cues: std.ArrayList(SoundCueZon) = .empty;
        for (cue_map) |item| {
            if (item.vag == 0 or item.vag > bank.vags) continue;
            const sfx_wav = try s2_audio.decodeVagToStereo44kWav(gpa, stay_bytes, bank, item.vag, 3);
            defer gpa.free(sfx_wav);
            const fname = try std.fmt.allocPrint(arena, "{x:0>4}.wav", .{item.id});
            try sfx_dir.writeFile(io, .{ .sub_path = fname, .data = sfx_wav });
            try sfx_cues.append(arena, .{
                .id = item.id,
                .path = fname,
                .frames = wavFrames(sfx_wav),
                .sha256 = try arena.dupe(u8, &catalog.sha256Hex(sfx_wav)),
                .bank = 0,
                .program = 0,
                .note = @intCast(item.vag & 0x7F),
                .retrigger = true,
                .restore_stream = item.restore_stream,
            });
        }
        if (sfx_cues.items.len > 0) {
            try sfx_dir.writeFile(io, .{ .sub_path = "battle_sfx.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
                .schema = "suikoden-battle-sfx/s2-1",
                .sample_rate = @as(u32, 44100),
                .cues = sfx_cues.items,
            }) });
        }
    }

    return .{
        .track_count = bgm_tracks.items.len,
        .region_bgm_sha256 = catalog.sha256Hex(region_bgm_zon),
    };
}

pub const ExportOptions = struct { opening_movie: bool = false };

pub fn exportCampaignPackage(
    io: std.Io,
    gpa: std.mem.Allocator,
    out_arena: std.mem.Allocator,
    image: *disc.Image,
    entries: []const catalog.CatalogEntry,
    id: s2_release.Identified,
    scope: CampaignScope,
    scope_label: []const u8,
    out_dir: std.Io.Dir,
    options: ExportOptions,
) !CampaignExportSummary {
    var top_arena = std.heap.ArenaAllocator.init(gpa);
    defer top_arena.deinit();
    const arena = top_arena.allocator();

    // 1. Decode core S2 cast (`SHU`, `JOI`, `NAN`, `VIC`, `FRI`) into a 2D shelf-packed `atlas.png` (<= 4096x4096).
    const WeaponRange = enum { short, medium, long };
    const CastSpec = struct { path: []const u8, id: []const u8, name: []const u8, char_id: u16, varia_idx: usize, range: WeaponRange };
    const cast_specs = [_]CastSpec{
        .{ .path = "CDROM/120_PLAY/SHU.BIN", .id = "hero", .name = "Riou", .char_id = 1, .varia_idx = 1, .range = .short },
        .{ .path = "CDROM/120_PLAY/JOI.BIN", .id = "jowy", .name = "Jowy", .char_id = 80, .varia_idx = 80, .range = .medium },
        .{ .path = "CDROM/120_PLAY/NAN.BIN", .id = "nanami", .name = "Nanami", .char_id = 47, .varia_idx = 18, .range = .short },
        .{ .path = "CDROM/120_PLAY/VIC.BIN", .id = "viktor", .name = "Viktor", .char_id = 74, .varia_idx = 3, .range = .short },
        .{ .path = "CDROM/120_PLAY/FRI.BIN", .id = "flik", .name = "Flik", .char_id = 2, .varia_idx = 2, .range = .short },
    };

    var cast_raw: [cast_specs.len][]const u8 = undefined;
    var cast_entries: [cast_specs.len]catalog.CatalogEntry = undefined;
    var cast_containers: [cast_specs.len]s2_play.PlayContainer = undefined;
    for (cast_specs, 0..) |cs, i| {
        cast_entries[i] = try catalog.findEntry(entries, cs.path);
        const entry = cast_entries[i];
        cast_raw[i] = try image.extract(io, arena, entry.lba, entry.size);
        cast_containers[i] = try s2_play.PlayContainer.parse(arena, cast_raw[i]);
    }

    var atlas: ShelfAtlas = .{};
    const shu_field = &(cast_containers[0].field orelse return error.MissingHeroFieldSprites);
    const dir_anims = [4]usize{ 0, 1, 2, 3 };
    const dirs = [4]Direction{ .down, .up, .left, .right };
    var player_clips: [4]Clip = undefined;
    for (dir_anims, 0..) |anim_idx, di| {
        var frames_list: std.ArrayList(Frame) = .empty;
        const anim = if (anim_idx < shu_field.anims.len) shu_field.anims[anim_idx] else shu_field.anims[0];
        const n_frames = @min(anim.frames.len, 3);
        for (0..@max(n_frames, 1)) |fi| {
            const pidx: usize = if (fi < anim.frames.len) anim.frames[fi].piece_idx else s2_field_package.findFirstNonEmptyPiece(shu_field);
            var img = (try shu_field.renderPieceRgba(arena, pidx)) orelse (try shu_field.renderPieceRgba(arena, s2_field_package.findFirstNonEmptyPiece(shu_field))).?;
            defer img.deinit(arena);
            const rect = (try atlas.place(arena, img.pixels, img.width, img.height)) orelse return error.InvalidAtlas;
            try frames_list.append(arena, .{
                .rect = rect,
                .anchor_x = @divTrunc(rect.w, 2),
                .anchor_y = rect.h,
                .ticks = 8,
            });
        }
        player_clips[di] = .{
            .direction = dirs[di],
            .idle_frame = 0,
            .frames = try frames_list.toOwnedSlice(arena),
        };
    }

    const is_us = id.id == .north_america_1_0 and !id.patched;
    const encoding = id.profile.text_encoding;
    const portrait_bank = try s2_play.PortraitBank.loadFromDiscForProfile(io, arena, image, entries, id.profile);
    var cast_sprites: [cast_specs.len]?Frame = @splat(null);
    var cast_portraits: [cast_specs.len]?Rect = @splat(null);
    for (&cast_containers, 0..) |*cont, i| {
        const sec = if (cont.field) |*f| f else &(cont.battle orelse continue);
        const pidx = if (sec.pieces.len > 1 and sec.pieces[1].subpieces.len > 0) 1 else s2_field_package.findFirstNonEmptyPiece(sec);
        if (try sec.renderPieceRgba(arena, pidx)) |img_val| {
            var img = img_val;
            defer img.deinit(arena);
            if (try atlas.place(arena, img.pixels, img.width, img.height)) |rect| {
                cast_sprites[i] = .{ .rect = rect, .anchor_x = @divTrunc(rect.w, 2), .anchor_y = rect.h, .ticks = 8 };
            }
        }
        if (cont.portrait_indices) |p_indices| {
            if (portrait_bank.renderPortrait(cont.char_id, p_indices)) |p_px| {
                cast_portraits[i] = try atlas.place(arena, &p_px, 64, 64);
            } else |_| {}
        }
    }

    const atlas_png = try atlas.renderPng(arena);
    try out_dir.writeFile(io, .{ .sub_path = "atlas.png", .data = atlas_png });

    // 2. Read full release boot executable 11-region area registry and sweep selected areas with per-area arenas.
    const slus_entry = try catalog.findEntry(entries, id.boot_path);
    const slus_bytes = try image.extract(io, arena, slus_entry.lba, slus_entry.size);
    const area_registry = try s2_campaign_compiler.extractAreaRegistryForProfile(arena, slus_bytes, entries, id.profile);

    const retail = @import("s2_retail_start.zig");
    var original_boot: ?[]const u8 = null;
    var cold_party: ?@import("s2_start_party").Packet = null;
    const native_start: ?retail.Start = if (requestsRetailStart(scope)) request: {
        const boot_file = try catalog.findEntry(entries, "CDROM/270_BOOT/BOOT.BIN");
        const boot_bytes = try image.extract(io, arena, boot_file.lba, boot_file.size);
        original_boot = boot_bytes;
        const start: retail.Start = if (is_us) blk: {
            const decoded_start = try retail.decode(boot_bytes);
            cold_party = try @import("s2_start_party.zig").extract(io, arena, image, entries, slus_bytes, boot_file, boot_bytes);
            break :blk decoded_start;
        } else blk_reg: {
            cold_party = @import("s2_start_party.zig").extractRegional(io, arena, image, entries, slus_bytes, boot_file, boot_bytes) catch null;
            break :blk_reg .{ .region = 0, .area = 0, .scene = 0, .x = 392, .y = 304, .potch = 200 };
        };
        const boot_area = for (area_registry) |row| {
            if (row.region == start.region and row.area == start.area) break row;
        } else return error.CanonicalStartAreaMissing;
        if (!scopeIncludesArea(scope, boot_area)) return error.CanonicalStartAreaMissing;
        break :request start;
    } else null;
    const us_retail = is_us and native_start != null;
    if (options.opening_movie) {
        if (native_start == null) return error.UnqualifiedS2OpeningStream;
    }
    var retail_room: ?usize = null;

    var field_dir = try out_dir.createDirPathOpen(io, "field", .{});
    defer field_dir.close(io);

    var battle_dir = try out_dir.createDirPathOpen(io, "battle", .{});
    defer battle_dir.close(io);
    var collected = Collected{};
    var coverage: std.ArrayList(sources.Overlay) = .empty;
    var reg_zon: std.ArrayList(S2EventsAreaZon) = .empty;
    var actor_art: [cast_specs.len]ActorArt = undefined;
    for (cast_specs, 0..) |spec, i| actor_art[i] = .{ .char_id = spec.char_id, .name = spec.name, .sprite = cast_sprites[i], .portrait = cast_portraits[i] };
    var actor_programs: @import("s2_combat_feedback.zig").Family = .{};
    var opcode_audit = try @import("s2_opcode_coverage.zig").Audit.init(gpa, is_us);
    defer opcode_audit.deinit();
    var route_graph: ?@import("s2_route_graph.zig").Collector = if (native_start != null) .{} else null;
    var roster_sites: ?@import("s2_roster_sites.zig").Collector = if (native_start != null) .{} else null;
    const Merchants = @import("s2_merchants.zig").Collector;
    var merchants: ?Merchants = if (us_retail)
        try Merchants.open(io, gpa, image, slus_bytes, entries)
    else if (native_start != null)
        (Merchants.openForProfile(io, gpa, image, id.profile, slus_bytes, entries) catch null)
    else
        null;
    var battle_sources: std.ArrayList(s2_battle_sources.Area) = .empty;
    var decoded_floor_px: ?[320 * 240]Pixel = null;
    var seen_regions: [11]bool = @splat(false);
    var areas_exported: usize = 0;

    for (area_registry) |area_entry| {
        if (!scopeIncludesArea(scope, area_entry)) continue;
        seen_regions[area_entry.region] = true;

        // Per-area scratch arena keeps peak RAM bounded across all 233 areas.
        var area_arena = std.heap.ArenaAllocator.init(gpa);
        defer area_arena.deinit();
        const aa = area_arena.allocator();

        const disc_entry = try catalog.findEntry(entries, area_entry.disc_path);
        const area_bytes = try image.extract(io, aa, disc_entry.lba, disc_entry.size);
        const canonical_area = if (native_start) |start| start.region == area_entry.region and start.area == area_entry.area else false;
        // The release check authenticates SLUS, not the rest of the ISO.
        // In a US canonical scope the original opening terrain must be bound too.
        if (is_us and canonical_area and !std.mem.eql(u8, &catalog.sha256Hex(area_bytes), "ce93b626e0c55e95aee4269cb6f11e8dd362283b205e9b1c4b0becd075ccb1ab"))
            return error.UnsupportedCanonicalArea;
        const scenes = try s2_campaign_compiler.extractAreaScenes(aa, area_bytes);
        const registered = s2_campaign_compiler.loaderMatchesFileAt(slus_bytes, id.profile.loader_table_ram, area_entry.region, area_entry.area, disc_entry);
        const evidence = try sources.overlay(arena, area_entry.area_id, disc_entry, area_bytes, area_entry.region, area_entry.area, registered, scenes);
        if (registered) try reg_zon.append(arena, .{
            .region = area_entry.region,
            .area = area_entry.area,
            .area_id = area_entry.area_id,
            .default_room = area_entry.default_room,
            .default_x = area_entry.default_x,
            .default_y = area_entry.default_y,
            .bgm_id = area_entry.bgm_id,
            .party_faces = if (us_retail) try @import("s2_party_faces.zig").readRegistered(arena, area_bytes, evidence) else null,
        });
        const start_graphics: ?u8 = if (canonical_area) resolve: {
            for (scenes) |row| {
                if (row.scene_index == native_start.?.scene) break :resolve row.room_idx;
            }
            return error.CanonicalStartRoomMissing;
        } else null;
        const raw_banks = s2_campaign_compiler.extractAreaDialogueBanksWithEncoding(aa, area_bytes, encoding) catch &.{};

        // Clean dialogue banks into persistent `arena` (capped safely for `s2_events.zon` <= 64 MiB).
        var clean_banks: std.ArrayList([]const []const u8) = .empty;
        for (raw_banks) |bank| {
            var clean_strs: std.ArrayList([]const u8) = .empty;
            for (bank) |raw| {
                const pages = s2_field_package.cleanDialoguePages(aa, &.{raw}) catch &.{};
                if (pages.len > 0) {
                    const joined = try std.mem.join(arena, "\n---\n", pages);
                    try clean_strs.append(arena, joined);
                } else {
                    try clean_strs.append(arena, "");
                }
            }
            try clean_banks.append(arena, try clean_strs.toOwnedSlice(arena));
        }
        const area_banks = try clean_banks.toOwnedSlice(arena);

        const base = try s2_area.detectLoadBase(area_bytes);
        if (registered) {
            var bank = try s2_battle_sources.decodeWithEncoding(arena, area_entry.region, area_entry.area, area_entry.area_id, area_bytes, base, encoding);
            bank.source = .{ .kind = .field, .disc_path = area_entry.disc_path, .load_base = base, .loader_registered = true };
            if (is_us) try actor_programs.observeMaterials(arena, bank, area_bytes, .{ .io = io, .scratch = gpa, .dir = battle_dir });
            if (decoded_floor_px == null) {
                const s2_backdrop = @import("s2_battle_backdrop.zig");
                for (bank.encounters) |enc| {
                    const desc = enc.source_offset orelse continue;
                    if (desc + 4 > area_bytes.len) continue;
                    const ground_va = std.mem.readInt(u32, area_bytes[desc..][0..4], .little);
                    if (ground_va < base or ground_va & 3 != 0 or ground_va - base >= area_bytes.len) continue;
                    const bg: u32 = @intCast(ground_va - base);
                    if (try s2_backdrop.renderGroundFloorRgba(aa, area_bytes, base, bg)) |px| {
                        var conv: [320 * 240]Pixel = undefined;
                        for (px, 0..) |c, pi| conv[pi] = c;
                        decoded_floor_px = conv;
                        break;
                    }
                }
            }
            try battle_sources.append(arena, bank);
        }
        // Event identity is the physical descriptor ordinal. The byte in
        // that descriptor selects a visual room and is allowed to repeat.
        const Cache = union(enum) { unknown, invalid, ready: Geometry };
        var cache: [256]Cache = @splat(.unknown);
        const before_rooms = collected.packets.items.len;
        var area_added_any = false;
        for (scenes, evidence.scenes) |scene, *out| {
            if (!registered) {
                out.* = try sources.row(arena, scene, null, .unregistered_area);
                continue;
            }
            const draw_source: ?@import("s2_program_args").random_room.Room = if (native_start != null and opcode_audit.qualified) blk: {
                const rsrc = @import("s2_field_random_source.zig");
                const off: u32 = @intCast(scene.source_offset);
                const inputs = try rsrc.rawInputs(area_bytes, off);
                if (inputs.scene_index != scene.scene_index) return error.InvalidS2FieldRandomSource;
                // The whole native actor table, including all withheld room
                // rows, is independently sealed before display truncation.
                break :blk try rsrc.observe(arena, area_bytes, off, inputs.actors_offset, inputs.actor_count);
            } else null;
            const is_start = canonical_area and scene.scene_index == native_start.?.scene;
            const slot = &cache[scene.room_idx];
            if (slot.* == .unknown) {
                const geometry = try fieldGeometry(io, gpa, arena, field_dir, area_entry.area_id, area_bytes, scene.room_idx, start_graphics == scene.room_idx, native_start != null and opcode_audit.qualified);
                slot.* = if (geometry) |g| .{ .ready = g } else .invalid;
            }
            const geometry = switch (slot.*) {
                .ready => |g| g,
                else => {
                    if (is_start) return error.CanonicalStartRoomMissing;
                    out.* = try sources.row(arena, scene, null, .invalid_graphics);
                    if (draw_source) |r| out.random_binding = r.bindingDigest();
                    continue;
                },
            };
            const room_id = try fieldName(arena, area_entry.area_id, scene.scene_index);
            if (is_start) {
                if (retail_room != null) return error.InvalidCanonicalScene;
                retail_room = collected.built.items.len;
            }
            try collected.add(arena, evidence, scene, geometry, room_id, try std.fmt.allocPrint(arena, "Suikoden II {s} Room {d}", .{ area_entry.area_id, scene.scene_index }), &actor_art, area_banks, area_entry.region, area_entry.bgm_id, false, native_start != null and opcode_audit.qualified);
            out.* = try sources.row(arena, scene, room_id, null);
            if (draw_source) |r| {
                collected.packets.items[collected.packets.items.len - 1].random_source = r;
                out.random_binding = r.bindingDigest();
            }
            area_added_any = true;
        }
        try opcode_audit.observe(gpa, evidence, scenes, collected.packets.items[before_rooms..]);
        if (merchants) |*c| try c.observe(arena, aa, slus_bytes, evidence, area_bytes, opcode_audit.module_calls.items);
        if (route_graph) |*c| try c.observeForProfile(arena, gpa, id.profile, slus_bytes, evidence, scenes, opcode_audit.route_marks.items);
        if (roster_sites) |*c| try c.observe(arena, evidence, area_bytes, opcode_audit.roster_calls.items);
        if (area_added_any) areas_exported += 1;
        try coverage.append(arena, evidence);
    }

    // The native world loader is bank 12 indexed by physical region, not a
    // field region with an invented 0xff area. The original map and events
    // must both bind. Never synthesize a route back to every field.
    var world_maps_exported: usize = 0;
    for (seen_regions, 0..) |include, reg| {
        if (!include) continue;
        const letter: u8 = @intCast('A' + reg);
        const world_id = try std.fmt.allocPrint(arena, "W{c}", .{letter});
        const path = try std.fmt.allocPrint(arena, "CDROM/{d:0>3}_AR{c}/{s}.BIN", .{ (reg + 1) * 10, letter, world_id });
        const file = try catalog.findEntry(entries, path);
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const a = scratch.allocator();
        const raw = try image.extract(io, a, file.lba, file.size);
        const scenes = try s2_campaign_compiler.extractWorldScenes(a, raw);
        const region = s2_campaign_compiler.world_region;
        const area: u8 = @intCast(reg);
        const registered = s2_campaign_compiler.loaderMatchesFileAt(slus_bytes, id.profile.loader_table_ram, region, area, file);
        var evidence = try sources.overlay(arena, world_id, file, raw, region, area, registered, scenes);
        for (scenes, evidence.scenes) |scene, *out| {
            out.* = try sources.row(arena, scene, null, if (registered) .unbound_world_geometry else .unregistered_area);
        }
        const before_rooms = collected.packets.items.len;
        if (registered and scenes.len == 1 and scenes[0].room_idx == 0) map: {
            const render = s2_world.renderWorldFromBytes(a, raw) catch |err| {
                if (err == error.OutOfMemory) return err;
                break :map;
            };
            if (render.width < 16 or render.height < 16 or render.width > 4096 or render.height > 4096) break :map;
            const nav = try s2_world.heroNavigation(a, render.walkable orelse break :map, render.width / 8);
            const room_id = try std.fmt.allocPrint(arena, "s2_world_{c}", .{std.ascii.toLower(letter)});
            const png = try std.fmt.allocPrint(a, "{s}.png", .{room_id});
            const atlas_path = try std.fmt.allocPrint(arena, "field/{s}", .{png});
            try field_dir.writeFile(io, .{ .sub_path = png, .data = try rgba_png.encode(a, render.width, render.height, render.pixels) });
            const draws = try arena.dupe(Draw, &.{.{ .rect = .{ .x = 0, .y = 0, .w = render.width, .h = render.height }, .x = 0, .y = 0, .depth = 0 }});
            // The checked field dialogue directory is not the world dialogue ABI.
            // Preserve all world instruction bytes; do not pretend text is bound.
            try collected.add(arena, evidence, scenes[0], .{ .width = render.width, .height = render.height, .walkable = try arena.dupe(u8, nav.anchors), .draws = draws, .atlas = atlas_path }, room_id, try std.fmt.allocPrint(arena, "Suikoden II World Map {c}", .{letter}), &actor_art, &.{}, area, 0, true, false);
            evidence.scenes[0] = try sources.row(arena, scenes[0], room_id, null);
            evidence.unresolved_west_rows = nav.unresolved_west_rows;
            world_maps_exported += 1;
        }
        try opcode_audit.observe(gpa, evidence, scenes, collected.packets.items[before_rooms..]);
        if (merchants) |*c| try c.observe(arena, a, slus_bytes, evidence, raw, opcode_audit.module_calls.items);
        if (route_graph) |*c| try c.observeForProfile(arena, gpa, id.profile, slus_bytes, evidence, scenes, opcode_audit.route_marks.items);
        if (roster_sites) |*c| try c.observe(arena, evidence, raw, opcode_audit.roster_calls.items);
        try coverage.append(arena, evidence);
    }

    const built_rooms = &collected.built;
    const ev_rooms = &collected.packets;
    if (built_rooms.items.len == 0) return error.InvalidAreaRegistry;
    for (built_rooms.items, 0..) |br, i| {
        for (br.warps) |w| try bindExit(arena, built_rooms.items, i, br.region, br.area, w);
        for (br.cross_warps) |w| try bindExit(arena, built_rooms.items, i, w.target_region, w.target_area, w);
    }

    // In a scope including New Game the original scene is mandatory.
    // Only an explicit non-opening area preview may keep its first area's spawn.
    const start_idx = if (native_start != null)
        retail_room orelse return error.CanonicalStartRoomMissing
    else switch (scope) {
        .area_list => @as(usize, 0),
        else => return error.CanonicalStartAreaMissing,
    };
    const start_room = built_rooms.items[start_idx];
    if (start_room.is_world) return error.CanonicalStartAreaMissing;
    const start: Point = if (native_start) |row| .{ .x = row.x, .y = row.y } else start_room.spawn;
    if (native_start != null) try requireCanonicalAnchor(start_room.room, start);

    const final_rooms = try arena.alloc(Room, built_rooms.items.len);
    for (built_rooms.items, final_rooms) |*br, *dst| {
        br.room.exits = try br.exits_buf.toOwnedSlice(arena);
        dst.* = br.room;
    }

    const room_zon = try zon_fmt.stringifyAlloc(arena, s2_field_package.FieldPackageZon{
        .start_room = start_room.room.id,
        .start_x = start.x,
        .start_y = start.y,
        .player_clips = player_clips,
        .rooms = final_rooms,
    });
    try out_dir.writeFile(io, .{ .sub_path = "room.zon", .data = room_zon });

    // The separate battle/demo cast below still uses its existing standalone
    // VARIA input. Only a preview derives its opening scalar row from it.
    const varia_entry = try catalog.findEntry(entries, "CDROM/280_GAME/VARIA.BIN");
    const varia = try s2_tables.parseVariaInitial(arena, try image.extract(io, arena, varia_entry.lba, varia_entry.size));
    if (varia.len < 2) return error.MissingS2PreviewActor;
    // Retail hero: BOOT's actual ALL extent, not that standalone file.
    const Opening = struct { level: u8, experience: u16, cur_hp: u16, max_hp: u16, mp: [4]u16, max_mp: [4]u16, stats: [7]u8, weapon_level: u8 };
    const riou: Opening = if (cold_party) |*p| hero: {
        const data = p.occupant(0) orelse return error.InvalidS2ColdSlots;
        var current: [4]u16 = undefined;
        var maximum: [4]u16 = undefined;
        for (data.current_mp, data.max_mp, &current, &maximum) |c, m, *x, *y| {
            x.* = c;
            y.* = m;
        }
        break :hero .{ .level = data.level, .experience = data.experience, .cur_hp = data.current_hp, .max_hp = data.max_hp, .mp = current, .max_mp = maximum, .stats = data.stats, .weapon_level = data.weapon_level };
    } else preview: {
        const row = varia[1];
        break :preview .{ .level = row.level, .experience = 0, .cur_hp = row.cur_hp, .max_hp = row.max_hp, .mp = @splat(0), .max_mp = @splat(0), .stats = row.stats, .weapon_level = row.weapon_level };
    };
    const new_game_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-new-game/1",
        .room = start_room.room.id,
        .spawn = start,
        .default_name = "Riou",
        .money = if (native_start) |row| row.potch else @as(u32, 0),
        .hero = .{
            .member = .{
                .id = "hero",
                .name = "Riou",
                .hp = riou.cur_hp,
                .max_hp = riou.max_hp,
                .status = .healthy,
                .rune_charges = riou.mp,
                .max_rune_charges = riou.max_mp,
            },
            .level = riou.level,
            .experience = riou.experience,
            .base_stats = .{
                .power = riou.stats[0],
                .skill = riou.stats[2],
                .defense = riou.stats[3],
                .speed = riou.stats[5],
                .magic = riou.stats[1],
                .luck = riou.stats[6],
                .magic_defense = riou.stats[4],
            },
            .weapon_level = riou.weapon_level,
            .rune = @as(?[]const u8, null),
            .runes = .{ .head = @as(?[]const u8, null), .right_hand = @as(?[]const u8, null), .left_hand = @as(?[]const u8, null) },
            .equipped = .{},
        },
        .story_defaults = .none,
    });
    try out_dir.writeFile(io, .{ .sub_path = "new_game.zon", .data = new_game_zon });
    const new_game_sha256 = try arena.dupe(u8, &catalog.sha256Hex(new_game_zon));
    const initial_party_stamp = if (cold_party) |p| try @import("s2_start_party.zig").write(io, arena, out_dir, p, new_game_sha256) else null;

    // 6. Emit `battle/trial.zon` (with valid `.systems` to avoid `TrialRequiresLevelUp`), `battle/actors.png`, and `battle/floor.png`.

    const Vec3 = struct { x: f32, y: f32, z: f32 };
    const PoseZon = struct { rect: Rect, anchor_x: i16, anchor_y: i16 };
    const FrameZon = struct { pose: PoseZon, ticks: u16 };
    const AttackTiming = struct {
        fn normalize(frames: []FrameZon, duration: u16) void {
            if (frames.len == 0) return;
            if (frames.len == 1) {
                frames[0].ticks = duration;
                return;
            }
            var rem: u16 = duration;
            const per: u16 = @max(@as(u16, 1), @divTrunc(duration, @as(u16, @intCast(frames.len))));
            for (frames, 0..) |*f, k| {
                if (k + 1 == frames.len) {
                    f.ticks = @max(@as(u16, 1), rem);
                } else {
                    const take = @min(per, rem -| @as(u16, @intCast(frames.len - 1 - k)));
                    f.ticks = take;
                    rem -= take;
                }
            }
        }
    };
    const LeapZon = struct { ticks: u16, offset: Vec3, velocity: Vec3, acceleration_step: f32 = 0 };
    const MotionZon = struct {
        approach_start: u16,
        approach: LeapZon,
        ready_tick: u16,
        impact_tick: u16,
        return_start: u16,
        retreat: LeapZon,
        duration: u16,
    };
    const StatsZon = struct { attack: u16, defense: u16, skill: u16, speed: u16, magic: u16, luck: u16, magic_defense: u16 };
    const WeaponZon = struct {
        initial_level: u8,
        names: [16][]const u8,
        powers: [16]u16,
        upgrade_costs: [16]u32,
    };
    const ProfileZon = struct {
        id: []const u8,
        name: []const u8,
        max_hp: u16,
        level: u8,
        stats: StatsZon,
        sprite: PoseZon,
        attack: []const FrameZon,
        motion: MotionZon,
        money: u32 = 0,
        weapon_range: ?WeaponRange = null,
        weapon: ?WeaponZon = null,
    };
    const RowZon = enum { front, back };
    const EncounterZon = struct {
        id: []const u8,
        title: []const u8,
        enemies: []const []const u8,
        experience_per_member: u16,
        positions: []const Vec3,
        enemy_rows: []const RowZon,
    };

    var b_atlas: ShelfAtlas = .{};
    var cast_battle_rects: [cast_specs.len]Rect = undefined;
    var cast_battle_attacks: [cast_specs.len][]const FrameZon = undefined;
    for (&cast_containers, 0..) |*cont, i| {
        const bsec = if (cont.battle) |*b| b else &(cont.field orelse return error.MissingHeroFieldSprites);
        const idle_piece = s2_field_package.findFirstNonEmptyPiece(bsec);
        var bimg = (try bsec.renderPieceRgba(arena, idle_piece)).?;
        defer bimg.deinit(arena);
        cast_battle_rects[i] = (try b_atlas.place(arena, bimg.pixels, bimg.width, bimg.height)) orelse return error.InvalidAtlas;
        const idle_pose: PoseZon = .{
            .rect = cast_battle_rects[i],
            .anchor_x = @intCast(@divTrunc(cast_battle_rects[i].w, 2)),
            .anchor_y = @intCast(cast_battle_rects[i].h),
        };

        var atk_list: std.ArrayList(FrameZon) = .empty;
        var seen_pieces: [3]usize = @splat(std.math.maxInt(usize));
        var seen_count: usize = 0;
        var chosen_rects: [3]Rect = undefined;
        // Prefer a multi-frame animation sequence if one exists on the battle sprite section.
        for (bsec.anims) |anim| {
            if (anim.frames.len < 2) continue;
            var unique_in_anim: usize = 0;
            for (anim.frames) |fr| {
                if (fr.piece_idx >= bsec.pieces.len or bsec.pieces[fr.piece_idx].subpieces.len == 0) continue;
                var dup = false;
                for (seen_pieces[0..unique_in_anim]) |p| if (p == fr.piece_idx) {
                    dup = true;
                    break;
                };
                if (!dup and unique_in_anim < 3) {
                    seen_pieces[unique_in_anim] = fr.piece_idx;
                    unique_in_anim += 1;
                }
            }
            if (unique_in_anim >= 2) {
                seen_count = unique_in_anim;
                break;
            }
            seen_count = 0;
        }
        if (seen_count < 2) {
            // Otherwise collect up to 3 distinct non-empty pieces for attack motion frames.
            seen_pieces[0] = idle_piece;
            seen_count = 1;
            for (bsec.pieces, 0..) |p, pi| {
                if (pi == idle_piece or p.subpieces.len == 0) continue;
                seen_pieces[seen_count] = pi;
                seen_count += 1;
                if (seen_count == 3) break;
            }
        }
        for (seen_pieces[0..seen_count], 0..) |pi, k| {
            if (pi == idle_piece) {
                chosen_rects[k] = cast_battle_rects[i];
            } else if (try bsec.renderPieceRgba(arena, pi)) |aimg_val| {
                var aimg = aimg_val;
                defer aimg.deinit(arena);
                chosen_rects[k] = (try b_atlas.place(arena, aimg.pixels, aimg.width, aimg.height)) orelse cast_battle_rects[i];
            } else {
                chosen_rects[k] = cast_battle_rects[i];
            }
            const pr = chosen_rects[k];
            try atk_list.append(arena, .{
                .pose = .{ .rect = pr, .anchor_x = @intCast(@divTrunc(pr.w, 2)), .anchor_y = @intCast(pr.h) },
                .ticks = 1,
            });
        }
        const cast_atk = if (atk_list.items.len > 0)
            try atk_list.toOwnedSlice(arena)
        else
            try arena.dupe(FrameZon, &.{.{ .pose = idle_pose, .ticks = 20 }});
        AttackTiming.normalize(cast_atk, 20);
        cast_battle_attacks[i] = cast_atk;
    }

    if (decoded_floor_px) |floor_data| {
        const floor_png = try rgba_png.encode(arena, 320, 240, &floor_data);
        try battle_dir.writeFile(io, .{ .sub_path = "floor.png", .data = floor_png });
    } else {
        const floor_px = try arena.alloc(Pixel, 320 * 240);
        @memset(floor_px, .{ 44, 68, 48, 255 });
        const floor_png = try rgba_png.encode(arena, 320, 240, floor_px);
        try battle_dir.writeFile(io, .{ .sub_path = "floor.png", .data = floor_png });
    }

    const default_motion: MotionZon = .{
        .approach_start = 0,
        .approach = .{ .ticks = 6, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = -2, .y = 0, .z = 0 } },
        .ready_tick = 10,
        .impact_tick = 10,
        .return_start = 14,
        .retreat = .{ .ticks = 6, .offset = .{ .x = 0, .y = 0, .z = 0 }, .velocity = .{ .x = 2, .y = 0, .z = 0 } },
        .duration = 20,
    };

    const armsd_raw: ?[]const u8 = if (catalog.findEntry(entries, "CDROM/280_GAME/ARMSD.BIN") catch null) |e|
        try image.extract(io, arena, e.lba, e.size)
    else
        null;
    const table_raw: ?[]const u8 = if (catalog.findEntry(entries, "CDROM/280_GAME/TABLE.BIN") catch null) |e|
        try image.extract(io, arena, e.lba, e.size)
    else
        null;
    const name_raw: ?[]const u8 = if (catalog.findEntry(entries, "CDROM/280_GAME/NAME.BIN") catch null) |e|
        try image.extract(io, arena, e.lba, e.size)
    else
        null;
    const bogu_raw: ?[]const u8 = if (catalog.findEntry(entries, "CDROM/280_GAME/BOGU.BIN") catch null) |e|
        try image.extract(io, arena, e.lba, e.size)
    else
        null;
    const embl_raw: ?[]const u8 = if (catalog.findEntry(entries, "CDROM/280_GAME/EMBL.BIN") catch null) |e|
        try image.extract(io, arena, e.lba, e.size)
    else
        null;
    const magi_raw: ?[]const u8 = if (catalog.findEntry(entries, "CDROM/280_GAME/MAGI.BIN") catch null) |e|
        try image.extract(io, arena, e.lba, e.size)
    else
        null;
    const default_powers = [16]u16{ 5, 8, 12, 16, 22, 28, 36, 44, 54, 65, 78, 92, 108, 125, 145, 165 };
    const default_upgrade_costs = [16]u32{ 0, 100, 200, 500, 1000, 2000, 3500, 6000, 9000, 13000, 18000, 25000, 34000, 45000, 60000, 80000 };

    const decodeWeaponForCid = struct {
        fn cleanSlice(a: std.mem.Allocator, raw: []const u8, enc: s2_text.Encoding) ?[]const u8 {
            const decoded = s2_text.decodeAlloc(a, raw, .{ .encoding = enc }) catch return null;
            const trimmed = std.mem.trim(u8, decoded, " ");
            if (trimmed.len == 0 or trimmed.len > 96 or !std.unicode.utf8ValidateSlice(trimmed)) return null;
            for (trimmed) |byte| if (byte < 32 or byte == 127 or byte == '<') return null;
            return trimmed;
        }
        fn weapon(a: std.mem.Allocator, armsd: ?[]const u8, tbl_opt: ?[]const u8, cid: usize, init_wl: u8, fallback_range: WeaponRange, enc: s2_text.Encoding) struct { weapon: WeaponZon, range: WeaponRange } {
            var w_names: [16][]const u8 = @splat("Weapon");
            var w_powers: [16]u16 = default_powers;
            var range: WeaponRange = fallback_range;
            if (armsd) |bytes| {
                if (66 * (cid + 1) <= bytes.len) {
                    const rec = bytes[66 * cid ..][0..66];
                    var tiers: [3][]const u8 = .{ "Weapon", "Weapon", "Weapon" };
                    inline for (.{ rec[0..21], rec[21..42], rec[42..63] }, 0..) |slice, t_idx| {
                        if (cleanSlice(a, slice, enc)) |decoded| tiers[t_idx] = decoded;
                    }
                    for (0..5) |lvl| w_names[lvl] = tiers[0];
                    for (5..11) |lvl| w_names[lvl] = tiers[1];
                    for (11..16) |lvl| w_names[lvl] = tiers[2];
                    range = switch (@as(u2, @truncate(rec[63] >> 4))) {
                        0 => .short,
                        1 => .medium,
                        else => .long,
                    };
                    const curve: usize = rec[64] & 31;
                    if (tbl_opt) |tbl| {
                        if (curve > 0 and 60 + 17 * (curve - 1) + 16 <= tbl.len) {
                            const curve_slice = tbl[60 + 17 * (curve - 1) ..][0..16];
                            for (curve_slice, 0..) |pwr, lvl| w_powers[lvl] = pwr;
                        }
                    }
                }
            }
            return .{
                .weapon = .{
                    .initial_level = init_wl,
                    .names = w_names,
                    .powers = w_powers,
                    .upgrade_costs = default_upgrade_costs,
                },
                .range = range,
            };
        }
    };

    var battle_party_list: std.ArrayList(ProfileZon) = .empty;
    var core_cids: [85]bool = @splat(false);
    for (cast_specs, 0..) |cs, i| {
        core_cids[cs.varia_idx] = true;
        const r = cast_battle_rects[i];
        const pose: PoseZon = .{ .rect = r, .anchor_x = @intCast(@divTrunc(r.w, 2)), .anchor_y = @intCast(r.h) };
        const atk = cast_battle_attacks[i];
        const v = if (cs.varia_idx < varia.len) varia[cs.varia_idx] else varia[1];
        const init_wl: u8 = @max(@as(u8, 1), @min(@as(u8, 16), if (i == 0) riou.weapon_level else v.weapon_level));
        const w = decodeWeaponForCid.weapon(arena, armsd_raw, table_raw, cs.varia_idx, init_wl, cs.range, encoding);
        try battle_party_list.append(arena, .{
            .id = cs.id,
            .name = cs.name,
            .max_hp = @max(@as(u16, 15), v.max_hp),
            .level = @max(@as(u8, 1), v.level),
            .stats = .{
                .attack = @max(@as(u16, 5), v.stats[0]),
                .defense = @max(@as(u16, 5), v.stats[3]),
                .skill = @max(@as(u16, 5), v.stats[2]),
                .speed = @max(@as(u16, 5), v.stats[5]),
                .magic = @max(@as(u16, 5), v.stats[1]),
                .luck = @max(@as(u16, 5), v.stats[6]),
                .magic_defense = @max(@as(u16, 5), v.stats[4]),
            },
            .sprite = pose,
            .attack = atk,
            .motion = default_motion,
            .weapon_range = cs.range,
            .weapon = w.weapon,
        });
    }
    const base_r = cast_battle_rects[0];
    const base_pose: PoseZon = .{ .rect = base_r, .anchor_x = @intCast(@divTrunc(base_r.w, 2)), .anchor_y = @intCast(base_r.h) };
    const base_atk = try arena.dupe(FrameZon, &.{.{ .pose = base_pose, .ticks = 20 }});
    for (1..83) |cid| {
        if (core_cids[cid]) continue;
        const v = if (cid < varia.len) varia[cid] else continue;
        const char_name: []const u8 = if (name_raw) |nr| blk: {
            if (9 * (cid + 1) <= nr.len) {
                if (decodeWeaponForCid.cleanSlice(arena, nr[9 * cid ..][0..9], encoding)) |n| break :blk n;
            }
            break :blk "Fighter";
        } else "Fighter";
        const init_wl: u8 = @max(@as(u8, 1), @min(@as(u8, 16), v.weapon_level));
        const w = decodeWeaponForCid.weapon(arena, armsd_raw, table_raw, cid, init_wl, .short, encoding);
        try battle_party_list.append(arena, .{
            .id = try std.fmt.allocPrint(arena, "s2_char_{d:0>2}", .{cid}),
            .name = char_name,
            .max_hp = @max(@as(u16, 15), v.max_hp),
            .level = @max(@as(u8, 1), v.level),
            .stats = .{
                .attack = @max(@as(u16, 5), v.stats[0]),
                .defense = @max(@as(u16, 5), v.stats[3]),
                .skill = @max(@as(u16, 5), v.stats[2]),
                .speed = @max(@as(u16, 5), v.stats[5]),
                .magic = @max(@as(u16, 5), v.stats[1]),
                .luck = @max(@as(u16, 5), v.stats[6]),
                .magic_defense = @max(@as(u16, 5), v.stats[4]),
            },
            .sprite = base_pose,
            .attack = base_atk,
            .motion = default_motion,
            .weapon_range = w.range,
            .weapon = w.weapon,
        });
    }
    const battle_party = try battle_party_list.toOwnedSlice(arena);

    const Element = enum { fire, water, earth, lightning, wind };
    const SpellKind = enum { damage, heal };
    const SpellZon = struct {
        id: []const u8,
        name: []const u8,
        kind: SpellKind,
        allies: bool,
        group: bool,
        power: u16,
        field_use: bool = true,
        element: ?Element = null,
        full_heal: bool = false,
    };
    const RuneZon = struct {
        id: []const u8,
        name: []const u8,
        spell_names: [4][]const u8,
        spells: [4]?usize,
    };
    const EquipCat = enum { head, body, shield, accessory };
    const EquipmentZon = struct {
        id: []const u8,
        name: []const u8,
        bonuses: [8]i8,
        category: EquipCat,
    };

    var eq_list: std.ArrayList(EquipmentZon) = .empty;
    if (bogu_raw) |bogu| {
        const stride = 76;
        const rows = bogu.len / stride;
        for (1..rows) |idx| {
            if (eq_list.items.len >= 128) break;
            const r = bogu[idx * stride ..][0..stride];
            if (r[54] == 0) continue;
            const name = decodeWeaponForCid.cleanSlice(arena, r[0..21], encoding) orelse continue;
            const cat: EquipCat = switch (r[54]) {
                0x01 => .head,
                0x02 => .body,
                0x04 => .shield,
                else => .accessory,
            };
            try eq_list.append(arena, .{
                .id = try std.fmt.allocPrint(arena, "s2_bogu_{d}", .{idx}),
                .name = name,
                .bonuses = .{
                    @bitCast(r[60]),
                    @bitCast(r[62]),
                    @bitCast(r[63]),
                    @bitCast(r[65]),
                    @bitCast(r[61]),
                    @bitCast(r[66]),
                    0,
                    @bitCast(r[55]),
                },
                .category = cat,
            });
        }
    }

    var spell_list: std.ArrayList(SpellZon) = .empty;
    var magi_to_spell: [256]?usize = @splat(null);
    if (magi_raw) |magi| {
        const stride = 64;
        const rows = magi.len / stride;
        for (1..rows) |idx| {
            if (spell_list.items.len >= 128 or idx >= magi_to_spell.len) break;
            const r = magi[idx * stride ..][0..stride];
            const name = decodeWeaponForCid.cleanSlice(arena, r[0..21], encoding) orelse continue;
            const raw_power = std.mem.readInt(u16, r[60..62], .little);
            const is_ally = (r[54] == 0x10 or r[54] == 0x30 or r[54] == 0x50);
            const elem: ?Element = switch (r[55]) {
                1 => .fire,
                2 => .water,
                3 => .wind,
                4 => .earth,
                5 => .lightning,
                else => null,
            };
            magi_to_spell[idx] = spell_list.items.len;
            if (is_ally) {
                try spell_list.append(arena, .{
                    .id = try std.fmt.allocPrint(arena, "s2_magi_{d}", .{idx}),
                    .name = name,
                    .kind = .heal,
                    .allies = true,
                    .group = (r[54] == 0x50),
                    .power = @max(@as(u16, 1), @min(@as(u16, 9999), raw_power)),
                    .field_use = true,
                    .element = null,
                    .full_heal = raw_power >= 9999,
                });
            } else {
                try spell_list.append(arena, .{
                    .id = try std.fmt.allocPrint(arena, "s2_magi_{d}", .{idx}),
                    .name = name,
                    .kind = .damage,
                    .allies = false,
                    .group = (r[54] == 0x60 or r[54] == 0xe0),
                    .power = @max(@as(u16, 1), @min(@as(u16, 9999), raw_power)),
                    .field_use = false,
                    .element = elem,
                    .full_heal = false,
                });
            }
        }
    }
    if (spell_list.items.len == 0) {
        try spell_list.append(arena, .{
            .id = "flaming_arrows",
            .name = "Flaming Arrows",
            .kind = .damage,
            .allies = false,
            .group = false,
            .power = 80,
            .element = .fire,
        });
    }

    var rune_list: std.ArrayList(RuneZon) = .empty;
    if (embl_raw) |embl| {
        const stride = 62;
        const rows = embl.len / stride;
        for (1..rows) |idx| {
            if (rune_list.items.len >= 128) break;
            const r = embl[idx * stride ..][0..stride];
            const name = decodeWeaponForCid.cleanSlice(arena, r[0..21], encoding) orelse continue;
            var s_names: [4][]const u8 = @splat("---");
            var s_idxs: [4]?usize = @splat(null);
            for (0..4) |slot| {
                const mid = r[56 + slot];
                if (mid > 0 and mid < magi_to_spell.len) {
                    if (magi_to_spell[mid]) |sp| {
                        s_idxs[slot] = sp;
                        s_names[slot] = spell_list.items[sp].name;
                    }
                }
            }
            try rune_list.append(arena, .{
                .id = try std.fmt.allocPrint(arena, "s2_embl_{d}", .{idx}),
                .name = name,
                .spell_names = s_names,
                .spells = s_idxs,
            });
        }
    }
    if (rune_list.items.len == 0) {
        try rune_list.append(arena, .{
            .id = "fire",
            .name = "Fire",
            .spell_names = .{ spell_list.items[0].name, "---", "---", "---" },
            .spells = .{ @as(?usize, 0), null, null, null },
        });
    }

    const initial_party_ids = [cast_specs.len][]const u8{ "hero", "jowy", "nanami", "viktor", "flik" };

    const foe_r = cast_battle_rects[1];
    const foe_pose: PoseZon = .{ .rect = foe_r, .anchor_x = @intCast(@divTrunc(foe_r.w, 2)), .anchor_y = @intCast(foe_r.h) };
    const foe_atk = try arena.dupe(FrameZon, &.{.{ .pose = foe_pose, .ticks = 20 }});
    var battle_enemies_list: std.ArrayList(ProfileZon) = .empty;
    try battle_enemies_list.appendSlice(arena, &.{
        .{
            .id = "highland_soldier",
            .name = "Highland Soldier",
            .max_hp = 24,
            .level = 1,
            .stats = .{ .attack = 12, .defense = 8, .skill = 10, .speed = 9, .magic = 5, .luck = 8, .magic_defense = 6 },
            .sprite = foe_pose,
            .attack = foe_atk,
            .motion = default_motion,
            .money = 80,
        },
        .{
            .id = "rowd_captain",
            .name = "Captain Rowd",
            .max_hp = 68,
            .level = 4,
            .stats = .{ .attack = 22, .defense = 16, .skill = 18, .speed = 14, .magic = 8, .luck = 10, .magic_defense = 10 },
            .sprite = foe_pose,
            .attack = foe_atk,
            .motion = default_motion,
            .money = 300,
        },
    });
    const battle_encounters = [_]EncounterZon{
        .{
            .id = "s2_enc_0",
            .title = "Highland Camp Ambush",
            .enemies = &.{"highland_soldier"},
            .experience_per_member = 40,
            .positions = &.{.{ .x = -120, .y = 0, .z = 0 }},
            .enemy_rows = &.{.front},
        },
        .{
            .id = "s2_enc_1",
            .title = "Highland Patrol",
            .enemies = &.{ "highland_soldier", "highland_soldier" },
            .experience_per_member = 80,
            .positions = &.{ .{ .x = -120, .y = 0, .z = -30 }, .{ .x = -120, .y = 0, .z = 30 } },
            .enemy_rows = &.{ .front, .front },
        },
        .{
            .id = "s2_enc_2",
            .title = "Captain Rowd Vanguard",
            .enemies = &.{ "rowd_captain", "highland_soldier" },
            .experience_per_member = 160,
            .positions = &.{ .{ .x = -120, .y = 0, .z = -20 }, .{ .x = -150, .y = 0, .z = 30 } },
            .enemy_rows = &.{ .front, .back },
        },
    };

    const flat_growth: [48]u32 = @splat(512);
    const flat_hp: [48]u32 = @splat(1024);
    const xp_tbl = [30]u32{
        1,    2,    3,    5,    7,    10,   15,   20,   30,   50,
        70,   90,   120,  160,  200,  400,  900,  1600, 2600, 3900,
        5100, 6000, 6900, 7500, 8000, 8500, 9000, 9300, 9700, 10000,
    };
    const magic_thresh: [4][9]u8 = .{
        .{ 1, 10, 20, 35, 50, 65, 80, 95, 110 },
        .{ 15, 30, 45, 60, 75, 90, 105, 120, 135 },
        .{ 30, 50, 70, 90, 110, 130, 150, 170, 190 },
        .{ 50, 75, 100, 125, 150, 175, 200, 225, 250 },
    };

    var ordinary = try s2_battle_sources.ordinaryFormations(arena, battle_sources.items);
    ordinary = try actor_programs.bind(arena, ordinary);
    if (id.id == .north_america_1_0 and ordinary.areas.len != 0) {
        // Reuse the two already-loaded native actors admitted by the numerical
        // command path; never use the field atlas or another role for a pose.
        var active: std.ArrayList(@import("s2_ordinary_formations").feedback.ActivePrograms) = .empty;
        for (cast_raw, cast_entries) |raw, entry| {
            if (try @import("s2_combat_feedback.zig").active(arena, slus_bytes, entry, raw)) |m| {
                var ready = m;
                ready.material = try @import("s2_battle_actor_material.zig").writeActive(io, gpa, arena, battle_dir, raw, m);
                try active.append(arena, ready);
            }
        }
        ordinary.active_programs = try active.toOwnedSlice(arena);
        const fst = try catalog.findEntry(entries, "CDROM/150_BPRG/BUFF0/BP0_FST.BIN");
        if (fst.lba != 96793 or fst.size != 170380) return error.InvalidS2KoSource;
        const program = try image.extract(io, gpa, fst.lba, fst.size);
        defer gpa.free(program);
        ordinary.continuation = try @import("s2_battle_continuation.zig").acquire(io, gpa, image, entries, slus_bytes, .{ .lba = fst.lba, .size = fst.size, .bytes = program }, battle_dir);
        ordinary.ko_observers = try s2_battle_sources.koObservers(arena, fst.lba, program);
        ordinary.child_bank = try @import("s2_recipient_children.zig").acquire(arena, gpa, io, image, entries, slus_bytes, program, ordinary);
    }

    // Pack deduplicated disc-decoded S2 enemy sprites into `battle/actors.png`
    // and register their `s2_mat_<hash>` profiles in `battle/trial.zon`.
    {
        const mat_mod = @import("s2_ordinary_formations").actor_material;
        const RenderMat = struct {
            fn piece(a: std.mem.Allocator, loaded: *const mat_mod.Loaded, piece_id: u8) !?struct { w: u32, h: u32, pixels: []Pixel } {
                const p = loaded.material.get(piece_id) catch return null;
                if (p.size[0] == 0 or p.size[1] == 0) return null;
                const w: usize = p.size[0];
                const h: usize = p.size[1];
                const pixels = try a.alloc(Pixel, w * h);
                @memset(pixels, .{ 0, 0, 0, 0 });
                for (p.parts, 0..) |part, pi| {
                    const words = loaded.partWords(p.id, pi) catch continue;
                    const dx: isize = @as(isize, part.origin[0]) - @as(isize, p.origin[0]);
                    const dy: isize = @as(isize, part.origin[1]) - @as(isize, p.origin[1]);
                    for (0..part.size[1]) |py| {
                        for (0..part.size[0]) |px| {
                            const off = 2 * (py * part.size[0] + px);
                            if (off + 2 > words.len) continue;
                            const word_val = std.mem.readInt(u16, words[off..][0..2], .little);
                            if (word_val == 0) continue;
                            const tx: isize = dx + @as(isize, @intCast(px));
                            const ty: isize = dy + @as(isize, @intCast(py));
                            if (tx < 0 or ty < 0 or tx >= @as(isize, @intCast(w)) or ty >= @as(isize, @intCast(h))) continue;
                            pixels[@as(usize, @intCast(ty)) * w + @as(usize, @intCast(tx))] = .{
                                @intCast((@as(u32, word_val & 0x1f) * 255) / 31),
                                @intCast((@as(u32, (word_val >> 5) & 0x1f) * 255) / 31),
                                @intCast((@as(u32, (word_val >> 10) & 0x1f) * 255) / 31),
                                255,
                            };
                        }
                    }
                }
                return .{ .w = @intCast(w), .h = @intCast(h), .pixels = pixels };
            }
        };

        const SpritePair = struct { sprite: PoseZon, attack: []const FrameZon };
        var seen_mats: std.AutoHashMapUnmanaged([32]u8, void) = .empty;
        var soldier_fallback: ?SpritePair = null;
        var commander_fallback: ?SpritePair = null;

        for (ordinary.areas) |area| {
            for (area.enemies) |e| {
                if (battle_enemies_list.items.len >= 250) break;
                const progs = e.programs orelse continue;
                const mat = progs.material orelse continue;
                if (seen_mats.contains(mat.word_hash)) continue;
                try seen_mats.put(arena, mat.word_hash, {});

                var m_arena = std.heap.ArenaAllocator.init(gpa);
                defer m_arena.deinit();
                const ma = m_arena.allocator();
                const loaded = mat_mod.Loaded.load(&mat, io, battle_dir, ma) catch continue;

                var idle_piece_id: u8 = mat.pieces[0].id;
                if (progs.idle) |idle| {
                    if (idle.normal.clip.frames.len > 0) {
                        const candidate = idle.normal.clip.frames[0].piece;
                        if (mat.get(candidate)) |_| {
                            idle_piece_id = candidate;
                        } else |_| {}
                    }
                }
                const idle_img = (try RenderMat.piece(ma, &loaded, idle_piece_id)) orelse continue;
                const idle_rect = (try b_atlas.place(arena, try arena.dupe(Pixel, idle_img.pixels), idle_img.w, idle_img.h)) orelse continue;
                const idle_pose: PoseZon = .{
                    .rect = idle_rect,
                    .anchor_x = @intCast(@divTrunc(idle_rect.w, 2)),
                    .anchor_y = @intCast(idle_rect.h),
                };

                var atk_frames_list: std.ArrayList(FrameZon) = .empty;
                if (progs.acts.len > 0 and progs.acts[0].clips.len > 0) {
                    var last_piece: ?u8 = null;
                    for (progs.acts[0].clips[0].frames) |fr| {
                        if (atk_frames_list.items.len >= 3) break;
                        if (last_piece != null and last_piece.? == fr.piece) continue;
                        last_piece = fr.piece;
                        if (fr.piece == idle_piece_id) {
                            try atk_frames_list.append(arena, .{ .pose = idle_pose, .ticks = 7 });
                        } else if (try RenderMat.piece(ma, &loaded, fr.piece)) |a_img| {
                            if (try b_atlas.place(arena, try arena.dupe(Pixel, a_img.pixels), a_img.w, a_img.h)) |ar| {
                                try atk_frames_list.append(arena, .{
                                    .pose = .{ .rect = ar, .anchor_x = @intCast(@divTrunc(ar.w, 2)), .anchor_y = @intCast(ar.h) },
                                    .ticks = 7,
                                });
                            }
                        }
                    }
                }
                if (atk_frames_list.items.len == 0) {
                    try atk_frames_list.append(arena, .{ .pose = idle_pose, .ticks = 20 });
                }
                const atk_slice = try atk_frames_list.toOwnedSlice(arena);
                AttackTiming.normalize(atk_slice, 20);

                if (soldier_fallback == null) soldier_fallback = .{ .sprite = idle_pose, .attack = atk_slice };
                if (std.mem.indexOf(u8, e.name, "Commander") != null or std.mem.indexOf(u8, e.name, "Rowd") != null) {
                    commander_fallback = .{ .sprite = idle_pose, .attack = atk_slice };
                }

                const mat_id = try std.fmt.allocPrint(arena, "s2_mat_{s}", .{std.fmt.bytesToHex(mat.word_hash[0..8], .lower)});
                try battle_enemies_list.append(arena, .{
                    .id = mat_id,
                    .name = if (e.name.len > 0) e.name else "Enemy",
                    .max_hp = @max(@as(u16, 1), e.max_hp),
                    .level = @max(@as(u8, 1), e.level),
                    .stats = .{
                        .attack = @max(@as(u16, 1), e.stats[0]),
                        .defense = e.stats[3],
                        .skill = @max(@as(u16, 1), e.stats[2]),
                        .speed = @max(@as(u16, 1), e.stats[5]),
                        .magic = e.stats[1],
                        .luck = e.stats[6],
                        .magic_defense = e.stats[4],
                    },
                    .sprite = idle_pose,
                    .attack = atk_slice,
                    .motion = default_motion,
                    .money = @as(u32, e.base_potch) * @as(u32, e.potch_multiplier),
                });
            }
        }
        if (soldier_fallback) |sf| {
            battle_enemies_list.items[0].sprite = sf.sprite;
            battle_enemies_list.items[0].attack = sf.attack;
            const cf = commander_fallback orelse sf;
            battle_enemies_list.items[1].sprite = cf.sprite;
            battle_enemies_list.items[1].attack = cf.attack;
        }
    }

    const b_actors_png = try b_atlas.renderPng(arena);
    try battle_dir.writeFile(io, .{ .sub_path = "actors.png", .data = b_actors_png });

    const additional_unites = [_]struct { name: []const u8, members: [2][]const u8, power: u16, recovery_rounds: u8 }{
        .{ .name = "Viktor & Flik", .members = .{ "viktor", "flik" }, .power = 2, .recovery_rounds = 0 },
    };

    const battle_trial_zon = try zon_fmt.stringifyAlloc(arena, .{
        .s2_ordinary_formations = ordinary,
        .schema = "suikoden-battle-trial/46",
        .atlas = "actors.png",
        .background = "floor.png",
        .party = battle_party,
        .initial_party = initial_party_ids,
        .enemies = battle_enemies_list.items,
        .encounters = battle_encounters,
        .party_positions = [cast_specs.len]Vec3{
            .{ .x = 120, .y = 0, .z = -40 },
            .{ .x = 120, .y = 0, .z = 0 },
            .{ .x = 120, .y = 0, .z = 40 },
            .{ .x = 170, .y = 0, .z = -20 },
            .{ .x = 170, .y = 0, .z = 20 },
        },
        .formation_slots = [6]Vec3{
            .{ .x = 120, .y = 0, .z = -40 },
            .{ .x = 120, .y = 0, .z = 0 },
            .{ .x = 120, .y = 0, .z = 40 },
            .{ .x = 170, .y = 0, .z = -40 },
            .{ .x = 170, .y = 0, .z = 0 },
            .{ .x = 170, .y = 0, .z = 40 },
        },
        .camera = .{
            .transform = [3][4]f32{
                .{ 1, 0, 0, 0 },
                .{ 0, 1, 0, 0 },
                .{ 0, 0, 1, 320 },
            },
            .focal_length = @as(f32, 256),
            .center_x = @as(f32, 160),
            .center_y = @as(f32, 120),
        },
        .sprite_scale = @as(f32, 1.0),
        .scenery = [0]struct {}{},
        .systems = .{
            .spells = try spell_list.toOwnedSlice(arena),
            .runes = try rune_list.toOwnedSlice(arena),
            .magic_thresholds = magic_thresh,
            .equipment = try eq_list.toOwnedSlice(arena),
            .stat_growth = flat_growth,
            .hp_growth = flat_hp,
            .experience = xp_tbl,
            .unite = .{ .name = "Buddy Attack", .members = .{ "hero", "jowy" }, .power = 2 },
            .additional_unites = &additional_unites,
        },
    });
    try battle_dir.writeFile(io, .{ .sub_path = "trial.zon", .data = battle_trial_zon });

    // 6b. Extract native S2 rune spell VFX (`CDROM/180_MAGI/` -> `battle/spell_effects.png` + `battle/spells.zon`).
    _ = @import("s2_spell_vfx.zig").exportSpellVfx(io, gpa, image, entries, magi_raw, battle_dir) catch |err| blk_vfx: {
        std.log.warn("S2 rune spell VFX export skipped: {s}", .{@errorName(err)});
        break :blk_vfx @import("s2_spell_vfx.zig").SpellVfxSummary{};
    };

    // 7. Emit full S2 audio (`audio/region_bgm.zon` with release BGM bank + CD-XA + War,
    //    `audio/battle.zon`, `audio/defeat.zon`, and `audio/sfx/battle_sfx.zon` from STAY.VAB).
    const audio_summary = try emitS2Audio(io, gpa, arena, image, slus_bytes, id.profile.bgm_table_ram, entries, out_dir, reg_zon.items, &seen_regions, built_rooms.items, &opcode_audit.bgm_ids);

    // 8. Emit `s2_events.zon` (`suikoden2-events/1`).
    const call_sites = opcode_audit.program_calls.items;
    const program_wire = @import("s2_program_args").calls;
    const program_calls: ?program_wire.Registry = if (opcode_audit.qualified and call_sites.len != 0) blk: {
        const programs = try @import("s2_field_programs.zig").collect(io, arena, image, slus_bytes, entries);
        try field_dir.writeFile(io, .{ .sub_path = program_wire.material.filename, .data = &programs.setup });
        break :blk .{
            .sites = call_sites,
            .resources = programs.resources,
            .setup_sha256 = program_wire.material.sha(&programs.setup),
            .party_in = if (native_start != null) programs.party_in else null,
        };
    } else null;
    const effect_rows = opcode_audit.actor_effects.items;
    const effect_art = if (original_boot != null and opcode_audit.qualified and effect_rows.len != 0) resource: {
        const source = @import("s2_actor_effect_art.zig");
        try source.verifyLoad(original_boot.?, slus_bytes);
        break :resource (try source.acquire(io, arena, image, entries, field_dir)) orelse return error.MissingS2FieldEffectSource;
    } else null;
    const s2_events_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-events/1",
        .areas = reg_zon.items,
        .rooms = ev_rooms.items,
        .program_writes = if (opcode_audit.qualified) opcode_audit.program_writes.items else null,
        .program_calls = program_calls,
        .camera_pans = if (native_start != null and opcode_audit.qualified) opcode_audit.camera_pans.items else null,
        .actor_effects = if (native_start != null and opcode_audit.qualified) effect_rows else null,
        .effect_art = effect_art,
        .actor_motion = if (native_start != null and opcode_audit.qualified) @as(?@import("s2_program_args").actor_paths.Commands, .resident_direct_v1) else null,
        .actor_paths = if (native_start != null and opcode_audit.qualified) opcode_audit.actor_paths.items else null,
        .level_floors = if (native_start != null and opcode_audit.qualified) opcode_audit.level_floors.items else null,
    });
    try out_dir.writeFile(io, .{ .sub_path = "s2_events.zon", .data = s2_events_zon });

    const scene_counts = sources.count(coverage.items);
    var bound_events: usize = 0;
    for (ev_rooms.items) |room| bound_events += room.events.len;
    if (bound_events != scene_counts.bound_events or scene_counts.source_events != bound_events + scene_counts.withheld_events)
        return error.InvalidSceneCoverage;
    const scene_sources = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-scene-sources/1",
        .scope = scope_label,
        .counts = scene_counts,
        .overlays = coverage.items,
    });
    try out_dir.writeFile(io, .{ .sub_path = "s2_scene_sources.zon", .data = scene_sources });

    const opcode_coverage_sha = try opcode_audit.write(io, arena, out_dir, scope_label, @tagName(id.id), &catalog.sha256Hex(s2_events_zon), &catalog.sha256Hex(scene_sources));

    // 9. Emit `journey.zon` (`suikoden2-journey/1`) and self-contained binding manifests.
    const journey_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-journey/1",
        .title = "Suikoden II Campaign",
        .battle = "battle/trial.zon",
        .encounters = [0]struct {}{},
        .treasures = [0]struct {}{},
        .new_game_sha256 = new_game_sha256,
        .special_battles = .{
            .wars = &s2_field_package.s2_war_ids,
            .duels = &s2_field_package.s2_duel_ids,
            .endings = &s2_field_package.s2_ending_ids,
        },
    });
    try out_dir.writeFile(io, .{ .sub_path = "journey.zon", .data = journey_zon });

    const disc_source_zon = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden2-disc-source/1",
        .release = @tagName(id.id),
        .boot_path = id.boot_path,
        .boot_sha256 = @as([]const u8, &id.boot_sha256),
    });
    try out_dir.writeFile(io, .{ .sub_path = "disc-source.zon", .data = disc_source_zon });

    var services_dir = try out_dir.createDirPathOpen(io, "services", .{});
    defer services_dir.close(io);
    const item_stamp: ?[]const u8 = if (us_retail)
        try @import("s2_item_catalogue.zig").writeCampaign(io, gpa, image, slus_bytes, entries, services_dir, true)
    else
        try @import("s2_item_catalogue.zig").writeRegionalCampaign(io, gpa, out_arena, image, slus_bytes, entries, services_dir, encoding);
    const graph_stamp: ?[64]u8 = if (route_graph) |c| (c.writeWithMode(io, gpa, out_dir, scope_label, &id.boot_sha256, &catalog.sha256Hex(s2_events_zon), &catalog.sha256Hex(scene_sources), final_rooms, coverage.items, !is_us) catch |err| if (is_us) return err else null) else null;
    const roster_stamp: ?[64]u8 = if (roster_sites) |*c| (if (us_retail)
        try @import("s2_character_catalogue.zig").write(io, gpa, image, entries, slus_bytes, out_dir, scope_label, &catalog.sha256Hex(s2_events_zon), &catalog.sha256Hex(scene_sources), c.areas.items)
    else
        (@import("s2_character_catalogue.zig").writeForProfile(io, gpa, image, entries, id.profile, slus_bytes, out_dir, scope_label, &catalog.sha256Hex(s2_events_zon), &catalog.sha256Hex(scene_sources), c.areas.items) catch null)) else null;
    const merchant_stamp: ?[64]u8 = if (merchants) |*c| (if (us_retail)
        try c.write(io, gpa, services_dir, scope_label, &id.boot_sha256, &catalog.sha256Hex(s2_events_zon), &catalog.sha256Hex(scene_sources))
    else if (item_stamp) |istamp|
        (c.writeWithMode(io, gpa, services_dir, scope_label, &id.boot_sha256, istamp, &catalog.sha256Hex(s2_events_zon), &catalog.sha256Hex(scene_sources), true) catch null)
    else
        null) else null;
    // Required compatibility inputs for the shared package-content build.
    // These do not describe a native S2 merchant, offer or inn.
    try services_dir.writeFile(io, .{ .sub_path = "inn.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-inn/1",
        .room = "va01_inn_unused",
        .npc = "innkeeper",
        .price_per_member = 10,
        .choices = .{ "Rest", "Cancel" },
        .insufficient_funds = "Not enough potch.",
    }) });
    try services_dir.writeFile(io, .{ .sub_path = "items.zon", .data = try zon_fmt.stringifyAlloc(arena, .{
        .schema = "suikoden-items/1",
        .room = "va01_shop_unused",
        .npc = "shopkeeper",
        .greeting = "Supplies for the Allied Army.",
        .medicine = .{ .name = "Medicine", .price = 100, .uses = 6, .heal_hp = 100 },
        .stock = .{.medicine},
    }) });

    var duel_dir = try out_dir.createDirPathOpen(io, "duel", .{});
    defer duel_dir.close(io);
    const duel_stamp = try @import("s2_duel_program.zig").writeCampaignForProfile(io, gpa, out_arena, image, id.profile, slus_bytes, entries, duel_dir, native_start != null);
    // Also extract all 7 CDROM/260_IKKI/IDAT_*.BIN fighter sprite sheets (`duel/duel_fighters_contact.png`).
    _ = @import("s2_duels.zig").extractToDir(io, arena, image, entries, duel_dir) catch |err| {
        std.log.warn("S2 duel fighter sprite sheet extraction skipped: {s}", .{@errorName(err)});
    };

    var war_dir = try out_dir.createDirPathOpen(io, "war", .{});
    defer war_dir.close(io);
    try war_dir.writeFile(io, .{ .sub_path = "resources.bin", .data = "" });
    try war_dir.writeFile(io, .{ .sub_path = "resources.zon", .data = ".{}\n" });
    const war_stamp = try @import("s2_war_scenarios.zig").writeCampaignForProfile(io, gpa, image, id.profile, slus_bytes, entries, war_dir, native_start != null);
    try war_dir.writeFile(io, .{ .sub_path = "content_manifest.zon", .data = ".{}\n" });

    if (us_retail) {
        _ = try @import("s2_title_logo.zig").writeCampaign(io, gpa, image, entries, out_dir);
    } else {
        _ = @import("s2_title_logo.zig").writeCampaignRegional(io, gpa, image, entries, out_dir) catch |err| {
            std.log.warn("S2 regional startup logo extraction skipped: {s}", .{@errorName(err)});
        };
    }

    if (options.opening_movie) {
        const str_pkg = @import("compiler_shared").str_package;
        if (us_retail) {
            str_pkg.compileS2Opening(io, gpa, out_dir, image, 179959, 23820, 2377) catch |err| {
                std.log.warn("Opening FMV skipped (install ffmpeg to enable movies): {s}", .{@errorName(err)});
            };
        } else {
            _ = str_pkg.compileS2OpeningRegional(io, gpa, out_dir, image, entries, id.profile.opening_str_path) catch |err| {
                std.log.warn("Regional opening FMV skipped (install ffmpeg to enable movies): {s}", .{@errorName(err)});
            };
        }
        _ = str_pkg.compileS2MidGameMovies(io, gpa, out_dir, image, entries) catch |err| blk_mv: {
            std.log.warn("Mid-game S2 FMVs skipped: {s}", .{@errorName(err)});
            break :blk_mv 0;
        };
    }

    const summary = CampaignExportSummary{
        .release = @tagName(id.id),
        .scope = try out_arena.dupe(u8, scope_label),
        .start_origin = if (native_start != null) .retail_new_game else .selected_area_preview,
        .atlas_width = atlas.used_w,
        .atlas_height = atlas.used_h,
        .areas_exported = areas_exported,
        .rooms_exported = final_rooms.len,
        .world_maps_exported = world_maps_exported,
        .event_rooms_exported = ev_rooms.items.len,
        .source_event_ordinals = scene_counts.source_events,
        .bound_event_ordinals = bound_events,
        .withheld_event_ordinals = scene_counts.withheld_events,
        .scene_sources_sha256 = try out_arena.dupe(u8, &catalog.sha256Hex(scene_sources)),
        .opcode_coverage_sha256 = try out_arena.dupe(u8, &opcode_coverage_sha),
        .war_deployment_sha256 = if (war_stamp) |v| try out_arena.dupe(u8, &v) else null,
        .duel_programs_sha256 = duel_stamp,
        .item_catalogue_sha256 = item_stamp,
        .initial_party_sha256 = if (initial_party_stamp) |h| try out_arena.dupe(u8, &h) else null,
        .route_graph_sha256 = if (graph_stamp) |stamp| try out_arena.dupe(u8, &stamp) else null,
        .roster_sources_sha256 = if (roster_stamp) |stamp| try out_arena.dupe(u8, &stamp) else null,
        .merchant_calls_sha256 = if (merchant_stamp) |stamp| try out_arena.dupe(u8, &stamp) else null,
        .bgm_tracks = audio_summary.track_count,
        .room_zon_sha256 = try out_arena.dupe(u8, &catalog.sha256Hex(room_zon)),
        .new_game_zon_sha256 = try out_arena.dupe(u8, new_game_sha256),
        .journey_zon_sha256 = try out_arena.dupe(u8, &catalog.sha256Hex(journey_zon)),
        .battle_trial_sha256 = try out_arena.dupe(u8, &catalog.sha256Hex(battle_trial_zon)),
        .region_bgm_sha256 = try out_arena.dupe(u8, &audio_summary.region_bgm_sha256),
        .atlas_sha256 = try out_arena.dupe(u8, &catalog.sha256Hex(atlas_png)),
    };
    const prov_zon = try zon_fmt.stringifyAlloc(arena, summary);
    try out_dir.writeFile(io, .{ .sub_path = "s2_provenance.zon", .data = prov_zon });
    return summary;
}

test "parseScope handles opening, chapter1, all, and explicit area lists" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    try std.testing.expectEqual(CampaignScope.opening, try parseScope(a, "opening"));
    try std.testing.expectEqual(CampaignScope.chapter1, try parseScope(a, "chapter1"));
    try std.testing.expectEqual(CampaignScope.all, try parseScope(a, "all"));

    const list_scope = try parseScope(a, "VA01, VA05, VA09");
    try std.testing.expectEqual(@as(usize, 3), list_scope.area_list.len);
    try std.testing.expectEqualStrings("VA05", list_scope.area_list[1]);
}

test "ShelfAtlas wraps rows cleanly within 4096x4096" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var atlas: ShelfAtlas = .{};
    const px = try a.alloc(Pixel, 2048 * 64);
    @memset(px, .{ 255, 0, 0, 255 });
    const r0 = (try atlas.place(a, px, 2048, 64)).?;
    const r1 = (try atlas.place(a, px, 2048, 64)).?;
    const r2 = (try atlas.place(a, px, 2048, 64)).?;
    try std.testing.expectEqual(@as(i32, 0), r0.x);
    try std.testing.expectEqual(@as(i32, 2048), r1.x);
    try std.testing.expectEqual(@as(i32, 0), r2.x);
    try std.testing.expectEqual(@as(i32, 64), r2.y);
    try std.testing.expectEqual(@as(u32, 4096), atlas.used_w);
    try std.testing.expectEqual(@as(u32, 128), atlas.used_h);
}

test "retail start is required for canonical scopes; other explicit scopes remain previews" {
    for ([_]CampaignScope{ .opening, .chapter1, .all, .{ .area_list = &.{ "VA03", "va01" } } }) |scope|
        try std.testing.expect(requestsRetailStart(scope));
    try std.testing.expect(!requestsRetailStart(.{ .area_list = &.{"VA03"} }));
}
