//! Field order and defaults for the serialized spells.zon package.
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

pub const CameraTarget = @import("battle_camera_content").Block;
pub const CameraEvent = @import("battle_camera_content").SpellCameraEvent;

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
