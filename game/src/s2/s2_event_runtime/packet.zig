//! Suikoden II Event VM packet schema, ZON loader, and hex bytecode helpers.
const std = @import("std");
const field = @import("field");
const validation = @import("validation");
const zon_load = @import("zon_load");
pub const program = @import("s2_program_args");
const paths = program.actor_paths;

pub const EffectAsset = struct {
    material: *const program.effect_art.Material,
    png: []const u8, // owned by the same Bundle arena as the verified material
    pub fn bind(material: *const program.effect_art.Material, png: []const u8) !EffectAsset {
        try material.verifyAtlas(png);
        return .{ .material = material, .png = png };
    }
};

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
    character_status_set = 0x17,
    character_status_clear = 0x18,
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

pub fn hexNibble(c: u8) u8 {
    return switch (c) {
        '0'...'9' => c - '0',
        'a'...'f' => c - 'a' + 10,
        'A'...'F' => c - 'A' + 10,
        else => 0,
    };
}

pub fn hexByteAt(hex: []const u8, byte_idx: usize) u8 {
    return (hexNibble(hex[byte_idx * 2]) << 4) | hexNibble(hex[byte_idx * 2 + 1]);
}

pub fn decodeHexBuf(hex: []const u8, out: []u8) usize {
    const n = @min(hex.len / 2, out.len);
    for (0..n) |i| {
        out[i] = hexByteAt(hex, i);
    }
    return n;
}
