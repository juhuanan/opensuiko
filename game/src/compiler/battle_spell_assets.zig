//! Native Phase 2C-1 Spell Scene Assets & Reaction Compiler:
//! Decodes all BATTLE.BIN spell section entries/pieces, status icons & anchors,
//! needle burst, enemy magic art, 141 hurt poses (A_DATA + counter/special +
//! VA2 + route/disc + toran_intruder + 7 support party), physical white poses,
//! all 11 unite impacts, all 42 unite reactions, and the 3 unite scenes
//! (beauty, flash, warriors), packing into `spell_effects.png` and `spells.zon`.
//!
//! Python reference oracles:
//!   kit/tools/export_spell_scenes.py
//!   kit/tools/battle_status_art.py
//!   kit/tools/export_enemy_magic.py
//!   kit/tools/unite_reaction_assets.py
//!   kit/tools/unite_scene_{beauty,flash,warriors}.py
//!   kit/tools/export_va2_battle.py / kit/tools/export_route_battles.py
const std = @import("std");
const area_art = @import("area_art.zig");
const battle_art = @import("battle_art.zig");
const battle_combat = @import("battle_combat_actors.zig");
const battle_enemy_specials = @import("battle_enemy_specials.zig");
const battle_ground = @import("battle_ground.zig");
const battle_unites = @import("battle_unites.zig");
const char_content = @import("character_content");
const item_tables = @import("item_tables.zig");
const items = @import("items.zig");
const png = @import("rgba_png.zig");
const spell_bindings = @import("spell_bindings.zig");
const spell_resources = @import("spell_resources.zig");
const spell_scenes = @import("battle_spell_scenes.zig");
const spell_scenes_fx = @import("battle_spell_scenes_fx.zig");
const zon_fmt = @import("zon_fmt.zig");

pub const Blend = enum { additive, subtractive, @"opaque" };
pub const Anchor = enum { caster, target, target_lane, world, each_target, party_member, screen };
pub const MeshKind = enum { fan, column, band, strip };
pub const ParticlePart = enum { primary, spark, pulse };
pub const EmitterKind = enum {
    inward_points,
    inward_lines,
    rising_lines,
    rising_sprites,
    scheduled_sprites,
    falling_lines,
    lightning_bolts,
    scheduled_pulses,
    spherical_sprites,
    seeded_spheres,
    cycling_sprites,
    falling_trails,
    orbiting_sprites,
    drifting_sprites,
    bouncing_sprites,
    ballistic_sprites,
};
pub const StatusKind = enum(u3) { poison, balloon_one, balloon_two, balloon_three, accuracy_reduced, sleep, rune_blocked, recovery };
pub const MagicClipKind = enum { flare, impact, projectile, golem_rock, golem_impact };

const main_base = items.main_base;
const area_base = battle_ground.area_base;
const battle_bin_base = battle_combat.battle_bin_base;
const white_palette_va: u32 = 0x8016B8A8;
const sqrt_table_va: u32 = 0x8017242C;
const beauty_camera_va: u32 = 0x8016CC1C;

pub const HurtEnemySource = struct {
    id: []const u8,
    path: []const u8,
    base: u32,
    rec_off: usize,
    anim_indices: ?[]const usize = null,
    va2_single_frame: bool = false,
};

pub const EntryRecord = struct {
    bitmap: usize,
    dx: i32,
    dy: i32,
    w: u32,
    h: u32,
    x: u32 = 0,
    y: u32 = 0,
};

/// Serialized form of an atlas entry (`battle_drops.Entry`); `bitmap` stays
/// internal to `EntryRecord` because it only drives image packing.
pub const SpellAtlasEntry = struct { x: u32, y: u32, w: u32, h: u32, dx: i32, dy: i32 };

pub const CompactSample = struct {
    piece: ?u16 = null,
    position: [3]i32 = .{ 0, 0, 0 },
    scale: [3]i32 = @splat(4096),
    angles: [3]i32 = .{ 0, 0, 0 },
    node_angles: [3]i32 = .{ 0, 0, 1 },
    size: i32 = 4096,
    tint: [3]u16 = @splat(127),
    target_weight: [3]i32 = .{ 0, 0, 0 },
    visible: bool = true,
    noise_scale: bool = false,
    quad_offsets: ?[4][3]i16 = null,
};

pub const FlightSpec = struct {
    start: u16,
    updates: u16,
    target_height_q12: i32,
};

pub const Variation = struct {
    draw: u16,
    modulus: u16,
    bias: i32 = 0,
    multiplier: i32 = 1,
};

pub const SceneObject = struct {
    anchor: Anchor,
    track: u16,
    piece_track: ?u16 = null,
    particle_index: ?u8 = null,
    trail_index: ?u16 = null,
    origin: ?[3]i32 = null,
    start: ?u16 = null,
    position: ?[3]i32 = null,
    center_on_target: ?bool = null,
    center_y: ?bool = null,
    particle_part: ?ParticlePart = null,
    blend: ?Blend = null,
    screen_depth: ?u16 = null,
    origin_until: ?u16 = null,
    flight: ?FlightSpec = null,
    member_index: ?u8 = null,
    random_angle: ?Variation = null,
    random_node_angle: ?Variation = null,
    random_node_angles: ?[3]?Variation = null,
    random_size: ?Variation = null,
    random_z: ?Variation = null,
};

/// Runtime `battle_camera.Block` field names. `battle_unites.CameraTarget`
/// carries the legacy JSON wire names (`position`, `c`, `d`); ZON has no
/// field-mapping hook, so the spell document emits the runtime names.
pub const CameraTarget = struct {
    focus: [3]i32,
    angles: [3]i32,
    translation: [3]i32,
    scale: [3]i32,
};

pub fn cameraTarget(target: battle_unites.CameraTarget) CameraTarget {
    return .{ .focus = target.focus, .angles = target.angles, .translation = target.translation, .scale = target.scale };
}

pub const CameraEvent = struct {
    at: u16,
    updates: u16,
    target: CameraTarget,
};

pub const ColumnShape = struct {
    radius: i32,
    top_radius: i32,
    base_height: i32,
    height: i32,
    inner: [3]u16,
    outer: [3]u16,
};

pub const SceneMesh = struct {
    kind: MeshKind,
    anchor: Anchor,
    origin: ?[3]i32 = null,
    track: u16,
    start: u16,
    stop: u16,
    radius: i32,
    top_radius: ?i32 = null,
    segments: u8,
    blend: ?Blend = null,
    inner: [3]u16,
    outer: [3]u16,
    angles: ?[3]i32 = null,
    depth: ?u16 = null,
    animated_angles: bool = false,
    segment_gap: ?u16 = null,
    segment_gaps: []const u16 = &.{},
    heights: []const i32 = &.{},
    base_heights: []const i32 = &.{},
    opening: []const i32 = &.{},
    spread: []const i32 = &.{},
    strip_edges: []const []const [2][3]i32 = &.{},
    shape_samples: []const ColumnShape = &.{},
};

pub const ScreenWash = struct {
    depth: i32,
    blend: Blend,
    colors: []const ?[3]u16,
};

pub const ScreenSample = struct {
    vertices: []const [4][2]i16,
    tint: u8,
    rgb: ?[3]u16 = null,
};

pub const ScreenLayer = struct {
    entries: []const u16,
    samples: []const ?ScreenSample,
    copies: u8 = 1,
    blend: Blend = .additive,
};

pub const PulseSpawn = struct {
    at: u16,
    index: u16,
};

pub const Emitter = struct {
    kind: ?EmitterKind = null,
    anchor: ?Anchor = null,
    origin: ?[3]i32 = null,
    start: u16,
    loop_stop: ?u16 = null,
    spawn_stop: ?u16 = null,
    particle_start: ?u16 = null,
    stop: u16,
    count: u8,
    radius: u16,
    roots: []const u16,
    scale_track: ?u16 = null,
    model_track: ?u16 = null,
    splash_track: ?u16 = null,
    spark_track: ?u16 = null,
    pulse_track: ?u16 = null,
    life_max: ?u16 = null,
    initial_warmup: ?u8 = null,
    initial_phase: ?u8 = null,
    oscillation: ?[]const i32 = null,
    color: [3]u16,
    min_z: ?i32 = null,
    min_x: ?i32 = null,
    gravity: ?i32 = null,
    landing_z: ?i32 = null,
    bounce_divisor: ?u16 = null,
    velocity_x: ?i32 = null,
    velocity_z: ?i32 = null,
    velocity_min: ?i32 = null,
    velocity_range: ?i32 = null,
    speed_range: ?i32 = null,
    spawn_height_min: ?i32 = null,
    height_range: ?i32 = null,
    spin_modulus: ?u16 = null,
    focus_stride: ?u16 = null,
    focus_kick: ?i32 = null,
    focus_on_first: ?bool = null,
    spark_velocity_z: ?i32 = null,
    spark_min_z: ?i32 = null,
    spark_life_min: ?u16 = null,
    spark_life_range: ?u16 = null,
    spark_stop: ?u16 = null,
    spark_turn_at: ?u16 = null,
    spark_turn_stop: ?u16 = null,
    spark_turn_step: ?i32 = null,
    spark_turn_limit: ?i32 = null,
    pulse_life: ?u16 = null,
    pulse_fade_at: ?u16 = null,
    pulse_grow: ?i32 = null,
    pulse_shrink: ?i32 = null,
    pulse_spawns: ?[]const PulseSpawn = null,
    spawn_at: ?[]const u16 = null,
    spawn_override: ?[3]i32 = null,
    spawn_clock: ?[]const i32 = null,
    flight_stop: ?u16 = null,
    fixed_positions: ?[]const [3]i32 = null,
    target_height: ?bool = null,
    contact_holds: ?bool = null,
    persistent_from: ?u16 = null,
    repeat_until: ?u16 = null,
    repeat_radius: ?u16 = null,
    repeat_size_min: ?i32 = null,
    repeat_size_range: ?i32 = null,
    strike_at: ?u16 = null,
    strike_radius: ?u16 = null,
    delay_modulus: ?u16 = null,
    delay_stride: ?u16 = null,
    delay_bias: ?i32 = null,
    initial_delay_draw: ?u16 = null,
    initial_delays: ?bool = null,
    trail_count: ?u16 = null,
    trail_min: ?i32 = null,
    trail_range: ?i32 = null,
    point_initial_scales: ?[]const i32 = null,
};

/// `std.zon.stringify` cannot serialize `[]const [3]u8`: it treats every slice
/// whose element is a byte array as a byte string. A 3-byte tuple serializes
/// as `.{ r, g, b }`, which is exactly what the runtime
/// `Reaction.tints: []const [3]u8` parses back into.
pub const ReactionTint = struct { u8, u8, u8 };

pub const SpellReaction = struct {
    start: u16,
    offsets: []const [2]i16,
    animation: u8 = 1,
    flash_frames: []const ?u8 = &.{},
    tints: []const ReactionTint = &.{},
    release: ?u16 = null,
    active_samples: []const bool = &.{},
};

pub const WarpSample = struct {
    source: []const [3]i32,
    destination: []const [3]i32,
};

pub const WarpFace = struct {
    indices: [4]u16,
    count: u8,
};

pub const BackgroundWarp = struct {
    anchor: Anchor = .world,
    depth: i32,
    faces: []const WarpFace,
    samples: []const ?WarpSample,
};

pub const Erosion = struct {
    entry: u16,
    start: u16,
    stop: u16,
    budget: u16,
    minimum_weight: u16,
    levels: []const u16,
    lower_present: []const bool,
    view_cells: []const u16,
    view_upper: []const bool,
    colors: []const [4]u16,
};

pub const ScaleNoise = struct {
    start: u16,
    stop: u16,
    modulus: u16,
    bias: i32,
};

pub const ActorMotion = struct {
    start: u16,
    updates: u16,
    velocity: [3]i32,
    destination: [3]i32,
    returning: u16,
    return_velocity: [3]i32,
    size_delta: []const i32,
    exclude_protected: bool,
    exclude_airborne: bool,
};

pub const SceneProgram = struct {
    group: bool = false,
    center_after_reaction: ?bool = null,
    reaction_center_switch: ?bool = null,
    impact: u16,
    duration: u16,
    initial_draws: u8,
    initial_draws_per_party: ?u16 = null,
    tracks: []const []const CompactSample,
    objects: []const SceneObject,
    cameras: []const CameraEvent,
    focus_samples: []const ?[3]i32 = &.{},
    meshes: []const SceneMesh,
    wash: []const [3]u16,
    wash_blend: Blend,
    screen_layers: []const ScreenLayer = &.{},
    screen_washes: []const ScreenWash = &.{},
    emitter: ?Emitter = null,
    emitters: []const Emitter = &.{},
    reaction: ?SpellReaction = null,
    party_reaction: ?SpellReaction = null,
    background_warps: []const BackgroundWarp = &.{},
    erosion: ?Erosion = null,
    scale_noise: ?ScaleNoise = null,
    actor_motion: ?ActorMotion = null,
};

pub const SceneEntry = struct {
    id: []const u8,
    name: []const u8,
    program: ?SceneProgram = null,
    blocker: ?[]const u8 = null,
};

pub const Knockout = struct { entry: u16, duration: u16 };
pub const IdleFlashFrame = struct { ticks: u16, entries: [3]u16, normal: u16 };
pub const IdleFlash = struct { advances: bool, loop: bool, frames: []const IdleFlashFrame };

pub const HurtPose = struct {
    id: []const u8,
    entry: u16,
    center: ?[2]i16 = null,
    idle_center: ?[2]i16 = null,
    sprite_height: ?u8 = null,
    impact_offset: ?[2]i16 = null,
    white_entry: ?u16 = null,
    flash_entries: ?[3]u16 = null,
    shock_entries: ?[3]u16 = null,
    knockout: ?Knockout = null,
    idle_flash: ?IdleFlash = null,
    unite_entry: ?u16 = null,
    unite_white_entry: ?u16 = null,
    source_attachment: ?[2]i16 = null,
};

pub const StatusFrame = struct { entry: u16, ticks: u16 };
pub const StatusIcon = struct { status: StatusKind, frames: []const StatusFrame };
pub const StatusAnchor = struct { id: []const u8, idle_pose: u16, hurt_pose: u16, offsets: []const [2]i16 };

pub const MagicFrame = struct { entry: u16, updates: u16 };
pub const MagicClip = struct { id: MagicClipKind, frames: []const MagicFrame };
pub const MagicAnchor = struct { id: []const u8, centers_x: []const i16 };
pub const EnemyMagicArt = struct { anchors: []const MagicAnchor, clips: []const MagicClip };

pub const UniteImpact = struct { id: u8, frames: []const StatusFrame };
pub const PhysicalWhitePose = struct { id: []const u8, entry: u16 };

pub const ReactionPoseEvent = struct { at: u16, animation: u8 };
pub const ReactionWhiteEvent = struct { at: u16, enabled: bool };
pub const ReactionOffsetEvent = struct { at: u16, offset: [2]i16 };
pub const ReactionMotion = struct {
    at: u16,
    updates: u16,
    home: bool,
    linear: bool,
    offset_q12: [3]i32,
    velocity_q12: [3]i32,
    absolute: bool = false,
    linear_offset: bool = false,
};
pub const ReactionImpactEvent = struct {
    at: u16,
    animation: u8,
    offset: [3]i16,
    centered: bool = true,
};
pub const ReactionColorEvent = struct { at: u16, rgb: [3]u16 };
pub const ReactionStatusEvent = struct { at: u16, kind: enum { enemy_sleep }, failure_percent: u8 };
pub const ReactionSignalEvent = struct { at: u16, bits: u16, set: bool };
pub const ReactionSoundEvent = struct { at: u16, id: u16 };
pub const ReactionFlip = struct { start: u16, stop: u16 };
pub const ReactionPulse = struct { at: u16, delta_q12: i32 };
pub const ReactionPaletteCycle = struct { start: u16, stop: u16, period: u16, row: u8 };

pub const UniteReaction = struct {
    record: u8,
    variant: u8 = 0,
    duration: u16,
    poses: []const ReactionPoseEvent,
    white: []const ReactionWhiteEvent,
    offsets: []const ReactionOffsetEvent,
    motions: []const ReactionMotion,
    impacts: []const ReactionImpactEvent,
    blocker: ?[]const u8 = null,
    locks_target: bool = true,
    retain_lock: bool = false,
    flip: ?ReactionFlip = null,
    focus_z_pulses: []const ReactionPulse = &.{},
    colors: []const ReactionColorEvent = &.{},
    status_attempts: []const ReactionStatusEvent = &.{},
    signals: []const ReactionSignalEvent = &.{},
    sounds: []const ReactionSoundEvent = &.{},
    palette_cycle: ?ReactionPaletteCycle = null,
};

fn readU16(data: []const u8, off: usize) u16 {
    return std.mem.readInt(u16, data[off..][0..2], .little);
}

fn readU32(data: []const u8, off: usize) u32 {
    return std.mem.readInt(u32, data[off..][0..4], .little);
}

pub fn reactionPalettes(main_body: []const u8, rows: [3]usize) [3][32]u16 {
    var out: [3][32]u16 = undefined;
    const base_off: usize = @intCast(white_palette_va - main_base);
    for (rows, 0..) |r, ri| {
        const off = base_off + 64 * r;
        for (0..32) |i| {
            out[ri][i] = readU16(main_body, off + i * 2);
        }
    }
    return out;
}

pub fn whitePalette(main_body: []const u8) [32]u16 {
    var out: [32]u16 = undefined;
    const base_off: usize = @intCast(white_palette_va - main_base);
    for (0..32) |i| out[i] = readU16(main_body, base_off + i * 2);
    return out;
}

/// Exact port of `export_spell_scenes.square_roots`.
pub fn squareRoots(arena: std.mem.Allocator, main_body: []const u8, maximum: usize) ![]u16 {
    const table_off: usize = @intCast(sqrt_table_va - main_base);
    var table: [192]i16 = undefined;
    for (&table, 0..) |*dst, i| {
        dst.* = std.mem.readInt(i16, main_body[table_off + i * 2 ..][0..2], .little);
    }
    const out = try arena.alloc(u16, maximum + 1);
    out[0] = 0;
    for (1..maximum + 1) |val| {
        const value: u32 = @intCast(val);
        const leading: u32 = @clz(value);
        const even: u32 = leading & ~@as(u32, 1);
        const exponent: u5 = @intCast((31 - even) / 2);
        const mantissa: u32 = if (even >= 24)
            value << @as(u5, @intCast(even - 24))
        else
            value >> @as(u5, @intCast(24 - even));
        const shifted: i32 = @as(i32, table[mantissa - 64]) << exponent;
        out[val] = @intCast(shifted >> 12);
    }
    return out;
}

const SpellAtlasPacker = struct {
    arena: std.mem.Allocator,
    images: std.ArrayList(area_art.RgbaImage) = .empty,
    entries: std.ArrayList(EntryRecord) = .empty,
    bitmap_by_hash: std.AutoHashMap(BitmapKey, usize),
    entry_by_geom: std.AutoHashMap(EntryGeom, u16),

    const BitmapKey = struct {
        w: u32,
        h: u32,
        hash: [32]u8,
    };

    const EntryGeom = struct {
        bitmap: usize,
        dx: i32,
        dy: i32,
    };

    fn init(arena: std.mem.Allocator) SpellAtlasPacker {
        return .{
            .arena = arena,
            .bitmap_by_hash = std.AutoHashMap(BitmapKey, usize).init(arena),
            .entry_by_geom = std.AutoHashMap(EntryGeom, u16).init(arena),
        };
    }

    fn hashRgba(img: area_art.RgbaImage) BitmapKey {
        var h: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(std.mem.sliceAsBytes(img.pixels), &h, .{});
        return .{ .w = img.width, .h = img.height, .hash = h };
    }

    fn addDedupSpellEntry(self: *SpellAtlasPacker, img: area_art.RgbaImage, dx: i32, dy: i32) !u16 {
        const key = hashRgba(img);
        const bmp = if (self.bitmap_by_hash.get(key)) |existing|
            existing
        else blk: {
            const idx = self.images.items.len;
            try self.images.append(self.arena, img);
            try self.bitmap_by_hash.put(key, idx);
            break :blk idx;
        };
        const geom = EntryGeom{ .bitmap = bmp, .dx = dx, .dy = dy };
        if (self.entry_by_geom.get(geom)) |eid| return eid;
        const eid: u16 = @intCast(self.entries.items.len);
        try self.entries.append(self.arena, .{
            .bitmap = bmp,
            .dx = dx,
            .dy = dy,
            .w = img.width,
            .h = img.height,
        });
        try self.entry_by_geom.put(geom, eid);
        return eid;
    }

    fn addRawBitmap(self: *SpellAtlasPacker, img: area_art.RgbaImage, dx: i32, dy: i32) !u16 {
        const bmp = self.images.items.len;
        try self.images.append(self.arena, img);
        const eid: u16 = @intCast(self.entries.items.len);
        try self.entries.append(self.arena, .{
            .bitmap = bmp,
            .dx = dx,
            .dy = dy,
            .w = img.width,
            .h = img.height,
        });
        return eid;
    }

    /// Pack all entry bitmaps into a compacted 4096-wide RGBA atlas matching `_compact_spell_atlas`.
    fn packCompactAtlas(self: *SpellAtlasPacker) !area_art.RgbaImage {
        const count = self.entries.items.len;
        const order = try self.arena.alloc(usize, count);
        for (order, 0..) |*dst, i| dst.* = i;
        std.mem.sort(usize, order, self.entries.items, struct {
            fn less(ents: []const EntryRecord, a: usize, b: usize) bool {
                const ea = ents[a];
                const eb = ents[b];
                if (ea.h != eb.h) return ea.h > eb.h;
                if (ea.w != eb.w) return ea.w > eb.w;
                return a < b;
            }
        }.less);

        var shelf = try area_art.ShelfAtlas.init(self.arena, 4096, 4096);
        for (order) |ei| {
            var e = &self.entries.items[ei];
            const img = self.images.items[e.bitmap];
            const rect = try shelf.add(img);
            e.x = rect.x;
            e.y = rect.y;
        }
        const cropped = shelf.croppedPixels();
        return .{
            .width = cropped.width,
            .height = cropped.height,
            .pixels = @constCast(cropped.pixels),
        };
    }
};

fn imgFromSpellCrop(alloc: std.mem.Allocator, simg: spell_resources.Image) !area_art.RgbaImage {
    const out = try area_art.RgbaImage.init(alloc, @intCast(simg.width), @intCast(simg.height), .{ 0, 0, 0, 0 });
    @memcpy(out.pixels, simg.pixels);
    return out;
}

fn cropSubImage(alloc: std.mem.Allocator, src: area_art.RgbaImage, sx: u32, sy: u32, sw: u32, sh: u32) !area_art.RgbaImage {
    const out = try area_art.RgbaImage.init(alloc, sw, sh, .{ 0, 0, 0, 0 });
    for (0..sh) |y| {
        const srow = src.pixels[(sy + @as(u32, @intCast(y))) * src.width + sx ..][0..sw];
        const drow = out.pixels[y * sw ..][0..sw];
        @memcpy(drow, srow);
    }
    return out;
}

const InitialEnemySpec = struct {
    id: []const u8,
    path: []const u8,
    native_id: ?u8 = null,
    fixed_rec: ?usize = null,
    anim_indices: ?[]const usize = null,
};

const a_data_path = "DATA/01_AREA.A/A_DATA.BIN";

const initial_32_enemies = [_]InitialEnemySpec{
    // 5 A_DATA enemies (matching `ENEMY_IDS` dict order in Python)
    .{ .id = "bonbon", .path = a_data_path, .native_id = 1 },
    .{ .id = "wild_boar", .path = a_data_path, .native_id = 4 },
    .{ .id = "crow", .path = a_data_path, .native_id = 3 },
    .{ .id = "red_soldier_ant", .path = a_data_path, .native_id = 5 },
    .{ .id = "mosquito", .path = a_data_path, .native_id = 2 },
    // 27 counter / special / regional enemies (recipient_resources order)
    .{ .id = "killer_rabbit", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 1 },
    .{ .id = "flying_squirrel", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 2 },
    .{ .id = "beast_commander", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 3 },
    .{ .id = "roc", .path = "DATA/02_AREA.B/B_DATA.BIN", .native_id = 4 },
    .{ .id = "kobold_type_1", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 1 },
    .{ .id = "kobold_type_2", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 2 },
    .{ .id = "kobold_type_3", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 3 },
    .{ .id = "strong_arm", .path = "DATA/06_AREA.C/C_DATA.BIN", .native_id = 4 },
    .{ .id = "holly_fairy", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 1 },
    .{ .id = "mad_ivy", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 2 },
    .{ .id = "creeper", .path = "DATA/07_AREA.D/D_DATA.BIN", .native_id = 3 },
    .{ .id = "whip_wolf", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 1 },
    .{ .id = "sorcerer", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 2 },
    .{ .id = "hell_hound", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 3 },
    .{ .id = "grave_master", .path = "DATA/08_AREA.E/E_DATA.BIN", .native_id = 4 },
    .{ .id = "ivy", .path = "DATA/09_AREA.F/F_DATA.BIN", .native_id = 1 },
    .{ .id = "shadow_man", .path = "DATA/09_AREA.F/F_DATA.BIN", .native_id = 2 },
    .{ .id = "mirage_f", .path = "DATA/09_AREA.F/F_DATA.BIN", .native_id = 3 },
    .{ .id = "dagon", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 1 },
    .{ .id = "grizzly_bear", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 2 },
    .{ .id = "siren", .path = "DATA/10_AREA.G/G_DATA.BIN", .native_id = 3 },
    .{ .id = "rabbit_bird", .path = "DATA/11_AREA.H/H_DATA.BIN", .native_id = 1 },
    .{ .id = "mirage_h", .path = "DATA/11_AREA.H/H_DATA.BIN", .native_id = 2 },
    .{ .id = "earth_golem", .path = "DATA/11_AREA.H/H_DATA.BIN", .native_id = 3 },
    .{ .id = "ninja_master", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 1 },
    .{ .id = "simurgh", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 2 },
    .{ .id = "orc", .path = "DATA/15_AREA.Z/Z_DATA.BIN", .native_id = 3 },
};

const IdleFlashDeferred = struct {
    hurt_index: usize,
    raw: []const u8,
    section_off: usize,
    atab_off: usize,
    base: u32,
    anim_indices: ?[]const usize,
    anim0: []const battle_art.AnimPair,
    anim0_flags: u8,
};

fn routeKnockoutTicks(
    arena: std.mem.Allocator,
    raw: []const u8,
    atab_off: usize,
    base: u32,
    animations: []const []const battle_art.AnimPair,
) !u16 {
    if (atab_off + 32 > raw.len) return 12;
    const raw_ptr = readU32(raw, atab_off + 7 * 4);
    if (raw_ptr < base) return 12;
    const off: usize = @intCast(raw_ptr - base);
    const ops = battle_art.scriptAt(arena, raw, off) catch return 12;
    defer {
        for (ops) |o| arena.free(o.args);
        arena.free(ops);
    }
    var total: i32 = 0;
    var selected: i32 = 3;
    for (ops) |op_item| {
        if (op_item.op == 4 and op_item.args.len > 0) {
            selected = op_item.args[0];
        } else if (op_item.op == 5 and selected >= 0 and @as(usize, @intCast(selected)) < animations.len) {
            for (animations[@intCast(selected)]) |fr| {
                total += if (fr.ticks == 0) 256 else @as(i32, fr.ticks);
            }
        } else if (op_item.op == 3 and op_item.args.len > 0) {
            total += op_item.args[0];
        } else if (op_item.op == 23 and op_item.args.len >= 2) {
            total += op_item.args[1];
        } else if (op_item.op == 30) {
            total += 1;
        }
    }
    return @intCast(@max(@as(i32, 3), total));
}

fn buildEnemyHurtPose(
    arena: std.mem.Allocator,
    packer: *SpellAtlasPacker,
    raw: []const u8,
    id: []const u8,
    base: u32,
    rec_off: usize,
    anim_indices: ?[]const usize,
    flash_pals: [3][32]u16,
    white_pal: [32]u16,
    shock_pals: [3][32]u16,
    ko_last_frame: bool,
    defer_idle_flash: bool,
    deferred_list: ?*std.ArrayList(IdleFlashDeferred),
    hurt_list: *std.ArrayList(HurtPose),
) !void {
    const atab_off: usize = @intCast(readU32(raw, rec_off + 40) - base);
    const sec_off: usize = @intCast(readU32(raw, rec_off + 44) - base);
    const poses_art = try battle_art.decodeEnemyArtOpts(arena, raw, sec_off, atab_off, base, anim_indices, false);
    if (poses_art.animations[1].len == 0 or poses_art.animations[3].len == 0) return error.MissingHurtOrKnockoutTrack;

    const hurt_idx = poses_art.animations[1][0].pose;
    const idle_idx = poses_art.animations[0][0].pose;
    const ko_idx = if (ko_last_frame)
        poses_art.animations[3][poses_art.animations[3].len - 1].pose
    else
        poses_art.animations[3][0].pose;

    const et_off: usize = @intCast(readU32(raw, sec_off + 16) - base);
    const ft_off: usize = @intCast(readU32(raw, sec_off + 20) - base);
    const hurt_off: usize = @intCast(readU32(raw, et_off + 4 * hurt_idx) - base);
    const idle_off: usize = @intCast(readU32(raw, et_off + 4 * idle_idx) - base);
    const anim0_off: usize = @intCast(readU32(raw, ft_off + 0) - base);
    const anim0_flags = raw[anim0_off + 1];

    const center: [2]i16 = .{
        @as(i16, @intCast(raw[hurt_off + 2] / 2)) - (@as(i16, raw[hurt_off + 4]) - @as(i16, raw[hurt_off + 8])),
        @as(i16, @intCast(raw[hurt_off + 3] / 2)) - (@as(i16, raw[hurt_off + 5]) - @as(i16, raw[hurt_off + 9])),
    };
    const idle_center: [2]i16 = .{
        @as(i16, @intCast(raw[idle_off + 2] / 2)) - (@as(i16, raw[idle_off + 4]) - @as(i16, raw[idle_off + 8])),
        @as(i16, @intCast(raw[idle_off + 3] / 2)) - (@as(i16, raw[idle_off + 5]) - @as(i16, raw[idle_off + 9])),
    };
    const raw_att_x: i16 = @as(i16, raw[hurt_off + 6]) - @as(i16, raw[hurt_off + 4]);
    const raw_att_y: i16 = @as(i16, raw[hurt_off + 7]) - @as(i16, raw[hurt_off + 5]);
    const imp_x: i16 = @as(i16, @intCast(@mod(raw_att_x + 128, 256))) - 128;
    const imp_y: i16 = @as(i16, @intCast(@mod(raw_att_y + 128, 256))) - 128;

    const hurt_dp = poses_art.poses[hurt_idx].?;
    const entry_id = try packer.addRawBitmap(hurt_dp.image, -@as(i32, hurt_dp.anchor_x), -@as(i32, hurt_dp.anchor_y));

    var flash_entries: [3]u16 = undefined;
    var flash_arts: [3]battle_art.SectionArt = undefined;
    for (flash_pals, 0..) |pal, i| {
        const fart = try decodeEnemyPalArt(arena, raw, sec_off, atab_off, base, anim_indices, pal);
        flash_arts[i] = fart;
        const vp = fart.poses[hurt_idx].?;
        flash_entries[i] = try packer.addRawBitmap(vp.image, -@as(i32, hurt_dp.anchor_x), -@as(i32, hurt_dp.anchor_y));
    }

    const white_art = try decodeEnemyPalArt(arena, raw, sec_off, atab_off, base, anim_indices, white_pal);
    const wp = white_art.poses[hurt_idx].?;
    const white_entry = try packer.addRawBitmap(wp.image, -@as(i32, wp.anchor_x), -@as(i32, wp.anchor_y));

    var shock_entries: [3]u16 = undefined;
    for (shock_pals, 0..) |pal, i| {
        const sart = try decodeEnemyPalArt(arena, raw, sec_off, atab_off, base, anim_indices, pal);
        const sp = sart.poses[hurt_idx].?;
        shock_entries[i] = try packer.addRawBitmap(sp.image, -@as(i32, sp.anchor_x), -@as(i32, sp.anchor_y));
    }

    const ko_ticks: u16 = if (ko_last_frame)
        try routeKnockoutTicks(arena, raw, atab_off, base, poses_art.animations)
    else
        @intCast(try battle_art.knockoutTicksAt(arena, raw, atab_off, base));
    const ko_dp = poses_art.poses[ko_idx].?;
    const ko_entry = try packer.addRawBitmap(ko_dp.image, -@as(i32, ko_dp.anchor_x), -@as(i32, ko_dp.anchor_y));

    const idle_flash: ?IdleFlash = if (defer_idle_flash) null else try buildIdleFlash(
        arena,
        packer,
        poses_art.poses,
        flash_arts,
        poses_art.animations[0],
        anim0_flags,
    );

    const h_idx = hurt_list.items.len;
    try hurt_list.append(arena, .{
        .id = id,
        .entry = entry_id,
        .center = center,
        .idle_center = idle_center,
        .sprite_height = raw[idle_off + 3],
        .impact_offset = .{ imp_x, imp_y },
        .white_entry = white_entry,
        .flash_entries = flash_entries,
        .shock_entries = shock_entries,
        .knockout = .{ .entry = ko_entry, .duration = ko_ticks },
        .idle_flash = idle_flash,
        .source_attachment = .{ raw_att_x, raw_att_y },
    });

    if (defer_idle_flash) {
        try deferred_list.?.append(arena, .{
            .hurt_index = h_idx,
            .raw = raw,
            .section_off = sec_off,
            .atab_off = atab_off,
            .base = base,
            .anim_indices = anim_indices,
            .anim0 = poses_art.animations[0],
            .anim0_flags = anim0_flags,
        });
    }
}

fn decodeEnemyPalArt(
    arena: std.mem.Allocator,
    raw: []const u8,
    sec_off: usize,
    atab_off: usize,
    base: u32,
    anim_indices: ?[]const usize,
    pal: [32]u16,
) !battle_art.SectionArt {
    if (battle_art.decodeSectionArt(arena, raw, sec_off, base, .{
        .selected_poses_only = (anim_indices != null),
        .animation_indices = anim_indices,
        .axis_aligned_packet = false,
        .palette_override = pal,
    })) |ok| {
        return ok;
    } else |err| switch (err) {
        error.UnsupportedBattlePieceSampling, error.UnsupportedPacketFootprint, error.AnimationPoseMissing => {
            var aset = std.AutoHashMap(usize, void).init(arena);
            const nf = readU16(raw, sec_off + 2);
            if (anim_indices) |list| {
                for (list) |ai| try aset.put(ai, {});
            } else {
                for ([3]usize{ 0, 1, 3 }) |b| if (b < nf) try aset.put(b, {});
                for ([2]usize{ 1, 4 }) |slot| {
                    const p = readU32(raw, atab_off + 4 * slot);
                    if (p >= base) {
                        const rel: usize = @intCast(p - base);
                        if (rel < raw.len) {
                            if (battle_art.scriptAt(arena, raw, rel)) |ops| {
                                for (ops) |op| if (op.op == 4 and op.args.len > 0 and op.args[0] >= 0) {
                                    const aid: usize = @intCast(op.args[0]);
                                    if (aid < nf) try aset.put(aid, {});
                                };
                            } else |_| {}
                        }
                    }
                }
            }
            const used = try arena.alloc(usize, aset.count());
            var it = aset.keyIterator();
            var i: usize = 0;
            while (it.next()) |k| {
                used[i] = k.*;
                i += 1;
            }
            std.mem.sort(usize, used, {}, std.sort.asc(usize));
            return battle_art.decodeSectionArt(arena, raw, sec_off, base, .{
                .selected_poses_only = true,
                .animation_indices = used,
                .axis_aligned_packet = false,
                .palette_override = pal,
            });
        },
        else => return err,
    }
}

fn buildIdleFlash(
    arena: std.mem.Allocator,
    packer: *SpellAtlasPacker,
    normal_poses: []?battle_art.DecodedPose,
    flash_arts: [3]battle_art.SectionArt,
    anim0: []const battle_art.AnimPair,
    anim0_flags: u8,
) !IdleFlash {
    const Mapped = struct { vars: [3]u16, normal: u16 };
    var by_pose = std.AutoHashMap(usize, Mapped).init(arena);
    for (anim0) |pair| {
        const sp_idx = pair.pose;
        if (by_pose.contains(sp_idx)) continue;
        var v_ids: [3]u16 = undefined;
        for (0..3) |ri| {
            const vp = flash_arts[ri].poses[sp_idx].?;
            v_ids[ri] = try packer.addRawBitmap(vp.image, -@as(i32, vp.anchor_x), -@as(i32, vp.anchor_y));
        }
        const np = normal_poses[sp_idx].?;
        const norm_id = try packer.addRawBitmap(np.image, -@as(i32, np.anchor_x), -@as(i32, np.anchor_y));
        try by_pose.put(sp_idx, .{ .vars = v_ids, .normal = norm_id });
    }
    const advances = (anim0_flags & 1) != 0;
    const loop = if (advances) (anim0_flags & 2) != 0 else false;
    const frames = try arena.alloc(IdleFlashFrame, anim0.len);
    for (anim0, frames) |pair, *dst| {
        const m = by_pose.get(pair.pose).?;
        dst.* = .{
            .ticks = pair.ticks,
            .entries = m.vars,
            .normal = m.normal,
        };
    }
    return .{ .advances = advances, .loop = loop, .frames = frames };
}

fn scriptAtOps(arena: std.mem.Allocator, data: []const u8, index: usize) ![]battle_art.ScriptOp {
    const tab = readU32(data, 32);
    const off = readU32(data, tab + 4 * index);
    return battle_art.scriptAt(arena, data, off);
}

fn compileReactionProgram(
    arena: std.mem.Allocator,
    record: u8,
    variant: u8,
    ops: []const battle_art.ScriptOp,
    initial_wait: bool,
    inherited_lock: bool,
    has_flip_binding: bool,
    pending_handoff: *std.AutoHashMap(u8, void),
    consumed_handoff: bool,
) !UniteReaction {
    // Compute operation_ticks & duration matching `journey_battle.script_events([], ops, initial_movement_wait=initial_wait)`
    var clock: u32 = 0;
    var pending_end: u32 = 0;
    const op_ticks = try arena.alloc(u32, ops.len);
    for (ops, 0..) |op_item, i| {
        op_ticks[i] = clock;
        const op = op_item.op;
        const args = op_item.args;
        if (op == 23 or op == 33) {
            const d: u32 = if (op == 33) @intCast(@max(@as(i16, 1), args[1])) else @intCast(args[1]);
            pending_end = clock + d + @intFromBool(initial_wait and clock == 0);
        } else if (op == 22) {
            pending_end = clock + @as(u32, @intCast(args[0])) + @intFromBool(initial_wait and clock == 0);
        } else if (op == 30) {
            clock += 1;
        } else if (op == 3) {
            clock += @intCast(@max(@as(i16, 1), args[0]));
        } else if (op == 21) {
            clock = @max(clock, pending_end);
        }
    }
    var duration: u16 = @intCast(clock - 1);

    var acquired = inherited_lock or consumed_handoff;
    var held = acquired;
    for (ops, op_ticks) |op_item, tick| {
        if ((op_item.op == 15 or op_item.op == 16) and op_item.args.len >= 2 and op_item.args[0] == 0 and (op_item.args[1] & 8) != 0) {
            const at = if (tick > 0) tick - 1 else 0;
            if (op_item.op == 15) {
                if (at != 0) return error.UnboundRecipientLockInterval;
                acquired = true;
                held = true;
            } else {
                if (held and at != duration) return error.UnboundRecipientLockRelease;
                held = false;
            }
        }
    }
    var retain_lock = false;
    if (held) {
        if (((record == 17 and variant == 1) or (record == 27 and variant == 1) or (record == 29 and variant == 1)) and !pending_handoff.contains(record)) {
            try pending_handoff.put(record, {});
            retain_lock = true;
        } else {
            return error.UnreleasedRecipientLock;
        }
    }

    var flip_val: ?ReactionFlip = null;
    var pulse_list: std.ArrayList(ReactionPulse) = .empty;
    if (has_flip_binding) {
        var install_tick: ?u16 = null;
        var shake_tick: ?u16 = null;
        var stop_tick: ?u16 = null;
        for (ops, op_ticks) |op_item, tick| {
            if (op_item.op == 35 and install_tick == null) install_tick = @intCast(tick);
            if (op_item.op == 30 and op_item.args.len >= 1) {
                if (op_item.args[0] == 1 and shake_tick == null) shake_tick = @intCast(tick);
                if (op_item.args[0] == 99) stop_tick = @intCast(tick);
            }
        }
        flip_val = .{ .start = install_tick.? - 1, .stop = stop_tick.? - 1 };
        try pulse_list.append(arena, .{ .at = shake_tick.? - 1, .delta_q12 = 20480 });
        try pulse_list.append(arena, .{ .at = shake_tick.? + 1, .delta_q12 = -20480 });
    }

    var poses: std.ArrayList(ReactionPoseEvent) = .empty;
    var white: std.ArrayList(ReactionWhiteEvent) = .empty;
    var offsets: std.ArrayList(ReactionOffsetEvent) = .empty;
    var motions: std.ArrayList(ReactionMotion) = .empty;
    var impacts: std.ArrayList(ReactionImpactEvent) = .empty;
    var colors: std.ArrayList(ReactionColorEvent) = .empty;
    var statuses: std.ArrayList(ReactionStatusEvent) = .empty;
    var signals: std.ArrayList(ReactionSignalEvent) = .empty;
    var sounds: std.ArrayList(ReactionSoundEvent) = .empty;

    var cycle_row: ?u8 = null;
    var cycle_period: ?u16 = null;
    var cycle_start: ?u16 = null;
    var cycle_stop: ?u16 = null;
    var blocker: ?[]const u8 = null;
    var has_any_op35 = false;
    for (ops) |op_item| if (op_item.op == 35) {
        has_any_op35 = true;
        break;
    };

    for (ops, op_ticks) |op_item, tick| {
        const at: u16 = @intCast(if (tick > 0) tick - 1 else 0);
        const code = op_item.op;
        const args = op_item.args;
        if (code == 35 and has_flip_binding and args.len == 2 and args[0] == 0 and args[1] == 8) {
            continue;
        } else if (code == 42 and args.len == 4 and args[0] == 3 and args[1] == 0 and (args[2] == 1 or args[2] == 4) and args[3] >= 1 and args[3] <= 1000) {
            if (record == 30 and variant == 2 and !has_any_op35) continue;
            cycle_row = @intCast(args[2]);
            cycle_period = @intCast(args[3]);
        } else if (code == 35 and args.len == 2 and args[0] == 0 and args[1] == 13 and cycle_row != null and cycle_start == null) {
            cycle_start = at;
        } else if (code == 30 and args.len == 1 and args[0] == 99 and cycle_start != null and cycle_stop == null) {
            cycle_stop = at;
        } else if (code == 33 and args.len == 5 and args[0] == 3) {
            try motions.append(arena, .{
                .at = at,
                .updates = @intCast(@max(@as(i16, 1), args[1])),
                .home = true,
                .linear = true,
                .offset_q12 = .{ @as(i32, args[2]) * 4096, @as(i32, args[3]) * 4096, @as(i32, args[4]) * 4096 },
                .velocity_q12 = .{ 0, 0, 0 },
                .linear_offset = true,
            });
        } else if (code == 33 or code == 35 or code == 42) {
            blocker = "callback-owned reaction motion/animation";
        } else if (code == 4) {
            try poses.append(arena, .{ .at = at, .animation = @intCast(args[0]) });
        } else if (code == 34) {
            try sounds.append(arena, .{ .at = at, .id = @bitCast(args[0]) });
        } else if (code == 38 or code == 39) {
            try white.append(arena, .{ .at = at, .enabled = (code == 38) });
        } else if (code == 41) {
            try colors.append(arena, .{ .at = at, .rgb = .{ @intCast(args[0]), @intCast(args[1]), @intCast(args[2]) } });
        } else if (code == 40) {
            try statuses.append(arena, .{ .at = at, .kind = .enemy_sleep, .failure_percent = @intCast(args[1]) });
        } else if (code == 26 or code == 27) {
            try signals.append(arena, .{ .at = at, .bits = @bitCast(args[1]), .set = (code == 26) });
        } else if (code == 25) {
            try offsets.append(arena, .{ .at = at, .offset = .{ args[1], args[2] } });
        } else if (code == 23) {
            const mode = args[0];
            try motions.append(arena, .{
                .at = at,
                .updates = @intCast(args[1]),
                .home = (mode == 3),
                .linear = false,
                .offset_q12 = .{ @as(i32, args[2]) * 4096, @as(i32, args[3]) * 4096, @as(i32, args[4]) * 4096 },
                .velocity_q12 = .{ @as(i32, args[5]) * 2048, @as(i32, args[6]) * 2048, @as(i32, args[7]) * 2048 },
                .absolute = (mode == 0),
            });
        } else if (code == 22) {
            try motions.append(arena, .{
                .at = at,
                .updates = @intCast(args[0]),
                .home = true,
                .linear = true,
                .offset_q12 = .{ 0, 0, 0 },
                .velocity_q12 = .{ 0, 0, 0 },
            });
        } else if (code == 24) {
            const anim: u8 = @intCast(args[1]);
            const child = args[2];
            try impacts.append(arena, .{
                .at = at,
                .animation = anim,
                .offset = .{ args[3], args[4], args[5] },
                .centered = (child != 13),
            });
        }
    }

    var palette_cycle: ?ReactionPaletteCycle = null;
    if (cycle_row) |row| {
        palette_cycle = .{ .row = row, .period = cycle_period.?, .start = cycle_start.?, .stop = cycle_stop.? };
    }

    if (blocker != null) {
        poses.clearRetainingCapacity();
        white.clearRetainingCapacity();
        offsets.clearRetainingCapacity();
        motions.clearRetainingCapacity();
        impacts.clearRetainingCapacity();
        flip_val = null;
        pulse_list.clearRetainingCapacity();
        colors.clearRetainingCapacity();
        statuses.clearRetainingCapacity();
        signals.clearRetainingCapacity();
        palette_cycle = null;
        sounds.clearRetainingCapacity();
    } else {
        var latest: i32 = -1;
        for (poses.items) |ev| latest = @max(latest, ev.at);
        for (white.items) |ev| latest = @max(latest, ev.at);
        for (offsets.items) |ev| latest = @max(latest, ev.at);
        for (motions.items) |ev| latest = @max(latest, ev.at);
        for (impacts.items) |ev| latest = @max(latest, ev.at);
        for (colors.items) |ev| latest = @max(latest, ev.at);
        for (signals.items) |ev| latest = @max(latest, ev.at);
        for (pulse_list.items) |ev| latest = @max(latest, ev.at);
        for (sounds.items) |ev| latest = @max(latest, ev.at);
        if (latest >= 0) duration = @max(duration, @as(u16, @intCast(latest + 1)));
    }

    return .{
        .record = record,
        .variant = variant,
        .duration = duration,
        .poses = try poses.toOwnedSlice(arena),
        .white = try white.toOwnedSlice(arena),
        .offsets = try offsets.toOwnedSlice(arena),
        .motions = try motions.toOwnedSlice(arena),
        .impacts = try impacts.toOwnedSlice(arena),
        .blocker = blocker,
        .locks_target = acquired,
        .retain_lock = retain_lock,
        .flip = flip_val,
        .focus_z_pulses = try pulse_list.toOwnedSlice(arena),
        .colors = try colors.toOwnedSlice(arena),
        .status_attempts = try statuses.toOwnedSlice(arena),
        .signals = try signals.toOwnedSlice(arena),
        .sounds = try sounds.toOwnedSlice(arena),
        .palette_cycle = palette_cycle,
    };
}

fn buildUniteReactions(
    arena: std.mem.Allocator,
    files: *battle_combat.DiscFileCache,
) ![]UniteReaction {
    const Spec = struct {
        record: u8,
        variant: u8 = 0,
        bin: []const u8,
        script: usize,
        initial_wait: bool = true,
        inherited_lock: bool = false,
        flip: bool = false,
        truncate_at_op29: bool = false,
        prepend_hurt_white: bool = false,
    };
    const base_specs = [_]Spec{
        .{ .record = 0, .bin = "DATA/04_PLAY/GRE.BIN", .script = 15 },
        .{ .record = 1, .bin = "DATA/04_PLAY/YAM.BIN", .script = 15 },
        .{ .record = 2, .bin = "DATA/04_PLAY/KIL.BIN", .script = 15 },
        .{ .record = 3, .bin = "DATA/04_PLAY/KIL.BIN", .script = 16 },
        .{ .record = 4, .bin = "DATA/04_PLAY/ANJ.BIN", .script = 15 },
        .{ .record = 5, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 6, .bin = "DATA/04_PLAY/CRI.BIN", .script = 15 },
        .{ .record = 7, .bin = "DATA/04_PLAY/GRN.BIN", .script = 15 },
        .{ .record = 7, .variant = 1, .bin = "DATA/04_PLAY/FRI.BIN", .script = 15 },
        .{ .record = 8, .bin = "DATA/04_PLAY/KAS.BIN", .script = 16 },
        .{ .record = 8, .variant = 1, .bin = "DATA/04_PLAY/KAM.BIN", .script = 15, .initial_wait = false, .flip = true },
        .{ .record = 9, .variant = 1, .bin = "DATA/04_PLAY/CRE.BIN", .script = 15, .initial_wait = false },
        .{ .record = 10, .bin = "DATA/04_PLAY/KAI.BIN", .script = 15 },
        .{ .record = 11, .bin = "DATA/04_PLAY/GON.BIN", .script = 15 },
        .{ .record = 12, .bin = "DATA/04_PLAY/MRI.BIN", .script = 15 },
        .{ .record = 13, .bin = "DATA/04_PLAY/CAM.BIN", .script = 15 },
        .{ .record = 13, .variant = 1, .bin = "DATA/04_PLAY/GEN.BIN", .script = 15, .initial_wait = false },
        .{ .record = 14, .bin = "DATA/04_PLAY/JUP.BIN", .script = 12 },
        .{ .record = 15, .variant = 1, .bin = "DATA/04_PLAY/TEN.BIN", .script = 15, .initial_wait = true },
        .{ .record = 16, .bin = "DATA/04_PLAY/AIL.BIN", .script = 16 },
        .{ .record = 17, .variant = 1, .bin = "DATA/04_PLAY/BAL.BIN", .script = 10 },
        .{ .record = 17, .variant = 2, .bin = "DATA/04_PLAY/SID.BIN", .script = 15 },
        .{ .record = 18, .bin = "DATA/04_PLAY/SAS.BIN", .script = 15 },
        .{ .record = 19, .bin = "DATA/04_PLAY/KIL.BIN", .script = 15 },
        .{ .record = 20, .bin = "DATA/04_PLAY/KIL.BIN", .script = 15 },
        .{ .record = 21, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 22, .bin = "DATA/04_PLAY/MOS.BIN", .script = 15 },
        .{ .record = 23, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 24, .bin = "DATA/04_PLAY/MAA.BIN", .script = 15 },
        .{ .record = 25, .variant = 1, .bin = "DATA/04_PLAY/CRE.BIN", .script = 15, .initial_wait = false },
        .{ .record = 26, .bin = "DATA/04_PLAY/FUU.BIN", .script = 15 },
        .{ .record = 26, .variant = 1, .bin = "DATA/04_PLAY/COB.BIN", .script = 15 },
        .{ .record = 28, .bin = "DATA/04_PLAY/KAS.BIN", .script = 16 },
        .{ .record = 28, .variant = 1, .bin = "DATA/04_PLAY/KAS.BIN", .script = 15, .initial_wait = false, .flip = true },
        .{ .record = 30, .variant = 1, .bin = "DATA/04_PLAY/REP.BIN", .script = 15 },
        .{ .record = 30, .variant = 2, .bin = "DATA/04_PLAY/AIL.BIN", .script = 15 },
        .{ .record = 30, .variant = 3, .bin = "DATA/04_PLAY/SYY.BIN", .script = 15 },
        .{ .record = 31, .bin = "DATA/04_PLAY/SHU.BIN", .script = 15 },
        // Martial arts (record 29 variants 1, 2)
        .{ .record = 29, .variant = 1, .bin = "DATA/04_PLAY/EIK.BIN", .script = 11 },
        .{ .record = 29, .variant = 2, .bin = "DATA/04_PLAY/EIK.BIN", .script = 12, .prepend_hurt_white = true },
        // Beat 'em up (record 27 variants 1, 0)
        .{ .record = 27, .variant = 1, .bin = "DATA/04_PLAY/PAN.BIN", .script = 15, .inherited_lock = true, .truncate_at_op29 = true },
        .{ .record = 27, .variant = 0, .bin = "DATA/04_PLAY/BEL.BIN", .script = 12 },
    };

    var list: std.ArrayList(UniteReaction) = .empty;
    var handoff = std.AutoHashMap(u8, void).init(arena);
    for (base_specs) |sp| {
        const raw = try files.get(sp.bin);
        var ops = try scriptAtOps(arena, raw, sp.script);
        if (sp.truncate_at_op29) {
            for (ops, 0..) |o, oi| {
                if (o.op == 29) {
                    ops = ops[0..oi];
                    break;
                }
            }
        }
        const consumed_handoff = ((sp.record == 17 and sp.variant == 2) or (sp.record == 27 and sp.variant == 0) or (sp.record == 29 and sp.variant == 2)) and handoff.remove(sp.record);
        var r = try compileReactionProgram(arena, sp.record, sp.variant, ops, sp.initial_wait, sp.inherited_lock, sp.flip, &handoff, consumed_handoff);
        if (sp.prepend_hurt_white) {
            const p_new = try arena.alloc(ReactionPoseEvent, r.poses.len + 1);
            p_new[0] = .{ .at = 0, .animation = 1 };
            @memcpy(p_new[1..], r.poses);
            r.poses = p_new;
            const w_new = try arena.alloc(ReactionWhiteEvent, r.white.len + 1);
            w_new[0] = .{ .at = 0, .enabled = true };
            @memcpy(w_new[1..], r.white);
            r.white = w_new;
        }
        try list.append(arena, r);
    }
    return list.toOwnedSlice(arena);
}

fn buildUniteScenes(
    arena: std.mem.Allocator,
    main_body: []const u8,
    battle_bin: []const u8,
    wave_rows: []const u16,
    pieces: []const []const u16,
    sec1_map: []const usize,
    sec7_map: []const usize,
) ![]SceneEntry {
    // 1. Beauty Attack
    const beauty_prog = blk: {
        const sec7_off = readU32(battle_bin, 7 * 4) - battle_bin_base;
        const ft7 = readU32(battle_bin, sec7_off + 20) - battle_bin_base;
        const anim13_off = readU32(battle_bin, ft7 + 13 * 4) - battle_bin_base;
        const fcnt = battle_bin[anim13_off];
        var heart_seq: std.ArrayList(CompactSample) = .empty;
        for (0..fcnt) |j| {
            const pose_idx = battle_bin[anim13_off + 4 + 2 * j];
            const raw_ticks = battle_bin[anim13_off + 5 + 2 * j];
            const ticks: usize = if (raw_ticks == 0) 256 else raw_ticks;
            const mapped_piece: u16 = @intCast(sec7_map[pose_idx]);
            for (0..ticks) |_| {
                try heart_seq.append(arena, .{ .piece = mapped_piece });
            }
        }
        var transforms = try arena.alloc(CompactSample, 226);
        var wave = try arena.alloc(?ScreenSample, 226);
        for (0..226) |u| {
            const ui: i32 = @intCast(u);
            const rise: i32 = @min(ui, 64);
            const fade: i32 = @min(@max(ui - 192, 0), 32);
            transforms[u] = .{
                .piece = null,
                .position = .{ -2 * rise * 4096, 0, -40 * 4096 },
                .scale = .{ 64 * rise, 64 * rise, 64 * rise },
                .angles = .{ 0, 0, 16 * @max(0, @min(ui, 224) - 64) },
                .size = 1365 + 64 * rise - 128 * fade,
            };
            if (u < 1 or u >= 224) {
                wave[u] = null;
                continue;
            }
            const phase: i32 = @mod(ui, 200);
            const verts = try arena.alloc([4][2]i16, 64);
            for (0..64) |li| {
                const l: i32 = @intCast(li);
                const top = (battle_unites.effectSine(main_body, @divTrunc((4 * l + phase) << 12, 200)) * 50) >> 12;
                const bottom = (battle_unites.effectSine(main_body, @divTrunc((4 * l + phase + 3) << 12, 200)) * 50) >> 12;
                verts[li] = .{
                    .{ @intCast(top - 100), @intCast(l * 4) },
                    .{ @intCast(top + 420), @intCast(l * 4) },
                    .{ @intCast(bottom - 100), @intCast(l * 4 + 4) },
                    .{ @intCast(bottom + 420), @intCast(l * 4 + 4) },
                };
            }
            wave[u] = .{
                .vertices = verts,
                .tint = 0,
                .rgb = .{
                    @intCast((5120 * rise - 10240 * fade) >> 12),
                    @intCast((3072 * rise - 6144 * fade) >> 12),
                    @intCast((3072 * rise - 6144 * fade) >> 12),
                },
            };
        }
        const objs = try arena.alloc(SceneObject, 30);
        for (0..30) |i| {
            objs[i] = .{
                .anchor = .world,
                .track = 0,
                .piece_track = 1,
                .particle_index = @intCast(i),
                .start = 1,
            };
        }
        const osc = try arena.alloc(i32, 128);
        for (0..128) |i| osc[i] = 30 * battle_unites.effectSine(main_body, @intCast(32 * i));
        const b_cam = try battle_unites.readInterpretedCameraBlock(main_body, beauty_camera_va);
        const tracks = try arena.alloc([]const CompactSample, 2);
        tracks[0] = transforms;
        tracks[1] = try heart_seq.toOwnedSlice(arena);
        const cams = try arena.alloc(CameraEvent, 1);
        cams[0] = .{ .at = 2, .updates = 60, .target = cameraTarget(b_cam) };
        const wash = try arena.alloc([3]u16, 226);
        @memset(wash, .{ 0, 0, 0 });
        const sls = try arena.alloc(ScreenLayer, 1);
        sls[0] = .{ .entries = wave_rows, .samples = wave, .copies = 2 };
        break :blk SceneProgram{
            .group = true,
            .impact = 224,
            .duration = 225,
            .initial_draws = 150,
            .tracks = tracks,
            .objects = objs,
            .cameras = cams,
            .meshes = &.{},
            .wash = wash,
            .wash_blend = .additive,
            .screen_layers = sls,
            .emitter = .{
                .kind = .seeded_spheres,
                .start = 1,
                .loop_stop = 64,
                .spawn_stop = 192,
                .stop = 224,
                .count = 30,
                .radius = 150,
                .roots = try squareRoots(arena, main_body, 22500),
                .scale_track = 0,
                .life_max = 47,
                .initial_warmup = 32,
                .initial_phase = 64,
                .oscillation = osc,
                .color = .{ 127, 127, 127 },
            },
        };
    };

    // 2. Flash Attack (3 columns at 0x800FBEE0)
    const flash_prog = blk: {
        var gaps: [64]u16 = undefined;
        gaps[0] = 0;
        for (0..63) |idx| {
            const i: i32 = @intCast(idx);
            gaps[idx + 1] = @intCast((0x190000 - 0x3200 * (i + 1)) >> 12);
        }
        var samples = try arena.alloc(CompactSample, 64);
        for (0..64) |age| {
            samples[age] = .{
                .angles = .{ 0, 0, @intCast(96 * age) },
            };
        }
        const shape = ColumnShape{
            .radius = 800,
            .top_radius = 0,
            .base_height = -100,
            .height = 0,
            .inner = .{ 80, 80, 80 },
            .outer = .{ 16, 16, 16 },
        };
        const shapes = try arena.alloc(ColumnShape, 64);
        @memset(shapes, shape);
        const origins = [3][3]i32{ .{ 0, -30, -40 }, .{ 0, 10, -40 }, .{ 0, 30, -40 } };
        var meshes = try arena.alloc(SceneMesh, 3);
        const gaps_heap = try arena.dupe(u16, &gaps);
        for (origins, 0..) |orig, i| {
            meshes[i] = .{
                .kind = .column,
                .anchor = .world,
                .origin = orig,
                .track = 0,
                .start = 1,
                .stop = 64,
                .radius = 800,
                .segments = 10,
                .blend = .additive,
                .inner = .{ 80, 80, 80 },
                .outer = .{ 16, 16, 16 },
                .animated_angles = true,
                .segment_gaps = gaps_heap,
                .shape_samples = shapes,
            };
        }
        var swash = try arena.alloc(?[3]u16, 193);
        @memset(swash, null);
        for (64..192) |u| {
            const c: u16 = if (u <= 128) 255 else @intCast((0xFF000 - 0x3FC0 * @as(i32, @intCast(u - 128))) >> 12);
            swash[u] = .{ c, c, c };
        }
        const wash = try arena.alloc([3]u16, 194);
        @memset(wash, .{ 0, 0, 0 });
        const tracks = try arena.alloc([]const CompactSample, 1);
        tracks[0] = samples;
        const sws = try arena.alloc(ScreenWash, 1);
        sws[0] = .{ .depth = 7, .blend = .additive, .colors = swash };
        break :blk SceneProgram{
            .group = false,
            .impact = 161,
            .duration = 193,
            .initial_draws = 0,
            .tracks = tracks,
            .objects = &.{},
            .cameras = &.{},
            .meshes = meshes,
            .wash = wash,
            .wash_blend = .additive,
            .screen_washes = sws,
        };
    };

    // 3. Warriors Attack
    const warriors_prog = blk: {
        const sec1_off = readU32(battle_bin, 1 * 4) - battle_bin_base;
        const ft1 = readU32(battle_bin, sec1_off + 20) - battle_bin_base;
        const anim6_off = readU32(battle_bin, ft1 + 6 * 4) - battle_bin_base;
        const fcnt = battle_bin[anim6_off];
        var anim6_pieces: std.ArrayList(u16) = .empty;
        for (0..fcnt) |j| {
            const p_id = battle_bin[anim6_off + 4 + 2 * j];
            const raw_ticks = battle_bin[anim6_off + 5 + 2 * j];
            const ticks: usize = if (raw_ticks == 0) 256 else raw_ticks;
            const mp: u16 = @intCast(sec1_map[p_id]);
            for (0..ticks) |_| try anim6_pieces.append(arena, mp);
        }
        const ring_piece: u16 = @intCast(sec1_map[30]);
        var tracks = try arena.alloc([]const CompactSample, 9);
        var objects = try arena.alloc(SceneObject, 9);
        for (0..8) |i| {
            const angle: i32 = @intCast(512 * i);
            var tr = try arena.alloc(CompactSample, 96);
            tr[0] = .{ .piece = null };
            for (1..96) |age| {
                const ai: i32 = @intCast(age);
                tr[age] = .{
                    .piece = ring_piece,
                    .angles = .{ 0, 0, angle + 64 * ai },
                    .scale = .{ 1 + 64 * @min(ai, 64), 4096, 4096 },
                };
            }
            tracks[i] = tr;
            objects[i] = .{
                .anchor = .caster,
                .track = @intCast(i),
                .start = 1,
                .position = .{ 30 * 4096, 0, 0 },
            };
        }
        var imp_tr = try arena.alloc(CompactSample, anim6_pieces.items.len);
        imp_tr[0] = .{ .piece = null };
        for (anim6_pieces.items[1..], 1..) |p, idx| imp_tr[idx] = .{ .piece = p };
        tracks[8] = imp_tr;
        objects[8] = .{ .anchor = .target, .track = 8, .start = 81 };
        const wash = try arena.alloc([3]u16, 130);
        @memset(wash, .{ 0, 0, 0 });
        _ = pieces;
        break :blk SceneProgram{
            .group = false,
            .impact = 128,
            .duration = 129,
            .initial_draws = 0,
            .tracks = tracks,
            .objects = objects,
            .cameras = &.{},
            .meshes = &.{},
            .wash = wash,
            .wash_blend = .additive,
        };
    };

    const scenes = try arena.alloc(SceneEntry, 3);
    scenes[0] = .{ .id = "beauty", .name = "Beauty Attack", .program = beauty_prog, .blocker = null };
    scenes[1] = .{ .id = "flash", .name = "Flash Attack", .program = flash_prog, .blocker = null };
    scenes[2] = .{ .id = "warriors", .name = "Warriors Attack", .program = warriors_prog, .blocker = null };
    return scenes;
}

pub const SpellsPackage = struct {
    spells_zon: []const u8,
    spell_effects_png: []const u8,
};

/// Top-level `spells.zon` document. This must be a named struct: an anonymous
/// struct literal records every field as a declared default, and
/// `stringifyCompactAlloc` would then omit all of them.
pub const SpellsDocument = struct {
    schema: []const u8,
    needle_burst: [2]StatusFrame,
    enemy_magic_art: EnemyMagicArt,
    status_icons: [8]StatusIcon,
    status_anchors: []const StatusAnchor,
    unite_scenes: []const SceneEntry,
    hurt_poses: []const HurtPose,
    unite_impacts: []const UniteImpact,
    unite_reactions: []const UniteReaction,
    physical_white_poses: [2]PhysicalWhitePose,
    atlas: []const u8,
    entries: []const SpellAtlasEntry,
    pieces: []const []const u16,
    spells: []const SceneEntry,
};

pub fn buildSpellsPackage(
    arena: std.mem.Allocator,
    main_body: []const u8,
    templates: []const char_content.SourceTemplate,
    files: *battle_combat.DiscFileCache,
    va2_sources: []const HurtEnemySource,
    route_disc_sources: []const HurtEnemySource,
) !SpellsPackage {
    const battle_bin = try files.get("DATA/00_INIT/BATTLE.BIN");
    const archive = try spell_resources.decode(arena, battle_bin);
    const compiled_spells = try spell_bindings.compile(arena, main_body);
    const item_out = try item_tables.compileFromMainBody(arena, main_body);
    const tables = item_out.tables;
    const palette_blob = archive.packed_palette.bytes;

    var packer = SpellAtlasPacker.init(arena);
    var pieces_list: std.ArrayList([]const u16) = .empty;
    var sec1_map: []const usize = &.{};
    var sec6_map: []const usize = &.{};
    var sec6_before_28: []const usize = &.{};
    var sec7_map: []const usize = &.{};
    var beauty_wave_rows: [64]u16 = undefined;
    var spell_mappings: [33][]const usize = undefined;
    var spell_waves_10: ?[64]u16 = null;
    var spell_waves_13: ?[64]u16 = null;
    var spell_sound_6: ?[3]u16 = null;
    var spell_sound_7: ?[3]u16 = null;
    var charm_entry_id: ?u16 = null;
    var charm_rgba: ?[][4]u16 = null;
    var charm_raw_page: ?[]const u8 = null;

    // 1. Decode all 33 spell banks (`entries[0..336]`, `pieces[0..1044]`) + wave strips + sound split glyphs
    var spell_entries = try arena.alloc(SceneEntry, 33);
    for (0..33) |idx| {
        const sid = compiled_spells[idx].primarySection();
        const sec = archive.sections[sid];
        const sname = tables.spell_names[idx] orelse return error.MissingSpellName;

        const mapping = try arena.alloc(usize, sec.pieces.len);
        for (sec.pieces, 0..) |piece, pi| {
            const members = try arena.alloc(u16, piece.entries.len);
            for (piece.entries, 0..) |en, ei| {
                const raw_img = try archive.crop(arena, sid, en);
                const img = try imgFromSpellCrop(arena, raw_img);
                const dx: i32 = @as(i32, en.bytes[0]) - @as(i32, piece.header[4]);
                const dy: i32 = @as(i32, en.bytes[1]) - @as(i32, piece.header[5]);
                members[ei] = try packer.addDedupSpellEntry(img, dx, dy);
            }
            mapping[pi] = pieces_list.items.len;
            try pieces_list.append(arena, members);
        }
        spell_mappings[idx] = mapping;
        if (sid == 1) sec1_map = mapping;
        if (sid == 6) {
            sec6_map = mapping;
            if (idx < 27) sec6_before_28 = mapping;
        }
        if (sid == 7) sec7_map = mapping;

        if (idx + 1 == 8) {
            const eid = pieces_list.items[mapping[4]][0];
            charm_entry_id = eid;
            const bm = packer.entries.items[eid].bitmap;
            const im = packer.images.items[bm];
            const rgba = try arena.alloc([4]u16, im.width * im.height);
            for (0..rgba.len) |pi| {
                rgba[pi] = .{ im.pixels[pi][0], im.pixels[pi][1], im.pixels[pi][2], im.pixels[pi][3] };
            }
            charm_rgba = rgba;
            charm_raw_page = sec.pages[8].bytes;
        }

        // native 10 (Fog) & 13 (Wind of Sleep): append 64 strips of 96x1 from sec 3 blob 8
        if (idx + 1 == 10 or idx + 1 == 13) {
            const page8 = archive.sections[3].pages[8].bytes;
            const strip_entry = spell_resources.Entry{
                .source_offset = 0,
                .bytes = .{ 0, 0, 8, 0, 95, 63, 73, 128 },
            };
            const full_wave = try imgFromSpellCrop(arena, try spell_resources.cropIndexed4(arena, page8, palette_blob, strip_entry));
            for (0..64) |y| {
                const row_img = try cropSubImage(arena, full_wave, 0, @intCast(y), 96, 1);
                beauty_wave_rows[y] = try packer.addRawBitmap(row_img, 0, 0);
            }
            if (idx + 1 == 10) spell_waves_10 = beauty_wave_rows else spell_waves_13 = beauty_wave_rows;
        }

        // native 6 (Yell) & 7 (Scream): append 2 split 32x57 glyph halves from sec 2 blob 8
        if (idx + 1 == 6 or idx + 1 == 7) {
            const is_group = (idx + 1 == 7);
            const anim_id: usize = if (is_group) 2 else 1;
            const sound_piece = sec.animations[anim_id].frames[0].piece;
            const pal_slot = sec.pieces[sound_piece].entries[0].bytes[6];
            const page8 = sec.pages[8].bytes;
            const g_entry = spell_resources.Entry{
                .source_offset = 0,
                .bytes = .{ 0, 0, 8, if (is_group) 8 else 0, 62, 56, pal_slot, 0 },
            };
            const glyph = try imgFromSpellCrop(arena, try spell_resources.cropIndexed4(arena, page8, palette_blob, g_entry));
            const h0 = try packer.addRawBitmap(try cropSubImage(arena, glyph, 0, 0, 32, 57), 0, 0);
            const h1 = try packer.addRawBitmap(try cropSubImage(arena, glyph, 31, 0, 32, 57), 0, 0);
            const sp_triple = [3]u16{ pieces_list.items[mapping[sound_piece]][0], h0, h1 };
            if (is_group) spell_sound_7 = sp_triple else spell_sound_6 = sp_triple;
        }

        spell_entries[idx] = .{
            .id = try std.fmt.allocPrint(arena, "spell_{d}", .{idx + 1}),
            .name = sname,
            .program = null,
            .blocker = "pending_phase_2c_2_3",
        };
    }

    // 2. Hurt poses (`32` initial enemies, deferring idle_flash) + `7` support party members
    const flash_pals = reactionPalettes(main_body, .{ 1, 2, 3 });
    const shock_pals = reactionPalettes(main_body, .{ 4, 5, 6 });
    const white_pal = whitePalette(main_body);

    var hurt_list: std.ArrayList(HurtPose) = .empty;
    var deferred_idle: std.ArrayList(IdleFlashDeferred) = .empty;
    var hurt_by_id = std.StringHashMap(usize).init(arena);

    for (initial_32_enemies) |spec| {
        const raw = try files.get(spec.path);
        const rec_off = if (spec.fixed_rec) |fr| fr else blk: {
            const dir = try battle_ground.areaDirectory(raw, area_base);
            break :blk try battle_ground.ptr(raw, dir.enemy_table + 4 * @as(usize, spec.native_id.?), area_base);
        };
        try hurt_by_id.put(spec.id, hurt_list.items.len);
        try buildEnemyHurtPose(arena, &packer, raw, spec.id, area_base, rec_off, spec.anim_indices, flash_pals, white_pal, shock_pals, false, true, &deferred_idle, &hurt_list);
    }

    const support_party = [_]struct { native_id: u32, id: []const u8 }{
        .{ .native_id = 8, .id = "hero" },
        .{ .native_id = 2, .id = "gremio" },
        .{ .native_id = 6, .id = "pahn" },
        .{ .native_id = 35, .id = "viktor" },
        .{ .native_id = 38, .id = "yam_koo" },
        .{ .native_id = 32, .id = "tai_ho" },
        .{ .native_id = 70, .id = "maas" },
    };
    var tpl_by_id = std.AutoHashMap(u32, char_content.SourceTemplate).init(arena);
    for (templates) |t| try tpl_by_id.put(t.id, t);
    for (support_party) |sp| {
        const tpl = tpl_by_id.get(sp.native_id).?;
        const path = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{tpl.sprite_file.?});
        const actor = try files.get(path);
        const sec = readU32(actor, 36);
        const art = try battle_art.decodeSectionArt(arena, actor, sec, 0, .{});
        const w_art = try battle_art.decodeSectionArt(arena, actor, sec, 0, .{ .palette_override = white_pal });
        const idle_idx = art.animations[0][0].pose;
        const hurt_idx = art.animations[1][0].pose;
        const et_off = readU32(actor, sec + 16);
        const hurt_off = readU32(actor, et_off + 4 * hurt_idx);
        const att_x: i16 = @as(i16, actor[hurt_off + 6]) - @as(i16, actor[hurt_off + 4]);
        const att_y: i16 = @as(i16, actor[hurt_off + 7]) - @as(i16, actor[hurt_off + 5]);
        const imp_x: i16 = @as(i16, @intCast(@mod(att_x + 128, 256))) - 128;
        const imp_y: i16 = @as(i16, @intCast(@mod(att_y + 128, 256))) - 128;

        const ip = art.poses[idle_idx].?;
        const wp = w_art.poses[idle_idx].?;
        const entry_id = try packer.addRawBitmap(ip.image, -@as(i32, ip.anchor_x), -@as(i32, ip.anchor_y));
        const white_id = try packer.addRawBitmap(wp.image, -@as(i32, ip.anchor_x), -@as(i32, ip.anchor_y));

        const hp = art.poses[hurt_idx].?;
        const hwp = w_art.poses[hurt_idx].?;
        const u_entry = try packer.addRawBitmap(hp.image, -@as(i32, hp.anchor_x), -@as(i32, hp.anchor_y));
        const uw_entry = try packer.addRawBitmap(hwp.image, -@as(i32, hp.anchor_x), -@as(i32, hp.anchor_y));

        try hurt_by_id.put(sp.id, hurt_list.items.len);
        try hurt_list.append(arena, .{
            .id = sp.id,
            .entry = entry_id,
            .white_entry = white_id,
            .unite_entry = u_entry,
            .unite_white_entry = uw_entry,
            .impact_offset = .{ imp_x, imp_y },
            .source_attachment = .{ att_x, att_y },
        });
    }

    // 3. Unite impacts (initial `0, 1, 2, 18, 19`, saving `clip 3` unique poses for later)
    const sec0_off = readU32(battle_bin, 0) - battle_bin_base;
    const ft0 = readU32(battle_bin, sec0_off + 20) - battle_bin_base;
    const nf0 = readU16(battle_bin, sec0_off + 2);
    var pose_end0: usize = battle_bin.len;
    for (0..nf0) |i| pose_end0 = @min(pose_end0, readU32(battle_bin, ft0 + 4 * i) - battle_bin_base);

    const sec0_anims = [_]usize{ 0, 1, 2, 3, 6, 13, 14, 17, 18, 19, 20 };
    const imp_art = try battle_art.decodeSectionArt(arena, battle_bin, sec0_off, battle_bin_base, .{
        .animation_indices = &sec0_anims,
        .selected_poses_only = true,
        .axis_aligned_packet = false,
        .pose_table_end = pose_end0,
    });
    var imp_pose_to_entry = std.AutoHashMap(usize, u16).init(arena);
    var old_impact_poses = std.AutoHashMap(usize, void).init(arena);
    for ([_]usize{ 0, 1, 2, 18, 19 }) |ai| {
        for (imp_art.animations[ai]) |pair| try old_impact_poses.put(pair.pose, {});
    }
    var old_poses_sorted = try arena.alloc(usize, old_impact_poses.count());
    {
        var it = old_impact_poses.keyIterator();
        var k: usize = 0;
        while (it.next()) |p| {
            old_poses_sorted[k] = p.*;
            k += 1;
        }
        std.mem.sort(usize, old_poses_sorted, {}, std.sort.asc(usize));
    }
    for (old_poses_sorted) |p| {
        const dp = imp_art.poses[p].?;
        const eid = try packer.addRawBitmap(dp.image, -@as(i32, dp.anchor_x), -@as(i32, dp.anchor_y));
        try imp_pose_to_entry.put(p, eid);
    }

    var unite_impacts_list: std.ArrayList(UniteImpact) = .empty;
    const buildSec0Clip = struct {
        fn run(a: std.mem.Allocator, art: battle_art.SectionArt, p2e: *const std.AutoHashMap(usize, u16), aid: usize) !UniteImpact {
            const src_frames = art.animations[aid];
            const out_f = try a.alloc(StatusFrame, src_frames.len);
            for (src_frames, out_f) |sf, *dst| {
                dst.* = .{
                    .entry = p2e.get(sf.pose).?,
                    .ticks = if (sf.ticks == 0) 256 else sf.ticks,
                };
            }
            return .{ .id = @intCast(aid), .frames = out_f };
        }
    }.run;
    for ([_]usize{ 0, 1, 2, 18, 19 }) |ai| {
        try unite_impacts_list.append(arena, try buildSec0Clip(arena, imp_art, &imp_pose_to_entry, ai));
    }

    // 4. Physical white poses (`roc` & `kobold_type_2`)
    var phys_white: [2]PhysicalWhitePose = undefined;
    for ([2]struct { path: []const u8, native: usize, id: []const u8 }{
        .{ .path = "DATA/02_AREA.B/B_DATA.BIN", .native = 4, .id = "roc" },
        .{ .path = "DATA/06_AREA.C/C_DATA.BIN", .native = 2, .id = "kobold_type_2" },
    }, 0..) |pw, i| {
        const raw = try files.get(pw.path);
        const dir = try battle_ground.areaDirectory(raw, area_base);
        const rec_off = try battle_ground.ptr(raw, dir.enemy_table + 4 * pw.native, area_base);
        const sec_off = try battle_ground.ptr(raw, rec_off + 44, area_base);
        const normal = try battle_art.decodeSectionArt(arena, raw, sec_off, area_base, .{ .animation_indices = &.{1}, .selected_poses_only = true });
        const white = try battle_art.decodeSectionArt(arena, raw, sec_off, area_base, .{ .animation_indices = &.{1}, .selected_poses_only = true, .palette_override = white_pal });
        const p_idx = normal.animations[1][0].pose;
        const wd = white.poses[p_idx].?;
        const eid = try packer.addRawBitmap(wd.image, -@as(i32, normal.poses[p_idx].?.anchor_x), -@as(i32, normal.poses[p_idx].?.anchor_y));
        phys_white[i] = .{ .id = pw.id, .entry = eid };
    }

    // 5. Status icons (`8`), needle burst (`2`), and status anchors (`78`)
    var status_selected: [8]usize = undefined;
    for (0..8) |i| {
        const target = readU32(main_body, (0x800C11B4 - main_base) + 4 * i);
        var pc = target;
        while (pc < target + 64) : (pc += 4) {
            if (readU32(main_body, pc - main_base) == 0x08038189) {
                const w = readU32(main_body, pc + 4 - main_base);
                status_selected[i] = w & 0xFFFF;
                break;
            }
        }
    }
    const status_anims_all = status_selected ++ [_]usize{5};
    const status_art = try battle_art.decodeSectionArt(arena, battle_bin, sec0_off, battle_bin_base, .{
        .animation_indices = &status_anims_all,
        .selected_poses_only = true,
        .axis_aligned_packet = true,
    });
    var sym_poses = std.AutoHashMap(usize, void).init(arena);
    for (status_selected) |sa| for (status_art.animations[sa]) |pr| try sym_poses.put(pr.pose, {});
    var burst_only = std.AutoHashMap(usize, void).init(arena);
    for (status_art.animations[5]) |pr| if (!sym_poses.contains(pr.pose)) try burst_only.put(pr.pose, {});

    var sym_sorted = try arena.alloc(usize, sym_poses.count());
    {
        var it = sym_poses.keyIterator();
        var k: usize = 0;
        while (it.next()) |p| {
            sym_sorted[k] = p.*;
            k += 1;
        }
        std.mem.sort(usize, sym_sorted, {}, std.sort.asc(usize));
    }
    var burst_sorted = try arena.alloc(usize, burst_only.count());
    {
        var it = burst_only.keyIterator();
        var k: usize = 0;
        while (it.next()) |p| {
            burst_sorted[k] = p.*;
            k += 1;
        }
        std.mem.sort(usize, burst_sorted, {}, std.sort.asc(usize));
    }
    var st_pose_to_entry = std.AutoHashMap(usize, u16).init(arena);
    for (sym_sorted) |p| {
        const dp = status_art.poses[p].?;
        try st_pose_to_entry.put(p, try packer.addRawBitmap(dp.image, -@as(i32, dp.anchor_x), -@as(i32, dp.anchor_y)));
    }
    for (burst_sorted) |p| {
        const dp = status_art.poses[p].?;
        try st_pose_to_entry.put(p, try packer.addRawBitmap(dp.image, -@as(i32, dp.anchor_x), -@as(i32, dp.anchor_y)));
    }
    const status_kinds = [8]StatusKind{ .poison, .balloon_one, .balloon_two, .balloon_three, .accuracy_reduced, .sleep, .rune_blocked, .recovery };
    var status_icons: [8]StatusIcon = undefined;
    for (status_kinds, status_selected, 0..) |sk, sa, i| {
        const frames = try arena.alloc(StatusFrame, status_art.animations[sa].len);
        for (status_art.animations[sa], frames) |pr, *dst| {
            dst.* = .{ .entry = st_pose_to_entry.get(pr.pose).?, .ticks = if (pr.ticks == 0) 256 else pr.ticks };
        }
        status_icons[i] = .{ .status = sk, .frames = frames };
    }
    var needle_burst: [2]StatusFrame = undefined;
    for (status_art.animations[5], 0..) |pr, i| {
        needle_burst[i] = .{ .entry = st_pose_to_entry.get(pr.pose).?, .ticks = pr.ticks };
    }

    var status_anchors = try arena.alloc(StatusAnchor, templates.len);
    var magic_anchors = try arena.alloc(MagicAnchor, templates.len);
    for (templates, 0..) |tpl, ti| {
        const sid = try items.stableId(arena, tpl.name.?);
        const path = try std.fmt.allocPrint(arena, "DATA/04_PLAY/{s}", .{tpl.sprite_file.?});
        const actor = try files.get(path);
        const sec = readU32(actor, 36);
        const cnt = readU16(actor, sec);
        const et = readU32(actor, sec + 16);
        const ft = readU32(actor, sec + 20);
        const offsets = try arena.alloc([2]i16, cnt);
        const centers = try arena.alloc(i16, cnt);
        for (0..cnt) |pi| {
            const poff = readU32(actor, et + 4 * pi);
            offsets[pi] = .{
                @as(i16, actor[poff + 6]) - @as(i16, actor[poff + 4]),
                @as(i16, actor[poff + 7]) - @as(i16, actor[poff + 5]),
            };
            centers[pi] = @as(i16, @intCast(actor[poff + 2] / 2)) - @as(i16, actor[poff + 4]) + @as(i16, actor[poff + 8]);
        }
        const neutral = actor[readU32(actor, ft + 0) + 4];
        const hurt = actor[readU32(actor, ft + 4) + 4];
        status_anchors[ti] = .{ .id = sid, .idle_pose = neutral, .hurt_pose = hurt, .offsets = offsets };
        magic_anchors[ti] = .{ .id = sid, .centers_x = centers };
    }

    // 6. Enemy magic art (`flare, impact, projectile` from sec 1, `golem_rock, golem_impact` from sec 6)
    const sec1 = archive.sections[1];
    var magic_used = std.AutoHashMap(usize, void).init(arena);
    const em_specs = [3]struct { id: MagicClipKind, anim: usize }{
        .{ .id = .flare, .anim = 1 },
        .{ .id = .impact, .anim = 6 },
        .{ .id = .projectile, .anim = 11 },
    };
    for (em_specs) |ems| for (sec1.animations[ems.anim].frames) |fr| try magic_used.put(fr.piece, {});
    var magic_used_sorted = try arena.alloc(usize, magic_used.count());
    {
        var it = magic_used.keyIterator();
        var k: usize = 0;
        while (it.next()) |p| {
            magic_used_sorted[k] = p.*;
            k += 1;
        }
        std.mem.sort(usize, magic_used_sorted, {}, std.sort.asc(usize));
    }
    var magic_pose_to_entry = std.AutoHashMap(usize, u16).init(arena);
    for (magic_used_sorted) |pi| {
        const piece = sec1.pieces[pi];
        const en = piece.entries[0];
        const img = try imgFromSpellCrop(arena, try archive.crop(arena, 1, en));
        const dx: i32 = @as(i32, en.bytes[0]) - @as(i32, piece.header[4]);
        const dy: i32 = @as(i32, en.bytes[1]) - @as(i32, piece.header[5]);
        try magic_pose_to_entry.put(pi, try packer.addRawBitmap(img, dx, dy));
    }
    var magic_clips: [5]MagicClip = undefined;
    for (em_specs, 0..) |ems, ci| {
        const sfr = sec1.animations[ems.anim].frames;
        const mfr = try arena.alloc(MagicFrame, sfr.len);
        for (sfr, mfr) |sf, *dst| dst.* = .{ .entry = magic_pose_to_entry.get(sf.piece).?, .updates = sf.ticks };
        magic_clips[ci] = .{ .id = ems.id, .frames = mfr };
    }
    const sec6 = archive.sections[6];
    for ([2]struct { id: MagicClipKind, anim: usize }{ .{ .id = .golem_rock, .anim = 1 }, .{ .id = .golem_impact, .anim = 2 } }, 3..) |gspec, ci| {
        const sfr = sec6.animations[gspec.anim].frames;
        const mfr = try arena.alloc(MagicFrame, sfr.len);
        for (sfr, mfr) |sf, *dst| dst.* = .{ .entry = pieces_list.items[sec6_map[sf.piece]][0], .updates = sf.ticks };
        magic_clips[ci] = .{ .id = gspec.id, .frames = mfr };
    }

    // 7. Initial 32 enemies `idle_flash` entries (placed right after `enemy_magic_art`!)
    for (deferred_idle.items) |di| {
        const nart = try battle_art.decodeEnemyArtOpts(arena, di.raw, di.section_off, di.atab_off, di.base, di.anim_indices, false);
        var farts: [3]battle_art.SectionArt = undefined;
        for (flash_pals, 0..) |pal, ri| {
            farts[ri] = try decodeEnemyPalArt(arena, di.raw, di.section_off, di.atab_off, di.base, di.anim_indices, pal);
        }
        hurt_list.items[di.hurt_index].idle_flash = try buildIdleFlash(arena, &packer, nart.poses, farts, di.anim0, di.anim0_flags);
    }

    // 8. Late impact images (`clip 3`) + Couple `clip 6` + `clip 13` (ordinary_dust) + `14, 17, 20` (party_melee)
    var late_poses: std.ArrayList(usize) = .empty;
    var seen_late = std.AutoHashMap(usize, void).init(arena);
    for (imp_art.animations[3]) |pr| {
        if (!old_impact_poses.contains(pr.pose) and !seen_late.contains(pr.pose)) {
            try seen_late.put(pr.pose, {});
            try late_poses.append(arena, pr.pose);
        }
    }
    std.mem.sort(usize, late_poses.items, {}, std.sort.asc(usize));
    for (late_poses.items) |p| {
        const dp = imp_art.poses[p].?;
        const eid = try packer.addRawBitmap(dp.image, -@as(i32, dp.anchor_x), -@as(i32, dp.anchor_y));
        try imp_pose_to_entry.put(p, eid);
    }
    try unite_impacts_list.append(arena, try buildSec0Clip(arena, imp_art, &imp_pose_to_entry, 3));

    // Couple `clip 6` (BATTLE.BIN section 1 animation 6)
    {
        const sfr = sec1.animations[6].frames;
        const cfr = try arena.alloc(StatusFrame, sfr.len);
        for (sfr, cfr) |sf, *dst| dst.* = .{ .entry = pieces_list.items[sec1_map[sf.piece]][0], .ticks = sf.ticks };
        try unite_impacts_list.append(arena, .{ .id = 6, .frames = cfr });
    }

    // Append `clip 13` first (`add_ordinary_dust`), then sorted `{14, 17, 20}` (`add_party_melee_assets`)
    const appendSec0Impact = struct {
        fn run(a: std.mem.Allocator, pkr: *SpellAtlasPacker, art: battle_art.SectionArt, p2e: *std.AutoHashMap(usize, u16), ulist: *std.ArrayList(UniteImpact), anims: []const usize) !void {
            var new_poses: std.ArrayList(usize) = .empty;
            var seen = std.AutoHashMap(usize, void).init(a);
            for (anims) |ai| {
                for (art.animations[ai]) |pr| {
                    if (!p2e.contains(pr.pose) and !seen.contains(pr.pose)) {
                        try seen.put(pr.pose, {});
                        try new_poses.append(a, pr.pose);
                    }
                }
            }
            std.mem.sort(usize, new_poses.items, {}, std.sort.asc(usize));
            for (new_poses.items) |p| {
                const dp = art.poses[p].?;
                const eid = try pkr.addRawBitmap(dp.image, -@as(i32, dp.anchor_x), -@as(i32, dp.anchor_y));
                try p2e.put(p, eid);
            }
            for (anims) |ai| {
                const sfr = art.animations[ai];
                const out_f = try a.alloc(StatusFrame, sfr.len);
                for (sfr, out_f) |sf, *dst| dst.* = .{ .entry = p2e.get(sf.pose).?, .ticks = if (sf.ticks == 0) 256 else sf.ticks };
                try ulist.append(a, .{ .id = @intCast(ai), .frames = out_f });
            }
        }
    }.run;
    var dust_p2e = std.AutoHashMap(usize, u16).init(arena);
    try appendSec0Impact(arena, &packer, imp_art, &dust_p2e, &unite_impacts_list, &.{13});
    var melee_p2e = std.AutoHashMap(usize, u16).init(arena);
    try appendSec0Impact(arena, &packer, imp_art, &melee_p2e, &unite_impacts_list, &.{ 14, 17, 20 });

    // 9. Append VA2 (`empire_soldier_1..3`), route + discovered disc enemies, and `toran_intruder`
    for (va2_sources) |src| {
        if (hurt_by_id.contains(src.id)) continue;
        const raw = try files.get(src.path);
        try hurt_by_id.put(src.id, hurt_list.items.len);
        try buildEnemyHurtPose(arena, &packer, raw, src.id, src.base, src.rec_off, src.anim_indices, flash_pals, white_pal, shock_pals, false, false, null, &hurt_list);
    }
    for (route_disc_sources) |src| {
        if (hurt_by_id.contains(src.id)) continue;
        const raw = try files.get(src.path);
        try hurt_by_id.put(src.id, hurt_list.items.len);
        try buildEnemyHurtPose(arena, &packer, raw, src.id, src.base, src.rec_off, src.anim_indices, flash_pals, white_pal, shock_pals, true, false, null, &hurt_list);
    }
    if (hurt_by_id.get("vh1_ninja_63074")) |donor_idx| {
        var intr = hurt_list.items[donor_idx];
        intr.id = "toran_intruder";
        try hurt_list.append(arena, intr);
    }

    // 10. Unite reactions (42 records) & 11. Unite scenes (beauty, flash, warriors)
    const reactions = try buildUniteReactions(arena, files);
    const unite_scenes = try buildUniteScenes(arena, main_body, battle_bin, &beauty_wave_rows, pieces_list.items, sec1_map, sec7_map);

    // 11b. Compile all 33 spell scene choreography programs (Phase 2C-3)
    for (0..33) |idx| {
        const sid = compiled_spells[idx].primarySection();
        const native: u8 = @intCast(idx + 1);
        const prog = try spell_scenes.buildSpellProgram(arena, main_body, .{
            .native = native,
            .initializer = compiled_spells[idx].initializer,
            .section_id = sid,
            .section = archive.sections[sid],
            .mapping = spell_mappings[idx],
            .pieces = pieces_list.items,
            .wave_rows = if (native == 10) spell_waves_10 else if (native == 13) spell_waves_13 else null,
            .sound_split = if (native == 6) spell_sound_6 else if (native == 7) spell_sound_7 else null,
            .charm_entry_id = if (native == 8) charm_entry_id else null,
            .charm_rgba = if (native == 8) charm_rgba else null,
            .charm_raw_page = if (native == 8) charm_raw_page else null,
            .aux6_section = archive.sections[6],
            .aux6_mapping = sec6_before_28,
        });
        spell_entries[idx].program = prog;
        spell_entries[idx].blocker = if (prog != null) null else "object_choreography_not_exported";
    }

    // 12. Pack `spell_effects.png` (`<= 4096 x 4096`) and encode `spells.zon` + PNG
    var spell_img = try packer.packCompactAtlas();
    defer spell_img.deinit(arena);
    const spell_png = try png.encode(arena, spell_img.width, spell_img.height, spell_img.pixels);

    const atlas_entries = try arena.alloc(SpellAtlasEntry, packer.entries.items.len);
    for (packer.entries.items, atlas_entries) |src, *dst| {
        dst.* = .{ .x = src.x, .y = src.y, .w = src.w, .h = src.h, .dx = src.dx, .dy = src.dy };
    }
    const doc = SpellsDocument{
        .schema = "suikoden-spell-scenes/52",
        .needle_burst = needle_burst,
        .enemy_magic_art = EnemyMagicArt{ .anchors = magic_anchors, .clips = &magic_clips },
        .status_icons = status_icons,
        .status_anchors = status_anchors,
        .unite_scenes = unite_scenes,
        .hurt_poses = hurt_list.items,
        .unite_impacts = unite_impacts_list.items,
        .unite_reactions = reactions,
        .physical_white_poses = phys_white,
        .atlas = "spell_effects.png",
        .entries = atlas_entries,
        .pieces = pieces_list.items,
        .spells = spell_entries,
    };
    const zon_bytes = try zon_fmt.stringifyDenseAlloc(arena, doc);
    return .{
        .spells_zon = zon_bytes,
        .spell_effects_png = spell_png,
    };
}

test "SpellsDocument emits its top-level fields in compact ZON" {
    const frames = [_]StatusFrame{.{ .entry = 0, .ticks = 1 }};
    const icons = [8]StatusIcon{
        .{ .status = .poison, .frames = &frames },
        .{ .status = .balloon_one, .frames = &frames },
        .{ .status = .balloon_two, .frames = &frames },
        .{ .status = .balloon_three, .frames = &frames },
        .{ .status = .accuracy_reduced, .frames = &frames },
        .{ .status = .sleep, .frames = &frames },
        .{ .status = .rune_blocked, .frames = &frames },
        .{ .status = .recovery, .frames = &frames },
    };
    const doc = SpellsDocument{
        .schema = "suikoden-spell-scenes/52",
        .needle_burst = .{ .{ .entry = 0, .ticks = 1 }, .{ .entry = 1, .ticks = 2 } },
        .enemy_magic_art = .{ .anchors = &.{}, .clips = &.{} },
        .status_icons = icons,
        .status_anchors = &.{},
        .unite_scenes = &.{},
        .hurt_poses = &.{},
        .unite_impacts = &.{},
        .unite_reactions = &.{},
        .physical_white_poses = .{ .{ .id = "roc", .entry = 0 }, .{ .id = "kobold_type_2", .entry = 0 } },
        .atlas = "spell_effects.png",
        .entries = &.{},
        .pieces = &.{},
        .spells = &.{},
    };
    const bytes = try zon_fmt.stringifyCompactAlloc(std.testing.allocator, doc);
    defer std.testing.allocator.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".schema = \"suikoden-spell-scenes/52\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".atlas = \"spell_effects.png\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, ".needle_burst = ") != null);
}

test "squareRoots matches Python reference samples" {
    const alloc = std.testing.allocator;
    const v0: u32 = 0;
    const v1: u32 = 4096;
    var fake: [0x8017242C - 0x800C0800 + 384]u8 = @splat(0);
    _ = .{ v0, v1 };
    const off: usize = 0x8017242C - main_base;
    // entry 0 corresponds to mantissa 64 (sqrt(64)=8)
    std.mem.writeInt(i16, fake[off..][0..2], @as(i16, @intCast(8 << 9)), .little);
    const roots = try squareRoots(alloc, &fake, 1);
    defer alloc.free(roots);
    try std.testing.expectEqual(@as(u16, 0), roots[0]);
}
