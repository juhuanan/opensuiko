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
};

pub const ActorInit = struct {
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

pub const EventEntry = struct {
    trigger_mask: u8,
    predicate_hex: []const u8,
    script_hex: []const u8,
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
    actors: []const ActorInit,
    events: []const EventEntry,
};

pub const Packet = struct {
    schema: []const u8,
    areas: []const AreaEntry = &.{},
    rooms: []const RoomEvents,
    // null = legacy or unqualified release; an empty slice certifies no sites.
    program_writes: ?[]const program.Write = null,
    // A certified static call is still not a receipt for loading its live bank.
    program_calls: ?program.calls.Registry = null,
    // Bounded, normalized A1C evidence. No table means no hosted pan.
    camera_pans: ?[]const program.pan.Site = null,

    pub fn validate(self: Packet) !void {
        if (!std.mem.eql(u8, self.schema, schema_id)) return error.UnsupportedS2EventsSchema;
        if (self.rooms.len == 0 or self.rooms.len > 2048) return error.InvalidS2Events;
        for (self.rooms) |room| {
            if (!validation.isPrintableUtf8(room.room_id, 64)) return error.InvalidS2Events;
            if (!validation.isPrintableUtf8(room.area_id, 32)) return error.InvalidS2Events;
            var seen: [max_actors]bool = @splat(false);
            for (room.actors) |a| {
                if (a.slot >= max_actors or seen[a.slot]) return error.InvalidS2Events;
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
    const parsed = try zon_load.parseWire(Packet, allocator, bytes, .{});
    errdefer parsed.deinit();
    try parsed.value.validate();
    if (parsed.value.program_calls) |*registry| {
        try registry.validate();
        const rows = parsed.value.program_writes orelse return error.S2ProgramWriteMismatch;
        try program.verifySites(allocator, parsed.value.rooms, rows, registry.sites);
    } else if (parsed.value.program_writes) |rows| try program.verify(allocator, parsed.value.rooms, rows);
    if (parsed.value.camera_pans) |rows| try program.pan.verify(allocator, parsed.value.rooms, rows);
    return parsed;
}

pub const LiveActor = struct {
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
    blacksmith,
    rune_master,
    appraisal,
    warehouse,
    save_point,
};

pub const ServiceRequest = struct {
    kind: ServiceKind,
    id: u16 = 0,
    price_per_member: u16 = 0,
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
pub const Fiber = struct {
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

    pub fn byteLen(self: Fiber) usize {
        return self.script_hex.len / 2;
    }

    pub fn peekByte(self: Fiber, idx: usize) ?u8 {
        if (idx * 2 + 2 > self.script_hex.len) return null;
        return hexByteAt(self.script_hex, idx);
    }
};

pub const TickInput = struct {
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

pub fn profileCharId(id: []const u8) ?u8 {
    inline for (cast_ids) |row| if (std.mem.eql(u8, id, row[0])) return row[1];
    return null;
}

pub fn profileId(cid: u16) ?[]const u8 {
    inline for (cast_ids) |row| if (cid == row[1]) return row[0];
    return null;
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
    pub const Actor = struct { char_id: u16, x: i32, y: i32, facing: field.Direction, visible: bool };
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

    pub fn validateFollow(self: *const Checkpoint, width: i32, height: i32, x: i32, y: i32) !void {
        if (self.camera_follow) |s| {
            if (width < 16 or width > 4096 or height < 16 or height > 4096 or !std.meta.eql(s, followScroll(width, height, x, y))) return error.InvalidSave;
        }
    }

    pub fn validate(self: *const Checkpoint, packet: *const Packet, room_id: []const u8) !void {
        if (self.camera_follow != null and (packet.camera_pans == null or !self.has_room_events)) return error.InvalidSave;
        if (self.character_status) |status| if (!status.valid()) return error.InvalidSave;
        const room = packet.findRoom(room_id);
        if (self.has_room_events != (room != null)) return error.InvalidSave;
        var expected: [max_actors]?u16 = @splat(null);
        if (room) |r| for (r.actors) |a| {
            if (a.slot >= max_actors or expected[a.slot] != null) return error.InvalidSave;
            expected[a.slot] = a.char_id;
        };
        for (&self.actors, expected) |a, e| {
            if (a) |actor| {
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
    packet: *const Packet,
    room_visit: u64 = 0,
    portable_stages: bool = false, // installed by a qualified package host, not a save flag
    unsaved_stage: bool = false, // typed bank state has no disk/legacy representation
    current_room: ?*const RoomEvents = null,
    camera: Camera = .{},
    character_status: ?CharacterStatus = null,
    // Keep unbound effects pending rather than continuing with fabricated state.
    // A port observation of native shared scratch, never original card data.
    // Other routines may use +12CA, so an unobserved owner invalidates
    // knowledge (null), not physical memory (zero). No module is invoked.
    program_args: program.Bank = program.unknown,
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
    active_dialogue: ?LiveDialogue = null,
    active_choice: ?LiveChoice = null,
    pending_warp: ?WarpRequest = null,
    pending_bgm: ?u16 = null,
    pending_battle: ?PendingBattle = null,
    pending_party_change: ?PartyChangeRequest = null,
    pending_service: ?ServiceRequest = null,

    pub fn init(packet: *const Packet) State {
        return .{ .packet = packet };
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
    pub fn hasActiveModal(self: *const State) bool {
        for (self.fibers) |f| if (f.active and f.trigger_mask & 3 != 0 and f.camera_block != null) return true;
        for (self.fibers) |f| if (f.active and f.trigger_mask & 3 != 0 and (f.stage_token != null or f.stage_block != null)) return true;
        return self.active_dialogue != null or self.active_choice != null or self.controls_locked or self.program_hold != null or self.party_hold != null or self.pending_party_change != null or self.pending_battle != null;
    }

    pub fn enterRoom(self: *State, room_id: []const u8) void {
        self.enterRoomAt(room_id, .{ .hero_x = 0, .hero_y = 0, .hero_facing = .down });
    }

    pub fn enterRoomAt(self: *State, room_id: []const u8, input: TickInput) void {
        if (self.program_hold != null or self.pending_battle != null) return; // a held field request owns this visit
        self.bindRoom(room_id);
        if (self.current_room == null) return;
        if (self.packet.camera_pans != null) {
            self.camera.mode = .follow;
            self.afterFieldFollow(self.room_visit, input.entry_view);
        }
        self.scanTriggers(0x02, input);
        self.pumpFibers(0x02, input);
    }

    fn bindRoom(self: *State, room_id: []const u8) void {
        self.room_visit +%= 1;
        self.camera = .{};
        self.program_args = program.unknown; // change of scope, not a native zero fill
        self.program_hold = null;
        self.program_caller = null;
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
        self.current_room = self.packet.findRoom(room_id);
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
                .facing = init_actor.facing,
                .sprite = init_actor.sprite,
                .portrait = init_actor.portrait,
            };
        }
    }

    pub fn checkpoint(self: *const State, room_id: []const u8) !Checkpoint {
        // No part of +12CA is in the native card payload [80AE,9FFE).
        // Refuse a snapshot that would silently discard an observed prefix.
        if (self.camera.mode == .manual or self.camera.override or self.camera.unbound_writer) return error.GameBusy;
        if (self.unsaved_stage or self.program_hold != null or !std.meta.eql(self.program_args, program.unknown)) return error.GameBusy;
        if (self.current_room != self.packet.findRoom(room_id)) return error.InvalidSave;
        if (self.hasActiveModal() or self.pending_warp != null or self.pending_bgm != null or
            self.pending_battle != null or self.pending_service != null) return error.GameBusy;
        for (&self.fibers) |f| if (f.active) return error.GameBusy;
        var actors: [max_actors]?Checkpoint.Actor = @splat(null);
        for (&self.actors, &actors) |a, *out| if (a.present) {
            out.* = .{ .char_id = a.char_id, .x = a.x, .y = a.y, .facing = a.facing, .visible = a.visible };
        };
        return .{ .camera_follow = if (self.camera.mode == .follow) self.camera.position else null, .has_room_events = self.current_room != null, .actors = actors, .story = self.story, .event_flags = self.event_flags, .area_flags = self.area_flags, .recruit_flags = self.recruit_flags, .character_status = self.character_status, .temp_flags = self.temp_flags, .local_flags = self.local_flags, .aux_flags = self.aux_flags, .last_choice = self.last_choice };
    }

    pub fn restoreCheckpoint(self: *State, room_id: []const u8, saved: *const Checkpoint) !void {
        try saved.validate(self.packet, room_id);
        const packet = self.packet;
        const previous_visit = self.room_visit;
        self.* = .{ .packet = packet, .room_visit = previous_visit, .portable_stages = self.portable_stages, .story = saved.story, .event_flags = saved.event_flags, .area_flags = saved.area_flags, .recruit_flags = saved.recruit_flags, .character_status = saved.character_status, .temp_flags = saved.temp_flags, .aux_flags = saved.aux_flags, .last_choice = saved.last_choice };
        self.bindRoom(room_id); // invalidate earlier diagnostic leases; do not run room-entry events
        if (saved.camera_follow) |scroll| self.camera = .{ .mode = .follow, .position = scroll };
        self.local_flags = saved.local_flags;
        for (&self.actors, &saved.actors) |*actor, entry| if (entry) |a| {
            actor.x = a.x;
            actor.y = a.y;
            actor.facing = a.facing;
            actor.visible = a.visible;
        };
    }

    pub fn tick(self: *State, input: TickInput) void {
        if (self.current_room == null or self.program_hold != null or self.party_hold != null or self.pending_party_change != null or self.pending_battle != null) return;

        // A new host frame may have run a native stat/UI owner. This is
        // evidence expiry, not an assertion that RAM was cleared. Adjacent
        // instructions in the same dispatch still share the exact prefix.
        self.program_args = program.unknown;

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

    fn evalPredicate(self: *const State, room: *const RoomEvents, pred: []const u8, input: TickInput, out_talker: *u8) bool {
        out_talker.* = 0xFF;
        const psx_hx: i32 = @divFloor(input.hero_x + room.crop_x, 8);
        const psx_hy: i32 = @divFloor(input.hero_y, 8);
        const psx_dir: u8 = dirToPsx(input.hero_facing);

        var pos: usize = 0;
        while (pos < pred.len) {
            const op = pred[pos];
            if (op == 0xFF) return true;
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
                0x13 => { // aux_flags & mask != 0
                    if ((self.aux_flags & args[0]) == 0) return false;
                },
                0x14 => { // aux_flags & mask == 0
                    if ((self.aux_flags & args[0]) != 0) return false;
                },
                0x17, 0x18 => {
                    const status = self.character_status orelse return false;
                    const result = status.query(args[0], args[1], input.party_slots) orelse return false;
                    if (result != (op == 0x17)) return false;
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
                0x22 => { // recruit_flags[idx] & mask != 0 (`save + 0x98FE`)
                    if (args[0] >= self.recruit_flags.len or (self.recruit_flags[args[0]] & args[1]) == 0) return false;
                },
                0x23 => { // recruit_flags[idx] & mask == 0
                    if (args[0] >= self.recruit_flags.len or (self.recruit_flags[args[0]] & args[1]) != 0) return false;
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

            const plen = decodeHexBuf(ev.predicate_hex, &pred_buf);
            var talker: u8 = 0xFF;
            if (!self.evalPredicate(room, pred_buf[0..plen], input, &talker)) continue;

            const slot_idx = free_slot.?;
            self.fibers[slot_idx] = .{
                .active = true,
                .event_index = @intCast(ev_idx),
                .trigger_mask = ev.trigger_mask,
                .talking_actor = talker,
                .script_hex = ev.script_hex,
            };
        }
    }

    fn pumpFibers(self: *State, mask: u8, input: TickInput) void {
        const room = self.current_room orelse return;
        for (0..max_fibers) |fi| {
            if (self.program_hold != null or self.pending_party_change != null or self.party_hold != null) return;
            var safety: usize = 0;
            while (safety < 256) : (safety += 1) {
                var f = &self.fibers[fi];
                // An init-trigger stage started in enterRoomAt may initially
                // have no borrowed host; retry that held instruction only.
                if (!f.active or ((f.trigger_mask & mask) == 0 and f.stage_token == null and f.stage_block == null)) break;
                if (self.active_dialogue != null or self.active_choice != null or self.pending_warp != null or self.pending_battle != null or self.pending_service != null) return;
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
                        f.pc += 2;
                        if (f.fork_remaining > 0) {
                            f.fork_remaining -= 1;
                            continue;
                        }
                        f.active = false;
                        break;
                    }
                    f.pc += 1;
                    continue;
                }
                const keep_running = self.execOpcode(room, @intCast(fi), input);
                if (self.program_hold != null or self.pending_battle != null) return; // even an immediately following FF FE is the suspended tail
                // Match `0x8009DD50..0x8009DD88`: check for `0xFF 0xFE` immediately after each opcode
                // (unless dialogue opened and owns this fiber until dismissed).
                if (f.active and self.active_dialogue == null and self.active_choice == null and f.peekByte(f.pc) == 0xFF) {
                    if (f.peekByte(f.pc + 1) == 0xFE) {
                        f.pc += 2;
                        if (f.fork_remaining > 0) {
                            f.fork_remaining -= 1;
                        } else {
                            f.active = false;
                            break;
                        }
                    } else {
                        f.pc += 1;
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
        self.active_dialogue = LiveDialogue.fromFull(speaker, text, portrait, now, fiber_idx);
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

    fn execOpcode(self: *State, room: *const RoomEvents, fiber_idx: u8, input: TickInput) bool {
        var f = &self.fibers[fiber_idx];
        const opcode_pc = f.pc;
        const op = readByte(f) orelse return false;
        // These resident operations only touch field flags/fast mode/input
        // lock/wait. Other implemented or unknown paths may share scratch.
        switch (op) {
            0x09, 0x0a, 0x24, 0x25, 0x2e, 0x2f, 0x35, 0x36, 0x39, 0x3a, 0x46, 0x49, 0x70, 0x86 => {},
            else => self.program_args = program.unknown,
        }
        switch (op) {
            0x00 => { // Show actor
                const slot = readByte(f) orelse return false;
                if (slot < max_actors and self.actors[slot].present) self.actors[slot].visible = true;
            },
            0x01 => { // Hide actor
                const slot = readByte(f) orelse return false;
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
            0x0B => { // Screen fade (mode, p1, p2)
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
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
                if (mode == 5) {
                    const region = readByte(f) orelse return false;
                    const area = readByte(f) orelse return false;
                    const scene = readByte(f) orelse return false;
                    const hx = readByte(f) orelse return false;
                    const hy = readByte(f) orelse return false;
                    const px: i32 = @as(i32, hx) * 8;
                    const py: i32 = @as(i32, hy) * 8;
                    if (self.packet.findSceneTarget(region, area, scene, px)) |dest| {
                        self.pending_warp = .{
                            .room_id = dest.room_id,
                            .x = px - dest.crop_x,
                            .y = py,
                        };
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
                            choice.options[ci] = room.dialogue_banks[bank][idx];
                        } else if (idx < room.dialogues.len) {
                            choice.options[ci] = room.dialogues[idx];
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
                // Scan from byte 0 of this fiber's script for `0xFF <target_label>` and jump right after it.
                const total = f.byteLen();
                var scan: usize = 0;
                while (scan + 1 < total) : (scan += 1) {
                    if (f.peekByte(scan) == 0xFF and f.peekByte(scan + 1) == target_label) {
                        f.pc = scan + 2;
                        break;
                    }
                }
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
            0x2C => if (self.packet.camera_pans != null) {
                self.camera.mode = .manual; // 8009DEAC sets 0x2000; no coordinate write
            },
            0x2D => if (self.packet.camera_pans != null) {
                self.camera.mode = .follow; // 8009DEC0 clears only that bit, not fiber work
            },
            0x2E => f.fast_mode = true,
            0x2F => f.fast_mode = false,
            0x31 => { // Fork N parallel sub-fibers (`N` sub-scripts terminated by `0xFF 0xFE`, joined by `0x32`)
                const n = readByte(f) orelse return false;
                f.fork_remaining = n;
            },
            0x32 => {}, // Join parallel sub-fibers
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
            0x44 => { // Set actor tint/color (slot, mode, r, g, b)
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
            },
            0x45 => { // Sound / BGM cue (1 byte)
                _ = readByte(f) orelse return false;
            },
            0x49 => { // Wait ticks
                const ticks = readByte(f) orelse return false;
                f.wait_ticks = ticks;
                return false;
            },
            0x4F => { // Aux flag OR
                const mask = readByte(f) orelse return false;
                self.aux_flags |= mask;
            },
            0x50 => { // Aux flag CLEAR
                const mask = readByte(f) orelse return false;
                if (mask == 0xFE) self.aux_flags = 0 else self.aux_flags &= ~mask;
            },
            0x48 => { // Actor emote bubble (mode=0: slot; mode!=0: slot, emote_id)
                const mode = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                if (mode != 0) _ = readByte(f) orelse return false;
            },
            0x59 => { // Actor animation/pose (slot, mode[, val if mode != 5])
                _ = readByte(f) orelse return false;
                const mode = readByte(f) orelse return false;
                if (mode != 5) _ = readByte(f) orelse return false;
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
            0x68 => { // Actor layer/priority (3 bytes: mode, slot, val)
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
            },
            0x73 => { // Actor/camera auxiliary param (2 bytes)
                _ = readByte(f) orelse return false;
                _ = readByte(f) orelse return false;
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
                            f.stage_token = null;
                            f.stage_block = null;
                            f.pc = after;
                        },
                    }
                } // legacy packets retain their prior no-effect behavior
            },
            0x69 => {
                // Unknown original audio/CD work must not leave an apparently
                // verified program bank. This does not acknowledge or perform
                // the audio request; preserve the existing unsupported stop.
                if (self.portable_stages) {
                    if (input.stage) |port| port.invalidate(port.owner, self);
                }
                f.active = false;
                return false;
            },
            0x70, 0x86 => {
                const bound_script = self.current_room == room and f.event_index < room.events.len and
                    std.mem.eql(u8, f.script_hex, room.events[f.event_index].script_hex);
                const row = if (bound_script and self.packet.program_writes != null) program.lookup(self.packet.program_writes.?, room.room_id, f.event_index, opcode_pc) else null;
                if (row) |r| {
                    if (r.apply(&self.program_args, f.script_hex, room.room_id, f.event_index, opcode_pc)) |_| {
                        f.pc = r.after();
                        return true;
                    } else |_| {}
                }
                // Missing/corrupt/old/out-of-mode operands: do not advance
                // or publish any prefix; this is not a default-width opcode.
                f.pc = opcode_pc;
                self.program_hold = .unbound_write;
                return false;
            },
            0x46 => {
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
                // Unknown or area-specific auxiliary opcode: terminate this fiber cleanly
                // rather than desyncing or stalling the frame loop.
                f.active = false;
                return false;
            },
        }
        return true;
    }
};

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
