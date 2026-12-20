//! Suikoden II Event VM value types, service mappings, party/status helpers, and checkpoints.
const std = @import("std");
const field = @import("field");
const packet_mod = @import("packet.zig");
const motion = @import("../s2_scripted_motion.zig");
const life = @import("../s2_actor_effect_lifecycle.zig");
const program = packet_mod.program;
const Packet = packet_mod.Packet;
const RoomEvents = packet_mod.RoomEvents;
const max_actors = packet_mod.max_actors;
const hexByteAt = packet_mod.hexByteAt;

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

/// A synchronous borrow of the existing canonical field hero, not another actor.
pub const ActorPort = struct {
    hero: *field.State,
    package: field.Package,

    pub fn current(p: ActorPort, room: *const RoomEvents) ?*const field.Room {
        if (room.area_id.len != 4 or room.area_id[0] != 'V' or room.crop_x != 0 or room.crop_w != 0 or p.hero.room >= p.package.rooms.len or
            p.hero.scene_view.hero != null or p.hero.ground_layer != null) return null;
        const current_room = &p.package.rooms[p.hero.room];
        return if (std.mem.eql(u8, current_room.id, room.room_id)) current_room else null;
    }
};
/// A synchronous borrow of the actual Journey character owner. It cannot
/// grant an arbitrary field event or publish a fabricated level.
/// A1F is a two-dispatch operation. The token belongs to this visit and
/// source fiber, never to the following A46 or to the party save.
pub const StageToken = struct { owner: *const anyopaque, visit: u64, issue: u64, fiber: u8, event: u16, pc: usize };
pub const StageStep = union(enum) { wait: StageToken, advance, held: anyerror };
pub const ScratchStage = struct { owner: *const anyopaque, visit: u64, read: u64, revision: u64 };

pub const EffectWork = struct { visit: u64, site: *const program.effects.Site, op: life.Op };

/// SLUS 8009F92C..FB10: every issuing fiber owns its 24-byte native work;
/// only its high halves are written back to the one shared scene scroll.
pub const CameraPan = struct {
    site: *const program.pan.Site,
    visit: u64,
    x: i32,
    y: i32,
    remaining: u16,
};

// A31's native work record remembers each independently allocated fiber's
// first source pointer. Refreshing the slot number alone is not a receipt.
pub const NativeChild = struct {
    parent: u8,
    generation: u64,
    visit: u64,
    ordinal: u8,
    span: program.actor_paths.Child,
    cursor: usize,
};
pub const ForkWatch = struct { slot: u8 = 0, departed: bool = false, ended: bool = false };
pub const NativeFork = struct {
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

pub fn dirToPsx(dir: field.Direction) u8 {
    return switch (dir) {
        .down => 0,
        .up => 1,
        .left => 2,
        .right => 3,
    };
}

pub fn psxToDir(code: u8) field.Direction {
    return switch (code & 3) {
        0 => .down,
        1 => .up,
        2 => .left,
        else => .right,
    };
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
    pub fn query(self: *const CharacterStatus, cid: u8, mode: u8, party: ?[8]u8) ?bool {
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

    pub fn write(self: *CharacterStatus, cid: u8, mode: u8, party: ?[8]u8) bool {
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

    pub fn register(self: *CharacterStatus, cid: u8) void {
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
    pub fn reconcile(self: *CharacterStatus, before: [8]u8, after: [8]u8) void {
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
