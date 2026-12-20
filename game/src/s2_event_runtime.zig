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
const packet_mod = @import("s2_event_runtime/packet.zig");
const types_mod = @import("s2_event_runtime/types.zig");
const predicates_mod = @import("s2_event_runtime/predicates.zig");
const opcodes_mod = @import("s2_event_runtime/opcodes.zig");

pub const EffectAsset = packet_mod.EffectAsset;
pub const schema_id = packet_mod.schema_id;
pub const max_bytes = packet_mod.max_bytes;
pub const max_fibers = packet_mod.max_fibers;
pub const max_actors = packet_mod.max_actors;
pub const AreaEntry = packet_mod.AreaEntry;
pub const ActorInit = packet_mod.ActorInit;
pub const PredicateOp = packet_mod.PredicateOp;
pub const EventOp = packet_mod.EventOp;
pub const EventEntry = packet_mod.EventEntry;
pub const RoomEvents = packet_mod.RoomEvents;
pub const Packet = packet_mod.Packet;
pub const load = packet_mod.load;
const decodeHexBuf = packet_mod.decodeHexBuf;
const hexByteAt = packet_mod.hexByteAt;

pub const LiveActor = types_mod.LiveActor;
pub const S2BagEntry = types_mod.S2BagEntry;
pub const mid_game_movies = types_mod.mid_game_movies;
pub const midGameMovieName = types_mod.midGameMovieName;
pub const EventTimer = types_mod.EventTimer;
pub const PendingLevelScale = types_mod.PendingLevelScale;
pub const LiveDialogue = types_mod.LiveDialogue;
pub const LiveChoice = types_mod.LiveChoice;
pub const WarpRequest = types_mod.WarpRequest;
pub const ServiceKind = types_mod.ServiceKind;
pub const region13ServiceKind = types_mod.region13ServiceKind;
pub const ServiceRequest = types_mod.ServiceRequest;
pub const PartyChangeRequest = types_mod.PartyChangeRequest;
pub const PartyHold = types_mod.PartyHold;
pub const CameraScroll = types_mod.CameraScroll;
pub const followScroll = types_mod.followScroll;
pub const FieldView = types_mod.FieldView;
pub const ActorPort = types_mod.ActorPort;
pub const StageToken = types_mod.StageToken;
pub const StageStep = types_mod.StageStep;
pub const ScratchStage = types_mod.ScratchStage;
pub const predicateOperandLen = types_mod.predicateOperandLen;
pub const profileCharId = types_mod.profileCharId;
pub const profileId = types_mod.profileId;
pub const partySlots = types_mod.partySlots;
pub const activePartySlots = types_mod.activePartySlots;
pub const removalSlots = types_mod.removalSlots;
const dirToPsx = types_mod.dirToPsx;
const psxToDir = types_mod.psxToDir;
pub const CharacterStatus = types_mod.CharacterStatus;
pub const Checkpoint = types_mod.Checkpoint;
pub const BattleSite = types_mod.BattleSite;
pub const PendingBattle = types_mod.PendingBattle;

const EffectSlot = struct {
    handle: ?life.Handle = null,
    playback: ?pose.Playback = null,
    owner: ?*const State = null, // port attempt; a raw State copy is not a new sprite publication
};
const EffectWork = struct { visit: u64, site: *const program.effects.Site, op: life.Op };
const paths = program.actor_paths;

pub const LevelPort = struct {
    owner: *anyopaque,
    apply: *const fn (*anyopaque, *const State, *const program.levels.Site) anyerror!?program.Bank,
};

pub const StagePort = struct {
    owner: *anyopaque,
    drive: *const fn (*anyopaque, *const State, u8, usize, [3]u8, ?StageToken) StageStep,
    ready: *const fn (*anyopaque, *const State) bool,
    invalidate: *const fn (*anyopaque, *const State) void,
    /// Optional immutable read identity from the actual selected normal
    /// stage. Older/unqualified providers do not get a cross-frame carry.
    scratch: ?*const fn (*anyopaque, *const State, *const program.calls.Call) ?ScratchStage = null,
};
const Scratch = struct {
    vm: *const State,
    stage: ScratchStage,
    fiber: u8,
    writer: *const program.Write,
    call: *const program.calls.Call,
    phase: enum { written, sealed, next_frame, at_call },
};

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

    pub fn expandTokensInto(self: *const State, raw: []const u8, out: []u8) []const u8 {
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

    pub fn bindRoom(self: *State, room_id: []const u8) void {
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
    pub fn partyArgSource(self: *const State, fi: u8, writer: *const program.Write, input: TickInput) ?Scratch {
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
    pub fn stillAdjacent(self: *const State, s: Scratch) bool {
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
    pub fn quietPartyPath(self: *const State, room: *const RoomEvents, fi: u8, pc: usize, input: TickInput) bool {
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
    pub fn holdParty(self: *State, domain: PartyHold) bool {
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
        return predicates_mod.evalPredicate(self, room, pred, input, out_talker);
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

    pub fn stepNativeFork(self: *State, room: *const RoomEvents, fiber_idx: u8, site: *const program.actor_paths.Site) !bool {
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

    pub fn pumpFibers(self: *State, mask: u8, input: TickInput) void {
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

    pub fn openDialogue(self: *State, room: *const RoomEvents, fiber_idx: u8, actor_slot: u8, bank: u8, idx: u8, now: u32) void {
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

    pub fn pendBattle(self: *State, room: *const RoomEvents, fiber: *const Fiber, pc: usize, mode: ?u8, selector: u8) void {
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

    pub fn resolveAreaWarp(self: *const State, target_region: u8, target_area: u8, scene: u8, hx: i32, hy: i32) ?WarpRequest {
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

    /// A work lease names a physical field slot, not a combat/roster CID.
    /// Old checkpoints do not establish that slots 1..7 are absent.
    pub fn actorTarget(self: *State, port: ActorPort, slot: u8) !?motion.Target {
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

    pub fn scriptedActor(self: *State, room: *const RoomEvents, fiber_idx: u8, input: TickInput) !bool {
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

    pub fn stepActorEffect(self: *State, room: *const RoomEvents, fi: u8, input: TickInput) !bool {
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

    pub fn afterScriptedActors(self: *State, input: TickInput) void {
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
    pub fn quietUnformedVaria(self: *const State, f: *const Fiber, op: u8, pc: usize) bool {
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
    pub fn applyLevel(self: *State, room: *const RoomEvents, idx: u8, rows: []const program.levels.Site, port: ?LevelPort) !void {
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

    pub fn execOpcode(self: *State, room: *const RoomEvents, fiber_idx: u8, input: TickInput) bool {
        return opcodes_mod.execOpcode(self, room, fiber_idx, input);
    }
};

test {
    _ = @import("s2_event_runtime/tests.zig");
}
