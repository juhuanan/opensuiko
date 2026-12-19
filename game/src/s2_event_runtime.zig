//! Pure-Zig Suikoden II Event VM & Predicate Runtime (`suikoden2-events/1`).
//!
//! Hardware-verified against `SLUS_009.58`:
//! - Event trigger & 41-opcode predicate evaluator: `0x8009C9DC..0x8009DB64`
//!   (jump table at `0x8006BAC0`, terminated by `0xFF`).
//! - 35-fiber Event VM pump loop: `0x8009DB98..0x8009DE10`
//!   (135-slot dispatch table at `0x800ECBB0`, `0x00..0x86`, terminated by `0xFF 0xFE`).
//! - Persistent flag banks:
//!     * `story[256]`         (`save + 0x9ED7`: `pred 0x03/0x04`, `op 0x09/0x0A/0x35`)
//!     * `event_flags[256]`   (`save + 0x9FDF`: `op 0x61/0x62`)
//!     * `area_flags[256]`    (`save + 0x9E90`: `op 0x7C/0x7D`)
//!     * `recruit_flags[128]` (`save + 0x98FE`: `op 0x83/0x84`)
//!     * `temp_flags[256]`    (`glob + 0x12B0`: `op 0x63/0x64/0x7F`)
//!     * `local_flags: u8`    (`field + 0x04`:  `pred 0x06/0x07`, `op 0x24/0x25/0x36`)
//!     * `aux_flags: u8`      (`save + 0x9FD6`: `op 0x4F/0x50/0x51`)
//!
//! Zero raylib/platform imports so it runs identically in headless tests and
//! inside `suikoden-journey`.

const std = @import("std");
const field = @import("field");
const validation = @import("validation");
const zon_load = @import("zon_load");
pub const program = @import("s2_program_args");
const names = @import("s2_actor_names");
const NameRoster = @import("s2_roster").Packet;
const motion = @import("s2_scripted_motion.zig");
const life = @import("s2_actor_effect_lifecycle.zig");
const pose = @import("s2_actor_effect_pose.zig");
pub const EffectAsset = struct {
    material: *const program.effect_art.Material,
    png: []const u8, // owned by the same Bundle arena as the verified material
    pub fn bind(material: *const program.effect_art.Material, png: []const u8) !EffectAsset {
        try material.verifyAtlas(png);
        return .{ .material = material, .png = png };
    }
};
const EffectSlot = struct {
    handle: ?life.Handle = null,
    playback: ?pose.Playback = null,
    owner: ?*const State = null, // port attempt; a raw State copy is not a new sprite publication
};
const EffectWork = struct { visit: u64, site: *const program.effects.Site, op: life.Op };
const paths = program.actor_paths;

pub const schema_id = "suikoden2-events/1";
pub const max_bytes = 64 * 1024 * 1024;
pub const max_fibers: usize = 35;
pub const max_actors: usize = 0xff; // 0xff is the native no-actor sentinel.

pub const AreaEntry = struct {
    region: u8,
    area: u8,
    area_id: []const u8,
    default_room: u8 = 0,
    default_x: u16 = 0,
    default_y: u16 = 0,
    bgm_id: u16 = 0,
    party_faces: ?program.party_faces.Area = null,
};

pub const ActorInit = struct {
    native_motion: ?paths.MotionSeed = null,
    slot: u8,
    char_id: u16,
    name: []const u8,
    x: i32,
    y: i32,
    facing: field.Direction = .down,
    visible: bool = false,
    sprite: ?field.Frame = null,
    portrait: ?field.Rect = null,
};

pub const PredicateOp = enum(u8) {
    always = 0x00,
    hero_x_between = 0x01,
    hero_y_between = 0x02,
    story_flag_set = 0x03,
    story_flag_clear = 0x04,
    talk_to_actor = 0x05,
    local_flag_set = 0x06,
    local_flag_clear = 0x07,
    hero_facing_eq = 0x09,
    hero_x_ge = 0x0A,
    hero_y_ge = 0x0B,
    hero_x_le = 0x0C,
    hero_y_le = 0x0D,
    actor_x_between = 0x0E,
    actor_y_between = 0x0F,
    party_member_present = 0x10,
    never = 0x11,
    potch_at_least = 0x12,
    aux_flag_set = 0x13,
    aux_flag_clear = 0x14,
    hero_facing_ne = 0x16,
    item_count_cmp = 0x1A,
    event_flag_set = 0x1B,
    event_flag_clear = 0x1C,
    temp_flag_set = 0x1D,
    temp_flag_clear = 0x1E,
    world_x_between = 0x1F,
    world_y_between = 0x20,
    castle_level_cmp = 0x21,
    recruit_flag_set = 0x22,
    recruit_flag_clear = 0x23,
    actor_facing_cmp = 0x24,
    timer_elapsed = 0x25,
    party_count_cmp = 0x26,
    weather_cmp = 0x28,
    end = 0xFF,
    _,
};

pub const EventOp = enum(u8) {
    show_actor = 0x00,
    hide_actor = 0x01,
    place_actor = 0x02,
    set_actor_facing = 0x03,
    move_actor_direct = 0x04,
    move_actor_path = 0x05,
    set_transition = 0x07,
    nop = 0x08,
    story_or = 0x09,
    story_clear = 0x0A,
    screen_fade = 0x0B,
    warp_same_area = 0x0C,
    warp_cross_area = 0x0D,
    wait_confirm = 0x12,
    open_dialogue = 0x14,
    close_dialogue = 0x15,
    set_dialogue_param = 0x16,
    talker_speak = 0x17,
    actor_speak = 0x18,
    actor_speak_cid = 0x19,
    narrate = 0x1A,
    camera_control = 0x1B,
    play_movie_or_special = 0x1E,
    stage_area = 0x1F,
    warp_cross_area_alt = 0x23,
    local_flag_or = 0x24,
    local_flag_clear = 0x25,
    choice_menu = 0x28,
    branch_table = 0x29,
    actor_speed = 0x2B,
    move_actor_rel = 0x30,
    fork_fibers = 0x31,
    join_fibers = 0x32,
    jump_label = 0x33,
    party_formation = 0x34,
    wait_story_flag = 0x35,
    wait_local_flag = 0x36,
    party_reorder = 0x41,
    inn_rest = 0x42,
    actor_tint = 0x44,
    field_sound_byte = 0x45,
    actor_emote = 0x48,
    wait_ticks = 0x49,
    start_battle = 0x53,
    actor_pose = 0x59,
    actor_layer_priority = 0x68,
    end_or_label = 0xFF,
    _,
};

pub const EventEntry = struct {
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
    predicate_bytes: []const u8 = &.{},
    script_bytes: []const u8 = &.{},
};

pub const RoomEvents = struct {
    room_id: []const u8,
    area_id: []const u8,
    region: u8,
    area: u8,
    scene_index: u8,
    /// When a multi-part PS1 room (e.g. VA01 Room 1's 3 side-by-side tents) is
    /// cropped into standalone OpenSuiko rooms, `crop_x` shifts half-cell coords
    /// cleanly between room-local and original PS1 coordinates.
    crop_x: i32 = 0,
    crop_w: i32 = 0,
    dialogues: []const []const u8 = &.{},
    dialogue_banks: []const []const []const u8 = &.{},
    actor_ground: ?paths.Ground = null,
    /// Original logical field row +2. Zero is the encounter early-out only.
    encounter_gate: ?u16 = null,
    random_source: ?program.random_room.Room = null,
    actors: []const ActorInit,
    events: []const EventEntry,
};

pub const Packet = struct {
    pub const faces = program.party_faces;
    schema: []const u8,
    areas: []const AreaEntry = &.{},
    rooms: []const RoomEvents,
    // null = legacy or unqualified release; an empty slice certifies no sites.
    program_writes: ?[]const program.Write = null,
    // A certified static call is still not a receipt for loading its live bank.
    program_calls: ?program.calls.Registry = null,
    // Bounded, normalized A1C evidence. No table means no hosted pan.
    camera_pans: ?[]const program.pan.Site = null,
    actor_effects: ?[]const program.effects.Site = null,
    effect_art: ?program.effect_art.Material = null,
    actor_paths: ?[]const paths.Site = null,
    /// Null is the old four-operation path contract, not an empty extended
    /// list. Both are checked against their original bounded script starts.
    actor_motion: ?paths.Commands = null,
    level_floors: ?[]const program.levels.Site = null,

    pub fn validate(self: Packet) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedS2EventsSchema;
        if (self.rooms.len == 0 or self.rooms.len > 2048) return error.InvalidS2Events;
        for (self.areas, 0..) |origin, i| if (origin.party_faces) |f| {
            try f.validate(origin.region, origin.area, origin.area_id);
            for (self.areas, 0..) |other, j| {
                if (i != j and ((origin.region == other.region and origin.area == other.area) or
                    std.mem.eql(u8, origin.area_id, other.area_id))) return error.InvalidS2PartyFaceArea;
            }
        };
        if (self.actor_motion != null and self.actor_paths == null) return error.S2ActorPathMismatch;
        if (self.effect_art != null and (self.actor_effects == null or self.actor_effects.?.len == 0)) return error.S2ActorEffectMismatch;
        if (self.actor_effects) |rows| {
            if (self.actor_paths == null or (rows.len != 0 and self.effect_art == null)) return error.S2ActorEffectMismatch;
            if (self.effect_art) |*m| try m.validate();
        }
        for (self.rooms) |room| {
            if (!validation.isPrintableUtf8(room.room_id, 64)) return error.InvalidS2Events;
            if (!validation.isPrintableUtf8(room.area_id, 32)) return error.InvalidS2Events;
            if (room.actor_ground) |g| if (self.actor_paths == null or room.crop_x != 0 or room.crop_w != 0 or !g.valid()) return error.InvalidS2ActorGround;
            var seen: [max_actors]bool = @splat(false);
            for (room.actors) |a| {
                if (a.slot >= max_actors or seen[a.slot]) return error.InvalidS2Events;
                if (a.native_motion) |m| {
                    if (self.actor_paths == null or a.slot < 8) return error.InvalidS2ActorSource;
                    if (m.facing) |dir| if (m.kind != 1 or dir > 3) return error.InvalidS2ActorSource;
                    if (m.direct_flags) |flags| {
                        if (self.actor_motion == null or m.kind != 1 or room.region >= 11) return error.InvalidS2ActorSource;
                        if (room.random_source) |*src| if (src.candidate(a.slot)) |raw| {
                            if (raw.flags != flags or raw.initial_active > 1 or (raw.initial_active == 1) != a.visible)
                                return error.InvalidS2ActorSource;
                        };
                    }
                }
                seen[a.slot] = true;
            }
            for (room.events) |ev| {
                if ((ev.predicate_hex.len & 1) != 0 or (ev.script_hex.len & 1) != 0) return error.InvalidS2Events;
            }
        }
    }

    pub fn findRoom(self: *const Packet, room_id: []const u8) ?*const RoomEvents {
        for (self.rooms) |*room| {
            if (std.mem.eql(u8, room.room_id, room_id)) return room;
        }
        return null;
    }

    pub fn facesFor(self: *const Packet, room: *const RoomEvents) ?*const program.party_faces.Table {
        if (self.findRoom(room.room_id) != room) return null;
        for (self.areas) |*a| if (a.region == room.region and a.area == room.area and
            std.mem.eql(u8, a.area_id, room.area_id))
        {
            const evidence = if (a.party_faces) |*f| f else return null;
            return &evidence.table;
        };
        return null;
    }

    pub fn verifyRandomArea(_: *const Packet, region: u8, area: u8, scenes: anytype) !void {
        return program.random_room.verifyArea(region, area, scenes);
    }

    /// Match the package's already-authenticated route graph, not echoed values.
    pub fn validateFaceSources(self: *const Packet, overlays: anytype) !void {
        for (self.areas) |a| if (a.party_faces) |evidence| {
            var matched = false;
            for (overlays) |source| if (source.region == a.region and source.area == a.area) {
                if (matched or !evidence.matchesSource(source)) return error.S2PartyFaceSourceMismatch;
                matched = true;
            };
            if (!matched) return error.S2PartyFaceSourceMismatch;
        };
    }

    pub fn findSceneTarget(self: *const Packet, region: u8, area: u8, scene_index: u8, hx_px: i32) ?*const RoomEvents {
        var fallback: ?*const RoomEvents = null;
        for (self.rooms) |*room| {
            if (room.region == region and room.area == area and room.scene_index == scene_index) {
                if (room.crop_w > 0) {
                    if (hx_px >= room.crop_x and hx_px < room.crop_x + room.crop_w) return room;
                } else {
                    return room;
                }
                if (fallback == null) fallback = room;
            }
        }
        return fallback;
    }

    pub fn validateAtlas(self: *const Packet, width: i32, height: i32) !void {
        for (self.rooms) |room| {
            for (room.actors) |actor| {
                if (actor.sprite) |frame| try validRect(frame.rect, width, height);
                if (actor.portrait) |rect| try validRect(rect, width, height);
            }
        }
    }
};

fn validRect(rect: field.Rect, width: i32, height: i32) !void {
    if (rect.x < 0 or rect.y < 0 or rect.w <= 0 or rect.h <= 0 or rect.w > width or rect.h > height or rect.x > width - rect.w or rect.y > height - rect.h) {
        return error.InvalidRectangle;
    }
}

pub fn load(allocator: std.mem.Allocator, bytes: []const u8) !zon_load.Parsed(Packet) {
    if (bytes.len > max_bytes) return error.S2EventsTooLarge;
    var parsed = try zon_load.parseWire(Packet, allocator, bytes, .{});
    errdefer parsed.deinit();
    try parsed.value.validate();
    // Pre-decode all predicate_hex & script_hex into raw bytecode slices once inside
    // the packet arena so 60 Hz trigger scans and active fibers never re-parse ASCII hex.
    const pa = parsed.arena.allocator();
    const decoded_rooms = try pa.alloc(RoomEvents, parsed.value.rooms.len);
    for (parsed.value.rooms, decoded_rooms) |room, *out_room| {
        out_room.* = room;
        const decoded_events = try pa.alloc(EventEntry, room.events.len);
        for (room.events, decoded_events) |ev, *out_ev| {
            out_ev.* = ev;
            if (ev.predicate_hex.len > 0) {
                const pb = try pa.alloc(u8, ev.predicate_hex.len / 2);
                const pn = decodeHexBuf(ev.predicate_hex, pb);
                out_ev.predicate_bytes = pb[0..pn];
            }
            if (ev.script_hex.len > 0) {
                const sb = try pa.alloc(u8, ev.script_hex.len / 2);
                const sn = decodeHexBuf(ev.script_hex, sb);
                out_ev.script_bytes = sb[0..sn];
            }
        }
        out_room.events = decoded_events;
    }
    parsed.value.rooms = decoded_rooms;

    if (parsed.value.program_calls) |*registry| {
        try registry.validate();
        const rows = parsed.value.program_writes orelse return error.S2ProgramWriteMismatch;
        try program.verifySites(allocator, parsed.value.rooms, rows, registry.sites);
    } else if (parsed.value.program_writes) |rows| try program.verify(allocator, parsed.value.rooms, rows);
    if (parsed.value.camera_pans) |rows| try program.pan.verify(allocator, parsed.value.rooms, rows);
    if (parsed.value.actor_effects) |rows| try program.effects.verify(allocator, parsed.value.rooms, rows);
    if (parsed.value.actor_paths) |rows| try paths.verifyCommands(allocator, parsed.value.rooms, rows, parsed.value.actor_motion);
    if (parsed.value.level_floors) |rows| try program.levels.verify(allocator, parsed.value.rooms, rows);
    return parsed;
}

pub const LiveActor = struct {
    // Source flags, not live program state. Used only with the visit's
    // separate proof that no unobserved resident writer ran.
    direct_flags: ?u16 = null,
    kind: ?u8 = null,
    script_speed: ?u8 = null,
    present: bool = false,
    visible: bool = false,
    slot: u8 = 0,
    char_id: u16 = 0,
    name: []const u8 = "",
    x: i32 = 0,
    y: i32 = 0,
    facing: field.Direction = .down,
    sprite: ?field.Frame = null,
    portrait: ?field.Rect = null,
    tint_mode: u8 = 0,
    tint_rgb: [3]u8 = .{ 128, 128, 128 },
    pose_mode: u8 = 0,
    pose_val: u8 = 0,
    layer_priority: u8 = 0,
    emote_id: u8 = 0,
    emote_ticks: u8 = 0,
    emote_mirrored: bool = false,
};

pub const S2BagEntry = struct {
    category: u8,
    index: u8,
    qty: u8,
};

/// Canonical mid-game FMV streams in `CDROM/300_MOVI/` triggered by S2 cutscenes.
pub const mid_game_movies = [_][]const u8{
    "DEMO1",
    "DEMO2",
    "DEMO3",
    "DEMO5",
    "DEMO6",
    "BOSS0",
    "BOSS1",
    "BOSS2",
    "ROCK",
};

pub fn midGameMovieName(selector: u8) ?[]const u8 {
    if (selector < mid_game_movies.len) return mid_game_movies[selector];
    return null;
}

pub const EventTimer = struct {
    active: bool = false,
    elapsed_sec: u16 = 0,
};

pub const PendingLevelScale = struct {
    target_cid: u8,
    ref_cid: u8,
    subtract: bool,
    delta: u8,
};

pub const LiveDialogue = struct {
    speaker: []const u8,
    full_text: []const u8,
    text: []const u8,
    next_offset: ?usize = null,
    portrait: ?field.Rect = null,
    opened_tick: u32 = 0,
    reveal_complete: bool = false,
    owner_fiber: u8 = 0,

    pub fn fromFull(speaker: []const u8, full: []const u8, portrait: ?field.Rect, now: u32, owner: u8) LiveDialogue {
        if (std.mem.indexOf(u8, full, "\n---\n")) |sep| {
            return .{
                .speaker = speaker,
                .full_text = full,
                .text = full[0..sep],
                .next_offset = sep + 5,
                .portrait = portrait,
                .opened_tick = now,
                .owner_fiber = owner,
            };
        }
        return .{
            .speaker = speaker,
            .full_text = full,
            .text = full,
            .next_offset = null,
            .portrait = portrait,
            .opened_tick = now,
            .owner_fiber = owner,
        };
    }

    pub fn advancePage(self: *LiveDialogue, now: u32) bool {
        const start = self.next_offset orelse return false;
        if (start >= self.full_text.len) return false;
        const rest = self.full_text[start..];
        if (std.mem.indexOf(u8, rest, "\n---\n")) |sep| {
            self.text = rest[0..sep];
            self.next_offset = start + sep + 5;
        } else {
            self.text = rest;
            self.next_offset = null;
        }
        self.opened_tick = now;
        self.reveal_complete = false;
        return true;
    }

    pub fn revealedLength(self: LiveDialogue, now: u32) usize {
        if (self.reveal_complete) return self.text.len;
        const elapsed = now -| self.opened_tick;
        return @min(self.text.len, @as(usize, elapsed) * 2 + 1);
    }
};

pub const LiveChoice = struct {
    speaker: []const u8 = "",
    portrait: ?field.Rect = null,
    options: [4][]const u8 = @splat(""),
    count: u8 = 0,
    cursor: u8 = 0,
    owner_fiber: u8 = 0,
    nav_cooldown: u8 = 0,
};

pub const WarpRequest = struct {
    /// Only original A0C retains the current area overlay.
    same_overlay: bool = false,
    room_id: []const u8,
    x: i32,
    y: i32,
    facing: ?field.Direction = null,
};

pub const ServiceKind = enum {
    inn,
    item_shop,
    armor_shop,
    hq_shop,
    trading_post,
    blacksmith,
    rune_master,
    appraisal,
    warehouse,
    save_point,
    bathhouse,
    tablet,
    library,
    window_styles,
    sound_themes,
    music_player,
    party_change,
    teleport,
    ending,
    dice,
    cook_off,
    dance,
    fishing,
    whack_a_mole,
    rope_climb,
    richmond_detective,
};

pub fn region13ServiceKind(selector: u8) ?ServiceKind {
    return switch (selector) {
        0, 50 => .dice,
        1 => .warehouse,
        2 => .tablet,
        3 => .window_styles,
        4 => .sound_themes,
        5, 26, 29, 39, 49 => .party_change,
        6 => .fishing,
        7, 8 => .item_shop,
        9, 10, 37 => .blacksmith,
        11, 12, 36 => .appraisal,
        13, 14, 35 => .rune_master,
        15, 16, 19 => .inn,
        17 => .library,
        20 => .cook_off,
        21 => .richmond_detective,
        24 => .bathhouse,
        25 => .music_player,
        31, 32 => .trading_post,
        33 => .ending,
        34 => .hq_shop,
        38 => .teleport,
        44, 45 => .save_point,
        46 => .whack_a_mole,
        47 => .dance,
        48 => .rope_climb,
        else => null,
    };
}

pub const ServiceRequest = struct {
    kind: ServiceKind,
    id: u16 = 0,
    price_per_member: u16 = 0,
    region: u8 = 0,
    area: u8 = 0,
    scene: u8 = 0,
    event: u16 = 0,
    pc: u32 = 0,
};

pub const PartyChangeRequest = struct {
    before: [8]u8,
    operation: union(enum) { leave: u8, dismiss_non_hero, compact },
};
pub const PartyHold = enum { status, formation, projection };

/// A1F is a two-dispatch operation. The token belongs to this visit and
/// source fiber, never to the following A46 or to the party save.
pub const StageToken = struct { owner: *const anyopaque, visit: u64, issue: u64, fiber: u8, event: u16, pc: usize };
pub const StageStep = union(enum) { wait: StageToken, advance, held: anyerror };
pub const StagePort = struct {
    owner: *anyopaque,
    drive: *const fn (*anyopaque, *const State, u8, usize, [3]u8, ?StageToken) StageStep,
    ready: *const fn (*anyopaque, *const State) bool,
    invalidate: *const fn (*anyopaque, *const State) void,
    /// Optional immutable read identity from the actual selected normal
    /// stage. Older/unqualified providers do not get a cross-frame carry.
    scratch: ?*const fn (*anyopaque, *const State, *const program.calls.Call) ?ScratchStage = null,
};
pub const ScratchStage = struct { owner: *const anyopaque, visit: u64, read: u64, revision: u64 };
const Scratch = struct {
    vm: *const State,
    stage: ScratchStage,
    fiber: u8,
    writer: *const program.Write,
    call: *const program.calls.Call,
    phase: enum { written, sealed, next_frame, at_call },
};
/// Pixel origin in the native 320x240 field view. The shared renderer owns
/// its larger portable viewport; it never acknowledges a source instruction.
pub const CameraScroll = struct { x: i16, y: i16 };

/// 80092F1C..2F98 and 80096E14/99138: branch on the signed, truncated
/// coordinate before the upper bound (a native small room can be negative).
pub fn followScroll(width: i32, height: i32, x: i32, y: i32) CameraScroll {
    const sx: i16 = @truncate(x -% 160);
    const sy: i16 = @truncate(y -% 136);
    return .{
        .x = if (sx < 0) 0 else @intCast(@min(@as(i32, sx), width - 320)),
        .y = if (sy < 0) 0 else @intCast(@min(@as(i32, sy), height - 240)),
    };
}
pub const FieldView = struct { room_id: []const u8, scroll: CameraScroll };
const Camera = struct {
    mode: enum { unknown, follow, manual } = .unknown,
    unbound_writer: bool = false,
    // Current scene+1E/+20, not a new sample of the hero at issue time.
    position: ?CameraScroll = null,
    /// An A1C can write while a different fiber has cleared manual mode.
    /// Keep that sample visible until the real follow owner overwrites it.
    override: bool = false,
};
/// SLUS 8009F92C..FB10: every issuing fiber owns its 24-byte native work;
/// only its high halves are written back to the one shared scene scroll.
const CameraPan = struct {
    site: *const program.pan.Site,
    visit: u64,
    x: i32,
    y: i32,
    remaining: u16,
};
// A31's native work record remembers each independently allocated fiber's
// first source pointer. Refreshing the slot number alone is not a receipt.
const NativeChild = struct {
    parent: u8,
    generation: u64,
    visit: u64,
    ordinal: u8,
    span: program.actor_paths.Child,
    cursor: usize,
};
const ForkWatch = struct { slot: u8 = 0, departed: bool = false, ended: bool = false };
const NativeFork = struct {
    site: *const program.actor_paths.Site,
    visit: u64,
    generation: u64,
    children: [34]ForkWatch = @splat(.{}),
};

pub const Fiber = struct {
    // Native children carry descriptor FFFF; this source owner is only for
    // immutable instruction identity, never for external event requests.
    child_of: ?u16 = null,
    native_child: ?NativeChild = null,
    native_child_wait: u8 = 0,
    fork: ?NativeFork = null,
    actor_effect: ?EffectWork = null,
    actor_path: ?motion.Path = null,
    actor_hold: ?anyerror = null,
    camera_pan: ?CameraPan = null,
    camera_block: ?enum { source, origin } = null,
    stage_token: ?StageToken = null,
    stage_block: ?anyerror = null,
    active: bool = false,
    event_index: u16 = 0,
    trigger_mask: u8 = 0,
    fast_mode: bool = false,
    wait_ticks: u8 = 0,
    fork_remaining: u8 = 0,
    talking_actor: u8 = 0xFF,
    pc: usize = 0,
    script_hex: []const u8 = "",
    script_bytes: []const u8 = &.{},

    pub fn byteLen(self: Fiber) usize {
        return if (self.script_bytes.len != 0) self.script_bytes.len else self.script_hex.len / 2;
    }

    pub fn peekByte(self: Fiber, idx: usize) ?u8 {
        if (self.script_bytes.len != 0) {
            return if (idx < self.script_bytes.len) self.script_bytes[idx] else null;
        }
        if (idx * 2 + 2 > self.script_hex.len) return null;
        return hexByteAt(self.script_hex, idx);
    }
};

/// A synchronous borrow of the existing canonical field hero, not another actor.
pub const ActorPort = struct {
    hero: *field.State,
    package: field.Package,

    fn current(p: ActorPort, room: *const RoomEvents) ?*const field.Room {
        if (room.area_id.len != 4 or room.area_id[0] != 'V' or room.crop_x != 0 or room.crop_w != 0 or p.hero.room >= p.package.rooms.len or
            p.hero.scene_view.hero != null or p.hero.ground_layer != null) return null;
        const current_room = &p.package.rooms[p.hero.room];
        return if (std.mem.eql(u8, current_room.id, room.room_id)) current_room else null;
    }
};
/// A synchronous borrow of the actual Journey character owner. It cannot
/// grant an arbitrary field event or publish a fabricated level.
pub const LevelPort = struct {
    owner: *anyopaque,
    apply: *const fn (*anyopaque, *const State, *const program.levels.Site) anyerror!?program.Bank,
};
pub const TickInput = struct {
    levels: ?LevelPort = null,
    actor_port: ?ActorPort = null,
    /// Only for the original room-entry initializer. Normal A1C issues
    /// borrow the previous field pass, never these tick's position arguments.
    entry_view: ?FieldView = null,
    stage: ?StagePort = null,
    hero_x: i32,
    hero_y: i32,
    hero_facing: field.Direction,
    direction: ?field.Direction = null,
    action: bool = false,
    cancel: bool = false,
    scene_ticks: u32 = 0,
    party_slots: ?[8]u8 = null,
    potch: u32 = 0,
    bag: []const S2BagEntry = &.{},
    storage: []const S2BagEntry = &.{},
    live_services: bool = false,
};

/// Returns the operand byte count (excluding the predicate opcode itself) for
/// each of the 41 hardware predicate opcodes (`SLUS_009.58 @ 0x8006BAC0`),
/// verified with 0 errors across all 233 disc areas.
pub fn predicateOperandLen(op: u8) usize {
    return switch (op) {
        0x00 => 0,
        0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x13, 0x14, 0x15, 0x16, 0x19 => 1,
        0x01, 0x02, 0x03, 0x04, 0x10, 0x12, 0x17, 0x18, 0x1B, 0x1C, 0x1D, 0x1E, 0x21, 0x22, 0x23, 0x26, 0x28 => 2,
        0x0E, 0x0F, 0x24 => 3,
        0x1F, 0x20, 0x27 => 4,
        0x1A, 0x25 => 5,
        else => 0,
    };
}

const cast_ids = .{ .{ "hero", 1 }, .{ "jowy", 80 }, .{ "nanami", 18 }, .{ "viktor", 3 }, .{ "flik", 2 } };
const full_cast_ids: [83]?[]const u8 = blk: {
    @setEvalBranchQuota(100000);
    var table: [83]?[]const u8 = @splat(null);
    for (1..83) |cid| table[cid] = std.fmt.comptimePrint("s2_char_{d:0>2}", .{cid});
    for (cast_ids) |row| table[row[1]] = row[0];
    break :blk table;
};

pub fn profileCharId(id: []const u8) ?u8 {
    inline for (cast_ids) |row| if (std.mem.eql(u8, id, row[0])) return row[1];
    if (std.mem.startsWith(u8, id, "s2_char_")) {
        const parsed = std.fmt.parseInt(u8, id["s2_char_".len..], 10) catch return null;
        if (parsed >= 1 and parsed <= 82) return parsed;
    }
    return null;
}

pub fn profileId(cid: u16) ?[]const u8 {
    if (cid >= full_cast_ids.len) return null;
    return full_cast_ids[cid];
}

/// Derive the native party for a single event tick, never a second mutable roster.
/// If a profile lacks a source ID, negative membership checks must not succeed.
pub fn partySlots(party: anytype) ?[8]u8 {
    if (party.len > 8) return null;
    var slots: [8]u8 = @splat(0);
    for (0..party.len) |i| slots[i] = profileCharId(party.at(i).id) orelse return null;
    return slots;
}

/// Map the active formation, not backing roster order, onto native slots 0..5.
/// No guest/convoy slots (6, 7) are claimed by the current Journey bindings.
pub fn activePartySlots(combat: anytype) ?[8]u8 {
    const party = combat.progress.party;
    const members = partySlots(party) orelse return null;
    var slots: [8]u8 = @splat(0);
    for (combat.formationOrder(), 0..) |member, slot| {
        if (member < party.len) slots[slot] = members[member];
    }
    return slots;
}

/// The native compactor can use a two-slot actor's size and back-row range.
/// Until those rules are bound admit only already-packed, single-cell actors
/// for which the original scan and the Journey compactor agree.
pub fn removalSlots(request: PartyChangeRequest) ![8]u8 {
    var result = request.before;
    // The mapped cold ALL records all have single-cell type 1 at +80F5+2*CID.
    var count: usize = 0;
    var seen: [128]bool = @splat(false);
    for (result, 0..) |cid, slot| {
        if (cid == 0) continue;
        if (slot != count or slot >= 6 or profileId(cid) == null or cid >= seen.len or seen[cid]) return error.UnboundS2Formation;
        seen[cid] = true;
        count += 1;
    }
    if (!seen[1]) return error.UnboundS2Formation;
    switch (request.operation) {
        .compact => {}, // No holes, so the native compactor doesn't choose replacements.
        .dismiss_non_hero => {
            if (result[0] != 1) return error.UnboundS2Formation;
            @memset(result[1..], 0);
        },
        .leave => |cid| {
            if (cid == 1 or cid >= seen.len or !seen[cid]) return error.UnboundS2Formation;
            const i = std.mem.indexOfScalar(u8, &result, cid).?;
            if (count > 3 and i + 1 != count) return error.UnboundS2Formation;
            std.mem.copyForwards(u8, result[i .. count - 1], result[i + 1 .. count]);
            result[count - 1] = 0;
        },
    }
    return result;
}

fn dirToPsx(dir: field.Direction) u8 {
    return switch (dir) {
        .down => 0,
        .up => 1,
        .left => 2,
        .right => 3,
    };
}

fn psxToDir(code: u8) field.Direction {
    return switch (code & 3) {
        0 => .down,
        1 => .up,
        2 => .left,
        else => .right,
    };
}

fn hexNibble(c: u8) u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => 0,
    };
}

fn hexByteAt(hex: []const u8, byte_idx: usize) u8 {
    return (hexNibble(hex[byte_idx * 2]) << 4) | hexNibble(hex[byte_idx * 2 + 1]);
}

fn decodeHexBuf(hex: []const u8, out: []u8) usize {
    const n = @min(hex.len / 2, out.len);
    for (0..n) |i| {
        out[i] = hexByteAt(hex, i);
    }
    return n;
}

/// Character status at save+0x9e10, keyed by the event's u8 character ID.
/// This is not the separate bit-mask bank manipulated by 0x83/0x84.
pub const CharacterStatus = struct {
    flags: [128]u8 = @splat(0),
    first_selector: u8 = 0,
    second_selector: u8 = 0,
    // This byte belongs to the eight slots, not the characters occupying them.
    active_slot_mask: u8 = 0,

    /// BOOT state 25 clears the 128-byte bank, registers CID 1 and marks its
    /// real active slot. A selected-area preview cannot stand in for this seed.
    pub fn cold(slots: ?[8]u8) !CharacterStatus {
        const party = slots orelse return error.UnboundS2Party;
        if (!std.mem.eql(u8, &party, &.{ 1, 0, 0, 0, 0, 0, 0, 0 })) return error.UnboundS2Party;
        var self: CharacterStatus = .{};
        self.register(1);
        _ = self.write(1, 37, party);
        return self;
    }

    pub fn valid(self: CharacterStatus) bool {
        for ([_]u8{ self.first_selector, self.second_selector }) |cid| if (cid != 0 and cid != 49 and cid != 50 and cid != 72) return false;
        return self.first_selector != 0 or self.second_selector == 0;
    }

    fn slotBit(cid: u8, slots: [8]u8) u8 {
        const slot = std.mem.indexOfScalar(u8, &slots, cid) orelse return 0;
        return @as(u8, 1) << @intCast(slot);
    }

    // Two dispatch tables in SLUS_009.58 at 8006B394 and 8006B43C.
    // Modes that depend on the party must not guess when a native binding is missing.
    fn query(self: *const CharacterStatus, cid: u8, mode: u8, party: ?[8]u8) ?bool {
        if (cid >= self.flags.len) return null;
        const status = self.flags[cid];
        switch (mode) {
            1 => {
                if (status & 2 == 0) return false;
                const slots = party orelse return null;
                return cid == 0 or std.mem.indexOfScalar(u8, &slots, cid) == null;
            },
            4 => {
                if (status & 0x30 != 0 or status & 4 == 0) return false;
                const slots = party orelse return null;
                return std.mem.indexOfScalar(u8, &slots, cid) == null;
            },
            // Native mode 8 is true when the character's *first* slot is unmarked.
            // A known absent character contributes a zero mask and therefore passes.
            8 => return self.active_slot_mask & slotBit(cid, party orelse return null) == 0,
            9 => {
                const slots = party orelse return null;
                return std.mem.indexOfScalar(u8, &slots, cid) != null;
            },
            else => {},
        }
        const mask: u8 = switch (mode) {
            0 => 1,
            2 => 4,
            3 => 8,
            5 => 0x20,
            7 => 0x80,
            else => return null,
        };
        return self.flags[cid] & mask != 0;
    }

    fn write(self: *CharacterStatus, cid: u8, mode: u8, party: ?[8]u8) bool {
        if (cid >= self.flags.len) return false;
        const flags = &self.flags[cid];
        switch (mode) {
            30 => flags.* |= 1,
            31 => self.register(cid),
            32 => flags.* = (flags.* | 0x18) & 0xf9,
            33 => flags.* = (flags.* | 0x90) & 0xdd,
            35 => flags.* = (flags.* | 0x30) & 0xfd,
            36 => flags.* = (flags.* & 0xcf) | 2,
            37, 38 => {
                // SLUS_009.58 800728AC finds the first slot; 80072D2C/50 set/clear it.
                const bit = slotBit(cid, party orelse return false);
                if (mode == 37) self.active_slot_mask |= bit else self.active_slot_mask &= ~bit;
            },
            39 => if ((flags.* & 4) != 0) {
                flags.* |= 0x12;
            },
            40 => flags.* &= 0xef,
            else => {}, // read results ignored, or no native mutation.
        }
        return true;
    }

    fn register(self: *CharacterStatus, cid: u8) void {
        self.flags[cid] = (self.flags[cid] | 6) & ~@as(u8, 8);
        switch (cid) {
            49, 50, 72 => if (self.first_selector == 0) {
                self.first_selector = cid;
            } else {
                self.second_selector = cid;
            },
            else => {},
        }
    }
    /// Called only after the host commits the validated removal. The native
    /// clear-slot and swap routines (8007344C, 8007326C) clear departed bits
    /// and move marks with surviving members during compaction.
    fn reconcile(self: *CharacterStatus, before: [8]u8, after: [8]u8) void {
        var working = before;
        const marked = &self.active_slot_mask;
        for (&working, 0..) |*cid, i| {
            if (cid.* != 0 and std.mem.indexOfScalar(u8, &after, cid.*) == null) {
                cid.* = 0;
                marked.* &= ~(@as(u8, 1) << @intCast(i));
            }
        }
        for (after, 0..) |cid, i| {
            if (cid == 0 or working[i] == cid) continue;
            const source = std.mem.indexOfScalar(u8, &working, cid) orelse continue;
            const a = @as(u8, 1) << @intCast(i);
            const b = @as(u8, 1) << @intCast(source);
            if ((marked.* & a != 0) != (marked.* & b != 0)) marked.* ^= a | b;
            std.mem.swap(u8, &working[i], &working[source]);
        }
    }
};

// Capture settled field state only. No packet pointers, battle, transient
// program, or second party roster belong in the save.
pub const Checkpoint = struct {
    pub const Actor = struct { char_id: u16, x: i32, y: i32, facing: field.Direction, visible: bool, script_speed: ?u8 = null };
    // Non-null means a new port checkpoint positively observed *all* effect
    // slots empty and this current hero visibility. An older file cannot prove it.
    effect_hero_visible: ?bool = null,
    // The current port checkpoint, not retail memory card data. Missing on an
    // older save is unknown: never repopulate native actor speed from BOOT.
    hero_speed: ?u8 = null,
    reserved_single: bool = false,
    /// Only a settled port checkpoint from the direct-worker contract can
    /// retain a known motion prior. An older file is unknown, never idle.
    direct_quiet: bool = false,
    /// Port-only settled follow sample; absent means an older save has no
    /// camera evidence. No live pan, manual camera or original card is saved.
    camera_follow: ?CameraScroll = null,
    has_room_events: bool,
    actors: [max_actors]?Actor,
    story: [256]u8,
    event_flags: [256]u8,
    area_flags: [256]u8,
    recruit_flags: [128]u8,
    character_status: ?CharacterStatus,
    temp_flags: [256]u8,
    local_flags: u8,
    aux_flags: u8,
    last_choice: u8,
    s1_imported: bool = false,
    s1_gremio_alive: bool = false,
    s1_hero_name_buf: [32]u8 = @splat(0),
    s1_hero_name_len: u8 = 0,
    s1_castle_name_buf: [32]u8 = @splat(0),
    s1_castle_name_len: u8 = 0,
    hero_name_buf: [32]u8 = @splat(0),
    hero_name_len: u8 = 0,
    castle_name_buf: [32]u8 = @splat(0),
    castle_name_len: u8 = 0,
    army_name_buf: [32]u8 = @splat(0),
    army_name_len: u8 = 0,
    alias_hero_buf: [32]u8 = @splat(0),
    alias_hero_len: u8 = 0,
    alias_nanami_buf: [32]u8 = @splat(0),
    alias_nanami_len: u8 = 0,
    script_number: u32 = 0,
    castle_level: u8 = 0,
    weather_state: u8 = 0,
    played_movies_mask: u16 = 0,
    convoy: [2]?u16 = .{ null, null },
    timers: [20]EventTimer = @splat(.{}),

    pub fn validateFollow(self: *const Checkpoint, width: i32, height: i32, x: i32, y: i32) !void {
        if (self.camera_follow) |s| {
            if (width < 16 or width > 4096 or height < 16 or height > 4096 or !std.meta.eql(s, followScroll(width, height, x, y))) return error.InvalidSave;
        }
    }

    pub fn validate(self: *const Checkpoint, packet: *const Packet, room_id: []const u8) !void {
        if (self.effect_hero_visible != null and (packet.actor_effects == null or packet.effect_art == null or !self.has_room_events)) return error.InvalidSave;
        if (self.camera_follow != null and (packet.camera_pans == null or !self.has_room_events)) return error.InvalidSave;
        if (self.character_status) |status| if (!status.valid()) return error.InvalidSave;
        const room = packet.findRoom(room_id);
        if (self.has_room_events != (room != null)) return error.InvalidSave;
        if ((self.hero_speed != null or self.reserved_single) and (packet.actor_paths == null or room == null)) return error.InvalidSave;
        if (self.direct_quiet and (packet.actor_motion == null or room == null or room.?.region >= 11)) return error.InvalidSave;
        var typed: [max_actors]bool = @splat(false);
        var expected: [max_actors]?u16 = @splat(null);
        if (room) |r| for (r.actors) |a| {
            if (a.slot >= max_actors or expected[a.slot] != null) return error.InvalidSave;
            expected[a.slot] = a.char_id;
            // A2B does not test actor kind. The qualified writer can create
            // a known +3 even for a drawable which never accepts a walk.
            typed[a.slot] = if (a.native_motion) |m| m.kind == 1 or packet.actor_motion != null else false;
        };
        for (&self.actors, expected, typed) |a, e, character| {
            if (a) |actor| {
                if (actor.script_speed != null and (packet.actor_paths == null or !character)) return error.InvalidSave;
                if (e == null or e.? != actor.char_id or actor.x < -0x10000000 or actor.x > 0x10000000 or actor.y < -0x10000000 or actor.y > 0x10000000) return error.InvalidSave;
            } else if (e != null) return error.InvalidSave;
        }
    }
};

/// An A53 selector belongs to its physical area. The same number at A2A,
/// a duel or the staged callback is not an ordinary formation.
pub const BattleSite = struct {
    visit: u64,
    region: u8,
    area: u8,
    scene: u8,
    event: u16,
    pc: usize,
    mode: ?u8, // null for A2A
    selector: u8,
    war_return: ?struct { region: u8, area: u8, scene: u8, hx: u8, hy: u8 } = null,

    pub fn ordinary(s: BattleSite) bool {
        return s.mode == 1 and s.selector != 0 and s.selector != 0xf0 and s.war_return == null;
    }
};

pub const PendingBattle = struct {
    site: BattleSite,
    result: union(enum) {
        requested,
        other_route, // no duel, callback or war inherits a numbered formation
        missing_catalog,
        unknown_selector,
        incomplete_selector,
        needs_native_draw: u32, // descriptor offset, not a chosen ordinal
        held_ordinal: Pick,
        selected_source: Pick, // immutable data; never means battle has begun
    } = .requested,

    pub const Pick = struct { descriptor: u32, ordinal: u8, formation: ?u32 };
};

pub const State = struct {
    pub const StagedArea = struct { region: u8, area: u8 };
    packet: *const Packet,
    room_visit: u64 = 0,
    effect_asset: ?EffectAsset = null,
    effects: [max_actors]EffectSlot = @splat(.{}),
    effect_issue: u64 = 0,
    effect_hero_visible: ?bool = null,
    portable_stages: bool = false, // installed by a qualified package host, not a save flag
    unsaved_stage: bool = false, // typed bank state has no disk/legacy representation
    current_room: ?*const RoomEvents = null,
    // A dropped/unowned resident program may change scene positions, timers
    // or actor+10. A later direct worker cannot assume those are still idle.
    direct_quiet: bool = false,
    hero_speed: ?u8 = null,
    reserved_single: bool = false,
    actor_hold: ?anyerror = null,
    camera: Camera = .{},
    // Transient proof of the original eight physical +9465 slots, guests
    // included. Only qualified New Game seeds it; shared roster padding,
    // room actor projection and Checkpoint do not establish those bytes.
    party_origin_slots: ?[8]u8 = null,
    // The Bundle-owned dictionary survives restores; observed current values
    // do not. Never use a retail default in place of a missing saved name.
    name_table: ?*const NameRoster = null,
    current_names: names.Current = .{},
    // Per-field VM byte +9, NOT manager+9 used by A1F staging.
    face_override: ?u8 = null,
    character_status: ?CharacterStatus = null,
    // Keep unbound effects pending rather than continuing with fabricated state.
    // A port observation of native shared scratch, never original card data.
    // Other routines may use +12CA, so an unobserved owner invalidates
    // knowledge (null), not physical memory (zero). No module is invoked.
    program_args: program.Bank = program.unknown,
    party_args: ?Scratch = null,
    level_hold: ?anyerror = null,
    executing_level: ?*const program.levels.Site = null,
    level_wait: ?struct { visit: u64, fiber: u8, event: u16, pc: usize } = null,
    /// A diagnostic field cursor is not part of a checked save. Do not allow
    /// a snapshot to retain its numerical effects and drop its stream.
    unsaved_level_draws: bool = false,
    /// A physical party list is not evidence for the unformed numerical
    /// VARIA rows. Only cold Boot grants this independent negative witness.
    cold_unformed_varia: bool = false,
    program_hold: ?enum { unbound_write, unbound_callback } = null,
    program_caller: ?u8 = null,
    party_hold: ?PartyHold = null,
    story: [256]u8 = @splat(0),
    event_flags: [256]u8 = @splat(0),
    area_flags: [256]u8 = @splat(0),
    recruit_flags: [128]u8 = @splat(0),
    temp_flags: [256]u8 = @splat(0),
    local_flags: u8 = 0,
    aux_flags: u8 = 0,
    last_choice: u8 = 0,
    controls_locked: bool = false,
    actors: [max_actors]LiveActor = @splat(.{}),
    fibers: [max_fibers]Fiber = @splat(.{}),
    next_fork_generation: u64 = 0,
    active_dialogue: ?LiveDialogue = null,
    active_choice: ?LiveChoice = null,
    pending_warp: ?WarpRequest = null,
    staged_areas: [2]?StagedArea = .{ null, null },
    pending_bgm: ?u16 = null,
    pending_sfx: ?u16 = null,
    pending_battle: ?PendingBattle = null,
    pending_party_change: ?PartyChangeRequest = null,
    /// Suikoden II 2-slot non-combat entourage/convoy (e.g. Apple, Richmond, Sierra).
    convoy: [2]?u16 = .{ null, null },
    pending_service: ?ServiceRequest = null,
    pending_level_scale: ?PendingLevelScale = null,
    castle_level: u8 = 0,
    weather_state: u8 = 0,
    timers: [20]EventTimer = @splat(.{}),
    timer_subtick: u8 = 0,
    fade_mode: u8 = 0,
    fade_speed: u8 = 0,
    fade_target: u8 = 0,
    fade_alpha: u8 = 0,
    field_sound_param: u8 = 0,
    pending_movie: ?[]const u8 = null,
    played_movies_mask: u16 = 0,
    last_overlay_callback: ?[2]u8 = null,
    s1_imported: bool = false,
    s1_gremio_alive: bool = false,
    s1_hero_name_buf: [32]u8 = @splat(0),
    s1_hero_name_len: u8 = 0,
    s1_castle_name_buf: [32]u8 = @splat(0),
    s1_castle_name_len: u8 = 0,
    hero_name_buf: [32]u8 = @splat(0),
    hero_name_len: u8 = 0,
    castle_name_buf: [32]u8 = @splat(0),
    castle_name_len: u8 = 0,
    army_name_buf: [32]u8 = @splat(0),
    army_name_len: u8 = 0,
    alias_hero_buf: [32]u8 = @splat(0),
    alias_hero_len: u8 = 0,
    alias_nanami_buf: [32]u8 = @splat(0),
    alias_nanami_len: u8 = 0,
    script_number: u32 = 0,
    dialogue_buf: [2048]u8 = undefined,
    choice_bufs: [4][256]u8 = undefined,

    pub fn init(packet: *const Packet) State {
        return .{ .packet = packet };
    }

    fn copyNameSlot(buf: *[32]u8, len_out: *u8, name: []const u8) void {
        const take: usize = @min(name.len, buf.len);
        @memset(buf, 0);
        if (take > 0) @memcpy(buf[0..take], name[0..take]);
        len_out.* = @intCast(take);
    }

    pub fn applyS1Carryover(self: *State, hero_name: []const u8, castle_name: []const u8, full_108_stars: bool) void {
        self.s1_imported = true;
        self.s1_gremio_alive = full_108_stars;
        copyNameSlot(&self.s1_hero_name_buf, &self.s1_hero_name_len, hero_name);
        copyNameSlot(&self.s1_castle_name_buf, &self.s1_castle_name_len, castle_name);

        self.story[0x96] |= 0x02;
        if (full_108_stars) self.story[0x96] |= 0x04;
    }

    pub fn setHeroName(self: *State, name: []const u8) void {
        copyNameSlot(&self.hero_name_buf, &self.hero_name_len, name);
    }

    pub fn setCastleName(self: *State, name: []const u8) void {
        copyNameSlot(&self.castle_name_buf, &self.castle_name_len, name);
    }

    pub fn setArmyName(self: *State, name: []const u8) void {
        copyNameSlot(&self.army_name_buf, &self.army_name_len, name);
    }

    pub fn setUndercoverAliases(self: *State, hero_alias: []const u8, nanami_alias: []const u8) void {
        copyNameSlot(&self.alias_hero_buf, &self.alias_hero_len, hero_alias);
        copyNameSlot(&self.alias_nanami_buf, &self.alias_nanami_len, nanami_alias);
    }

    pub fn setStarRecruited(self: *State, idx: u8, recruited: bool) void {
        if (idx >= 108) return;
        if (recruited) {
            self.recruit_flags[idx] |= 1;
        } else {
            self.recruit_flags[idx] &= ~@as(u8, 1);
        }
    }

    pub fn tabletFlags(self: *const State) [108]u8 {
        var out: [108]u8 = @splat(0);
        for (0..108) |i| {
            if (self.recruit_flags[i] != 0) out[i] = 1;
        }
        out[8] |= 1;
        return out;
    }

    pub fn recruitedStarCount(self: *const State) u8 {
        const flags = self.tabletFlags();
        var n: u8 = 0;
        for (flags) |f| {
            if (f != 0) n += 1;
        }
        return n;
    }

    pub fn heroName(self: *const State) []const u8 {
        if (self.hero_name_len == 0) return "Riou";
        return self.hero_name_buf[0..self.hero_name_len];
    }

    pub fn castleName(self: *const State) []const u8 {
        if (self.castle_name_len == 0) return "Dunan";
        return self.castle_name_buf[0..self.castle_name_len];
    }

    pub fn armyName(self: *const State) []const u8 {
        if (self.army_name_len == 0) return "Allied";
        return self.army_name_buf[0..self.army_name_len];
    }

    pub fn heroAlias(self: *const State) []const u8 {
        if (self.alias_hero_len == 0) return "Pete";
        return self.alias_hero_buf[0..self.alias_hero_len];
    }

    pub fn nanamiAlias(self: *const State) []const u8 {
        if (self.alias_nanami_len == 0) return "Beth";
        return self.alias_nanami_buf[0..self.alias_nanami_len];
    }

    pub fn heroInitial(self: *const State) []const u8 {
        const name = self.heroName();
        if (name.len == 0) return "R";
        const seq_len = std.unicode.utf8ByteSequenceLength(name[0]) catch return name[0..1];
        if (seq_len > name.len) return name[0..1];
        _ = std.unicode.utf8Decode(name[0..seq_len]) catch return name[0..1];
        return name[0..seq_len];
    }

    pub fn s1HeroName(self: *const State) []const u8 {
        if (self.s1_hero_name_len == 0) return "McDohl";
        return self.s1_hero_name_buf[0..self.s1_hero_name_len];
    }

    pub fn s1CastleName(self: *const State) []const u8 {
        if (self.s1_castle_name_len == 0) return "Toran";
        return self.s1_castle_name_buf[0..self.s1_castle_name_len];
    }

    fn expandTokensInto(self: *const State, raw: []const u8, out: []u8) []const u8 {
        if (std.mem.indexOfScalar(u8, raw, '{') == null) return raw;
        var num_buf: [16]u8 = undefined;
        const Token = struct { pat: []const u8, repl: []const u8 };
        const num_str = std.fmt.bufPrint(&num_buf, "{d}", .{self.script_number}) catch "0";
        const hero = self.heroName();
        const tokens = [_]Token{
            .{ .pat = "{hero}", .repl = hero },
            .{ .pat = "{name:1}", .repl = self.castleName() },
            .{ .pat = "{name:2}", .repl = self.armyName() },
            .{ .pat = "{name:3}", .repl = num_str },
            .{ .pat = "{name:4}", .repl = self.heroAlias() },
            .{ .pat = "{name:5}", .repl = self.nanamiAlias() },
            .{ .pat = "{name:10}", .repl = self.s1HeroName() },
            .{ .pat = "{name:11}", .repl = self.s1CastleName() },
            .{ .pat = "{name:12}", .repl = self.heroInitial() },
            .{ .pat = "{name:13}", .repl = hero },
            .{ .pat = "{name:242}", .repl = "" },
        };
        var written: usize = 0;
        var pos: usize = 0;
        while (pos < raw.len) {
            if (raw[pos] == '{') {
                var matched = false;
                for (tokens) |tok| {
                    if (pos + tok.pat.len <= raw.len and std.mem.eql(u8, raw[pos .. pos + tok.pat.len], tok.pat)) {
                        const take = @min(tok.repl.len, out.len - written);
                        if (take > 0) {
                            @memcpy(out[written .. written + take], tok.repl[0..take]);
                            written += take;
                        }
                        pos += tok.pat.len;
                        matched = true;
                        break;
                    }
                }
                if (matched) continue;
            }
            if (written >= out.len) break;
            out[written] = raw[pos];
            written += 1;
            pos += 1;
        }
        return out[0..written];
    }

    fn expandDialogueTokens(self: *State, raw: []const u8) []const u8 {
        return self.expandTokensInto(raw, &self.dialogue_buf);
    }

    pub fn bindColdNames(self: *State, claim: names.Claim, roster: *const NameRoster, choice: ?[]const u8) !void {
        if (self.room_visit != 0 or self.current_room != null or self.name_table != null)
            return error.StaleS2ColdActorNames;
        try claim.bind(roster);
        self.name_table = roster;
        self.current_names = names.Current.init(choice);
    }
    pub fn currentName(self: *const State, cid: u16) ?names.Sample {
        return self.current_names.lookup(self.name_table orelse return null, cid);
    }
    pub fn currentFaceSource(self: *const State, cid: u16) program.party_faces.Resolution {
        const room = self.current_room orelse return .unknown;
        const table = self.packet.facesFor(room) orelse return .unknown;
        // The actual resident PLAY pointers are not the saved party slots.
        return program.party_faces.resolve(self.face_override, table.*, null, cid);
    }

    pub fn invalidatePartyOrigin(self: *State) void {
        self.party_origin_slots = null;
        self.cold_unformed_varia = false;
        self.current_names.invalidate();
        self.face_override = null;
    }

    /// The original site of this still-held fiber, never a chosen module,
    /// role/effect, completed callback, or permission to advance/save.
    pub fn pendingProgram(self: *const State) ?*const program.calls.Call {
        if (self.program_hold != .unbound_callback) return null;
        const reg = if (self.packet.program_calls) |*v| v else return null;
        const room = self.current_room orelse return null;
        const index = self.program_caller orelse return null;
        if (index >= self.fibers.len or self.packet.findRoom(room.room_id) != room) return null;
        const f = &self.fibers[index];
        if (!f.active or f.event_index >= room.events.len or !std.mem.eql(u8, room.events[f.event_index].script_hex, f.script_hex)) return null;
        const c = reg.at(room.room_id, f.event_index, f.pc) orelse return null;
        return if (c.matches(f.script_hex)) c else null;
    }

    /// Matches 80093754 (event pump) before 93798/937A8 (hero/follow).
    /// A room change, busy menu or missing source camera may not donate
    /// hero coordinates to the previous visit or a manually locked pan.
    pub fn afterFieldFollow(self: *State, visit: u64, sample: ?FieldView) void {
        if (self.room_visit != visit or self.camera.mode != .follow or self.camera.unbound_writer) return;
        const room = self.current_room orelse return;
        self.camera.position = if (sample) |s| (if (std.mem.eql(u8, s.room_id, room.room_id)) s.scroll else null) else null;
        self.camera.override = false;
    }
    pub fn cameraScroll(self: *const State) ?CameraScroll {
        return if (self.camera.override or self.camera.mode == .manual) self.camera.position else null;
    }
    pub fn takeSfx(self: *State) ?u16 {
        const sfx = self.pending_sfx;
        self.pending_sfx = null;
        return sfx;
    }

    pub fn takeMovie(self: *State) ?[]const u8 {
        const m = self.pending_movie;
        self.pending_movie = null;
        return m;
    }

    pub fn requestMidGameMovie(self: *State, selector: u8) bool {
        if (midGameMovieName(selector)) |name| {
            const bit: u16 = if (selector < 16) (@as(u16, 1) << @intCast(selector)) else 0;
            self.played_movies_mask |= bit;
            self.pending_movie = name;
            return true;
        }
        return false;
    }

    /// Maps key S2 story cutscene rooms to their canonical `CDROM/300_MOVI/` FMV selector.
    /// Fires at most once per campaign via `played_movies_mask`.
    pub fn maybeTriggerCutsceneMovie(self: *State, room_id: []const u8) bool {
        const selector: ?u8 = if (std.mem.eql(u8, room_id, "va11_room_0"))
            0 // DEMO1: Sindar Ruins / Rune of Beginning
        else if (std.mem.eql(u8, room_id, "vd01_room_0"))
            1 // DEMO2: Muse / Highland invasion
        else if (std.mem.eql(u8, room_id, "vk01_room_0"))
            2 // DEMO3: HQ Castle Founding
        else if (std.mem.eql(u8, room_id, "vg01_room_0"))
            3 // DEMO5: Greenhill / Luca Blight arc
        else if (std.mem.eql(u8, room_id, "vj01_room_0"))
            4 // DEMO6: Matilda / Late war
        else if (std.mem.eql(u8, room_id, "vj17_room_0"))
            8 // ROCK: Rockaxe Castle siege
        else if (std.mem.eql(u8, room_id, "vc20_room_0"))
            5 // BOSS0: Beast Rune awakening
        else
            null;
        const sel = selector orelse return false;
        const bit: u16 = @as(u16, 1) << @intCast(sel);
        if ((self.played_movies_mask & bit) != 0) return false;
        return self.requestMidGameMovie(sel);
    }

    fn advanceVisualEffects(self: *State) void {
        const step: u8 = @max(@as(u8, 4), self.fade_speed *| 4);
        switch (self.fade_mode) {
            1, 3 => { // Fade in (toward transparent 0)
                if (self.fade_alpha > step) {
                    self.fade_alpha -= step;
                } else {
                    self.fade_alpha = 0;
                    self.fade_mode = 0;
                }
            },
            2, 4 => { // Fade out (toward target alpha)
                const goal: u8 = if (self.fade_target == 0) 255 else self.fade_target;
                if (self.fade_alpha < goal) {
                    self.fade_alpha = @min(goal, self.fade_alpha +| step);
                }
            },
            else => {},
        }
        for (&self.actors) |*a| {
            if (a.emote_ticks > 0) {
                a.emote_ticks -= 1;
                if (a.emote_ticks == 0) {
                    a.emote_id = 0;
                    a.emote_mirrored = false;
                }
            }
        }
    }

    pub fn takeLevelScale(self: *State) ?PendingLevelScale {
        const scale = self.pending_level_scale;
        self.pending_level_scale = null;
        return scale;
    }

    pub fn setCastleLevel(self: *State, level: u8) void {
        self.castle_level = level;
    }

    pub fn advanceTimerSeconds(self: *State, seconds: u16) void {
        for (&self.timers) |*timer| {
            if (timer.active) timer.elapsed_sec +|= seconds;
        }
    }

    pub fn setConvoy(self: *State, slot: u1, char_id: ?u16) void {
        self.convoy[slot] = char_id;
    }

    pub fn hasConvoyMember(self: *const State, char_id: u16) bool {
        return self.convoy[0] == char_id or self.convoy[1] == char_id;
    }

    pub fn clearConvoy(self: *State) void {
        self.convoy = .{ null, null };
    }

    pub fn hasActiveModal(self: *const State) bool {
        for (&self.fibers) |*f| if (f.active and ((f.trigger_mask & 3 != 0 and f.actor_hold != null) or
            (f.actor_path != null and f.actor_path.?.site.slot == @as(?u8, 0)))) return true;
        for (self.fibers) |f| if (f.active and f.trigger_mask & 3 != 0 and f.camera_block != null) return true;
        for (self.fibers) |f| if (f.active and f.trigger_mask & 3 != 0 and (f.stage_token != null or f.stage_block != null)) return true;
        return self.active_dialogue != null or self.active_choice != null or self.controls_locked or self.level_hold != null or self.program_hold != null or self.party_hold != null or self.pending_party_change != null or self.pending_battle != null;
    }

    pub fn enterRoom(self: *State, room_id: []const u8) void {
        self.enterRoomAt(room_id, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    }

    pub fn enterRoomAt(self: *State, room_id: []const u8, input: TickInput) void {
        if (self.level_hold != null or self.program_hold != null or self.pending_battle != null) return; // a held field request owns this visit
        self.bindRoom(room_id);
        if (self.current_room == null) return;
        if (self.packet.camera_pans != null) {
            self.camera.mode = .follow;
            self.afterFieldFollow(self.room_visit, input.entry_view);
        }
        // 80092D54 initializes the field slot count to one; 80092FE8
        // -> 800957D4 puts speed four in the new player field actor.
        if (self.packet.actor_paths != null) if (input.actor_port) |p| if (p.current(self.current_room.?) != null) {
            // 800956D0..9572C clears attachment+4C; after initializing the
            // reserved slots, 8009300C..18 enables the canonical field hero.
            // 80092D64 initializes the new VM's portrait override, before
            // room-init fibers. The current area is independently bound.
            if (self.name_table != null and self.packet.facesFor(self.current_room.?) != null)
                self.face_override = 0xff;
            if (self.effectMaterial() != null) self.effect_hero_visible = true;
            self.direct_quiet = self.packet.actor_motion != null and self.current_room.?.region < 11;
            self.hero_speed = 4;
            self.reserved_single = true;
        };
        self.scanTriggers(0x02, input);
        self.pumpFibers(0x02, input);
    }

    fn bindRoom(self: *State, room_id: []const u8) void {
        const destination = self.packet.findRoom(room_id);
        if (destination) |dest| {
            if (dest.encounter_gate != @as(?u16, 0)) self.cold_unformed_varia = false;
            if (dest.region >= 11) self.invalidatePartyOrigin();
            if (self.current_room) |prior| {
                if (prior.region != dest.region or prior.area != dest.area) self.invalidatePartyOrigin();
            }
        } else self.invalidatePartyOrigin();
        self.room_visit +%= 1;
        self.face_override = null;
        self.camera = .{};
        self.party_args = null;
        self.program_args = program.unknown; // change of scope, not a native zero fill
        self.program_hold = null;
        self.program_caller = null;
        self.level_hold = null;
        self.level_wait = null;
        // Native scene release 80095294..52C4 frees the old actor attachments.
        self.effects = @splat(.{});
        self.effect_hero_visible = null;
        self.actor_hold = null;
        self.direct_quiet = false;
        self.hero_speed = null;
        self.reserved_single = false;
        self.party_hold = null;
        self.local_flags = 0;
        self.controls_locked = false;
        self.active_dialogue = null;
        self.active_choice = null;
        self.pending_warp = null;
        self.pending_bgm = null;
        self.pending_battle = null;
        self.pending_party_change = null;
        self.pending_service = null;
        self.fibers = @splat(.{});
        self.actors = @splat(.{});
        self.current_room = destination;
        const room = self.current_room orelse return;
        for (room.actors) |init_actor| {
            if (init_actor.slot >= max_actors) continue;
            self.actors[init_actor.slot] = .{
                .present = true,
                .visible = init_actor.visible,
                .slot = init_actor.slot,
                .char_id = init_actor.char_id,
                .name = init_actor.name,
                .x = init_actor.x,
                .y = init_actor.y,
                .facing = if (init_actor.native_motion) |m| (if (m.facing) |d| psxToDir(d) else init_actor.facing) else init_actor.facing,
                .direct_flags = if (init_actor.native_motion) |m| m.direct_flags else null,
                .kind = if (init_actor.native_motion) |m| m.kind else null,
                .script_speed = if (init_actor.native_motion) |m| (if (m.kind == 1) m.speed else null) else null,
                .sprite = init_actor.sprite,
                .portrait = init_actor.portrait,
            };
        }
    }

    pub fn checkpoint(self: *const State, room_id: []const u8) !Checkpoint {
        // No part of +12CA is in the native card payload [80AE,9FFE).
        // Refuse a snapshot that would silently discard an observed prefix.
        if (self.camera.mode == .manual or self.camera.override or self.camera.unbound_writer) return error.GameBusy;
        if (self.unsaved_level_draws or self.level_hold != null or self.unsaved_stage or self.program_hold != null or self.party_args != null or !std.meta.eql(self.program_args, program.unknown)) return error.GameBusy;
        if (self.current_room != self.packet.findRoom(room_id)) return error.InvalidSave;
        if (self.hasActiveModal() or self.pending_warp != null or self.pending_bgm != null or
            self.pending_battle != null or self.pending_service != null) return error.GameBusy;
        for (&self.effects) |*slot| if (slot.handle != null or slot.playback != null) return error.GameBusy;
        for (&self.fibers) |f| if (f.active) return error.GameBusy;
        var actors: [max_actors]?Checkpoint.Actor = @splat(null);
        for (&self.actors, &actors, 0..) |a, *out, slot| if (a.present and slot >= 8) {
            out.* = .{ .char_id = a.char_id, .x = a.x, .y = a.y, .facing = a.facing, .visible = a.visible, .script_speed = a.script_speed };
        };
        return .{ .direct_quiet = self.direct_quiet, .effect_hero_visible = self.effect_hero_visible, .hero_speed = self.hero_speed, .reserved_single = self.reserved_single, .camera_follow = if (self.camera.mode == .follow) self.camera.position else null, .has_room_events = self.current_room != null, .actors = actors, .story = self.story, .event_flags = self.event_flags, .area_flags = self.area_flags, .recruit_flags = self.recruit_flags, .character_status = self.character_status, .temp_flags = self.temp_flags, .local_flags = self.local_flags, .aux_flags = self.aux_flags, .last_choice = self.last_choice, .s1_imported = self.s1_imported, .s1_gremio_alive = self.s1_gremio_alive, .s1_hero_name_buf = self.s1_hero_name_buf, .s1_hero_name_len = self.s1_hero_name_len, .s1_castle_name_buf = self.s1_castle_name_buf, .s1_castle_name_len = self.s1_castle_name_len, .hero_name_buf = self.hero_name_buf, .hero_name_len = self.hero_name_len, .castle_name_buf = self.castle_name_buf, .castle_name_len = self.castle_name_len, .army_name_buf = self.army_name_buf, .army_name_len = self.army_name_len, .alias_hero_buf = self.alias_hero_buf, .alias_hero_len = self.alias_hero_len, .alias_nanami_buf = self.alias_nanami_buf, .alias_nanami_len = self.alias_nanami_len, .script_number = self.script_number, .castle_level = self.castle_level, .weather_state = self.weather_state, .played_movies_mask = self.played_movies_mask, .convoy = self.convoy, .timers = self.timers };
    }

    pub fn restoreCheckpoint(self: *State, room_id: []const u8, saved: *const Checkpoint) !void {
        try saved.validate(self.packet, room_id);
        const packet = self.packet;
        const previous_visit = self.room_visit;
        self.* = .{ .packet = packet, .name_table = self.name_table, .room_visit = previous_visit, .effect_issue = self.effect_issue, .effect_asset = self.effect_asset, .portable_stages = self.portable_stages, .story = saved.story, .event_flags = saved.event_flags, .area_flags = saved.area_flags, .recruit_flags = saved.recruit_flags, .character_status = saved.character_status, .temp_flags = saved.temp_flags, .aux_flags = saved.aux_flags, .last_choice = saved.last_choice, .s1_imported = saved.s1_imported, .s1_gremio_alive = saved.s1_gremio_alive, .s1_hero_name_buf = saved.s1_hero_name_buf, .s1_hero_name_len = saved.s1_hero_name_len, .s1_castle_name_buf = saved.s1_castle_name_buf, .s1_castle_name_len = saved.s1_castle_name_len, .hero_name_buf = saved.hero_name_buf, .hero_name_len = saved.hero_name_len, .castle_name_buf = saved.castle_name_buf, .castle_name_len = saved.castle_name_len, .army_name_buf = saved.army_name_buf, .army_name_len = saved.army_name_len, .alias_hero_buf = saved.alias_hero_buf, .alias_hero_len = saved.alias_hero_len, .alias_nanami_buf = saved.alias_nanami_buf, .alias_nanami_len = saved.alias_nanami_len, .script_number = saved.script_number, .castle_level = saved.castle_level, .weather_state = saved.weather_state, .played_movies_mask = saved.played_movies_mask, .convoy = saved.convoy, .timers = saved.timers };
        // The full State reset above also intentionally drops the live-only
        // physical occupancy witness even when restoring into the same room.
        self.bindRoom(room_id); // invalidate earlier diagnostic leases; do not run room-entry events
        self.effect_hero_visible = if (self.effectMaterial() != null) saved.effect_hero_visible else null;
        self.direct_quiet = saved.direct_quiet;
        self.hero_speed = saved.hero_speed;
        self.reserved_single = saved.reserved_single;
        if (saved.camera_follow) |scroll| self.camera = .{ .mode = .follow, .position = scroll };
        self.local_flags = saved.local_flags;
        for (&self.actors, &saved.actors) |*actor, entry| if (entry) |a| {
            actor.x = a.x;
            actor.y = a.y;
            actor.facing = a.facing;
            actor.visible = a.visible;
            actor.script_speed = a.script_speed;
        };
    }

    /// Retain no values here: the single shared bank is the only authority.
    /// The first four bytes are known across at most one qualified ordinary
    /// field frame, otherwise ordinary per-frame expiry is unchanged.
    pub fn expirePartyArgs(self: *State) void {
        if (self.party_args != null) self.program_args = program.unknown;
        self.party_args = null;
    }
    fn plainPartyFrame(self: *const State) bool {
        const room = self.current_room orelse return false;
        // 80093B14's scene+2 zero bypasses the encounter/stat owner.
        if (room.encounter_gate != @as(?u16, 0) or self.active_choice != null or self.active_dialogue != null or
            self.pending_service != null or self.pending_warp != null or self.pending_battle != null or
            self.pending_party_change != null or self.actor_hold != null or self.party_hold != null or self.camera.unbound_writer) return false;
        for (self.effects) |fx| if (fx.handle != null) return false;
        return true;
    }
    fn partyArgSource(self: *const State, fi: u8, writer: *const program.Write, input: TickInput) ?Scratch {
        const stage = input.stage orelse return null;
        const take = stage.scratch orelse return null;
        const room = self.current_room orelse return null;
        const reg = if (self.packet.program_calls) |*v| v else return null;
        if (reg.party_in == null or !self.portable_stages or !self.plainPartyFrame() or writer.encoding != .bytes or writer.values_hex.len != 8 or
            self.fibers[fi].native_child != null or self.fibers[fi].event_index != writer.event) return null;
        const call = reg.at(room.room_id, writer.event, @intCast(writer.after())) orelse return null;
        if (call.mode != 0 or !call.matches(self.fibers[fi].script_hex)) return null;
        const stamp = take(stage.owner, self, call) orelse return null;
        return .{ .vm = self, .fiber = fi, .writer = writer, .call = call, .stage = stamp, .phase = .written };
    }
    fn stillAdjacent(self: *const State, s: Scratch) bool {
        if (s.vm != self or self.room_visit != s.stage.visit or !self.plainPartyFrame()) return false;
        const f = &self.fibers[s.fiber];
        return f.active and f.native_child == null and f.event_index == s.writer.event and f.pc == s.writer.after() and
            f.pc == s.call.pc and s.call.matches(f.script_hex);
    }
    /// Called only after the actual ordinary Journey field step returns; a
    /// VM tick alone or a modal/update on a different host cannot issue it.
    pub fn finishPartyArgFrame(self: *State, visit: u64) void {
        if (self.party_args) |*s| {
            if (s.phase == .at_call) return;
            if (s.phase != .written or self.room_visit != visit or !self.stillAdjacent(s.*)) {
                self.expirePartyArgs();
                return;
            }
            s.phase = .sealed;
        }
    }
    pub fn partyArgsOwned(self: *const State, call: *const program.calls.Call, stage: ScratchStage, fi: u8) bool {
        const s = self.party_args orelse return false;
        return s.phase == .at_call and s.call == call and s.fiber == fi and self.stillAdjacent(s) and std.meta.eql(s.stage, stage);
    }
    fn nextPartyArgFrame(self: *State, input: TickInput) bool {
        const s = if (self.party_args) |*v| v else return false;
        const stage = input.stage orelse return false;
        const take = stage.scratch orelse return false;
        const stamp = take(stage.owner, self, s.call) orelse return false;
        if (s.phase != .sealed or !self.stillAdjacent(s.*) or !std.meta.eql(stamp, s.stage)) return false;
        s.phase = .next_frame;
        return true;
    }
    /// Limit intervening actor operations to a currently bound ordinary
    /// grounded wait/speed/cardinal path. Its failure revokes the carry.
    fn quietPartyPath(self: *const State, room: *const RoomEvents, fi: u8, pc: usize, input: TickInput) bool {
        if (self.party_args == null or self.packet.actor_paths == null or input.actor_port == null or
            input.actor_port.?.current(room) == null) return false;
        const f = &self.fibers[fi];
        if (f.native_child != null or f.child_of != null or f.actor_hold != null) return false;
        const site = paths.lookup(self.packet.actor_paths.?, room.room_id, f.event_index, pc) orelse return false;
        if (site.body != .path or !site.matches(f.script_hex, room.room_id, f.event_index, pc)) return false;
        const target = site.slot orelse return false;
        if (target < 8 or target >= self.actors.len or self.actors[target].kind != 1) return false;
        const path = site.body.path;
        for (0..path.count()) |j| {
            const step = path.step(j) orelse return false;
            if (step.command > 5 or !step.hosted(target)) return false;
        }
        return true;
    }

    pub fn tick(self: *State, input: TickInput) void {
        if (self.current_room == null or self.program_hold != null or self.party_hold != null or self.pending_party_change != null or self.pending_battle != null) return;
        self.timer_subtick += 1;
        if (self.timer_subtick >= 60) {
            self.timer_subtick = 0;
            self.advanceTimerSeconds(1);
        }
        self.advanceVisualEffects();

        // A blocked floor owns this exact PC. Only retry that caller before
        // scanning any new events or advancing other fibers. Preserve the
        // source wait instead of consuming a script tail when no cursor exists.
        if (self.level_wait) |w| {
            const f = &self.fibers[w.fiber];
            if (w.visit != self.room_visit or !f.active or f.event_index != w.event or f.pc != w.pc or f.peekByte(w.pc) != 0x73) return;
            self.level_wait = null;
            self.level_hold = null;
            self.pumpFrom(self.current_room.?, f.trigger_mask, input, w.fiber);
            return;
        }

        // Native events issue velocities first. The separately owned field tail
        // moves each physical actor once after the VM, including a modal wait.
        defer if (self.packet.actor_paths != null) {
            self.afterScriptedActors(input);
            self.afterActorEffects(input); // 800937B8 after live actor position work
        };
        // A new host frame may have run a native stat/UI owner. This is
        // evidence expiry, not an assertion that RAM was cleared. Adjacent
        // instructions in the same dispatch still share the exact prefix.
        if (!self.nextPartyArgFrame(input)) {
            self.expirePartyArgs();
            self.program_args = program.unknown;
        }

        // 1. Handle active VM choice menu navigation & confirmation (`op 0x28`).
        if (self.active_choice) |*choice| {
            if (choice.nav_cooldown > 0) {
                if (input.direction == null) choice.nav_cooldown = 0 else choice.nav_cooldown -= 1;
            } else if (input.direction) |dir| {
                if (choice.count > 1) {
                    if (dir == .up or dir == .left) {
                        choice.cursor = if (choice.cursor == 0) choice.count - 1 else choice.cursor - 1;
                        choice.nav_cooldown = 10;
                    } else if (dir == .down or dir == .right) {
                        choice.cursor = (choice.cursor + 1) % choice.count;
                        choice.nav_cooldown = 10;
                    }
                }
            }
            if (input.action) {
                self.last_choice = choice.cursor;
                self.active_choice = null;
            } else if (input.cancel and choice.count > 0) {
                self.last_choice = choice.count - 1;
                self.active_choice = null;
            }
            return;
        }

        // 2. Handle active VM dialogue pagination & confirmation.
        if (self.active_dialogue) |*dlg| {
            if (input.action or input.cancel) {
                if (!dlg.reveal_complete and dlg.revealedLength(input.scene_ticks) < dlg.text.len and !input.cancel) {
                    dlg.reveal_complete = true;
                } else if (!dlg.advancePage(input.scene_ticks)) {
                    const owner = dlg.owner_fiber;
                    self.active_dialogue = null;
                    // Match `0x8009DD50`: if the owning fiber now sits on `0xFF 0xFE`, terminate it immediately.
                    if (owner < max_fibers) {
                        var f = &self.fibers[owner];
                        if (f.active and f.peekByte(f.pc) == 0xFF and f.peekByte(f.pc + 1) == 0xFE) {
                            f.pc += 2;
                            f.active = false;
                        }
                    }
                }
            }
            return;
        }

        // 2. Scan active room triggers (`0x01` normal/step/talk + `0x80` parallel).
        self.scanTriggers(0x01, input);
        self.scanTriggers(0x80, input);

        // 3. Pump active fibers (`0x01 | 0x80`).
        self.pumpFibers(0x81, input);
    }

    pub fn takeWarp(self: *State) ?WarpRequest {
        const w = self.pending_warp;
        self.pending_warp = null;
        return w;
    }

    pub fn takeBgm(self: *State) ?u16 {
        const b = self.pending_bgm;
        self.pending_bgm = null;
        return b;
    }

    pub fn finishPartyRemoval(self: *State, before: [8]u8, after: [8]u8) void {
        self.invalidatePartyOrigin();
        std.debug.assert(std.mem.eql(u8, &self.pending_party_change.?.before, &before));
        if (self.character_status) |*status| status.reconcile(before, after);
        self.pending_party_change = null;
    }
    fn holdParty(self: *State, domain: PartyHold) bool {
        self.party_hold = domain;
        return false;
    }

    pub fn takeService(self: *State) ?ServiceRequest {
        const s = self.pending_service;
        self.pending_service = null;
        return s;
    }

    pub fn evaluatePredicate(self: *State, pred_hex: []const u8, input: TickInput) bool {
        const room = self.current_room orelse return false;
        var pred_buf: [512]u8 = undefined;
        const plen = decodeHexBuf(pred_hex, &pred_buf);
        var talker: u8 = 0;
        return self.evalPredicate(room, pred_buf[0..plen], input, &talker);
    }

    fn evalPredicate(self: *State, room: *const RoomEvents, pred: []const u8, input: TickInput, out_talker: *u8) bool {
        out_talker.* = 0xFF;
        const psx_hx: i32 = @divFloor(input.hero_x + room.crop_x, 8);
        const psx_hy: i32 = @divFloor(input.hero_y, 8);
        const psx_dir: u8 = dirToPsx(input.hero_facing);

        var pos: usize = 0;
        while (pos < pred.len) {
            const op = pred[pos];
            if (op == 0xFF) return true;
            if (self.party_args != null) switch (op) {
                // Only the tested coordinate/facing and plain field bits.
                0...4, 6, 7, 9 => {},
                5 => if (input.action) self.expirePartyArgs(),
                else => self.expirePartyArgs(),
            };
            const n_args = predicateOperandLen(op);
            if (pos + 1 + n_args > pred.len) return false;
            const args = pred[pos + 1 .. pos + 1 + n_args];
            pos += 1 + n_args;

            switch (op) {
                0x00 => {},
                0x01 => { // Hero X half-cell in [lo, hi]
                    if (psx_hx < args[0] or psx_hx > args[1]) return false;
                },
                0x02 => { // Hero Y half-cell in [lo, hi]
                    if (psx_hy < args[0] or psx_hy > args[1]) return false;
                },
                0x03 => { // story[idx] & mask != 0
                    if ((self.story[args[0]] & args[1]) == 0) return false;
                },
                0x04 => { // story[idx] & mask == 0
                    if ((self.story[args[0]] & args[1]) != 0) return false;
                },
                0x05 => { // Hero confirms facing actor slot
                    if (!input.action) return false;
                    const slot = args[0];
                    if (slot >= max_actors) return false;
                    const actor = self.actors[slot];
                    if (!actor.present or !actor.visible) return false;
                    const ax = actor.x - room.crop_x;
                    const ay = actor.y;
                    const dx: i32 = switch (input.hero_facing) {
                        .left => -16,
                        .right => 16,
                        else => 0,
                    };
                    const dy: i32 = switch (input.hero_facing) {
                        .up => -16,
                        .down => 16,
                        else => 0,
                    };
                    if (@abs((input.hero_x + dx) - ax) > 16 or @abs((input.hero_y + dy) - ay) > 16) return false;
                    out_talker.* = slot;
                },
                0x06 => { // local_flags & mask != 0
                    if ((self.local_flags & args[0]) == 0) return false;
                },
                0x07 => { // local_flags & mask == 0
                    if ((self.local_flags & args[0]) != 0) return false;
                },
                0x09 => { // Hero facing direction
                    if (psx_dir != args[0]) return false;
                },
                0x0A => { // Hero X >= val
                    if (psx_hx < args[0]) return false;
                },
                0x0B => { // Hero Y >= val
                    if (psx_hy < args[0]) return false;
                },
                0x0C => { // Hero X <= val
                    if (psx_hx > args[0]) return false;
                },
                0x0D => { // Hero Y <= val
                    if (psx_hy > args[0]) return false;
                },
                0x0E => { // Actor X half-cell in [lo, hi] (`SLUS_009.58 @ 0x8009D268`)
                    const slot = args[0];
                    if (slot >= max_actors or !self.actors[slot].present) return false;
                    const ax_hx = @divTrunc(self.actors[slot].x, 8);
                    if (ax_hx < args[1] or ax_hx > args[2]) return false;
                },
                0x0F => { // Actor Y half-cell in [lo, hi] (`SLUS_009.58 @ 0x8009D2B4`)
                    const slot = args[0];
                    if (slot >= max_actors or !self.actors[slot].present) return false;
                    const ay_hy = @divTrunc(self.actors[slot].y, 8);
                    if (ay_hy < args[1] or ay_hy > args[2]) return false;
                },
                0x10 => { // Active party/guest slot membership (`SLUS_009.58 @ 0x8009D334 -> 0x80072F24`)
                    const slots = input.party_slots orelse return false;
                    const cid = args[1];
                    const in_party = cid != 0 and std.mem.indexOfScalar(u8, &slots, cid) != null;
                    if (args[0] == 1) {
                        if (!in_party) return false;
                    } else {
                        if (in_party) return false;
                    }
                },
                0x11 => return false, // Always false (`SLUS_009.58 @ 0x8009DB60`)
                0x12 => { // Potch threshold in 100-bit units (`SLUS_009.58 @ 0x8009D36C -> 0x80072E58`)
                    const threshold: u32 = @as(u32, args[1]) * 100;
                    const enough = input.potch >= threshold;
                    if (args[0] == 1) {
                        if (!enough) return false;
                    } else {
                        if (enough) return false;
                    }
                },
                0x13 => { // aux_flags & mask != 0
                    if ((self.aux_flags & args[0]) == 0) return false;
                },
                0x14 => { // aux_flags & mask == 0
                    if ((self.aux_flags & args[0]) != 0) return false;
                },
                0x16 => { // Hero facing != dir (`SLUS_009.58 @ 0x8009D4F0`)
                    if (psx_dir == args[0]) return false;
                },
                0x17, 0x18 => {
                    const status = self.character_status orelse return false;
                    const result = status.query(args[0], args[1], input.party_slots) orelse return false;
                    if (result != (op == 0x17)) return false;
                },
                0x1A => { // Item-in-bag / storage count (`SLUS_009.58 @ 0x8009D5B0`: cmp_mode, cat_hi, item_idx, count, skip_storage)
                    const cat: u8 = args[1] >> 4;
                    const item_idx: u8 = args[2];
                    const threshold: u32 = args[3];
                    const include_storage = args[4] != 1;
                    var total: u32 = 0;
                    for (input.bag) |entry| {
                        if (entry.category == cat and entry.index == item_idx) total += entry.qty;
                    }
                    if (include_storage) {
                        for (input.storage) |entry| {
                            if (entry.category == cat and entry.index == item_idx) total += entry.qty;
                        }
                    }
                    if (args[0] == 0) {
                        if (total < threshold) return false;
                    } else {
                        if (total >= threshold) return false;
                    }
                },
                0x1B => { // event_flags[idx] & mask != 0 (`save + 0x9FDF`)
                    if ((self.event_flags[args[0]] & args[1]) == 0) return false;
                },
                0x1C => { // event_flags[idx] & mask == 0
                    if ((self.event_flags[args[0]] & args[1]) != 0) return false;
                },
                0x1D => { // temp_flags[idx] & mask != 0 (`glob + 0x12B0`)
                    if ((self.temp_flags[args[0]] & args[1]) == 0) return false;
                },
                0x1E => { // temp_flags[idx] & mask == 0
                    if ((self.temp_flags[args[0]] & args[1]) != 0) return false;
                },
                0x1F => { // World map X base-100 inclusive half-cell bounds
                    const min_x = @as(i32, args[0]) * 100 + args[1];
                    const max_x = @as(i32, args[2]) * 100 + args[3];
                    if (psx_hx < min_x or psx_hx > max_x) return false;
                },
                0x20 => { // World map Y base-100 inclusive half-cell bounds
                    const min_y = @as(i32, args[0]) * 100 + args[1];
                    const max_y = @as(i32, args[2]) * 100 + args[3];
                    if (psx_hy < min_y or psx_hy > max_y) return false;
                },
                0x21 => { // Castle level (`save + 0x98F8`, `SLUS_009.58 @ 0x8009D7A0`)
                    const lvl = self.castle_level;
                    switch (args[0]) {
                        0 => if (lvl != args[1]) return false,
                        1 => if (lvl < args[1]) return false,
                        2 => if (lvl > args[1]) return false,
                        else => {},
                    }
                },
                0x22 => { // recruit_flags[idx] & mask != 0 (`save + 0x98FE`)
                    if (args[0] >= self.recruit_flags.len or (self.recruit_flags[args[0]] & args[1]) == 0) return false;
                },
                0x23 => { // recruit_flags[idx] & mask == 0
                    if (args[0] >= self.recruit_flags.len or (self.recruit_flags[args[0]] & args[1]) != 0) return false;
                },
                0x24 => { // Actor facing == / != dir (`SLUS_009.58 @ 0x8009D890`)
                    const slot = args[1];
                    if (slot >= max_actors or !self.actors[slot].present) return false;
                    const actor_dir = dirToPsx(self.actors[slot].facing);
                    if (args[0] == 0) {
                        if (actor_dir != args[2]) return false;
                    } else {
                        if (actor_dir == args[2]) return false;
                    }
                },
                0x25 => { // Event timer elapsed seconds (`save + 0x9D72`, `SLUS_009.58 @ 0x8009D8F0`)
                    const slot = args[1];
                    if (slot >= self.timers.len) return false;
                    const threshold: u32 = @as(u32, args[2]) * 3600 + @as(u32, args[3]) * 60 + @as(u32, args[4]);
                    const elapsed: u32 = self.timers[slot].elapsed_sec;
                    if (args[0] == 0) {
                        if (elapsed < threshold) return false;
                    } else {
                        if (elapsed > threshold) return false;
                    }
                },
                0x26 => { // Active party member count (`SLUS_009.58 @ 0x8009D994`)
                    const slots = input.party_slots orelse return false;
                    var count: u8 = 0;
                    for (slots[0..6]) |cid| if (cid != 0) {
                        count += 1;
                    };
                    switch (args[0]) {
                        0 => if (count != args[1]) return false,
                        1 => if (count < args[1]) return false,
                        2 => if (count > args[1]) return false,
                        else => {},
                    }
                },
                0x28 => { // Weather / global field byte (`save + 0x94FC`, `SLUS_009.58 @ 0x8009DAF8`)
                    if (args[0] == 0) {
                        if (self.weather_state != args[1]) return false;
                    } else if (args[0] == 1) {
                        if (self.weather_state == args[1]) return false;
                    } else {
                        return false;
                    }
                },
                else => return false,
            }
        }
        return true;
    }

    fn scanTriggers(self: *State, mask: u8, input: TickInput) void {
        const room = self.current_room orelse return;
        var pred_buf: [256]u8 = undefined;
        for (room.events, 0..) |ev, ev_idx| {
            if ((ev.trigger_mask & mask) == 0) continue;
            // Skip if already running in any fiber slot.
            var already_running = false;
            var free_slot: ?usize = null;
            for (self.fibers, 0..) |fiber, fi| {
                if (fiber.active) {
                    if (fiber.event_index == ev_idx) {
                        already_running = true;
                        break;
                    }
                    // Exclusive normal event (`trigger_mask == 1`) blocks other normal events (`0x8009CAA4`).
                    if (ev.trigger_mask == 1 and fiber.trigger_mask == 1) {
                        already_running = true;
                        break;
                    }
                } else if (free_slot == null) {
                    free_slot = fi;
                }
            }
            if (already_running or free_slot == null) continue;

            const pred_slice: []const u8 = if (ev.predicate_bytes.len != 0)
                ev.predicate_bytes
            else blk_pred: {
                const plen = decodeHexBuf(ev.predicate_hex, &pred_buf);
                break :blk_pred pred_buf[0..plen];
            };
            var talker: u8 = 0xFF;
            if (!self.evalPredicate(room, pred_slice, input, &talker)) continue;

            const slot_idx = free_slot.?;
            self.fibers[slot_idx] = .{
                .active = true,
                .event_index = @intCast(ev_idx),
                .trigger_mask = ev.trigger_mask,
                .talking_actor = talker,
                .script_hex = ev.script_hex,
                .script_bytes = ev.script_bytes,
            };
        }
    }

    fn checkNativeChild(self: *const State, room: *const RoomEvents, f: *const Fiber) !NativeChild {
        const c = f.native_child orelse return error.UnboundS2ForkChild;
        const owner = f.child_of orelse return error.UnboundS2ForkChild;
        const end: usize = c.span.end_pc;
        if (c.visit != self.room_visit or c.parent >= self.fibers.len or c.generation == 0 or
            f.event_index != 0xffff or f.trigger_mask != 0x80 or
            owner >= room.events.len or !std.mem.eql(u8, f.script_hex, room.events[owner].script_hex) or
            end > f.byteLen() or end < 2 or f.pc != c.cursor or f.pc < c.span.start_pc or f.pc >= end)
            return error.UnboundS2ForkChild;
        return c;
    }

    fn stopNativeChild(self: *State, fi: usize, err: anyerror) void {
        self.fibers[fi].actor_hold = err;
        self.actor_hold = err;
    }

    fn endNativeChild(self: *State, room: *const RoomEvents, fi: usize) !void {
        const f = &self.fibers[fi];
        const c = try self.checkNativeChild(room, f);
        if (f.pc + 2 != c.span.end_pc or f.fork != null) return error.UnboundS2ForkChildEnd;
        const parent = &self.fibers[c.parent];
        // A valid parent may already have released while this child runs.
        // If it still watches this exact issue, leave a terminal receipt so
        // native reuse of the just-freed slot cannot impersonate this child.
        if (parent.fork) |*fork| if (fork.generation == c.generation and fork.visit == c.visit) {
            if (c.ordinal >= fork.site.body.fork.children.len or fork.children[c.ordinal].slot != fi)
                return error.UnboundS2ForkChild;
            fork.children[c.ordinal].ended = true;
        };
        f.pc += 2;
        f.active = false;
    }

    fn nativeChildOpcode(self: *const State, room: *const RoomEvents, f: *const Fiber, op: u8) !void {
        const c = try self.checkNativeChild(room, f);
        const end = @as(usize, c.span.end_pc) - 2;
        if (f.pc >= end) return error.UnboundS2ForkChildEnd;
        switch (op) {
            // Resident actor operations don't index the child's FFFF event
            // descriptor. Only source-bound spans, never an arbitrary tail.
            2, 3, 4, 5, 0x2b, 0x30, 0x31 => {
                if ((op == 4 or op == 0x2b or op == 0x30) and self.packet.actor_motion == null) return error.UnboundS2ForkChildOpcode;
                const rows = self.packet.actor_paths orelse return error.UnboundS2ActorPath;
                const op_site = program.actor_paths.lookup(rows, room.room_id, f.child_of.?, f.pc) orelse return error.UnboundS2ActorPath;
                if (!op_site.matches(f.script_hex, room.room_id, f.child_of.?, f.pc) or op_site.after() > end)
                    return error.UnboundS2ActorPath;
            },
            // The existing show/hide handlers only model physical NPCs.
            0, 1 => {
                if (end - f.pc < 2) return error.UnboundS2ForkChildOpcode;
                const slot = f.peekByte(f.pc + 1) orelse return error.UnboundS2ForkChildOpcode;
                if (slot < 8 or slot >= self.actors.len or !self.actors[slot].present)
                    return error.UnboundS2ForkChildOpcode;
            },
            8 => {},
            0x48 => {
                const rows = self.packet.actor_effects orelse return error.UnboundS2ForkChildOpcode;
                const s = program.effects.lookup(rows, room.room_id, f.child_of.?, f.pc) orelse return error.UnboundS2ActorEffectSite;
                if (s.after() > end or !s.matches(f.script_hex, room.room_id, f.child_of.?, f.pc)) return error.UnboundS2ActorEffectSite;
            },
            0x49 => if (end - f.pc < 2) return error.UnboundS2ForkChildOpcode,
            else => return error.UnboundS2ForkChildOpcode,
        }
    }

    // 8009DEFC..DF38: the active wait's PC remains at its opcode until
    // the native poll count equals the literal, including count zero.
    fn stepNativeChildWait(f: *Fiber) bool {
        if (f.native_child_wait == f.peekByte(f.pc + 1).?) {
            f.native_child_wait = 0;
            f.pc += 2;
            return true;
        }
        f.native_child_wait += 1;
        return false;
    }

    fn stepNativeFork(self: *State, room: *const RoomEvents, fiber_idx: u8, site: *const program.actor_paths.Site) !bool {
        if (fiber_idx >= self.fibers.len or self.current_room != room or self.packet.findRoom(room.room_id) != room or site.body != .fork)
            return error.UnboundS2ActorFork;
        const f = &self.fibers[fiber_idx];
        const source_event = f.child_of orelse f.event_index;
        const rows = self.packet.actor_paths orelse return error.UnboundS2ActorFork;
        if (!f.active or f.fast_mode or f.fork_remaining != 0 or source_event >= room.events.len or
            !std.mem.eql(u8, room.events[source_event].script_hex, f.script_hex) or
            program.actor_paths.lookup(rows, room.room_id, source_event, f.pc) != site or
            !site.matches(f.script_hex, room.room_id, source_event, f.pc)) return error.UnboundS2ActorFork;
        if (f.child_of != null) {
            const outer = try self.checkNativeChild(room, f);
            if (site.after() > outer.span.end_pc - 2) return error.UnboundS2ActorFork;
        }
        const layout = site.body.fork;
        if (f.fork) |*fork| {
            if (fork.site != site or fork.visit != self.room_visit or fork.generation == 0) return error.UnboundS2ActorFork;
            var waiting = false;
            for (layout.children, fork.children[0..layout.children.len], 0..) |span, *watch, i| {
                if (watch.departed) continue;
                // 800A86D0..8708: even if the last child first leaves its PC
                // on this poll, the parent must wait for its next poll.
                waiting = true;
                if (watch.ended) {
                    watch.departed = true;
                    continue;
                }
                if (watch.slot >= self.fibers.len) return error.UnboundS2ForkChild;
                const child = &self.fibers[watch.slot];
                const proof = try self.checkNativeChild(room, child);
                if (!child.active or child.child_of != source_event or
                    proof.generation != fork.generation or proof.parent != fiber_idx or proof.ordinal != i or
                    !std.meta.eql(proof.span, span)) return error.UnboundS2ForkChild;
                if (child.pc != span.start_pc) {
                    // 800A86EC..8708 only watches the first PC. A later
                    // unsupported opcode neither erases that departure nor
                    // gains permission to execute when this parent releases.
                    watch.departed = true;
                } else if (child.actor_hold != null) return error.UnboundS2ForkChild;
            }
            if (waiting) return false;
            f.fork = null;
            f.pc = site.after(); // 800A874C..87CC; skip the structural 32
            return true;
        }

        // 800A85A4..8624: all children are real separate fiber slots, in
        // lowest-free order. Preflight the full allocation before committing.
        var free: [34]u8 = undefined;
        var n: usize = 0;
        for (&self.fibers, 0..) |*candidate, i| {
            if (candidate.active) continue;
            free[n] = @intCast(i);
            n += 1;
            if (n == layout.children.len) break;
        }
        if (n != layout.children.len) return error.S2ForkFiberCapacity;
        const generation = std.math.add(u64, self.next_fork_generation, 1) catch return error.S2ForkGenerationExhausted;
        var work: NativeFork = .{ .site = site, .visit = self.room_visit, .generation = generation };
        const script = f.script_hex;
        const script_bytes = f.script_bytes;
        for (layout.children, free[0..n], 0..) |span, slot, ordinal| {
            work.children[ordinal].slot = slot;
            self.fibers[slot] = .{
                .active = true,
                .event_index = 0xffff,
                .trigger_mask = 0x80,
                .script_hex = script,
                .script_bytes = script_bytes,
                .pc = span.start_pc,
                .child_of = source_event,
                .native_child = .{ .parent = fiber_idx, .generation = generation, .visit = self.room_visit, .ordinal = @intCast(ordinal), .span = span, .cursor = span.start_pc },
            };
        }
        self.next_fork_generation = generation;
        f.fork = work;
        return false;
    }

    fn pumpFibers(self: *State, mask: u8, input: TickInput) void {
        const room = self.current_room orelse return;
        self.pumpFrom(room, mask, input, 0);
    }

    fn pumpFrom(self: *State, room: *const RoomEvents, mask: u8, input: TickInput, first: usize) void {
        for (first..max_fibers) |fi| {
            if (self.level_hold != null or self.program_hold != null or self.pending_party_change != null or self.party_hold != null) return;
            var safety: usize = 0;
            while (safety < 256) : (safety += 1) {
                var f = &self.fibers[fi];
                // An init-trigger stage started in enterRoomAt may initially
                // have no borrowed host; retry that held instruction only.
                if (!f.active or ((f.trigger_mask & mask) == 0 and f.stage_token == null and f.stage_block == null)) break;
                if (self.active_dialogue != null or self.active_choice != null or self.pending_warp != null or self.pending_battle != null or self.pending_service != null) return;
                if (f.actor_hold != null) break;
                const is_child = f.native_child != null or f.child_of != null;
                if (is_child) {
                    _ = self.checkNativeChild(room, f) catch |err| {
                        self.stopNativeChild(fi, err);
                        break;
                    };
                }
                if (f.wait_ticks > 0) {
                    f.wait_ticks -= 1;
                    break;
                }
                const next_byte = f.peekByte(f.pc) orelse {
                    f.active = false;
                    break;
                };
                if (next_byte == 0xFF) {
                    if (f.peekByte(f.pc + 1) == 0xFE) {
                        if (is_child) {
                            self.endNativeChild(room, fi) catch |err| self.stopNativeChild(fi, err);
                            break;
                        }
                        f.pc += 2;
                        if (f.fork_remaining > 0) {
                            f.fork_remaining -= 1;
                            continue;
                        }
                        f.active = false;
                        break;
                    }
                    if (is_child) {
                        // Native ordinary FF labels consume both bytes, but
                        // not if that would run over the child extent.
                        if (f.pc + 2 > f.native_child.?.span.end_pc - 2) {
                            self.stopNativeChild(fi, error.UnboundS2ForkChildEnd);
                            break;
                        }
                        f.pc += 2;
                        f.native_child.?.cursor = f.pc;
                    } else f.pc += if (f.peekByte(f.pc + 1) != null) 2 else 1;
                    continue;
                }
                const previous_pc = f.pc;
                if (is_child) self.nativeChildOpcode(room, f, next_byte) catch |err| {
                    self.stopNativeChild(fi, err);
                    break;
                };
                const keep_running = if (is_child and next_byte == 0x49)
                    stepNativeChildWait(f)
                else
                    self.execOpcode(room, @intCast(fi), input);
                if (is_child) {
                    const cursor = &f.native_child.?;
                    if (f.actor_hold != null or !f.active or f.pc < previous_pc or f.pc > cursor.span.end_pc - 2) {
                        f.pc = previous_pc;
                        f.active = true;
                        self.stopNativeChild(fi, f.actor_hold orelse error.UnboundS2ForkChildOpcode);
                        break;
                    }
                    cursor.cursor = f.pc;
                }
                if (self.level_hold != null or self.program_hold != null or self.pending_battle != null) return; // even an immediately following FF FE is the suspended tail
                // Match `0x8009DD50..0x8009DD88`: check for `0xFF 0xFE` immediately after each opcode
                // (unless dialogue opened and owns this fiber until dismissed).
                if (f.active and self.active_dialogue == null and self.active_choice == null and f.peekByte(f.pc) == 0xFF) {
                    if (f.peekByte(f.pc + 1) == 0xFE) {
                        if (is_child) {
                            self.endNativeChild(room, fi) catch |err| self.stopNativeChild(fi, err);
                            break;
                        }
                        f.pc += 2;
                        if (f.fork_remaining > 0) {
                            f.fork_remaining -= 1;
                        } else {
                            f.active = false;
                            break;
                        }
                    } else if (is_child) {
                        if (f.pc + 2 > f.native_child.?.span.end_pc - 2) {
                            self.stopNativeChild(fi, error.UnboundS2ForkChildEnd);
                            break;
                        }
                        f.pc += 2;
                        f.native_child.?.cursor = f.pc;
                    } else {
                        f.pc += if (f.peekByte(f.pc + 1) != null) 2 else 1;
                    }
                }
                if (!f.active or !keep_running or !f.fast_mode) break;
            }
        }
        // Softlock guard: if controls were locked by an exclusive script fiber (`trigger_mask == 1`)
        // and no exclusive fiber remains active, release controls cleanly.
        if (self.controls_locked and self.active_dialogue == null and self.active_choice == null) {
            var any_exclusive = false;
            for (self.fibers) |fiber| {
                if (fiber.active and fiber.trigger_mask == 1) {
                    any_exclusive = true;
                    break;
                }
            }
            if (!any_exclusive) self.controls_locked = false;
        }
    }

    fn readByte(f: *Fiber) ?u8 {
        const b = f.peekByte(f.pc) orelse {
            f.active = false;
            return null;
        };
        f.pc += 1;
        return b;
    }

    fn openDialogue(self: *State, room: *const RoomEvents, fiber_idx: u8, actor_slot: u8, bank: u8, idx: u8, now: u32) void {
        const text: []const u8 = blk: {
            if (bank < room.dialogue_banks.len and idx < room.dialogue_banks[bank].len) {
                break :blk room.dialogue_banks[bank][idx];
            }
            const flat_id: usize = (@as(usize, bank) << 8) | idx;
            if (flat_id < room.dialogues.len) break :blk room.dialogues[flat_id];
            if (idx < room.dialogues.len) break :blk room.dialogues[idx];
            return;
        };
        if (text.len == 0) return;
        var speaker: []const u8 = "";
        var portrait: ?field.Rect = null;
        if (actor_slot < max_actors and self.actors[actor_slot].present) {
            speaker = self.actors[actor_slot].name;
            portrait = self.actors[actor_slot].portrait;
        }
        self.active_dialogue = LiveDialogue.fromFull(speaker, self.expandDialogueTokens(text), portrait, now, fiber_idx);
    }

    fn pendBattle(self: *State, room: *const RoomEvents, fiber: *const Fiber, pc: usize, mode: ?u8, selector: u8) void {
        self.pending_battle = .{ .site = .{
            .visit = self.room_visit,
            .region = room.region,
            .area = room.area,
            .scene = room.scene_index,
            .event = fiber.event_index,
            .pc = pc,
            .mode = mode,
            .selector = selector,
        } };
    }

    fn worldRoomId(area: u8) ?[]const u8 {
        const ids = [11][]const u8{
            "s2_world_a",
            "s2_world_b",
            "s2_world_c",
            "s2_world_d",
            "s2_world_e",
            "s2_world_f",
            "s2_world_g",
            "s2_world_h",
            "s2_world_i",
            "s2_world_j",
            "s2_world_k",
        };
        return if (area < ids.len) ids[area] else null;
    }

    fn findAreaEntry(packet: *const Packet, region: u8, area: u8) ?*const AreaEntry {
        for (packet.areas) |*entry| {
            if (entry.region == region and entry.area == area) return entry;
        }
        return null;
    }

    fn resolveAreaWarp(self: *const State, target_region: u8, target_area: u8, scene: u8, hx: i32, hy: i32) ?WarpRequest {
        if (target_region == 12) {
            const wid = worldRoomId(target_area) orelse return null;
            return .{ .room_id = wid, .x = hx * 8, .y = hy * 8 };
        }
        if (scene == 0xFA) {
            var def_scene: u8 = 0;
            var px: i32 = 0;
            var py: i32 = 0;
            if (findAreaEntry(self.packet, target_region, target_area)) |entry| {
                def_scene = entry.default_room;
                px = @as(i32, entry.default_x) * 8;
                py = @as(i32, entry.default_y) * 8;
            }
            const dest = self.packet.findSceneTarget(target_region, target_area, def_scene, px) orelse return null;
            return .{ .room_id = dest.room_id, .x = px - dest.crop_x, .y = py };
        }
        const px = hx * 8;
        const py = hy * 8;
        const dest = self.packet.findSceneTarget(target_region, target_area, scene, px) orelse return null;
        return .{ .room_id = dest.room_id, .x = px - dest.crop_x, .y = py };
    }

    fn jumpToLabel(f: *Fiber, target_label: u8) void {
        const total = f.byteLen();
        var scan: usize = 0;
        while (scan + 1 < total) {
            if (f.peekByte(scan) == 0xFF) {
                if (f.peekByte(scan + 1) == target_label) {
                    f.pc = scan + 2;
                    return;
                }
                scan += 2;
            } else {
                scan += 1;
            }
        }
    }

    /// A work lease names a physical field slot, not a combat/roster CID.
    /// Old checkpoints do not establish that slots 1..7 are absent.
    fn actorTarget(self: *State, port: ActorPort, slot: u8) !?motion.Target {
        if (slot == 0) {
            if (port.hero.remaining != 0) return error.BusyS2FieldPlayer;
            return .{ .slot = slot, .x = &port.hero.x, .y = &port.hero.y, .facing = &port.hero.facing, .speed = &self.hero_speed, .hero = port.hero };
        }
        if (slot < 8) return if (self.reserved_single) null else error.UnboundS2ReservedActor;
        if (slot >= self.actors.len or !self.actors[slot].present or self.actors[slot].kind == null) return error.UnboundS2SceneActor;
        const a = &self.actors[slot];
        return .{ .slot = slot, .x = &a.x, .y = &a.y, .facing = &a.facing, .speed = &a.script_speed, .visible = a.visible };
    }

    /// A2B only stores one byte. Unlike a mover it neither acquires the
    /// position/timer lease nor changes a cell which has already been armed.
    fn writeActorSpeed(self: *State, slot: u8, value: u8) !void {
        if (slot == 0) {
            self.hero_speed = value;
        } else if (slot < 8) {
            if (!self.reserved_single) return error.UnboundS2ReservedActor;
        } else {
            if (slot >= self.actors.len or !self.actors[slot].present or self.actors[slot].kind == null) return error.UnboundS2SceneActor;
            self.actors[slot].script_speed = value;
        }
    }

    fn checkDirectActor(self: *const State, slot: u8) !void {
        if (!self.direct_quiet) return error.UnboundS2DirectActorPrior;
        if (slot == 0) return;
        if (slot < 8 or slot >= max_actors) return error.UnboundS2DirectActorPrior;
        // 97880..97A98: a nonzero countdown runs before dispatch to idle
        // mode 0, 1 or 2. Even mode zero can start a new timer if +14&1.
        // Admit only source-backed, nonautonomous ordinary geometry flags.
        const flags = self.actors[slot].direct_flags orelse return error.UnboundS2DirectActorPrior;
        if (flags != 0 and flags != 2) return error.UnboundS2DirectActorPrior;
    }

    fn scriptedActor(self: *State, room: *const RoomEvents, fiber_idx: u8, input: TickInput) !bool {
        const f = &self.fibers[fiber_idx];
        const eid = f.child_of orelse f.event_index;
        if (eid >= room.events.len or !std.mem.eql(u8, f.script_hex, room.events[eid].script_hex)) return error.UnboundS2ActorSite;
        const rows = self.packet.actor_paths orelse return error.UnboundS2ActorSite;
        const site = if (f.actor_path) |p| held: {
            if (p.visit != self.room_visit) return error.UnboundS2ActorSite;
            // A live lease must still point INTO the one strictly rebound table.
            // Avoid searching every room's rows again on each 1/16-pixel tick.
            if (p.goal != null and !paths.owns(rows, p.site)) return error.UnboundS2ActorSite;
            break :held p.site;
        } else paths.lookup(rows, room.room_id, eid, f.pc) orelse return error.UnboundS2ActorSite;
        if (site.isCommand() and (self.current_room != room or self.packet.actor_motion == null or
            room.events[eid].script_hex.ptr != f.script_hex.ptr)) return error.UnboundS2ActorSite;
        if (!site.matches(f.script_hex, room.room_id, eid, f.pc)) return error.UnboundS2ActorSite;
        if (site.body == .fork) return self.stepNativeFork(room, fiber_idx, site);
        const port = input.actor_port orelse return error.UnboundS2ActorHost;
        const field_room = port.current(room) orelse return error.UnboundS2ActorRoom;
        const slot = site.slot orelse return error.UnboundS2ActorSite;
        if (site.body == .speed) {
            try self.writeActorSpeed(slot, site.body.speed);
            f.pc = site.after();
            return true;
        }
        if ((site.body == .absolute or site.body == .relative) and !self.direct_quiet) return error.UnboundS2DirectActorPrior;
        const target = (try self.actorTarget(port, slot)) orelse {
            f.pc = site.after(); // 800A4D78/4F00/6F04: a known inactive reserved slot.
            return true;
        };
        const kind: u8 = if (slot == 0) 1 else self.actors[slot].kind.?;
        if (kind != 1 and site.body != .place) {
            f.pc = site.after(); // 800A6F40..C4 skips complete aligned pairs.
            return true;
        }
        // Do not overwrite a different issuer's Q16 position, step timer or
        // heading with a guessed combination of simultaneous writers.
        for (&self.fibers, 0..) |*other, idx| {
            if (idx != fiber_idx and other.active and other.actor_path != null and other.actor_path.?.site.slot == site.slot)
                return error.BusyS2ActorOwner;
        }
        switch (site.body) {
            .place => |p| {
                const x = @as(i32, p.hx) * 8;
                const y = @as(i32, p.hy) * 8;
                // 800A4D88..4DEC writes high halves and clears low halves.
                // A02 does NOT ask whether the destination is walkable.
                // Scene rows stay in native overlay coordinates even offscreen:
                // a hidden actor can be staged outside the rendered background.
                // Journey's field hero, unlike that row, must fit its room.
                if (slot == 0 and (x >= field_room.width or y >= field_room.height)) return error.UnboundS2ActorPlacement;
                target.x.* = x;
                target.y.* = y;
                if (target.hero) |hero| hero.destination = .{ .x = x, .y = y };
            },
            .face => |d| {
                if (d > 3) return error.UnboundS2ActorFacing;
                target.facing.* = psxToDir(d);
            },
            .absolute, .relative => {
                if (f.fast_mode) return error.UnboundS2DirectActorCadence;
                try self.checkDirectActor(slot);
                if (f.actor_path == null) {
                    // 800A5E20 / 800A61CC: allocation/target capture only.
                    // The reference is a physical actor, not a character ID;
                    // the native A30 does NOT skip an absent reference row.
                    const goal = if (site.body == .absolute) motion.Goal.absolute(site.body.absolute) else goal: {
                        const rel = site.body.relative;
                        const anchor = (try self.actorTarget(port, rel.anchor)) orelse return error.UnboundS2ActorAnchor;
                        try self.checkDirectActor(rel.anchor);
                        break :goal try motion.Goal.relative(rel, anchor.x.*, anchor.y.*);
                    };
                    f.actor_path = .{ .visit = self.room_visit, .site = site, .goal = goal };
                    return false;
                }
                if (!try f.actor_path.?.pumpDirect(target, field_room, room.actor_ground)) return false;
                f.actor_path = null;
            },
            .speed => unreachable,
            .path => {
                if (f.actor_path == null) f.actor_path = .{ .visit = self.room_visit, .site = site };
                if (!try f.actor_path.?.pump(target, field_room, room.actor_ground)) return false;
                f.actor_path = null;
            },
            .fork => unreachable,
        }
        f.pc = site.after();
        return true;
    }

    fn effectMaterial(self: *const State) ?*const program.effect_art.Material {
        const installed = self.effect_asset orelse return null;
        const source = if (self.packet.effect_art) |*m| m else return null;
        return if (installed.material == source) source else null;
    }

    fn effectKey(self: *State, port: ActorPort, slot: u8) !life.Key {
        const room = self.current_room orelse return error.UnboundS2ActorRoom;
        if (port.current(room) == null or self.effect_hero_visible == null) return error.UnboundS2EffectActor;
        // Unlike A05, A48 dereferences the physical actor directly. Do not
        // consume a missing reserved actor or substitute a CID with that number.
        const owner = if (slot == 0) @intFromPtr(port.hero) else owner: {
            if (slot < 8 or slot >= self.actors.len) return error.UnboundS2EffectActor;
            const a = &self.actors[slot];
            // 80098364..390 and 80098750..7E8: native kind 2 draws
            // through its own main-body branch, then the SAME +4C attachment
            // as kinds 1/3. Other kinds do not enter that verified tail.
            const kind = a.kind orelse return error.UnboundS2EffectActor;
            if (!a.present or a.slot != slot or (kind != 1 and kind != 2 and kind != 3)) return error.UnboundS2EffectActor;
            break :owner @intFromPtr(a);
        };
        return .{ .visit = self.room_visit, .slot = slot, .owner = owner };
    }

    fn stepActorEffect(self: *State, room: *const RoomEvents, fi: u8, input: TickInput) !bool {
        const f = &self.fibers[fi];
        if (f.actor_hold != null) return false;
        const eid = f.child_of orelse f.event_index;
        if (self.current_room != room or self.packet.findRoom(room.room_id) != room or eid >= room.events.len or
            !std.mem.eql(u8, f.script_hex, room.events[eid].script_hex)) return error.UnboundS2ActorEffectSite;
        const rows = self.packet.actor_effects orelse return error.UnboundS2ActorEffectSite;
        const s = program.effects.lookup(rows, room.room_id, eid, f.pc) orelse return error.UnboundS2ActorEffectSite;
        if (!s.matches(f.script_hex, room.room_id, eid, f.pc)) return error.UnboundS2ActorEffectSite;
        if (s.family == .unsupported_mode or s.family == .unsupported_effect) return error.UnboundS2EffectOperands;
        const material = self.effectMaterial() orelse return error.UnboundS2EffectMaterial;
        const port = input.actor_port orelse return error.UnboundS2ActorHost;
        const key = try self.effectKey(port, s.slot);
        const e = &self.effects[s.slot];
        if (s.effect) |id| {
            if (!material.spriteEligible(id)) return error.UnboundS2EffectGeometry;
        }
        if (e.handle) |h| {
            if (e.owner != self or !std.meta.eql(key, h.key) or e.playback == null or e.playback.?.issued != h.issued) return error.StaleS2EffectOwner;
        } else if (e.playback != null or e.owner != null) return error.StaleS2EffectOwner;
        if (f.actor_effect == null) {
            for (&self.fibers, 0..) |*other, i| if (i != fi and other.active) {
                if (other.actor_effect) |w| if (w.visit == key.visit and w.op.key.slot == key.slot) return error.OverlappingS2ActorEffect;
            };
            if (self.effect_issue == std.math.maxInt(u64)) return error.ExhaustedS2EffectIssue;
            const op = try life.Op.init(key, s.mode, s.effect, self.effect_issue + 1);
            self.effect_issue = op.issued;
            f.actor_effect = .{ .visit = self.room_visit, .site = s, .op = op };
        }
        const w = &f.actor_effect.?;
        if (w.visit != key.visit or w.site != s or !std.meta.eql(w.op.key, key)) return error.StaleS2EffectOwner;
        // Any missing material/track must leave both the actor and issuing
        // fiber at their old states. The clock below is a separate field pass.
        var op = w.op;
        var handle = e.handle;
        const done = try op.step(&handle, true);
        if (e.handle == null and handle != null) {
            e.playback = try pose.Playback.init(material, handle.?.preset, handle.?.issued);
            e.owner = self;
        } else if (e.handle != null and handle == null) e.* = .{};
        e.handle = handle;
        w.op = op;
        if (done) {
            f.actor_effect = null;
            f.pc = s.after();
        }
        return done;
    }

    /// Resident visible-character pass (800982F0 → 80097FD0). The actual
    /// motion step precedes this sample. A video redraw alone does not tick.
    fn afterActorEffects(self: *State, input: TickInput) void {
        const material = self.effectMaterial() orelse return;
        if (self.pending_warp != null or self.pending_battle != null or self.pending_service != null or self.program_hold != null) return;
        const port = input.actor_port orelse return;
        const room = self.current_room orelse return;
        if (port.current(room) == null) return;
        for (&self.effects, 0..) |*e, i| {
            const h = e.handle orelse continue;
            const player = if (e.playback) |*p| p else continue;
            const key = self.effectKey(port, @intCast(i)) catch continue;
            if (e.owner != self or !std.meta.eql(h.key, key) or h.issued != player.issued) continue;
            const anchor: ?pose.Anchor = if (i == 0) hero: {
                if (self.effect_hero_visible != true) break :hero null;
                const p = port.hero.position(port.package);
                const x: i32 = @intFromFloat(@floor(p.x));
                const y: i32 = @intFromFloat(@floor(p.y));
                break :hero .{ .x = x, .y = y, .ground_y = y };
            } else npc: {
                const a = self.actors[i];
                break :npc if (a.visible) .{ .x = a.x, .y = a.y, .ground_y = self.actorGroundY(a) } else null;
            };
            player.advance(material, anchor) catch |err| {
                self.actor_hold = err;
            };
        }
    }

    /// Query already qualified, current sprite publication; no actor work,
    /// animation, script PC or clock is mutated by observing the same frame.
    pub fn effectPart(self: *const State, slot: u8, part: usize) !?pose.Draw {
        if (slot >= self.effects.len) return null;
        const e = &self.effects[slot];
        const h = e.handle orelse return null;
        const player = if (e.playback) |*p| p else return error.StaleS2EffectOwner;
        if (e.owner != self or self.current_room == null or h.key.visit != self.room_visit or h.key.slot != slot or h.issued != player.issued)
            return error.StaleS2EffectOwner;
        if (slot >= 8 and h.key.owner != @intFromPtr(&self.actors[slot])) return error.StaleS2EffectOwner;
        const material = self.effectMaterial() orelse return error.UnboundS2EffectMaterial;
        return player.draw(material, h, part);
    }

    fn afterScriptedActors(self: *State, input: TickInput) void {
        if (self.pending_warp != null or self.pending_battle != null or self.pending_service != null or self.program_hold != null) return;
        const port = input.actor_port orelse return;
        const room = self.current_room orelse return;
        if (port.current(room) == null) return;
        for (&self.fibers) |*f| {
            if (!f.active or f.actor_hold != null) continue;
            if (f.actor_path) |*p| {
                if (p.visit != self.room_visit or (p.goal != null and !self.direct_quiet)) continue;
                const who = (self.actorTarget(port, p.site.slot.?) catch continue) orelse continue;
                p.after(who);
            }
        }
    }

    pub fn actorGroundY(self: *const State, actor: LiveActor) i32 {
        for (&self.fibers) |*f| {
            if (!f.active) continue;
            if (f.actor_path) |*p| if (p.visit == self.room_visit and p.site.slot == actor.slot) {
                if (p.groundedY()) |y| return y;
            };
        }
        return actor.y;
    }

    fn knownFieldSlot(self: *const State, raw: ?u8) bool {
        const slot = raw orelse return false;
        if (slot < 8) return self.reserved_single; // field player + checked empty reserved rows
        return slot < self.actors.len and self.actors[slot].present and self.actors[slot].kind != null;
    }

    // Deliberately an allowlist of field-only operations, not a proof that
    // a no-change party means all 83 VARIA records are unchanged. A74 can
    // grow another actor without moving a single slot; A42 leaves for rest.
    // Losing the witness never removes a live party member or writes a stat.
    fn quietUnformedVaria(self: *const State, f: *const Fiber, op: u8, pc: usize) bool {
        const b1 = f.peekByte(pc + 1);
        const b2 = f.peekByte(pc + 2);
        return switch (op) {
            // Source-bound transform, movement, fork or camera work.
            0, 1 => self.knownFieldSlot(b1),
            2, 3, 5, 0x31, 0x32 => self.packet.actor_paths != null,
            0x2b => self.packet.actor_motion != null and self.knownFieldSlot(b1),
            4, 0x30 => self.packet.actor_motion != null and self.direct_quiet and self.knownFieldSlot(b1) and
                (op != 0x30 or self.knownFieldSlot(b2)),
            8, 9, 0x0a, 0x0c, 0x12, 0x24, 0x25, 0x28, 0x29, 0x2e, 0x2f, 0x35, 0x36, 0x39, 0x3a, 0x49, 0x4f, 0x50, 0x61...0x64, 0x7c, 0x7d, 0x83, 0x84 => true,
            0x0b => if (b1) |m| m >= 1 and m <= 4 else false, // native fade families, not a rest
            0x17...0x1a => true, // field dialogue lookup/display
            0x1c, 0x2c, 0x2d => self.packet.camera_pans != null,
            // Normalized staging only. No native callback is run by A1F or
            // returned by A46; the held worker prefix has no VARIA writer.
            0x1f, 0x46 => self.portable_stages,
            0x44 => b2 == @as(?u8, 0) and self.knownFieldSlot(b1), // direct field tint
            0x45 => true, // 8009E940: GAME+114D, not actor stats
            0x47, 0x54 => self.character_status != null, // 80072844: registration/status only
            0x48 => self.packet.actor_effects != null,
            0x59 => b2 == @as(?u8, 2) and self.knownFieldSlot(b1), // direct actor facing +6
            // Native selector0 and selector5 take the same AF704-only route
            // with distinct logical audio commands (A1E14 / A1E3C).
            0x65 => b1 == @as(?u8, 0) or b1 == @as(?u8, 5),
            0x68 => if (b1) |m| m <= 1 and self.knownFieldSlot(b2) else false,
            0x70, 0x86 => self.packet.program_writes != null,
            else => false,
        };
    }

    // 800A22C4 → 80073E24/mode3: if below the floor, grow the
    // current VARIA record, then clear its EXP. The seven scratch writes
    // follow native per-stat refresh, not a roster membership mutation.
    fn applyLevel(self: *State, room: *const RoomEvents, idx: u8, rows: []const program.levels.Site, port: ?LevelPort) !void {
        const f = &self.fibers[idx];
        if (f.native_child != null or f.child_of != null or f.event_index >= room.events.len) return error.UnboundS2LevelSite;
        const source = room.events[f.event_index].script_hex;
        const site = program.levels.lookup(rows, room.room_id, f.event_index, f.pc) orelse return error.UnboundS2LevelSite;
        if (f.script_hex.ptr != source.ptr or f.script_hex.len != source.len or !site.matches(source, room.room_id, f.event_index, f.pc)) return error.UnboundS2LevelSite;
        const host = port orelse return error.UnboundS2LevelCustody;
        if (self.executing_level != null) return error.UnboundS2LevelCustody;
        self.executing_level = site;
        defer self.executing_level = null;
        if (try host.apply(host.owner, self, site)) |bank| {
            self.expirePartyArgs();
            self.program_args = bank;
            self.unsaved_level_draws = true;
        }
        f.pc = site.after();
    }

    fn execOpcode(self: *State, room: *const RoomEvents, fiber_idx: u8, input: TickInput) bool {
        var f = &self.fibers[fiber_idx];
        const opcode_pc = f.pc;
        const op = readByte(f) orelse return false;
        if (op == 0x73) if (self.packet.level_floors) |rows| {
            f.pc = opcode_pc;
            self.applyLevel(room, fiber_idx, rows, input.levels) catch |err| {
                self.level_hold = err;
                self.level_wait = .{ .visit = self.room_visit, .fiber = fiber_idx, .event = f.event_index, .pc = opcode_pc };
                return false;
            };
            return true;
        };
        if (self.cold_unformed_varia and !self.quietUnformedVaria(f, op, opcode_pc))
            self.cold_unformed_varia = false;
        switch (op) {
            // These are physical-roster writers or leave the admitted
            // ordinary field owner. A73 is different: VARIA stats only.
            0x0d, 0x20, 0x23, 0x2a, 0x3e, 0x53, 0x69, 0x71 => self.invalidatePartyOrigin(),
            // 800A262C writes the *field VM* override. Its later indexed
            // portrait branch isn't admitted; never borrow the old FF.
            0x4e => self.face_override = null,
            else => {},
        }
        // These resident operations only touch field flags/fast mode/input
        // lock/wait. Other implemented or unknown paths may share scratch.
        const quiet_path = op == 5 and self.quietPartyPath(room, fiber_idx, opcode_pc, input);
        if (self.party_args) |s| {
            const consumer = op == 0x46 and s.fiber == fiber_idx and s.call.event == f.event_index and s.call.pc == opcode_pc;
            if (!consumer and !quiet_path) self.expirePartyArgs();
        }
        switch (op) {
            5 => if (!quiet_path) {
                self.program_args = program.unknown;
            },
            0x09, 0x0a, 0x24, 0x25, 0x2e, 0x2f, 0x35, 0x36, 0x39, 0x3a, 0x46, 0x49, 0x70, 0x86 => {},
            else => self.program_args = program.unknown,
        }
        if (op == 0x48 and self.packet.actor_effects != null) {
            f.pc = opcode_pc;
            return self.stepActorEffect(room, fiber_idx, input) catch |e| {
                f.actor_hold = e;
                self.actor_hold = e;
                return false;
            };
        }
        if (self.packet.actor_paths != null) {
            switch (op) {
                2, 3, 4, 5, 0x2b, 0x30, 0x31 => |actor_op| actor: {
                    if ((actor_op == 4 or actor_op == 0x2b or actor_op == 0x30) and self.packet.actor_motion == null) {
                        // Preserve the old unsupported dispatch; it could not
                        // certify a speed after encountering the real writer.
                        if (actor_op == 0x2b) if (f.peekByte(f.pc)) |slot| {
                            if (slot == 0) self.hero_speed = null else if (slot < max_actors) self.actors[slot].script_speed = null;
                        };
                        break :actor;
                    }
                    f.pc = opcode_pc;
                    if (f.actor_hold != null) return false;
                    return self.scriptedActor(room, fiber_idx, input) catch |err| {
                        self.expirePartyArgs();
                        f.actor_hold = err;
                        self.actor_hold = err; // diagnostic only; never a grant to another fiber
                        return false;
                    };
                },
                0x32 => {
                    f.pc = opcode_pc; // only the qualified issuing fork may jump beyond its own join
                    f.actor_hold = error.UnboundS2ActorJoin;
                    self.actor_hold = f.actor_hold;
                    return false;
                },
                0x21, 0x22, 0x40, 0x41, 0x4b => self.reserved_single = false,
                else => {},
            }
        }
        switch (op) {
            0x00 => { // Show actor
                const slot = readByte(f) orelse return false;
                if (slot == 0 and self.effect_hero_visible != null) self.effect_hero_visible = true;
                if (slot < max_actors and self.actors[slot].present) self.actors[slot].visible = true;
            },
            0x01 => { // Hide actor
                const slot = readByte(f) orelse return false;
                if (slot == 0 and self.effect_hero_visible != null) self.effect_hero_visible = false;
                if (slot < max_actors) self.actors[slot].visible = false;
            },
            0x02 => { // Place actor (slot, hx, hy)
                const slot = readByte(f) orelse return false;
                const hx = readByte(f) orelse return false;
                const hy = readByte(f) orelse return false;
                if (slot < max_actors and self.actors[slot].present) {
                    self.actors[slot].x = @as(i32, hx) * 8;
                    self.actors[slot].y = @as(i32, hy) * 8;
                }
            },
            0x03 => { // Set actor facing (slot, dir)
                const slot = readByte(f) orelse return false;
                const dir = readByte(f) orelse return false;
                if (slot < max_actors and self.actors[slot].present) {
                    self.actors[slot].facing = psxToDir(dir);
                }
            },
            0x04 => { // Direct actor move fallback when actor_motion is unbound (slot, hx, hy, axis)
                const slot = readByte(f) orelse return false;
                const hx = readByte(f) orelse return false;
                const hy = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                if (slot < max_actors and self.actors[slot].present) {
                    self.actors[slot].x = @as(i32, hx) * 8;
                    self.actors[slot].y = @as(i32, hy) * 8;
                }
            },
            0x05 => { // Actor movement path (`slot`, step pairs until `0x1E` terminator)
                const slot = readByte(f) orelse return false;
                var steps: usize = 0;
                while (steps < 64) : (steps += 1) {
                    const b = readByte(f) orelse return false;
                    if (b == 0x1E) break;
                    const amt = readByte(f) orelse return false;
                    if (slot < max_actors and self.actors[slot].present) {
                        const dist: i32 = @as(i32, amt) * 8;
                        switch (b) {
                            0x00 => {
                                self.actors[slot].y += dist;
                                self.actors[slot].facing = .down;
                            },
                            0x01 => {
                                self.actors[slot].y -= dist;
                                self.actors[slot].facing = .up;
                            },
                            0x02 => {
                                self.actors[slot].x -= dist;
                                self.actors[slot].facing = .left;
                            },
                            0x03 => {
                                self.actors[slot].x += dist;
                                self.actors[slot].facing = .right;
                            },
                            else => {},
                        }
                    }
                }
            },
            0x07 => { // Set transition param
                _ = readByte(f) orelse return false;
            },
            0x08 => {}, // NOP
            0x09 => { // Story flag OR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                self.story[idx] |= mask;
            },
            0x0A => { // Story flag CLEAR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                if (mask == 0xFE) self.story[idx] = 0 else self.story[idx] &= ~mask;
            },
            0x0B => { // Screen fade (mode, p1, p2) (`SLUS_009.58 @ 0x8009E724`)
                self.fade_mode = readByte(f) orelse return false;
                self.fade_speed = readByte(f) orelse return false;
                self.fade_target = readByte(f) orelse return false;
                if (self.fade_mode == 1 or self.fade_mode == 3) {
                    if (self.fade_alpha == 0) self.fade_alpha = 255;
                }
            },
            0x0C => { // Same-area Room Warp (scene_idx, hx, hy)
                const target_scene = readByte(f) orelse return false;
                const hx = readByte(f) orelse return false;
                const hy = readByte(f) orelse return false;
                const px: i32 = @as(i32, hx) * 8;
                const py: i32 = @as(i32, hy) * 8;
                if (self.packet.findSceneTarget(room.region, room.area, target_scene, px)) |dest| {
                    self.pending_warp = .{
                        .room_id = dest.room_id,
                        .x = px - dest.crop_x,
                        .y = py,
                        .same_overlay = true,
                    };
                    f.active = false;
                    return false;
                }
            },
            0x0D, 0x23 => { // Cross-area Warp (mode, region, area, room, hx, hy)
                const mode = readByte(f) orelse return false;
                if (mode == 5 or mode == 7 or mode == 8) {
                    const region = readByte(f) orelse return false;
                    const area = readByte(f) orelse return false;
                    const scene = readByte(f) orelse return false;
                    const hx = readByte(f) orelse return false;
                    const hy = readByte(f) orelse return false;
                    if (self.resolveAreaWarp(region, area, scene, hx, hy)) |warp| {
                        self.pending_warp = warp;
                        f.active = false;
                        return false;
                    }
                }
            },
            0x12 => { // Wait for button confirm
                if (!input.action) {
                    f.pc -= 1;
                    return false;
                }
            },
            0x14 => { // Open dialogue box (mode, x, y)
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
            },
            0x15 => {}, // Close dialogue box
            0x16 => { // Set dialogue param
                _ = readByte(f) orelse return false;
            },
            0x17 => { // Talker speaks dialogue (bank, idx)
                const bank = readByte(f) orelse return false;
                const idx = readByte(f) orelse return false;
                self.openDialogue(room, fiber_idx, f.talking_actor, bank, idx, input.scene_ticks);
                return false;
            },
            0x18 => { // Actor speaks dialogue (slot, bank, idx)
                const slot = readByte(f) orelse return false;
                const bank = readByte(f) orelse return false;
                const idx = readByte(f) orelse return false;
                self.openDialogue(room, fiber_idx, slot, bank, idx, input.scene_ticks);
                return false;
            },
            0x19 => { // Actor speaks dialogue with explicit char_id (slot, cid, bank, idx)
                const slot = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                const bank = readByte(f) orelse return false;
                const idx = readByte(f) orelse return false;
                self.openDialogue(room, fiber_idx, slot, bank, idx, input.scene_ticks);
                return false;
            },
            0x1A => { // Narration dialogue (bank, idx)
                const bank = readByte(f) orelse return false;
                const idx = readByte(f) orelse return false;
                self.openDialogue(room, fiber_idx, 0xFF, bank, idx, input.scene_ticks);
                return false;
            },
            0x1B => { // 6-byte camera/screen control
                for (0..6) |_| _ = readByte(f) orelse return false;
            },
            0x1C => {
                // Older packets predate qualified pan sites and keep the
                // original port's unsupported stop, not an invented pan.
                const rows = self.packet.camera_pans orelse {
                    f.active = false;
                    return false;
                };
                f.pc = opcode_pc;
                if (f.camera_block != null) return false;
                const site = (if (f.camera_pan) |p| (if (p.visit == self.room_visit) p.site else null) else program.pan.lookup(rows, room.room_id, f.event_index, opcode_pc)) orelse {
                    f.camera_block = .source;
                    return false;
                };
                if (f.event_index >= room.events.len or !std.mem.eql(u8, f.script_hex, room.events[f.event_index].script_hex) or
                    !site.matches(f.script_hex, room.room_id, f.event_index, opcode_pc))
                {
                    f.camera_block = .source;
                    return false;
                }
                if (f.camera_pan) |*pan| {
                    pan.x +%= site.dx_q16;
                    pan.y +%= site.dy_q16;
                    self.camera.position = .{ .x = @intCast(pan.x >> 16), .y = @intCast(pan.y >> 16) };
                    self.camera.override = true;
                    pan.remaining -= 1;
                    if (pan.remaining != 0) return false;
                    f.camera_pan = null;
                    f.pc = site.after();
                } else {
                    const origin = self.camera.position orelse {
                        // A future, different hero position cannot retroactively
                        // satisfy this issue. In particular don't assume (0,0).
                        f.camera_block = .origin;
                        return false;
                    };
                    self.camera.mode = .manual;
                    f.camera_pan = .{ .site = site, .visit = self.room_visit, .x = @as(i32, origin.x) << 16, .y = @as(i32, origin.y) << 16, .remaining = site.updates };
                    return false; // phase 0 only; even fast mode must yield
                }
            },
            0x1D, 0x4C => {
                // Other original camera writers (8009FB18, 8009FE00) have
                // unbound multiframe state. Preserve the existing unsupported
                // stop and never give their unknown output to a later A1C.
                if (self.packet.camera_pans != null) {
                    self.camera = .{ .unbound_writer = true };
                    for (&self.fibers) |*other| if (other.camera_pan != null) {
                        other.camera_block = .origin;
                    };
                }
                f.active = false;
                return false;
            },
            0x24 => { // Local room flag OR
                const mask = readByte(f) orelse return false;
                self.local_flags |= mask;
            },
            0x25 => { // Local room flag CLEAR
                const mask = readByte(f) orelse return false;
                if (mask == 0xFE) self.local_flags = 0 else self.local_flags &= ~mask;
            },
            0x28 => { // Interactive choice menu (`slot`, `hdr`, `count`, `count` pairs of `(bank, idx)`)
                const slot = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                const count = readByte(f) orelse return false;
                var choice = LiveChoice{
                    .count = @min(count, 4),
                    .owner_fiber = fiber_idx,
                };
                if (slot < max_actors and self.actors[slot].present) {
                    choice.speaker = self.actors[slot].name;
                    choice.portrait = self.actors[slot].portrait;
                }
                for (0..count) |ci| {
                    const bank = readByte(f) orelse return false;
                    const idx = readByte(f) orelse return false;
                    if (ci < 4) {
                        if (bank < room.dialogue_banks.len and idx < room.dialogue_banks[bank].len) {
                            choice.options[ci] = self.expandTokensInto(room.dialogue_banks[bank][idx], &self.choice_bufs[ci]);
                        } else if (idx < room.dialogues.len) {
                            choice.options[ci] = self.expandTokensInto(room.dialogues[idx], &self.choice_bufs[ci]);
                        }
                    }
                }
                if (choice.count > 0) {
                    self.active_choice = choice;
                    return false;
                }
            },
            0x29 => { // Branch jump table (`SLUS_009.58 @ 0x800A19D8`: `count`, `count` label IDs)
                const n = readByte(f) orelse return false;
                var target_label: u8 = 0;
                const chosen = if (n > 0 and self.last_choice < n) self.last_choice else 0;
                for (0..n) |bi| {
                    const lbl = readByte(f) orelse return false;
                    if (bi == chosen) target_label = lbl;
                }
                jumpToLabel(f, target_label);
            },
            0x2A => { // 8009F614..F72C: six operands including return half-cell coordinates
                const selector = readByte(f) orelse return false;
                const region = readByte(f) orelse return false;
                const area = readByte(f) orelse return false;
                const scene = readByte(f) orelse return false;
                const hx = readByte(f) orelse return false;
                const hy = readByte(f) orelse return false;
                self.pendBattle(room, f, opcode_pc, null, selector);
                self.pending_battle.?.site.war_return = .{ .region = region, .area = area, .scene = scene, .hx = hx, .hy = hy };
                return false;
            },
            0x2B => { // Actor speed fallback (`slot`, `speed`)
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
            },
            0x2C => if (self.packet.camera_pans != null) {
                self.camera.mode = .manual; // 8009DEAC sets 0x2000; no coordinate write
            },
            0x2D => if (self.packet.camera_pans != null) {
                self.camera.mode = .follow; // 8009DEC0 clears only that bit, not fiber work
            },
            0x2E => f.fast_mode = true,
            0x2F => f.fast_mode = false,
            0x30 => { // Actor relative move fallback (7 bytes)
                for (0..7) |_| _ = readByte(f) orelse return false;
            },
            0x31 => { // Fork N parallel sub-fibers (`N` sub-scripts terminated by `0xFF 0xFE`, joined by `0x32`)
                const n = readByte(f) orelse return false;
                f.fork_remaining = n;
            },
            0x32 => {}, // Join parallel sub-fibers
            0x33 => { // Unconditional jump to `0xFF <label>`
                const target_label = readByte(f) orelse return false;
                jumpToLabel(f, target_label);
            },
            0x35 => { // Wait story flag (eq, idx, mask)
                const eq = readByte(f) orelse return false;
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                const set = (self.story[idx] & mask) != 0;
                if ((eq == 1 and !set) or (eq != 1 and set)) {
                    f.pc -= 4;
                    return false;
                }
            },
            0x36 => { // Wait local flag (eq, mask)
                const eq = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                const set = (self.local_flags & mask) != 0;
                if ((eq == 1 and !set) or (eq != 1 and set)) {
                    f.pc -= 3;
                    return false;
                }
            },
            0x39 => self.controls_locked = true,
            0x3A => self.controls_locked = false,
            0x3E => {
                const mode = readByte(f) orelse return self.holdParty(.formation);
                const cid = readByte(f) orelse return self.holdParty(.formation);
                const slots = input.party_slots orelse return self.holdParty(.formation);
                if (cid == 0 or cid >= 128) return self.holdParty(.formation);
                // Native misses return before compaction. No path recruits.
                if (std.mem.indexOfScalar(u8, &slots, cid) != null) {
                    self.pending_party_change = .{ .before = slots, .operation = if (mode == 0) .{ .leave = cid } else .compact };
                    return false;
                }
            },
            0x42 => { // Inn rest / full party heal (`SLUS_009.58 @ 0x800A1C4C`: 0 operands, 60-tick rest)
                self.pending_service = .{ .kind = .inn, .id = 0, .price_per_member = 0 };
                return false;
            },
            0x47, 0x54 => {
                const first = readByte(f) orelse return self.holdParty(.status);
                const second = readByte(f) orelse return self.holdParty(.status);
                const cid = if (op == 0x47) second else first;
                const mode = if (op == 0x47) first else second;
                if (self.character_status) |*s| {
                    if (!s.write(cid, mode, input.party_slots)) return self.holdParty(.status);
                } else return self.holdParty(.status);
            },
            0x4B => return self.holdParty(.projection), // Field actor projection; no party member is added here.
            0x71 => {
                const slots = input.party_slots orelse return self.holdParty(.formation);
                self.pending_party_change = .{ .before = slots, .operation = .dismiss_non_hero };
                return false;
            },
            0x53 => { // 8009F75C; mode 2 is duel, selector F0 otherwise uses the staged callback
                const mode = readByte(f) orelse return false;
                const selector = readByte(f) orelse return false;
                self.pendBattle(room, f, opcode_pc, mode, selector);
                return false;
            },
            0x44 => { // Set actor tint/color (slot, mode, r, g, b) (`SLUS_009.58 @ 0x800A8D6C`)
                const slot = readByte(f) orelse return false;
                const mode = readByte(f) orelse return false;
                const r = readByte(f) orelse return false;
                const g = readByte(f) orelse return false;
                const b = readByte(f) orelse return false;
                if (slot < max_actors) {
                    self.actors[slot].tint_mode = mode;
                    self.actors[slot].tint_rgb = .{ r, g, b };
                }
            },
            0x45 => { // Field sound/state byte (`SLUS_009.58 @ 0x8009E920`: `GAME + 0x114D`)
                self.field_sound_param = readByte(f) orelse return false;
            },
            0x49 => { // Wait ticks
                const ticks = readByte(f) orelse return false;
                f.wait_ticks = ticks;
                return false;
            },
            0x4D, 0x5A => { // Actor pair stream (`slot`, pairs until `0x1E`)
                _ = readByte(f) orelse return false;
                var steps: usize = 0;
                while (steps < 64) : (steps += 1) {
                    const b = readByte(f) orelse return false;
                    if (b == 0x1E) break;
                    _ = readByte(f) orelse return false;
                }
            },
            0x4E => { // Field portrait override byte
                _ = readByte(f) orelse return false;
            },
            0x4F => { // Aux flag OR
                const mask = readByte(f) orelse return false;
                self.aux_flags |= mask;
            },
            0x50 => { // Aux flag CLEAR
                const mask = readByte(f) orelse return false;
                if (mask == 0xFE) self.aux_flags = 0 else self.aux_flags &= ~mask;
            },
            0x51 => { // Wait aux flag (`eq`, `mask`)
                const eq = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                const set = (self.aux_flags & mask) != 0;
                if ((eq == 1 and !set) or (eq != 1 and set)) {
                    f.pc -= 3;
                    return false;
                }
            },
            0x48 => { // Actor emote/effect (`SLUS_009.58 @ 0x800A92E8`: mode, slot[, effect_id]; preset 7 mirrored)
                const mode = readByte(f) orelse return false;
                const slot = readByte(f) orelse return false;
                const effect_id: u8 = if (mode == 1) (readByte(f) orelse return false) else 0;
                if (slot < max_actors) {
                    if (mode == 1) {
                        self.actors[slot].emote_id = effect_id;
                        self.actors[slot].emote_ticks = 45;
                        self.actors[slot].emote_mirrored = (effect_id == 7);
                    } else if (mode == 0) {
                        self.actors[slot].emote_id = 0;
                        self.actors[slot].emote_ticks = 0;
                        self.actors[slot].emote_mirrored = false;
                    }
                }
            },
            0x59 => { // Actor animation/pose (slot, mode[, val if mode == 2]) (`SLUS_009.58 @ 0x800A9B08`)
                const slot = readByte(f) orelse return false;
                const mode = readByte(f) orelse return false;
                const val: u8 = if (mode == 2) (readByte(f) orelse return false) else 0;
                if (slot < max_actors) {
                    self.actors[slot].pose_mode = mode;
                    self.actors[slot].pose_val = val;
                }
            },
            0x60 => { // Service/shop/inn call (`800a056c`): selector, 5 header bytes, tail_len, tail bytes
                const selector = readByte(f) orelse return false;
                for (0..5) |_| _ = readByte(f) orelse return false;
                const tail_len = readByte(f) orelse return false;
                for (0..tail_len) |_| _ = readByte(f) orelse return false;
                self.invalidatePartyOrigin();
                self.direct_quiet = false;
                if (region13ServiceKind(selector)) |k| {
                    self.pending_service = .{
                        .kind = k,
                        .id = selector,
                        .price_per_member = if (selector == 19) 0 else 100,
                        .region = room.region,
                        .area = room.area,
                        .scene = room.scene_index,
                        .event = f.event_index,
                        .pc = @intCast(opcode_pc),
                    };
                    return false;
                }
            },
            0x61 => { // Chest/event flag OR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                self.event_flags[idx] |= mask;
            },
            0x62 => { // Chest/event flag CLEAR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                self.event_flags[idx] &= ~mask;
            },
            0x63 => { // Temp flag OR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                self.temp_flags[idx] |= mask;
            },
            0x64 => { // Temp flag CLEAR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                self.temp_flags[idx] &= ~mask;
            },
            0x65 => { // Screen/BGM control (`SLUS_009.58 @ 0x800A1DB4`: cmd, id)
                const cmd = readByte(f) orelse return false;
                const id = readByte(f) orelse return false;
                if (cmd == 0) {
                    self.pending_bgm = id;
                } else if (cmd == 2) {
                    self.pending_bgm = 0;
                }
            },
            0x68 => { // Actor layer/priority (3 bytes: mode, slot, val) (`SLUS_009.58 @ 0x800A8A04`)
                _ = readByte(f) orelse return false;
                const slot = readByte(f) orelse return false;
                const val = readByte(f) orelse return false;
                if (slot < max_actors) {
                    self.actors[slot].layer_priority = val;
                }
            },
            0x73 => { // Legacy packet: preserves the previous width-only behavior.
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
            },
            0x1E => { // Overlay callback argument bytes (`b1`, `count`, `count` bytes)
                const cb_id = readByte(f) orelse return false;
                const count = readByte(f) orelse return false;
                var first_arg: u8 = 0;
                for (0..count) |i| {
                    const b = readByte(f) orelse return false;
                    if (i == 0) first_arg = b;
                }
                self.last_overlay_callback = .{ cb_id, first_arg };
                // Unified mid-game FMV callback convention: cb_id 0xF0 triggers CDROM/300_MOVI/<movie>.STR.
                if (input.live_services and cb_id == 0xF0 and count >= 1) {
                    _ = self.requestMidGameMovie(first_arg);
                }
            },
            0x34 => { // Counted party formation placement (`SLUS_009.58 @ 0x800A8008`: count, count x 5 bytes)
                if (!input.live_services or self.portable_stages) {
                    self.invalidatePartyOrigin();
                    self.direct_quiet = false;
                    f.active = false;
                    return false;
                }
                const count = readByte(f) orelse return false;
                for (0..count) |i| {
                    const slot_raw = readByte(f) orelse return false;
                    const hx = readByte(f) orelse return false;
                    const hy = readByte(f) orelse return false;
                    const dir = readByte(f) orelse return false;
                    _ = readByte(f) orelse return false;
                    const slot: usize = if (slot_raw < max_actors) slot_raw else 1 + (i % 7);
                    self.actors[slot].present = true;
                    self.actors[slot].visible = true;
                    self.actors[slot].x = @as(i32, hx) * 8;
                    self.actors[slot].y = @as(i32, hy) * 8;
                    self.actors[slot].facing = psxToDir(dir);
                }
            },
            0x41 => { // Live party placement (`SLUS_009.58 @ 0x800A80B0`: count, count x 5 bytes)
                if (!input.live_services or self.portable_stages) {
                    self.direct_quiet = false;
                    f.active = false;
                    return false;
                }
                const count = readByte(f) orelse return false;
                for (0..count) |i| {
                    const hx = readByte(f) orelse return false;
                    const hy = readByte(f) orelse return false;
                    _ = readByte(f) orelse return false;
                    _ = readByte(f) orelse return false;
                    const dir = readByte(f) orelse return false;
                    const slot: usize = 1 + (i % 7);
                    self.actors[slot].present = true;
                    self.actors[slot].visible = true;
                    self.actors[slot].x = @as(i32, hx) * 8;
                    self.actors[slot].y = @as(i32, hy) * 8;
                    self.actors[slot].facing = psxToDir(dir);
                }
            },
            0x1F => { // 800A0C6C..E30: stage a physical bank, not a camera scroll.
                const raw = [3]u8{ readByte(f) orelse return false, readByte(f) orelse return false, readByte(f) orelse return false };
                if (self.portable_stages) {
                    const after = f.pc;
                    f.pc = opcode_pc;
                    const step = if (input.stage) |port| port.drive(port.owner, self, fiber_idx, opcode_pc, raw, f.stage_token) else StageStep{ .held = error.MissingS2StageHost };
                    switch (step) {
                        .wait => |token| {
                            self.unsaved_stage = true;
                            f.stage_token = token;
                            f.stage_block = null;
                            return false;
                        },
                        .held => |e| {
                            f.stage_block = e;
                            return false;
                        },
                        .advance => {
                            if (raw[0] <= 2) self.staged_areas[@intFromBool(raw[0] != 0)] = .{ .region = raw[1], .area = raw[2] };
                            f.stage_token = null;
                            f.stage_block = null;
                            f.pc = after;
                        },
                    }
                } else {
                    if (raw[0] <= 2) self.staged_areas[@intFromBool(raw[0] != 0)] = .{ .region = raw[1], .area = raw[2] };
                }
            },
            0x20 => { // Staged area transfer (8009EC18..F13C)
                const mode = readByte(f) orelse return false;
                const scene = readByte(f) orelse return false;
                if (mode > 9) {
                    f.active = false;
                    return false;
                }
                const expanded = mode == 9 and scene != 0xFA;
                const hx: i32 = if (expanded) blk: {
                    const h = readByte(f) orelse return false;
                    const l = readByte(f) orelse return false;
                    break :blk @as(i32, h) * 100 + l;
                } else @as(i32, readByte(f) orelse return false);
                const hy: i32 = if (expanded) blk: {
                    const h = readByte(f) orelse return false;
                    const l = readByte(f) orelse return false;
                    break :blk @as(i32, h) * 100 + l;
                } else @as(i32, readByte(f) orelse return false);
                const target_area: ?StagedArea = switch (mode) {
                    0, 2, 9 => self.staged_areas[1],
                    1, 3 => self.staged_areas[0],
                    4...8 => .{ .region = room.region, .area = room.area },
                    else => null,
                };
                if (target_area) |t| {
                    if (self.resolveAreaWarp(t.region, t.area, scene, hx, hy)) |warp| {
                        self.pending_warp = warp;
                        f.active = false;
                        return false;
                    }
                }
            },
            0x21 => { // Project party actors into slots 1..7 (`count`, `count` char IDs)
                const count = readByte(f) orelse return false;
                for (0..count) |pi| {
                    const cid = readByte(f) orelse return false;
                    if (pi < 7) {
                        var name: []const u8 = switch (cid) {
                            80 => "Jowy",
                            18 => "Nanami",
                            3 => "Viktor",
                            2 => "Flik",
                            else => "",
                        };
                        var sprite: ?field.Frame = null;
                        var portrait: ?field.Rect = null;
                        for (room.actors) |ra| {
                            if (ra.char_id == cid) {
                                if (ra.name.len > 0) name = ra.name;
                                sprite = ra.sprite;
                                portrait = ra.portrait;
                                break;
                            }
                        }
                        self.actors[1 + pi] = .{
                            .present = true,
                            .visible = false,
                            .slot = @intCast(1 + pi),
                            .char_id = cid,
                            .name = name,
                            .x = input.hero_x,
                            .y = input.hero_y,
                            .facing = input.hero_facing,
                            .sprite = sprite,
                            .portrait = portrait,
                        };
                    }
                }
            },
            0x22 => { // Clear/hide projected party actors in slots 1..7
                for (self.actors[1..8]) |*a| {
                    a.present = false;
                    a.visible = false;
                }
            },
            0x26, 0x27, 0x3B, 0x40, 0x52, 0x58, 0x5F, 0x67, 0x6E, 0x6F => {},
            0x3F => {
                const count = readByte(f) orelse return false;
                for (0..count) |_| _ = readByte(f) orelse return false;
            },
            0x43 => {
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                const count = readByte(f) orelse return false;
                for (0..2 + 2 * @as(usize, count)) |_| _ = readByte(f) orelse return false;
            },
            0x4A, 0x57, 0x66, 0x6C, 0x79, 0x7A, 0x85 => {
                _ = readByte(f) orelse return false;
            },
            0x3D, 0x5B, 0x6B, 0x6D, 0x75, 0x7E, 0x82 => {
                for (0..2) |_| _ = readByte(f) orelse return false;
            },
            0x5D, 0x72, 0x7F => {
                for (0..3) |_| _ = readByte(f) orelse return false;
            },
            0x37, 0x5E, 0x77, 0x78 => {
                for (0..4) |_| _ = readByte(f) orelse return false;
            },
            0x74 => { // Relative character level scaling (`SLUS_009.58 @ 0x800A2310`: target_cid, ref_cid, sign, delta)
                const target_cid = readByte(f) orelse return false;
                const ref_cid = readByte(f) orelse return false;
                const sign_mode = readByte(f) orelse return false;
                const delta = readByte(f) orelse return false;
                if (input.live_services and !self.portable_stages and target_cid != 0 and ref_cid != 0) {
                    self.pending_level_scale = .{
                        .target_cid = target_cid,
                        .ref_cid = ref_cid,
                        .subtract = sign_mode != 0,
                        .delta = delta,
                    };
                }
            },
            0x55 => {
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                const count = readByte(f) orelse return false;
                for (0..count) |_| _ = readByte(f) orelse return false;
            },
            0x56, 0x5C, 0x76 => {
                for (0..5) |_| _ = readByte(f) orelse return false;
            },
            0x38 => {
                for (0..7) |_| _ = readByte(f) orelse return false;
            },
            0x7B => { // Event timer control (`SLUS_009.58 @ 0x800A2430`: mode, slot[, delta])
                const mode = readByte(f) orelse return false;
                const slot = readByte(f) orelse return false;
                const delta: u8 = if (mode == 2 or mode == 3) (readByte(f) orelse return false) else 0;
                if (slot < self.timers.len) {
                    switch (mode) {
                        0 => self.timers[slot] = .{ .active = true, .elapsed_sec = 0 },
                        1 => self.timers[slot] = .{ .active = false, .elapsed_sec = 0 },
                        2 => self.timers[slot].elapsed_sec +|= delta,
                        3 => self.timers[slot].elapsed_sec -|= delta,
                        else => {},
                    }
                }
            },
            0x80 => {
                _ = readByte(f) orelse return false;
                const count = readByte(f) orelse return false;
                for (0..count) |_| _ = readByte(f) orelse return false;
            },
            0x81 => {
                const mode = readByte(f) orelse return false;
                const rem: usize = if (mode == 0) 3 else 2;
                for (0..rem) |_| _ = readByte(f) orelse return false;
            },
            0x6A => { // Copy actor XY (`SLUS_009.58 @ 0x800A4DFC`: src_slot, dst_slot)
                if (self.packet.actor_motion != null) {
                    self.invalidatePartyOrigin();
                    self.direct_quiet = false;
                    f.active = false;
                    return false;
                }
                const src_slot = readByte(f) orelse return false;
                const dst_slot = readByte(f) orelse return false;
                if (src_slot < max_actors and dst_slot < max_actors) {
                    self.actors[dst_slot].x = self.actors[src_slot].x;
                    self.actors[dst_slot].y = self.actors[src_slot].y;
                }
            },
            0x69 => { // Audio/SFX request (`SLUS_009.58 @ 0x800A1E80`: 3 bytes)
                if (input.live_services and !self.portable_stages) {
                    const b0 = readByte(f) orelse return false;
                    const b1 = readByte(f) orelse return false;
                    const b2 = readByte(f) orelse return false;
                    if (b0 != 0 or b2 != 0) self.pending_sfx = (@as(u16, b1) << 8) | b2;
                } else {
                    // Unknown original audio/CD work must not leave an apparently
                    // verified program bank. This does not acknowledge or perform
                    // the audio request; preserve the existing unsupported stop.
                    if (self.portable_stages) {
                        if (input.stage) |port| port.invalidate(port.owner, self);
                    }
                    f.active = false;
                    return false;
                }
            },
            0x70, 0x86 => {
                const bound_script = self.current_room == room and f.event_index < room.events.len and
                    std.mem.eql(u8, f.script_hex, room.events[f.event_index].script_hex);
                const row = if (bound_script and self.packet.program_writes != null) program.lookup(self.packet.program_writes.?, room.room_id, f.event_index, opcode_pc) else null;
                if (row) |r| {
                    if (r.apply(&self.program_args, f.script_hex, room.room_id, f.event_index, opcode_pc)) |_| {
                        f.pc = r.after();
                        self.party_args = self.partyArgSource(fiber_idx, r, input);
                        return true;
                    } else |_| {}
                }
                if (input.live_services and !self.portable_stages) {
                    const count = readByte(f) orelse return false;
                    for (0..count) |_| _ = readByte(f) orelse return false;
                    return true;
                }
                // Missing/corrupt/old/out-of-mode operands: do not advance
                // or publish any prefix; this is not a default-width opcode.
                f.pc = opcode_pc;
                self.program_hold = .unbound_write;
                return false;
            },
            0x46 => {
                if (input.live_services and !self.portable_stages) {
                    const slot = readByte(f) orelse return false;
                    _ = readByte(f) orelse return false;
                    self.invalidatePartyOrigin();
                    self.direct_quiet = false;
                    if (self.staged_areas[@intFromBool(slot != 0)]) |staged| {
                        if (staged.region == 13) if (region13ServiceKind(staged.area)) |k| {
                            self.pending_service = .{
                                .kind = k,
                                .id = staged.area,
                                .price_per_member = if (staged.area == 19) 0 else 100,
                                .region = room.region,
                                .area = room.area,
                                .scene = room.scene_index,
                                .event = f.event_index,
                                .pc = @intCast(opcode_pc),
                            };
                            return false;
                        };
                    }
                    return true;
                }
                // 800A0AC8 requests the *live* staged program. Argument
                // bytes are not a registration, completion, or party change.
                f.pc = opcode_pc;
                // A46's native +0B test precedes its operands. While a
                // stage issuer may still publish, yield only this fiber.
                if (self.portable_stages and (input.stage == null or !input.stage.?.ready(input.stage.?.owner, self))) {
                    f.stage_block = error.AwaitingS2ProgramStage;
                    return false;
                }
                f.stage_block = null;
                self.program_hold = .unbound_callback;
                self.program_caller = fiber_idx;
                if (self.party_args) |*s| {
                    if ((s.phase == .written or s.phase == .next_frame) and s.fiber == fiber_idx and self.stillAdjacent(s.*)) {
                        s.phase = .at_call;
                    } else self.expirePartyArgs();
                }
                // A request does not invoke the original overlay. Keep the
                // witness only for an authentic pending site with the staged
                // host; that host must still qualify the *resident worker*.
                if (!self.portable_stages or input.stage == null or self.pendingProgram() == null)
                    self.invalidatePartyOrigin();
                return false;
            },
            0x7C => { // Area flag OR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                self.area_flags[idx] |= mask;
            },
            0x7D => { // Area flag CLEAR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                self.area_flags[idx] &= ~mask;
            },
            0x83 => { // Recruit flag OR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                if (idx < self.recruit_flags.len) self.recruit_flags[idx] |= mask;
            },
            0x84 => { // Recruit flag CLEAR
                const idx = readByte(f) orelse return false;
                const mask = readByte(f) orelse return false;
                if (idx < self.recruit_flags.len) self.recruit_flags[idx] &= ~mask;
            },
            else => {
                // 800A1128 and 800A1878 project/dispose scene actors;
                // 800A7B50/800A809C place scene records, not save +9465.
                // These dropped projections are not physical-roster facts.
                switch (op) {
                    0x21, 0x22, 0x40, 0x41 => {},
                    else => self.invalidatePartyOrigin(),
                }
                // Do not give a later direct worker a fabricated zero timer or
                // old high XY halves after a discarded actor/overlay callback.
                self.direct_quiet = false;
                // Unknown or area-specific auxiliary opcode: terminate this fiber cleanly
                // rather than desyncing or stalling the frame loop.
                f.active = false;
                return false;
            },
        }
        return true;
    }
};

test "rest or an alternate native VARIA writer expires numerical custody independently of slots" {
    const packet = Packet{ .schema = schema_id, .rooms = &.{.{
        .room_id = "r",
        .area_id = "A",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .encounter_gate = 0,
        .actors = &.{},
        .events = &.{},
    }} };
    var vm = State.init(&packet);
    vm.enterRoom("r");
    vm.party_origin_slots = .{ 1, 0, 0, 0, 0, 0, 0, 0 };
    vm.cold_unformed_varia = true;
    vm.fibers[0] = .{ .active = true, .trigger_mask = 1, .script_hex = "42fffe" };
    _ = vm.execOpcode(&packet.rooms[0], 0, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    try std.testing.expect(!vm.cold_unformed_varia and vm.party_origin_slots != null and vm.party_origin_slots.?[0] == 1);
    // A74 reads a reference CID and can raise another through 80073E24.
    // The unimplemented handler cannot keep an unformed source loan alive.
    const relative = Fiber{ .script_hex = "7450010001fffe" };
    try std.testing.expect(!vm.quietUnformedVaria(&relative, 0x74, 0));
}

test "S2 Event VM executes real VA01 tent doorway warp, story flags, actor placement, and dialogue" {
    const packet = Packet{
        .schema = schema_id,
        .rooms = &.{
            .{
                .room_id = "va01_room_0",
                .area_id = "VA01",
                .region = 0,
                .area = 0,
                .scene_index = 0,
                .dialogues = &.{ "Good morning, Riou.", "Surprise attack!" },
                .actors = &.{.{
                    .slot = 8,
                    .char_id = 80,
                    .name = "Jowy",
                    .x = 128,
                    .y = 128,
                    .visible = false,
                }},
                .events = &.{
                    // trig=0x02 room-init: fast-mode ON, place slot 8 at (47,85), show slot 8, fast-mode OFF!
                    .{ .trigger_mask = 0x02, .predicate_hex = "00ff", .script_hex = "2e02082f5500082ffffe" },
                    // trig=0x01 real VA01 Scene 0 ev[12]: step into lower-left tent doorway (hx=44, hy=82..83, facing UP) -> warp to room 1 (19, 29)!
                    .{ .trigger_mask = 0x01, .predicate_hex = "012c2c0252530901ff", .script_hex = "0900010c01131dfffe" },
                    // trig=0x01 talk to actor slot 8 -> actor 8 speaks dialogue 0x0001!
                    .{ .trigger_mask = 0x01, .predicate_hex = "0508ff", .script_hex = "18080001fffe" },
                },
            },
            .{
                .room_id = "va01_room_1",
                .area_id = "VA01",
                .region = 0,
                .area = 0,
                .scene_index = 1,
                .crop_x = 0,
                .crop_w = 320,
                .dialogues = &.{},
                .actors = &.{},
                .events = &.{},
            },
        },
    };
    try packet.validate();

    var vm = State.init(&packet);
    vm.enterRoom("va01_room_0");
    // Room-init script automatically placed and showed Jowy (slot 8) at (47*8=376, 85*8=680)!
    try std.testing.expect(vm.actors[8].visible);
    try std.testing.expectEqual(@as(i32, 376), vm.actors[8].x);
    try std.testing.expectEqual(@as(i32, 680), vm.actors[8].y);

    // Talk to Jowy from (360, 680) facing right -> opens dialogue 1!
    vm.tick(.{ .hero_x = 360, .hero_y = 680, .hero_facing = .right, .action = true, .scene_ticks = 1 });
    try std.testing.expect(vm.active_dialogue != null);
    try std.testing.expectEqualStrings("Jowy", vm.active_dialogue.?.speaker);
    try std.testing.expectEqualStrings("Surprise attack!", vm.active_dialogue.?.text);
    // Confirm twice (reveal complete -> close).
    vm.tick(.{ .hero_x = 360, .hero_y = 680, .hero_facing = .right, .action = true, .scene_ticks = 2 });
    vm.tick(.{ .hero_x = 360, .hero_y = 680, .hero_facing = .right, .action = true, .scene_ticks = 3 });
    try std.testing.expect(vm.active_dialogue == null);

    // Step into tent doorway (hx=44 -> 352, hy=83 -> 664, facing UP):
    // Tick 10 executes `0x09 00 01` (sets story[0] |= 1); Tick 11 executes `0x0C 01 13 1D` (warps to va01_room_1).
    vm.tick(.{ .hero_x = 352, .hero_y = 664, .hero_facing = .up, .scene_ticks = 10 });
    try std.testing.expectEqual(@as(u8, 1), vm.story[0]);
    try std.testing.expect(vm.takeWarp() == null);
    vm.tick(.{ .hero_x = 352, .hero_y = 664, .hero_facing = .up, .scene_ticks = 11 });
    const warp = vm.takeWarp().?;
    try std.testing.expectEqualStrings("va01_room_1", warp.room_id);
    try std.testing.expectEqual(@as(i32, 152), warp.x);
    try std.testing.expectEqual(@as(i32, 232), warp.y);
}

test "S2 Event VM queues typed host hooks for battle, party removal, inn service, and BGM" {
    const packet = Packet{
        .schema = schema_id,
        .rooms = &.{.{
            .room_id = "va01_room_0",
            .area_id = "VA01",
            .region = 0,
            .area = 0,
            .scene_index = 0,
            .actors = &.{},
            .events = &.{
                // fast_mode ON -> BGM 0x05 -> remove active char 80 (0x50) -> inn rest (0x42) -> battle 0x03 (0x53 01 03)
                .{ .trigger_mask = 0x01, .predicate_hex = "00ff", .script_hex = "2e6500053e005042530103fffe" },
            },
        }},
    };
    try packet.validate();

    var vm = State.init(&packet);
    vm.enterRoom("va01_room_0");

    // Tick 1 executes fast_mode, BGM 5, then yields at the existing member removal.
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1, .party_slots = .{ 1, 80, 0, 0, 0, 0, 0, 0 } });
    try std.testing.expectEqual(@as(?u16, 5), vm.takeBgm());
    const remove = vm.pending_party_change.?;
    try std.testing.expectEqual(@as(u8, 80), remove.operation.leave);
    vm.finishPartyRemoval(remove.before, .{ 1, 0, 0, 0, 0, 0, 0, 0 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    const svc = vm.takeService().?;
    try std.testing.expectEqual(ServiceKind.inn, svc.kind);
    try std.testing.expect(vm.pending_battle == null);

    // Tick 2 resumes after service cleared and yields at scripted battle 3 (0x53 01 03).
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    try std.testing.expectEqual(@as(u8, 3), vm.pending_battle.?.site.selector);
    try std.testing.expect(vm.pending_battle.?.site.ordinary());
}

test "program argument staging belongs to the current fiber script; older packets, callback and checkpoint do not invent a consumer" {
    const t = std.testing;
    // Real operand grammar; deliberately constructed a zero halfword after
    // four bytes to distinguish physical suffix retention from zero-filling.
    const script = "2e7004017000ff86010009aa01460000fffe";
    const packet = Packet{ .schema = schema_id, .rooms = &.{.{
        .room_id = "room",
        .area_id = "area",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = script }},
    }}, .program_writes = &.{
        .{ .room_id = "room", .event = 0, .pc = 1, .encoding = .bytes, .values_hex = "017000ff" },
        .{ .room_id = "room", .event = 0, .pc = 7, .encoding = .halfwords, .values_hex = "00" },
    } };
    try program.verify(t.allocator, packet.rooms, packet.program_writes.?);
    var vm = State.init(&packet);
    vm.bindRoom("room");
    const safe = try vm.checkpoint("room");
    vm.enterRoom("room");
    try t.expectEqual([5]?u8{ 0, 0, 0, 0xff, null }, vm.program_args[0..5].*);
    try t.expect(vm.story[0xaa] == 1 and vm.fibers[0].pc == 13 and vm.program_hold == .unbound_callback);
    try t.expect(vm.pending_party_change == null and vm.pending_service == null and vm.hasActiveModal());
    const before = vm.room_visit;
    vm.enterRoom("other");
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .action = true });
    try t.expect(vm.room_visit == before and vm.fibers[0].pc == 13);
    try t.expectError(error.GameBusy, vm.checkpoint("room"));
    try vm.restoreCheckpoint("room", &safe);
    try t.expect(vm.room_visit > before and vm.program_hold == null and vm.story[0xaa] == 0);
    try t.expectEqual(program.unknown, vm.program_args);
    vm.program_args[2] = 17; // even if no job is currently pumping
    try t.expectError(error.GameBusy, vm.checkpoint("room"));
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    try t.expectEqual(program.unknown, vm.program_args); // unknown, not a zero write
    _ = try vm.checkpoint("room");

    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    vm.fibers[0] = .{ .active = true, .event_index = 0, .pc = 1, .script_hex = "007004017000ff86010009aa01460000fffe" };
    try t.expect(!vm.execOpcode(&packet.rooms[0], 0, input));
    try t.expect(vm.program_hold == .unbound_write and vm.fibers[0].pc == 1);
    try t.expectEqual(program.unknown, vm.program_args);
    var old = packet;
    old.program_writes = null;
    var legacy = State.init(&old);
    legacy.enterRoom("room");
    try t.expect(legacy.program_hold == .unbound_write and legacy.fibers[0].pc == 1 and legacy.story[0xaa] == 0);
    try t.expectEqual(program.unknown, legacy.program_args);
    try t.expectError(error.GameBusy, legacy.checkpoint("room"));
}

test "real VA01 and VD16 event writes at their actual PCs stop at the following A46 without consuming it" {
    const t = std.testing;
    const path = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_PROGRAM_SCOPE") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer t.allocator.free(path);
    var dir = try std.Io.Dir.cwd().openDir(t.io, path, .{});
    defer dir.close(t.io);
    const raw = try dir.readFileAlloc(t.io, "s2_events.zon", t.allocator, .limited(max_bytes));
    defer t.allocator.free(raw);
    const pack = try load(t.allocator, raw);
    defer pack.deinit();
    const Case = struct { room: []const u8, event: u16, pc: usize, after: usize, dest: []const u8 };
    for ([_]Case{
        .{ .room = "va01_room_1", .event = 14, .pc = 0, .after = 6, .dest = &.{ 1, 1, 80, 1 } },
        .{ .room = "vd16_room_0", .event = 42, .pc = 12, .after = 15, .dest = &.{ 3, 0 } },
    }) |c| {
        // Observe the individual dispatch boundary, not campaign reachability.
        var vm = State.init(&pack.value);
        vm.bindRoom(c.room);
        const room = vm.current_room.?;
        const ev = room.events[c.event];
        vm.fibers[0] = .{ .active = true, .event_index = c.event, .trigger_mask = ev.trigger_mask, .script_hex = ev.script_hex, .pc = c.pc };
        const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
        try t.expect(vm.execOpcode(room, 0, input));
        var expected = program.unknown;
        for (c.dest, 0..) |n, i| expected[i] = n;
        try t.expectEqual(expected, vm.program_args);
        try t.expectEqual(c.after, vm.fibers[0].pc);
        try t.expectEqual(@as(?u8, 0x46), vm.fibers[0].peekByte(c.after));
        try t.expect(!vm.execOpcode(room, 0, input));
        try t.expect(vm.program_hold == .unbound_callback and vm.fibers[0].pc == c.after);
        vm.tick(input);
        try t.expectEqual(expected, vm.program_args);
        try t.expect(vm.pending_party_change == null and vm.pending_service == null and vm.character_status == null);
        try t.expectEqual(@as([128]u8, @splat(0)), vm.recruit_flags);
        try t.expectError(error.GameBusy, vm.checkpoint(c.room));
    }
}

test "A1C independent fibers use native last-writer order and retain the shared manual scroll" {
    const ps = program.pan;
    const e = [_]EventEntry{
        .{ .trigger_mask = 0x80, .predicate_hex = "1d0001ff", .script_hex = "1c000107640001fffe" },
        .{ .trigger_mask = 0x80, .predicate_hex = "1d0002ff", .script_hex = "1c030106640002fffe" },
        .{ .trigger_mask = 0x80, .predicate_hex = "1d0101ff", .script_hex = "2d640101fffe" },
    };
    const rows = [_]ps.Site{
        ps.lower("r", 0, &.{ 0x1c, 0, 1, 7 }, 0, .{ .exact = 3 }, .ordinary).?,
        ps.lower("r", 1, &.{ 0x1c, 3, 1, 6 }, 0, .{ .exact = 3 }, .ordinary).?,
    };
    const packet = Packet{ .schema = schema_id, .camera_pans = &rows, .rooms = &.{.{ .room_id = "r", .area_id = "A", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &e }} };
    const view = FieldView{ .room_id = "r", .scroll = .{ .x = 10, .y = 20 } };
    const other = FieldView{ .room_id = "r", .scroll = .{ .x = 31, .y = 45 } };
    const input = TickInput{ .hero_x = 191, .hero_y = 181, .hero_facing = .down, .entry_view = other };
    var vm = State.init(&packet);
    vm.enterRoomAt("r", .{ .hero_x = 170, .hero_y = 156, .hero_facing = .down, .entry_view = view });
    vm.temp_flags[0] = 3;
    vm.tick(input); // no new hero sample before the pumps, no draw on issue
    try std.testing.expectEqual(view.scroll, vm.cameraScroll().?);
    try std.testing.expect(vm.fibers[0].camera_pan.?.remaining == 1 and vm.fibers[1].camera_pan.?.remaining == 2);
    vm.afterFieldFollow(vm.room_visit, other); // lock prevents same-frame follow
    vm.tick(input);
    try std.testing.expect(vm.fibers[0].camera_pan == null and vm.fibers[1].camera_pan.?.remaining == 1);
    try std.testing.expectEqual(CameraScroll{ .x = 14, .y = 20 }, vm.cameraScroll().?);
    vm.tick(input);
    try std.testing.expectEqual(CameraScroll{ .x = 18, .y = 20 }, vm.cameraScroll().?);
    vm.tick(input);
    try std.testing.expectEqual(@as(u8, 0), vm.temp_flags[0]);
    try std.testing.expectError(error.GameBusy, vm.checkpoint("r"));
    vm.temp_flags[1] = 1;
    vm.tick(input); // A2D alone changes only the mask
    try std.testing.expect(vm.camera.mode == .follow);
    vm.afterFieldFollow(vm.room_visit + 1, other);
    try std.testing.expectEqual(CameraScroll{ .x = 18, .y = 20 }, vm.camera.position.?);
    vm.afterFieldFollow(vm.room_visit, other);
    try std.testing.expect(vm.cameraScroll() == null);
    vm.tick(input);
    const saved = try vm.checkpoint("r");
    try std.testing.expectEqual(other.scroll, saved.camera_follow.?);
    try saved.validateFollow(960, 960, 191, 181);
    try std.testing.expectError(error.InvalidSave, saved.validateFollow(960, 960, 190, 181));
    try vm.restoreCheckpoint("r", &saved);
    try std.testing.expect(vm.camera.mode == .follow and std.meta.eql(vm.camera.position.?, other.scroll));
    var old = saved;
    old.camera_follow = null;
    try vm.restoreCheckpoint("r", &old);
    vm.afterFieldFollow(vm.room_visit, other);
    vm.temp_flags[0] = 1;
    vm.tick(input);
    try std.testing.expect(vm.fibers[0].active and vm.fibers[0].pc == 0 and vm.fibers[0].camera_block == .origin and vm.cameraScroll() == null);
    try std.testing.expectError(error.GameBusy, vm.checkpoint("r"));
}

test "A1C never borrows missing or different-room view, or an unresolved camera writer" {
    const ev = EventEntry{ .trigger_mask = 1, .predicate_hex = "ff", .script_hex = "1c030107090001fffe" };
    const site = program.pan.lower("r", 0, &.{ 0x1c, 3, 1, 7 }, 0, .{ .exact = 3 }, .ordinary).?;
    const r = RoomEvents{ .room_id = "r", .area_id = "A", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &.{ev} };
    const packet = Packet{ .schema = schema_id, .rooms = &.{r}, .camera_pans = &.{site} };
    const foreign = FieldView{ .room_id = "another", .scroll = .{ .x = 15, .y = 34 } };
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .entry_view = foreign };
    var unknown = State.init(&packet);
    unknown.enterRoomAt("r", input);
    unknown.tick(input);
    try std.testing.expect(unknown.fibers[0].pc == 0 and unknown.fibers[0].camera_block == .origin and unknown.cameraScroll() == null and unknown.story[0] == 0);
    const valid = FieldView{ .room_id = "r", .scroll = .{ .x = 15, .y = 34 } };
    unknown.afterFieldFollow(unknown.room_visit, valid);
    unknown.tick(input);
    try std.testing.expect(unknown.fibers[0].pc == 0 and unknown.fibers[0].camera_pan == null and unknown.story[0] == 0);

    var missing = packet;
    missing.camera_pans = &.{};
    var vm = State.init(&missing);
    vm.enterRoomAt("r", .{ .hero_x = 175, .hero_y = 170, .hero_facing = .down, .entry_view = valid });
    vm.tick(input);
    try std.testing.expect(vm.fibers[0].camera_block == .source and vm.cameraScroll() == null);

    // A genuine unhandled diagonal/recenter fiber must invalidate the
    // prior; its still-unobserved original tail may outlive another A2D.
    for ([_][]const u8{ "4c020d000d04fffe", "1d04fffe" }) |unhandled| {
        const foreign_writer = EventEntry{ .trigger_mask = 2, .predicate_hex = "ff", .script_hex = unhandled };
        var wr = r;
        wr.events = &.{ ev, foreign_writer };
        var w = packet;
        w.rooms = &.{wr};
        var active = State.init(&w);
        active.enterRoomAt("r", .{ .hero_x = 175, .hero_y = 170, .hero_facing = .down, .entry_view = valid });
        active.afterFieldFollow(active.room_visit, valid);
        active.tick(input);
        try std.testing.expect(active.camera.unbound_writer and active.fibers[0].camera_block == .origin and active.story[0] == 0);
    }
    try std.testing.expectEqual(CameraScroll{ .x = 0, .y = 0 }, followScroll(256, 160, 30, 60));
    try std.testing.expectEqual(CameraScroll{ .x = -64, .y = -80 }, followScroll(256, 160, 200, 150));
}

test "native A31 waits for independently owned first-PC departure and one further poll" {
    const t = std.testing;
    const site = program.actor_paths.Site{ .room_id = "r", .event = 0, .pc = 0, .slot = null, .body = .{
        .fork = .{ .join_pc = 7, .children = &.{.{ .start_pc = 2, .end_pc = 7 }} },
    } };
    const script = "3101490208fffe32fffe";
    const packet = Packet{ .schema = schema_id, .actor_paths = &.{site}, .rooms = &.{.{
        .room_id = "r",
        .area_id = "VA01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = script }},
    }} };
    var vm = State.init(&packet);
    vm.bindRoom("r");
    const room = vm.current_room.?;
    const root = &packet.actor_paths.?[0];
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script, .fast_mode = true };
    try t.expectError(error.UnboundS2ActorFork, vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].fork == null and !vm.fibers[1].active);
    vm.fibers[0].fast_mode = false;
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[1].event_index == 0xffff and vm.fibers[1].child_of == 0 and vm.fibers[1].trigger_mask == 0x80);
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    for (0..2) |_| {
        vm.pumpFibers(0x80, input);
        try t.expect(vm.fibers[1].pc == 2 and !try vm.stepNativeFork(room, 0, root));
    }
    vm.fibers[1].pc = 4; // unobserved edit cannot impersonate native progress
    try t.expectError(error.UnboundS2ForkChild, vm.stepNativeFork(room, 0, root));
    vm.fibers[1].pc = 2;
    vm.pumpFibers(0x80, input); // literal countdown retires, child still active
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 4);
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    try t.expect(try vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].pc == 8 and vm.fibers[0].fork == null and vm.fibers[1].active);
    vm.pumpFibers(0x80, input);
    try t.expect(!vm.fibers[1].active and vm.fibers[1].pc == 7);
}

test "native child cannot turn its first unsupported descriptor action into parent acknowledgement" {
    const t = std.testing;
    const site = program.actor_paths.Site{ .room_id = "r", .event = 0, .pc = 0, .slot = null, .body = .{
        .fork = .{ .join_pc = 7, .children = &.{.{ .start_pc = 2, .end_pc = 7 }} },
    } };
    const script = "3101460200fffe32fffe";
    const packet = Packet{ .schema = schema_id, .actor_paths = &.{site}, .rooms = &.{.{
        .room_id = "r",
        .area_id = "VA01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = script }},
    }} };
    var vm = State.init(&packet);
    vm.bindRoom("r");
    const room = vm.current_room.?;
    const root = &packet.actor_paths.?[0];
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script };
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    vm.pumpFibers(0x80, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 2 and vm.fibers[1].actor_hold.? == @as(anyerror, error.UnboundS2ForkChildOpcode));
    try t.expect(vm.program_hold == null and vm.pendingProgram() == null);
    try t.expectError(error.UnboundS2ForkChild, vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].pc == 0 and vm.fibers[0].fork != null);
}

test "authored A02 places a player on closed ground; only the bound scene actor can be parked offscreen" {
    const t = std.testing;
    const id = "t";
    const fr: field.Room = .{ .id = id, .title = "r", .width = 32, .height = 32, .walkable = "0000000000000000", .draws = &.{}, .npcs = &.{}, .exits = &.{} };
    const pkg: field.Package = .{ .schema = field.Package.current_schema, .atlas = "", .cell_size = 8, .start_room = id, .start_x = 8, .start_y = 8, .step_ticks = 8, .interaction_offsets = @splat(.{ .x = 0, .y = 0 }), .rooms = &.{fr}, .player_clips = &.{} };
    var hero = field.State.init(pkg, .{ .money = 0, .party = .{} });
    const input: TickInput = .{ .actor_port = .{ .hero = &hero, .package = pkg }, .hero_x = 8, .hero_y = 8, .hero_facing = .right };
    const script = "02000201020826ff030002050004051efffe";
    const e: EventEntry = .{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = script };
    const sites = [_]paths.Site{
        .{ .room_id = id, .event = 0, .pc = 0, .slot = 0, .body = .{ .place = .{ .hx = 2, .hy = 1 } } },
        .{ .room_id = id, .event = 0, .pc = 4, .slot = 8, .body = .{ .place = .{ .hx = 0x26, .hy = 0xff } } },
        .{ .room_id = id, .event = 0, .pc = 8, .slot = 0, .body = .{ .face = 2 } },
        .{ .room_id = id, .event = 0, .pc = 11, .slot = 0, .body = .{ .path = .{ .pairs_hex = "0405", .after_pc = 16 } } },
    };
    const source_actor: ActorInit = .{ .slot = 8, .name = "", .char_id = 1, .x = 0, .y = 0, .native_motion = .{ .kind = 1, .speed = 4, .facing = 2 } };
    var r: RoomEvents = .{ .room_id = id, .area_id = "VA00", .region = 0, .area = 0, .scene_index = 0, .events = &.{e}, .actors = &.{source_actor} };
    var packet: Packet = .{ .schema = schema_id, .rooms = @as(*const [1]RoomEvents, @ptrCast(&r)), .actor_paths = &sites };
    var vm = State.init(&packet);
    vm.enterRoomAt(id, input);
    const f = &vm.fibers[0];
    try t.expect(f.active and f.pc == 4 and hero.x == 16 and hero.y == 8 and !fr.canStand(16, 8) and !vm.actors[0].present);
    try t.expectEqual(field.Point{ .x = 16, .y = 8 }, hero.destination);
    try t.expect(try vm.scriptedActor(vm.current_room.?, 0, input));
    try t.expect(vm.actors[8].x == 304 and vm.actors[8].y == 2040 and !vm.actors[8].visible);
    try t.expect(try vm.scriptedActor(vm.current_room.?, 0, input));
    try t.expect(hero.facing == .left and hero.x == 16);
    try t.expect(!try vm.scriptedActor(vm.current_room.?, 0, input));
    try t.expect(vm.hero_speed == 5 and f.pc == 11);
    try t.expectError(error.GameBusy, vm.checkpoint(id));
    try t.expect(try vm.scriptedActor(vm.current_room.?, 0, input));
    vm.pumpFibers(2, input);
    var snap = try vm.checkpoint(id);
    try t.expect(snap.hero_speed == 5 and snap.reserved_single);
    vm.hero_speed = 7;
    try vm.restoreCheckpoint(id, &snap);
    try t.expect(vm.hero_speed == 5 and vm.reserved_single and vm.actors[8].script_speed == 4 and vm.actors[8].x == 304);
    snap.hero_speed = null;
    snap.reserved_single = false;
    snap.actors[8].?.script_speed = null;
    try vm.restoreCheckpoint(id, &snap);
    try t.expect(vm.hero_speed == null and !vm.reserved_single and vm.actors[8].script_speed == null);
    try t.expectError(error.UnboundS2ReservedActor, vm.actorTarget(input.actor_port.?, 2));

    // Unlike a scene NPC row the host hero cannot be clipped or teleported to
    // a cropped/foreign/out-of-room projection; no partially written axes.
    const bad = "02000501fffe";
    const badsite: paths.Site = .{ .room_id = id, .event = 0, .pc = 0, .slot = 0, .body = .{ .place = .{ .hx = 5, .hy = 1 } } };
    r.events = &.{.{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = bad }};
    packet.actor_paths = &.{badsite};
    vm.enterRoomAt(id, input);
    try t.expect(vm.fibers[0].actor_hold.? == @as(anyerror, error.UnboundS2ActorPlacement) and vm.fibers[0].pc == 0 and hero.x == 16 and hero.y == 8);
    r.crop_x = 8;
    vm.enterRoomAt(id, input);
    try t.expect(vm.fibers[0].actor_hold.? == @as(anyerror, error.UnboundS2ActorRoom) and hero.x == 16 and hero.y == 8);
    r.crop_x = 0;
    hero.remaining = 2;
    vm.enterRoomAt(id, input);
    try t.expect(vm.fibers[0].actor_hold.? == @as(anyerror, error.BusyS2FieldPlayer) and hero.x == 16 and hero.remaining == 2);
}

test "native parent can acknowledge prior departure while a later unsupported child action stays held" {
    const t = std.testing;
    const site = program.actor_paths.Site{ .room_id = "r", .event = 0, .pc = 0, .slot = null, .body = .{
        .fork = .{ .join_pc = 8, .children = &.{.{ .start_pc = 2, .end_pc = 8 }} },
    } };
    const script = "310108480000fffe32fffe";
    const packet = Packet{ .schema = schema_id, .actor_paths = &.{site}, .rooms = &.{.{
        .room_id = "r",
        .area_id = "VA01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &.{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = script }},
    }} };
    var vm = State.init(&packet);
    vm.bindRoom("r");
    const room = vm.current_room.?;
    const root = &packet.actor_paths.?[0];
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script };
    try t.expect(!try vm.stepNativeFork(room, 0, root));
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    vm.pumpFibers(0x80, input); // supported A08 really advances from 2 to 3
    try t.expect(vm.fibers[1].pc == 3 and vm.fibers[1].actor_hold == null);
    vm.pumpFibers(0x80, input); // A48 is held before dispatch
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 3 and vm.fibers[1].actor_hold.? == @as(anyerror, error.UnboundS2ForkChildOpcode));
    try t.expect(!try vm.stepNativeFork(room, 0, root)); // acknowledge departure, not completion
    try t.expect(try vm.stepNativeFork(room, 0, root));
    try t.expect(vm.fibers[0].pc == 9 and vm.fibers[0].actor_hold == null);
    vm.pumpFibers(0x80, input);
    try t.expect(vm.fibers[1].active and vm.fibers[1].pc == 3 and vm.fibers[1].actor_hold.? == @as(anyerror, error.UnboundS2ForkChildOpcode));
}

test "physical party proof is live-only, not derived from room or checkpoint" {
    const t = std.testing;
    const packet = Packet{ .schema = schema_id, .rooms = &.{
        .{ .room_id = "field_a", .area_id = "VA01", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &.{} },
        .{ .room_id = "field_b", .area_id = "VA01", .region = 0, .area = 0, .scene_index = 1, .actors = &.{}, .events = &.{} },
        .{ .room_id = "other", .area_id = "VA02", .region = 0, .area = 1, .scene_index = 0, .actors = &.{}, .events = &.{} },
    } };
    var vm = State.init(&packet);
    vm.enterRoom("field_a");
    try t.expect(vm.party_origin_slots == null);
    const original = [8]u8{ 1, 0, 0, 0, 0, 0, 0, 0 };
    vm.party_origin_slots = original; // simulate qualified live BOOT only
    vm.enterRoom("field_b");
    try t.expectEqual(original, vm.party_origin_slots.?);
    const saved = try vm.checkpoint("field_b");
    try vm.restoreCheckpoint("field_b", &saved);
    try t.expect(vm.party_origin_slots == null);
    vm.party_origin_slots = original;
    vm.enterRoom("other");
    try t.expect(vm.party_origin_slots == null);
}

test "projection-only dropped commands preserve physical proof, unknown work does not" {
    const t = std.testing;
    const packet = Packet{ .schema = schema_id, .rooms = &.{
        .{ .room_id = "field_a", .area_id = "VA01", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &.{} },
    } };
    const original = [8]u8{ 1, 0, 0, 0, 0, 0, 0, 0 };
    const room = &packet.rooms[0];
    for ([_][]const u8{ "21", "22", "40", "41", "4b", "730102" }) |script| {
        var vm = State.init(&packet);
        vm.party_origin_slots = original;
        vm.fibers[0] = .{ .active = true, .script_hex = script };
        _ = vm.execOpcode(room, 0, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
        try t.expectEqual(original, vm.party_origin_slots.?);
    }
    for ([_][]const u8{ "fe", "690000", "7100", "3e0050", "460200" }) |script| {
        var vm = State.init(&packet);
        vm.party_origin_slots = original;
        vm.fibers[0] = .{ .active = true, .script_hex = script };
        _ = vm.execOpcode(room, 0, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
        try t.expect(vm.party_origin_slots == null);
    }
}

test "foreign A70 or A86 writer revokes caller even if the bytes match; new room cannot adopt a sealed borrow" {
    const t = std.testing;
    const a70 = "700401015001";
    const issuer = a70 ++ "460200fffe";
    const call: program.calls.Call = .{ .room_id = "r", .event = 0, .pc = 6, .buffer = 2, .mode = 0 };
    const input = TickInput{ .hero_x = 0, .hero_y = 0, .hero_facing = .down };
    const writes = [_]program.Write{
        .{ .room_id = "r", .event = 0, .pc = 0, .encoding = .bytes, .values_hex = "01015001" },
        .{ .room_id = "r", .event = 1, .pc = 0, .encoding = .bytes, .values_hex = "01015001" },
        .{ .room_id = "r", .event = 2, .pc = 0, .encoding = .halfwords, .values_hex = "0203" },
    };
    const packet = Packet{ .schema = schema_id, .program_writes = &writes, .rooms = &.{.{
        .room_id = "r",
        .area_id = "A",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .encounter_gate = 0,
        .actors = &.{},
        .events = &.{
            .{ .trigger_mask = 0, .predicate_hex = "ff", .script_hex = issuer },
            .{ .trigger_mask = 0, .predicate_hex = "ff", .script_hex = a70 ++ "fffe" },
            .{ .trigger_mask = 0, .predicate_hex = "ff", .script_hex = "86020203fffe" },
        },
    }} };
    for ([_]u8{ 1, 2, 3 }) |later| {
        var vm = State.init(&packet);
        vm.bindRoom("r");
        const room = vm.current_room.?;
        vm.fibers[0] = .{ .active = true, .event_index = 0, .script_hex = issuer, .pc = 6 };
        try writes[0].apply(&vm.program_args, issuer, "r", 0, 0);
        // Inject prior provenance only as a rejection precondition: the
        // normal production package test gets it from the actual cold A70.
        const stamp = ScratchStage{ .owner = &packet, .visit = vm.room_visit, .revision = 1, .read = 1 };
        vm.party_args = .{ .vm = &vm, .fiber = 0, .writer = &writes[0], .call = &call, .stage = stamp, .phase = .written };
        vm.finishPartyArgFrame(vm.room_visit);
        try t.expect(vm.party_args.?.phase == .sealed);
        if (later < 3) {
            vm.fibers[1] = .{ .active = true, .event_index = later, .script_hex = room.events[later].script_hex };
            try t.expect(vm.execOpcode(room, 1, input));
            const expected: [4]?u8 = if (later == 1) .{ 1, 1, 80, 1 } else .{ 2, 0, 3, 0 };
            try t.expectEqual(expected, vm.program_args[0..4].*);
        } else {
            vm.bindRoom("r");
            try t.expect(vm.room_visit != stamp.visit and std.meta.eql(vm.program_args, program.unknown));
        }
        try t.expect(vm.party_args == null and !vm.partyArgsOwned(&call, stamp, 0));
    }
}

test "direct actor lease resamples speed at the next half-cell and does not consume a hidden tail" {
    const t = std.testing;
    const id = "field";
    const fr: field.Room = .{ .id = id, .title = id, .width = 32, .height = 32, .walkable = "1111111111111111", .draws = &.{}, .npcs = &.{}, .exits = &.{} };
    const pkg: field.Package = .{ .schema = field.Package.current_schema, .atlas = "", .cell_size = 8, .start_room = id, .start_x = 8, .start_y = 8, .step_ticks = 8, .interaction_offsets = @splat(.{ .x = 0, .y = 0 }), .rooms = &.{fr}, .player_clips = &.{} };
    var hero = field.State.init(pkg, .{ .money = 0, .party = .{} });
    const input: TickInput = .{ .actor_port = .{ .hero = &hero, .package = pkg }, .hero_x = 8, .hero_y = 8, .hero_facing = .down };
    const scripts = [_][]const u8{ "0408030108fffe", "2b0807fffe", "2b09affffe", "3008010301010008fffe", "6a0908fffe", "0401020108fffe", "0409020108fffe" };
    var events: [scripts.len]EventEntry = undefined;
    for (&events, scripts) |*ev, script| ev.* = .{ .trigger_mask = 0, .predicate_hex = "00ff", .script_hex = script };
    const sites = [_]paths.Site{
        .{ .room_id = id, .event = 0, .pc = 0, .slot = 8, .body = .{ .absolute = .{ .hx = 3, .hy = 1, .axis = 8 } } },
        .{ .room_id = id, .event = 1, .pc = 0, .slot = 8, .body = .{ .speed = 7 } },
        .{ .room_id = id, .event = 2, .pc = 0, .slot = 9, .body = .{ .speed = 0xaf } },
        .{ .room_id = id, .event = 3, .pc = 0, .slot = 8, .body = .{ .relative = .{ .anchor = 1, .x_sign = 3, .x_cells = 1, .y_sign = 1, .y_cells = 0, .axis = 8 } } },
        .{ .room_id = id, .event = 5, .pc = 0, .slot = 1, .body = .{ .absolute = .{ .hx = 2, .hy = 1, .axis = 8 } } },
        .{ .room_id = id, .event = 6, .pc = 0, .slot = 9, .body = .{ .absolute = .{ .hx = 2, .hy = 1, .axis = 8 } } },
    };
    var r: RoomEvents = .{ .room_id = id, .area_id = "VA00", .region = 0, .area = 0, .scene_index = 0, .actor_ground = .{ .width = 32, .height = 32, .anchors = "ffff" }, .actors = &.{
        .{ .slot = 8, .char_id = 4, .name = "", .x = 8, .y = 8, .visible = true, .native_motion = .{ .kind = 1, .speed = 4, .direct_flags = 2 } },
        .{ .slot = 9, .char_id = 5, .name = "", .x = 8, .y = 8, .native_motion = .{ .kind = 2, .speed = 2 } },
    }, .events = &events };
    var packet: Packet = .{ .schema = schema_id, .rooms = @as(*const [1]RoomEvents, @ptrCast(&r)), .actor_paths = &sites, .actor_motion = .resident_direct_v1 };
    var vm = State.init(&packet);
    vm.enterRoomAt(id, input);
    const room = vm.current_room.?;
    const first = &vm.fibers[0];
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0] };
    try t.expect(!try vm.scriptedActor(room, 0, input));
    vm.afterScriptedActors(input);
    try t.expect(first.pc == 0 and vm.actors[8].x == 8); // capture is not a cell
    try t.expect(!try vm.scriptedActor(room, 0, input));
    vm.afterScriptedActors(input);
    try t.expect(vm.actors[8].x == 9 and vm.actors[8].facing == .right);
    vm.fibers[1] = .{ .active = true, .event_index = 1, .script_hex = scripts[1] };
    try t.expect(try vm.scriptedActor(room, 1, input)); // legal during another issuer's current cell
    try t.expect(vm.fibers[1].pc == 3 and vm.actors[8].script_speed == 7);
    vm.fibers[1].active = false;
    vm.actors[8].visible = false;
    for (0..4) |_| {
        try t.expect(!try vm.scriptedActor(room, 0, input));
        vm.afterScriptedActors(input);
    }
    try t.expect(vm.actors[8].x == 9 and first.pc == 0);
    vm.actors[8].visible = true;
    for (10..17) |x| {
        try t.expect(!try vm.scriptedActor(room, 0, input));
        vm.afterScriptedActors(input);
        try t.expectEqual(@as(i32, @intCast(x)), vm.actors[8].x);
    }
    try t.expect(!try vm.scriptedActor(room, 0, input));
    vm.afterScriptedActors(input);
    try t.expect(vm.actors[8].x == 24 and first.pc == 0 and first.actor_path != null);
    try t.expectError(error.GameBusy, vm.checkpoint(id));
    try t.expect(try vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 5 and first.actor_path == null and hero.x == 8);
    first.active = false;

    // Native A2B writes *any* actual physical row, not just character
    // movers. Accept a noncharacter's byte without starting its A05 gait.
    vm.fibers[1] = .{ .active = true, .event_index = 2, .script_hex = scripts[2] };
    try t.expect(try vm.scriptedActor(room, 1, input));
    vm.fibers[1].active = false;
    const saved = try vm.checkpoint(id);
    try t.expect(saved.actors[8].?.script_speed == 7 and saved.actors[9].?.script_speed == 0xaf);
    try vm.restoreCheckpoint(id, &saved);
    try t.expect(vm.actors[9].script_speed == 0xaf and vm.actors[8].x == 24 and vm.direct_quiet);
    packet.actor_motion = null;
    try t.expectError(error.InvalidSave, saved.validate(&packet, id));
    packet.actor_motion = .resident_direct_v1;

    // A known-empty reserved *mover* may skip; A30 still dereferences an
    // empty *reference*. It cannot silently borrow the hero's current pose.
    vm.fibers[0] = .{ .active = true, .event_index = 3, .script_hex = scripts[3] };
    try t.expectError(error.UnboundS2ActorAnchor, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and first.actor_path == null and vm.actors[8].x == 24);
    vm.reserved_single = false;
    try t.expectError(error.UnboundS2ReservedActor, vm.scriptedActor(room, 0, input));
    var forged = scripts[0][0..7].* ++ "108fffe".*;
    first.* = .{ .active = true, .event_index = 0, .script_hex = &forged };
    try t.expectError(error.UnboundS2ActorSite, vm.scriptedActor(room, 0, input));
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0], .fast_mode = true };
    try t.expectError(error.UnboundS2DirectActorCadence, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and first.actor_path == null);
    first.fast_mode = false;
    vm.actors[8].direct_flags = 3; // mode 0 + flag 1 can move without a random draw
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    vm.actors[8].direct_flags = null;
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    var old = saved;
    old.direct_quiet = false;
    try vm.restoreCheckpoint(id, &old);
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0] };
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and first.actor_path == null and vm.actors[8].x == 24);

    try vm.restoreCheckpoint(id, &saved);
    // Both a known absent reserved mover and a genuine non-kind1 mover
    // return synchronously even in a fast block, without leasing a timer.
    for (5..7) |e| {
        first.* = .{ .active = true, .event_index = @intCast(e), .script_hex = scripts[e], .fast_mode = true };
        try t.expect(try vm.scriptedActor(room, 0, input));
        try t.expect(first.pc == 5 and first.actor_path == null);
    }
    first.* = .{ .active = true, .event_index = 0, .script_hex = scripts[0] };
    try t.expect(!try vm.scriptedActor(room, 0, input)); // goal captured
    var copied = sites[0];
    first.actor_path.?.site = &copied;
    try t.expectError(error.UnboundS2ActorSite, vm.scriptedActor(room, 0, input));
    first.actor_path.?.site = &sites[0];
    // A6A moves another actor's XY directly. Since that owner is not
    // implemented, later steps may not advance against the scene's old pose.
    vm.fibers[1] = .{ .active = true, .event_index = 4, .script_hex = scripts[4] };
    try t.expect(!vm.execOpcode(room, 1, input));
    try t.expect(!vm.direct_quiet and !vm.fibers[1].active);
    vm.afterScriptedActors(input);
    try t.expectError(error.UnboundS2DirectActorPrior, vm.scriptedActor(room, 0, input));
    try t.expect(first.pc == 0 and vm.actors[8].x == 24);
}

test "0xFF label skip, 0x33 jump, 0x51 aux-flag sync, 0x21/0x22 projection, and checkpoint" {
    const t = std.testing;
    const packet = Packet{
        .schema = schema_id,
        .rooms = &.{.{
            .room_id = "va01_room_1",
            .area_id = "VA01",
            .region = 0,
            .area = 0,
            .scene_index = 1,
            .dialogues = &.{ "Before", "After" },
            .actors = &.{
                .{ .slot = 8, .char_id = 80, .name = "Jowy", .x = 64, .y = 64, .visible = true },
            },
            .events = &.{
                // ev[0]: trigger 1 -> 0x33 jump past trapped label 0x01 (`0xFF 0x00`), then 0x21 project, 0x51 wait aux_flags & 2, 0x09 story, 0x22 hide
                .{ .trigger_mask = 0x01, .predicate_hex = "00ff", .script_hex = "3301090080ff012101500001510102090002ff0222fffe" },
                // ev[1]: trigger 0x80 -> set aux_flags |= 2 (`0x4F 0x02`)
                .{ .trigger_mask = 0x80, .predicate_hex = "00ff", .script_hex = "4f02fffe" },
            },
        }},
    };
    try packet.validate();

    var vm = State.init(&packet);
    vm.party_origin_slots = .{ 1, 0, 0, 0, 0, 0, 0, 0 };
    vm.enterRoom("va01_room_1");

    // Tick 1: ev[0] jumps over `09 00 80` cleanly via `0xFF 0x01`;
    // ev[1] (trig=0x80) runs on the same tick and sets `aux_flags |= 2`.
    // Ticks 2..4: `21` projects Jowy, `00` shows slot 1, `51` passes, `09` sets `story[0] |= 2`, `ff 02` is skipped, `22` clears slot 1.
    vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = 1 });
    try t.expectEqual(@as(u8, 0), vm.story[0]);
    try t.expect(vm.party_origin_slots != null);

    vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = 2 });
    vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = 3 });
    try t.expect(vm.actors[1].present and vm.actors[1].visible);
    try t.expectEqualStrings("Jowy", vm.actors[1].name);

    var more: u32 = 4;
    while (vm.fibers[0].active and more < 12) : (more += 1) {
        vm.tick(.{ .hero_x = 80, .hero_y = 96, .hero_facing = .up, .scene_ticks = more });
    }
    try t.expectEqual(@as(u8, 2), vm.story[0]);
    try t.expect(!vm.actors[1].present and !vm.actors[1].visible);

    // Also verify checkpoint while slot 1 is projected works cleanly without InvalidSave.
    vm.fibers[0] = .{ .active = true, .trigger_mask = 1, .script_hex = "210150fffe" };
    _ = vm.execOpcode(&packet.rooms[0], 0, .{ .hero_x = 80, .hero_y = 96, .hero_facing = .up });
    try t.expect(vm.actors[1].present);
    vm.fibers[0].active = false;
    const saved = try vm.checkpoint("va01_room_1");
    try vm.restoreCheckpoint("va01_room_1", &saved);
    try t.expect(!vm.actors[1].present);
}

test "0x1F staging + 0x20 area/default/world warps and 0x1F/0x20 base-100 predicates" {
    const t = std.testing;
    const packet = Packet{
        .schema = schema_id,
        .areas = &.{
            .{ .region = 0, .area = 8, .area_id = "VA09", .default_room = 0, .default_x = 14, .default_y = 15, .bgm_id = 8 },
        },
        .rooms = &.{
            .{
                .room_id = "va01_room_0",
                .area_id = "VA01",
                .region = 0,
                .area = 0,
                .scene_index = 0,
                .actors = &.{},
                .events = &.{
                    .{ .trigger_mask = 0x00, .predicate_hex = "00ff", .script_hex = "1f0100082002007479fffe" },
                    .{ .trigger_mask = 0x00, .predicate_hex = "00ff", .script_hex = "1f0000082003fafffe" },
                    .{ .trigger_mask = 0x00, .predicate_hex = "00ff", .script_hex = "1f020c0020090002570147fffe" },
                },
            },
            .{
                .room_id = "va09_room_0",
                .area_id = "VA09",
                .region = 0,
                .area = 8,
                .scene_index = 0,
                .actors = &.{},
                .events = &.{},
            },
            .{
                .room_id = "s2_world_a",
                .area_id = "WA00",
                .region = 12,
                .area = 0,
                .scene_index = 0,
                .actors = &.{},
                .events = &.{
                    // pred: X in [2*100+80..2*100+90] (280..290), Y in [1*100+70..1*100+75] (170..175)
                    .{ .trigger_mask = 0x01, .predicate_hex = "1f0250025a200146014bff", .script_hex = "090501fffe" },
                },
            },
        },
    };
    try packet.validate();

    // 1. Bank 1 literal transfer (`1f 01 00 08` + `20 02 00 74 79` -> va09_room_0 @(928, 968))
    var vm = State.init(&packet);
    vm.enterRoom("va01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = packet.rooms[0].events[0].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    const w1 = vm.takeWarp().?;
    try t.expectEqualStrings("va09_room_0", w1.room_id);
    try t.expectEqual(@as(i32, 0x74 * 8), w1.x);
    try t.expectEqual(@as(i32, 0x79 * 8), w1.y);

    // 2. Bank 0 `0xFA` default-area transfer (`1f 00 00 08` + `20 03 fa` -> va09_room_0 @(112, 120))
    vm.enterRoom("va01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 1, .trigger_mask = 1, .script_hex = packet.rooms[0].events[1].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 3 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 4 });
    const w2 = vm.takeWarp().?;
    try t.expectEqualStrings("va09_room_0", w2.room_id);
    try t.expectEqual(@as(i32, 14 * 8), w2.x);
    try t.expectEqual(@as(i32, 15 * 8), w2.y);

    // 3. Mode 9 base-100 world map transfer (`1f 02 0c 00` + `20 09 00 02 57 01 47` -> s2_world_a @(287*8, 171*8))
    vm.enterRoom("va01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 2, .trigger_mask = 1, .script_hex = packet.rooms[0].events[2].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 5 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 6 });
    const w3 = vm.takeWarp().?;
    try t.expectEqualStrings("s2_world_a", w3.room_id);
    try t.expectEqual(@as(i32, 287 * 8), w3.x);
    try t.expectEqual(@as(i32, 171 * 8), w3.y);

    // 4. World map base-100 predicates (`0x1F` / `0x20`)
    vm.enterRoom("s2_world_a");
    vm.tick(.{ .hero_x = 200 * 8, .hero_y = 171 * 8, .hero_facing = .down, .scene_ticks = 4 });
    try t.expectEqual(@as(u8, 0), vm.story[5]);
    vm.tick(.{ .hero_x = 287 * 8, .hero_y = 171 * 8, .hero_facing = .down, .scene_ticks = 5 });
    try t.expectEqual(@as(u8, 1), vm.story[5]);
}

test "applyS1Carryover sets story[0x96], expands {name:10}, and round-trips through Checkpoint" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 0, .area = 0, .area_id = "VF03" }};
    const events = [_]EventEntry{.{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "1a0000fffe" }};
    const rooms = [_]RoomEvents{.{
        .room_id = "vf03_room_0",
        .area_id = "VF03",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .dialogues = &.{"Lord {name:10}, welcome!"},
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);
    vm.applyS1Carryover("Tir", "Toran", true);
    try t.expectEqual(@as(u8, 0x06), vm.story[0x96]);
    try t.expectEqualStrings("Tir", vm.s1HeroName());
    try t.expectEqualStrings("Toran", vm.s1CastleName());

    vm.enterRoom("vf03_room_0");
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    try t.expect(vm.active_dialogue != null);
    try t.expectEqualStrings("Lord Tir, welcome!", vm.active_dialogue.?.full_text);

    // Clear modal and running fiber so checkpoint() succeeds cleanly.
    vm.active_dialogue = null;
    vm.fibers = @splat(.{});
    const cp = try vm.checkpoint("vf03_room_0");

    var vm2 = State.init(&pkt);
    try vm2.restoreCheckpoint("vf03_room_0", &cp);
    try t.expect(vm2.s1_imported and vm2.s1_gremio_alive);
    try t.expectEqual(@as(u8, 0x06), vm2.story[0x96]);
    try t.expectEqualStrings("Tir", vm2.s1HeroName());
    try t.expectEqualStrings("Toran", vm2.s1CastleName());
}

test "dynamic S2 dialogue tokens {hero} and {name:1..242} expand and round-trip through Checkpoint" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 0, .area = 0, .area_id = "VC01" }};
    const events = [_]EventEntry{
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "1a0000fffe" },
    };
    const dlgs = [_][]const u8{
        "{name:12}, {hero} ({name:13}) of {name:1} Castle & {name:2} Army! {name:3}x {name:4}/{name:5} via {name:10}/{name:11}{name:242}.{unknown}",
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vc01_room_0",
        .area_id = "VC01",
        .region = 0,
        .area = 0,
        .scene_index = 0,
        .dialogues = &dlgs,
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);

    // 1. Default values before customization
    vm.enterRoom("vc01_room_0");
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    try t.expect(vm.active_dialogue != null);
    try t.expectEqualStrings("R, Riou (Riou) of Dunan Castle & Allied Army! 0x Pete/Beth via McDohl/Toran.{unknown}", vm.active_dialogue.?.full_text);

    // 2. Customized ASCII/UTF-8 names + numeric scratch + Checkpoint round-trip
    vm.active_dialogue = null;
    vm.fibers = @splat(.{});
    vm.setHeroName("リオウ");
    vm.setCastleName("Liberation");
    vm.setArmyName("NewState");
    vm.setUndercoverAliases("HeroAlias", "NanamiAlias");
    vm.applyS1Carryover("Tir", "Toran", true);
    vm.script_number = 42;

    const cp = try vm.checkpoint("vc01_room_0");
    var vm2 = State.init(&pkt);
    try vm2.restoreCheckpoint("vc01_room_0", &cp);
    try t.expectEqualStrings("リ", vm2.heroInitial());
    try t.expectEqualStrings("リオウ", vm2.heroName());
    try t.expectEqualStrings("Liberation", vm2.castleName());
    try t.expectEqualStrings("NewState", vm2.armyName());
    try t.expectEqualStrings("HeroAlias", vm2.heroAlias());
    try t.expectEqualStrings("NanamiAlias", vm2.nanamiAlias());
    try t.expectEqual(@as(u32, 42), vm2.script_number);

    vm2.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = events[0].script_hex };
    vm2.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    try t.expect(vm2.active_dialogue != null);
    try t.expectEqualStrings("リ, リオウ (リオウ) of Liberation Castle & NewState Army! 42x HeroAlias/NanamiAlias via Tir/Toran.{unknown}", vm2.active_dialogue.?.full_text);
}

test "live_services dispatches region-13 0x1F+0x46 services and preserves conformance holds when false" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 10, .area = 0, .area_id = "VK01" }};
    const events = [_]EventEntry{
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "8601001f010d26460101fffe" },
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vk01_room_0",
        .area_id = "VK01",
        .region = 10,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };

    // 1. Default conformance mode (live_services=false) holds at 0x86 as .unbound_write.
    var strict_vm = State.init(&pkt);
    strict_vm.enterRoom("vk01_room_0");
    strict_vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    try t.expectEqual(@as(?@TypeOf(strict_vm.program_hold), .unbound_write), strict_vm.program_hold);
    try t.expect(strict_vm.takeService() == null);

    // 2. Live mode consumes 0x86 and dispatches all mapped region-13 0x1F+0x46 selectors.
    const cases = [_]struct { sel: u8, kind: ServiceKind, slot: u8, expected_price: u16 }{
        .{ .sel = 0, .kind = .dice, .slot = 0, .expected_price = 100 },
        .{ .sel = 1, .kind = .warehouse, .slot = 0, .expected_price = 100 },
        .{ .sel = 2, .kind = .tablet, .slot = 0, .expected_price = 100 },
        .{ .sel = 3, .kind = .window_styles, .slot = 0, .expected_price = 100 },
        .{ .sel = 4, .kind = .sound_themes, .slot = 0, .expected_price = 100 },
        .{ .sel = 5, .kind = .party_change, .slot = 1, .expected_price = 100 },
        .{ .sel = 17, .kind = .library, .slot = 0, .expected_price = 100 },
        .{ .sel = 19, .kind = .inn, .slot = 1, .expected_price = 0 },
        .{ .sel = 24, .kind = .bathhouse, .slot = 0, .expected_price = 100 },
        .{ .sel = 25, .kind = .music_player, .slot = 0, .expected_price = 100 },
        .{ .sel = 33, .kind = .ending, .slot = 1, .expected_price = 100 },
        .{ .sel = 38, .kind = .teleport, .slot = 1, .expected_price = 100 },
        .{ .sel = 44, .kind = .save_point, .slot = 0, .expected_price = 100 },
    };
    var hex_buf: [24]u8 = undefined;
    for (cases, 0..) |c, ci| {
        const script = try std.fmt.bufPrint(&hex_buf, "8601001f{x:0>2}0d{x:0>2}46{x:0>2}01fffe", .{ c.slot, c.sel, c.slot });
        var vm = State.init(&pkt);
        vm.enterRoom("vk01_room_0");
        vm.fibers = @splat(.{});
        vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = script };
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(ci + 1), .live_services = true });
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(ci + 2), .live_services = true });
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(ci + 3), .live_services = true });
        try t.expect(vm.program_hold == null);
        const svc = vm.takeService() orelse return error.MissingS2Region13Service;
        try t.expectEqual(c.kind, svc.kind);
        try t.expectEqual(@as(u16, c.sel), svc.id);
        try t.expectEqual(c.expected_price, svc.price_per_member);
    }
}

test "0x83/0x84 recruitment flags feed tabletFlags and recruitedStarCount with Hero preserved" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 10, .area = 0, .area_id = "VK01" }};
    const events = [_]EventEntry{
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "830001830501fffe" },
        .{ .trigger_mask = 1, .predicate_hex = "00ff", .script_hex = "840001fffe" },
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vk01_room_0",
        .area_id = "VK01",
        .region = 10,
        .area = 0,
        .scene_index = 0,
        .actors = &.{},
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);
    try t.expectEqual(@as(u8, 1), vm.recruitedStarCount());
    try t.expectEqual(@as(u8, 1), vm.tabletFlags()[8]);

    vm.enterRoom("vk01_room_0");
    vm.fibers[0] = .{ .active = true, .event_index = 0, .trigger_mask = 1, .script_hex = events[0].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1 });
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 2 });
    try t.expectEqual(@as(u8, 3), vm.recruitedStarCount());
    try t.expectEqual(@as(u8, 1), vm.tabletFlags()[0]);
    try t.expectEqual(@as(u8, 1), vm.tabletFlags()[5]);

    vm.fibers = @splat(.{});
    vm.fibers[0] = .{ .active = true, .event_index = 1, .trigger_mask = 1, .script_hex = events[1].script_hex };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 3 });
    try t.expectEqual(@as(u8, 2), vm.recruitedStarCount());
    try t.expectEqual(@as(u8, 0), vm.tabletFlags()[0]);
}

test "SLUS_009.58 predicates (0x0E..0x28) and actions (0x0B/0x44/0x45/0x59/0x68/0x69/0x6A/0x74/0x7B) execute and checkpoint" {
    const t = std.testing;
    const areas = [_]AreaEntry{.{ .region = 10, .area = 0, .area_id = "VK01" }};
    const events = [_]EventEntry{
        // ev[0]: Castle level >= 2 (0x21 01 02), party contains CID 80 (0x10 01 50), potch >= 500 (0x12 01 05),
        //        hero facing != up (0x16 01), actor 8 at x in [8,12] y in [10,14] facing right (0x0E/0x0F/0x24),
        //        party count >= 2 (0x26 01 02), weather == 3 (0x28 00 03), timer 2 >= 0h 2m 0s (0x25 00 02 00 02 00).
        .{
            .trigger_mask = 1,
            .predicate_hex = "21010210015012010516010e08080c0f080a0e24000803260102280003250002000200ff",
            .script_hex = "2e0b0204ff440801204060450759080205680008036a08096901020374500100047b00047b02041e090101fffe",
        },
        // ev[1]: PRED 0x11 always returns false (`SLUS_009.58 @ 0x8009DB60`).
        .{
            .trigger_mask = 1,
            .predicate_hex = "11ff",
            .script_hex = "090102fffe",
        },
    };
    const rooms = [_]RoomEvents{.{
        .room_id = "vk01_room_0",
        .area_id = "VK01",
        .region = 10,
        .area = 0,
        .scene_index = 0,
        .actors = &.{
            .{ .slot = 8, .char_id = 80, .name = "Jowy", .x = 80, .y = 96, .facing = .right, .visible = true },
            .{ .slot = 9, .char_id = 18, .name = "Nanami", .x = 16, .y = 16, .facing = .down, .visible = true },
        },
        .events = &events,
    }};
    const pkt = Packet{ .schema = "suikoden2-events/1", .areas = &areas, .rooms = &rooms };
    var vm = State.init(&pkt);
    vm.enterRoom("vk01_room_0");

    // Preconditions not met yet -> ev[0] does not fire.
    const party = [8]u8{ 1, 80, 0, 0, 0, 0, 0, 0 };
    vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = 1, .party_slots = party, .potch = 500, .live_services = true });
    try t.expectEqual(@as(u8, 0), vm.story[1]);

    // Satisfy castle_level, weather, and timer 2 (>= 120s).
    vm.setCastleLevel(2);
    vm.weather_state = 3;
    vm.timers[2] = .{ .active = true, .elapsed_sec = 119 };
    // Advance 60 ticks -> timer 2 reaches 120s -> ev[0] fires and runs all fast-mode actions!
    for (0..60) |i| {
        vm.tick(.{ .hero_x = 0, .hero_y = 0, .hero_facing = .down, .scene_ticks = @intCast(i + 2), .party_slots = party, .potch = 500, .live_services = true });
    }
    try t.expectEqual(@as(u8, 1), vm.story[1]); // ev[0] ran, ev[1] (PRED 0x11) stayed false!
    try t.expectEqual(@as(u8, 2), vm.fade_mode);
    try t.expectEqual(@as(u8, 4), vm.fade_speed);
    try t.expectEqual(@as(u8, 0xFF), vm.fade_target);
    try t.expectEqual(@as(u8, 1), vm.actors[8].tint_mode);
    try t.expectEqual([3]u8{ 0x20, 0x40, 0x60 }, vm.actors[8].tint_rgb);
    try t.expectEqual(@as(u8, 7), vm.field_sound_param);
    try t.expectEqual(@as(u8, 2), vm.actors[8].pose_mode);
    try t.expectEqual(@as(u8, 5), vm.actors[8].pose_val);
    try t.expectEqual(@as(u8, 3), vm.actors[8].layer_priority);
    try t.expectEqual(@as(i32, 80), vm.actors[9].x); // 0x6A copied slot 8 -> slot 9
    try t.expectEqual(@as(i32, 96), vm.actors[9].y);
    try t.expectEqual(@as(?u16, 0x0203), vm.takeSfx());
    const scale = vm.takeLevelScale() orelse return error.MissingLevelScale;
    try t.expectEqual(@as(u8, 0x50), scale.target_cid);
    try t.expectEqual(@as(u8, 1), scale.ref_cid);
    try t.expect(!scale.subtract);
    try t.expectEqual(@as(u8, 4), scale.delta);
    try t.expect(vm.timers[4].active);
    try t.expectEqual(@as(u16, 30), vm.timers[4].elapsed_sec);

    // Checkpoint preserves castle_level, weather_state, convoy, and timers.
    vm.setConvoy(0, 14);
    vm.setConvoy(1, 55);
    try t.expect(vm.hasConvoyMember(14));
    try t.expect(vm.hasConvoyMember(55));
    try t.expect(vm.evaluatePredicate("00ff", .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down }));
    try t.expect(!vm.evaluatePredicate("11ff", .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down }));
    const cp = try vm.checkpoint("vk01_room_0");
    var vm2 = State.init(&pkt);
    try vm2.restoreCheckpoint("vk01_room_0", &cp);
    try t.expectEqual(@as(u8, 2), vm2.castle_level);
    try t.expectEqual(@as(u8, 3), vm2.weather_state);
    try t.expectEqual([2]?u16{ 14, 55 }, vm2.convoy);
    try t.expect(vm2.timers[4].active);
    try t.expectEqual(@as(u16, 30), vm2.timers[4].elapsed_sec);
}
