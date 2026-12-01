//! Shared types, error sets, constants, and room specifications for the field compiler.
const std = @import("std");
const collision = @import("../field_collision.zig");
const region = @import("../region.zig");
const text = @import("../text.zig");
const field_ast = @import("../field_ast.zig");
const graph_text = @import("../field_graph_text.zig");
const callback_scenes = @import("../field_callback_scenes.zig");
const CallbackScene = callback_scenes.Scene;
const choreography = @import("../field_graph_choreography.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const messages = @import("../field_message.zig");
const TextRef = messages.OverlayRef;
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueAnchor = room_dialogue.DialogueAnchor;
const tokens_mod = @import("../field_tokens.zig");
const speakerTokens = tokens_mod.speakerTokens;

pub const pad_direction_masks = [4]u16{ 0x1000, 0x2000, 0x4000, 0x8000 };

pub const DirectWarp = struct {
    room: u8,
    x: u8,
    y: u8,
    point: ?u8 = null,
    local_prefix: u8 = 0,
    delay_ticks: u8 = 0,
    arrival: ?collision.Point = null,
};
pub const CrossExit = struct { destination: []const u8, warp: DirectWarp, alignment: collision.Point, flag: ?[2]u8 = null, spawn: ?collision.Point = null };
pub const WorldExit = struct {
    retained: ?collision.Point,
    flags: [4][2]u8 = undefined,
    flag_count: usize = 0,
};
pub const PointExit = struct { handoff: GraphHandoff, delay: u8 };
pub const MenuTarget = struct { destination: []const u8, spawn: collision.Point };
pub const FloorMenu = struct { text_offset: usize, targets: []const MenuTarget };

pub const BlockerTrace = struct {
    phase: []const u8 = "not_attempted",
    result: []const u8 = "rejected",
    entity: ?usize = null,
    pc: ?usize = null,
    opcode: ?u8 = null,
    related_entity: ?usize = null,
    detail: []const u8 = "",

    pub fn locate(self: *BlockerTrace, phase: []const u8, entity: ?usize, pc: ?usize, opcode: ?u8) void {
        self.* = .{ .phase = phase, .entity = entity, .pc = pc, .opcode = opcode };
    }

    pub fn emit(self: BlockerTrace, room: []const u8, route: []const u8) void {
        std.debug.print("field-blocker\t{s}\t{s}\t{s}\t{s}\t{?d}\t{?d}\t{?d}\t{?d}\t{s}\n", .{
            room, route, self.phase, self.result, self.entity, self.pc, self.opcode, self.related_entity, self.detail,
        });
    }

    pub fn candidateFailed(self: *BlockerTrace, err: anyerror, required: bool) !void {
        if (required or err == error.OutOfMemory) return err;
        self.result = @errorName(err);
    }

    pub fn reject(trace: ?*BlockerTrace, reason: []const u8) bool {
        if (trace) |entry| entry.result = reason;
        return false;
    }
};

pub const SimpleInteraction = enum { dialogue, service };

/// Room-wide permissions and source records established during qualification.
pub const RoomGraph = struct {
    pub const Feature = enum {
        scenery,
        toran_welcome_hall,
        gregminster_opening,
        customization,
        teleport,
        closed_inn,
        keyaki,
        departure,
        counter,
        temporary,
        reserve_growth,
        chests,
        rikon,
        currency_chest,
        money_chest,
        party_departure,
        recovery,
        gate_reset,
        count_join,
        count_reward,
        fade_placement,
        town_recruit_scene,
        audience,
        town_performance,
        party_reunion,
        harbor_briefing,
        dock_upgrade,
        manor_recruit,
        palace_library,
        mansion_reunion,
        night_inn,
        manor_inn,
        kirinji_reward,
        kouan_rescue,
        mina_dance,
        hideout_raid,
        castle_muster,
        capital_departure,
        later_castle,
        founding_council,
        checkpoint_departure,
        warriors_house,
        valeria_return,
        toran_departure,
        dragon_return,
        milich_town,
        placed_fade_recruit,
        seifu,
        vz1_delay_only,
    };

    pub const Mode = enum { none, dialogue, motion };

    mode: Mode = .none,
    features: std.EnumSet(Feature) = .empty,
    owners: []const ?usize = &.{},
    scenery_scene: ?SceneryScene = null,
    crystal_gifts: ?CrystalGifts = null,
    staged_chest: ?StagedChest = null,
    relocation: ?SceneryRelocation = null,
    hydra_return: ?collision.Point = null,
    flagged_scene: ?FlaggedScene = null,
    battle_directory: ?usize = null,
    track_battle_directory: ?usize = null,
    linear_spatial_reply: ?LinearSpatialReply = null,
    recruit_conversation: ?RecruitConversation = null,
    ordinary_cast_scene: ?OrdinaryCastScene = null,
    guarded_choices: ?GuardedChoices = null,
    guarded_challenge: ?usize = null,
    gate: ?SceneryGate = null,
    service_extents: ServiceExtents = .{},
    handoffs: []const GraphHandoff = &.{},
    party_ids: []const ?[]const u8 = &.{},

    pub fn has(self: *const RoomGraph, feature: Feature) bool {
        return self.features.contains(feature);
    }
};
pub const RoomSpec = struct {
    graph: RoomGraph = .{},
    room_scene: ?CallbackScene = null,
    entity_scenes: ?[]const ?CallbackScene = null,
    /// Graphs visited by the general qualifier, indexed by source entity.
    qualified_actions: []const ?QualifiedAction = &.{},
    wheel: ?WheelMedia = null,
    file: []const u8,
    number: u8,
    id: []const u8,
    trace: ?*BlockerTrace = null,
    kind: enum { conversation, speaker_conversation, service, conversation_service, money_chest, doorway, story_interaction, mixed_story, transition, transition_conversation, ordinary_dialogue_transition, conversation_transition, chest_transition, cross_transition, floor_menu, local_choice_transition, boat_choice },
    simple_composition: ?SimpleInteraction = null,
    camera_composition: bool = false,
    scene_initializers: []const []const InitEffect = &.{},
    staged_actors: []const bool = &.{},
    camera_transfer: ?CameraTransfer = null,
    world_exits: []const ?WorldExit = &.{},
    point_exits: []const ?PointExit = &.{},
    fixed_dice_target: ?MenuTarget = null,
    /// Doorway, mixed-service, speaker, story and transition packets compile
    /// only qualified source entities; other records remain source-only.
    qualified_entity: u8 = 255,
    /// Mixed rooms may qualify several source records in stable source order.
    qualified_entities: []const u8 = &.{},
    /// Same-overlay destination used to validate local-warp spawn cells.
    transition_room: u8 = 255,
    transition_destination: []const u8 = "",
    /// Null entries are not exits.
    direct_warps: []const ?DirectWarp = &.{},
    /// Terminal exits discovered alongside explicitly qualified dialogue.
    companion_warps: []const ?DirectWarp = &.{},
    companion_cross: []const ?CrossExit = &.{},
    companion_departure: ?DepartureSource = null,
    companion_arrivals: []const ?ScriptedArrival = &.{},
    cross_exits: []const ?CrossExit = &.{},
    floor_menus: []const FloorMenu = &.{},
    local_choice: ?struct { entity: usize, menu: LocalChoice } = null,
    recruit_offer: ?struct { entity: usize, offer: RecruitOffer } = null,
    recruit_reply: ?usize = null,
    standalone_service: ?usize = null,
    recruit_shop_dialogue: ?usize = null,
    shared_shop: []const ?SharedShopEvent = &.{},
    shop_character: u8 = 0,
    shop_owner: ?usize = null,
    boat: ?struct { index: usize, menu: BoatChoice, target: MenuTarget, alignment: collision.Point } = null,
    founding_overnight: bool = false,
    founding_prison_grants: bool = false,
    facilities: FacilitySet = .{},
    /// Entity lowered as the ordinary dialogue program in a mixed room.
    dialogue_entity: u8 = 255,
    /// Entity lowered as a service inside a conversation/transition room.
    service_entity: u8 = 255,
    /// Source actor selector on the omitted service descriptor transition.
    service_descriptor_selector: u8 = 0,

    pub fn setGraph(self: *RoomSpec, mode: RoomGraph.Mode, warps: []const ?DirectWarp, owners: []const ?usize) void {
        self.kind = .local_choice_transition;
        self.graph.mode = mode;
        self.direct_warps = warps;
        self.graph.owners = owners;
    }
};

pub const room_specs = [_]RoomSpec{
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 3, .id = "va3_room_3", .kind = .conversation },
    .{ .file = "DATA/02_AREA.B/VB5AB.BIN", .number = 2, .id = "vb5ab_room_2", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 1, .id = "vc2_room_1", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 2, .id = "vc2_room_2", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "vc2_room_0" },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 11, .id = "vc2_room_11", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 3, .id = "vc2_room_3", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 4, .id = "vc2_room_4", .kind = .service, .qualified_entity = 2 },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 2, .id = "vc4_room_2", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 3, .id = "vc4_room_3", .kind = .conversation },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 4, .id = "vc4_room_4", .kind = .conversation },
    .{ .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 1, .id = "vz3_room_1", .kind = .conversation },
    .{ .file = "DATA/15_AREA.Z/VAC.BIN", .number = 11, .id = "vac_room_11", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vac_room_0" },
    .{ .file = "DATA/07_AREA.D/VD2.BIN", .number = 3, .id = "vd2_room_3", .kind = .service },
    .{ .file = "DATA/10_AREA.G/VG1.BIN", .number = 3, .id = "vg1_room_3", .kind = .service },
    .{ .file = "DATA/10_AREA.G/VG1.BIN", .number = 4, .id = "vg1_room_4", .kind = .conversation_transition, .qualified_entities = &.{ 1, 2 }, .service_entity = 1, .transition_room = 0, .transition_destination = "vg1_room_0" },
    .{ .file = "DATA/01_AREA.A/VA2.BIN", .number = 5, .id = "va2_room_5", .kind = .service },
    .{ .file = "DATA/01_AREA.A/VA2.BIN", .number = 6, .id = "va2_room_6", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2, 3 }, .service_entity = 3, .service_descriptor_selector = 1, .transition_room = 0, .transition_destination = "va2_room_0" },
    .{ .file = "DATA/15_AREA.Z/VZ2.BIN", .number = 6, .id = "vz2_room_6", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2, 3 }, .service_entity = 3, .service_descriptor_selector = 1, .transition_room = 0, .transition_destination = "vz2_room_0" },
    .{ .file = "DATA/01_AREA.A/VA2.BIN", .number = 2, .id = "va2_room_2", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA8.BIN", .number = 5, .id = "va8_room_5", .kind = .doorway, .qualified_entity = 4 },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 4, .id = "va3_room_4", .kind = .conversation_service, .qualified_entity = 2 },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 8, .id = "va3_room_8", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 9, .id = "va3_room_9", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 5, .id = "va3_room_5", .kind = .conversation_service, .qualified_entity = 2 },
    .{ .file = "DATA/02_AREA.B/VB5A1.BIN", .number = 2, .id = "vb5a1_room_2", .kind = .speaker_conversation, .qualified_entity = 2 },
    .{ .file = "DATA/02_AREA.B/VB5AG.BIN", .number = 1, .id = "vb5ag_room_1", .kind = .conversation },
    .{ .file = "DATA/08_AREA.E/VE3.BIN", .number = 1, .id = "ve3_room_1", .kind = .story_interaction, .qualified_entity = 5 },
    .{ .file = "DATA/02_AREA.B/VB5C1.BIN", .number = 1, .id = "vb5c1_room_1", .kind = .mixed_story, .qualified_entities = &.{ 3, 4, 5 } },
    .{ .file = "DATA/08_AREA.E/VE2.BIN", .number = 11, .id = "ve2_room_11", .kind = .transition_conversation, .qualified_entities = &.{ 0, 1, 2 }, .transition_room = 8, .transition_destination = "ve2_room_8" },
    .{ .file = "DATA/01_AREA.A/VAA.BIN", .number = 9, .id = "vaa_room_9", .kind = .transition, .qualified_entity = 0, .transition_room = 8, .transition_destination = "vaa_room_8" },
    .{ .file = "DATA/01_AREA.A/VA7.BIN", .number = 4, .id = "va7_room_4", .kind = .money_chest, .qualified_entity = 1 },
    .{ .file = "DATA/10_AREA.G/VG1.BIN", .number = 1, .id = "vg1_room_1", .kind = .ordinary_dialogue_transition, .qualified_entities = &.{ 0, 1 }, .transition_room = 0, .transition_destination = "vg1_room_0", .dialogue_entity = 0 },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 14, .id = "va1_room_14", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2 }, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 15, .id = "va1_room_15", .kind = .conversation },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 11, .id = "va1_room_11", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/07_AREA.D/VD3.BIN", .number = 2, .id = "vd3_room_2", .kind = .conversation_transition, .qualified_entities = &.{ 0, 1, 2 }, .service_entity = 1, .transition_room = 0, .transition_destination = "vd3_room_0" },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 13, .id = "va1_room_13", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/06_AREA.C/VC2.BIN", .number = 7, .id = "vc2_room_7", .kind = .transition, .qualified_entity = 0, .transition_room = 6, .transition_destination = "vc2_room_6" },
    .{ .file = "DATA/15_AREA.Z/VAC.BIN", .number = 13, .id = "vac_room_13", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "vac_room_0" },
    .{ .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 8, .id = "vz3_room_8", .kind = .transition, .qualified_entity = 0, .transition_room = 0, .transition_destination = "vz3_room_0" },
    .{ .file = "DATA/01_AREA.A/VA1.BIN", .number = 8, .id = "va1_room_8", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va1_room_0" },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 6, .id = "va3_room_6", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va3_room_0" },
    .{ .file = "DATA/01_AREA.A/VA3.BIN", .number = 7, .id = "va3_room_7", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "va3_room_0" },
    .{ .file = "DATA/02_AREA.B/VB1.BIN", .number = 2, .id = "vb1_room_2", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb1_room_0" },
    .{ .file = "DATA/02_AREA.B/VB2.BIN", .number = 1, .id = "vb2_room_1", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb2_room_0" },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 5, .id = "vc4_room_5", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 6, .id = "vc4_room_6", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
    .{ .file = "DATA/15_AREA.Z/VAC.BIN", .number = 8, .id = "vac_room_8", .kind = .conversation_transition, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vac_room_0" },
    .{ .file = "DATA/02_AREA.B/VB3.BIN", .number = 3, .id = "vb3_room_3", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb3_room_0" },
    .{ .file = "DATA/06_AREA.C/VC4.BIN", .number = 7, .id = "vc4_room_7", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 1, .transition_destination = "vc4_room_1" },
    .{ .file = "DATA/15_AREA.Z/VZ3.BIN", .number = 4, .id = "vz3_room_4", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vz3_room_0" },
    .{ .file = "DATA/02_AREA.B/VB2.BIN", .number = 4, .id = "vb2_room_4", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb2_room_0" },
    .{ .file = "DATA/02_AREA.B/VB2.BIN", .number = 7, .id = "vb2_room_7", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb2_room_0" },
    .{ .file = "DATA/02_AREA.B/VB3.BIN", .number = 4, .id = "vb3_room_4", .kind = .transition_conversation, .qualified_entities = &.{ 0, 2 }, .service_entity = 2, .transition_room = 0, .transition_destination = "vb3_room_0" },
};

pub const Error = error{
    SourceShort,
    PointerOutsideSource,
    CatalogRowMissing,
    ArtClipMissing,
    PortraitMissing,
    UnsupportedSpeaker,
    UnsupportedRoom,
    UnsupportedPredicate,
    UnsupportedScript,
    MissingText,
    InvalidText,
    InvalidService,
    OutOfMemory,
};

pub const TokenList = std.ArrayList(field_ast.Token);

pub const Compiled = struct {
    program: ProgramBuild,
    anchors: []const DialogueAnchor,
};

pub const EventProgram = std.meta.Child(@FieldType(EventContent, "programs"));
pub const ProgramTrigger = @FieldType(EventProgram, "trigger");
pub const EventPrograms = std.ArrayList(ProgramBuild);
pub const ProgramBuild = struct {
    id: []const u8,
    entry: @FieldType(EventProgram, "entry") = .ordinary,
    entity: u8,
    trigger: ProgramTrigger,
    conditions: []const field_ast.Condition,
    selection: []const field_ast.Selection,
    commands: []const CommandBuilder,
    owner_actor: ?[]const u8 = null,
    owner_actors: ?[]const []const u8 = null,

    pub fn finish(self: ProgramBuild, allocator: std.mem.Allocator) !EventProgram {
        const commands = try allocator.alloc(field_ast.Command, self.commands.len);
        for (self.commands, commands) |builder, *out| out.* = builder.value;
        return .{
            .id = self.id,
            .entry = self.entry,
            .entity = self.entity,
            .trigger = self.trigger,
            .conditions = self.conditions,
            .selection = self.selection,
            .commands = commands,
            .owner_actor = self.owner_actor,
            .owner_actors = self.owner_actors,
        };
    }
};

pub const command = command_builder.command;

pub const ItemBindings = std.AutoHashMap(u16, []const u8);

pub const PlacementCell = struct { x: u8, y: u8 };

pub const DiscoveredInteraction = enum { resident, dialogue, service_dialogue };

pub const chest_reward_tail = [_]u8{
    0x49, 0xFF, 0x02, 0x0C, 0x46, 0x0A, 5,
    0x2F, 0x82, 0xFC, 0x43, 8,    0,    0xFD,
    0xFC, 0xFD,
};
pub const last_item_id = 179;
pub const Chest = struct { item: u8, flag: ?[2]u8 };

// The packet omits source sound 0x74. Journey caps the money grant at 999999.
pub const MoneyChest = struct {
    flag: [2]u8,
    amount: i64,

    pub fn englishTokens(self: MoneyChest, allocator: std.mem.Allocator) ![]field_ast.Token {
        const message = try std.fmt.allocPrint(allocator, "{d} bits acquired!", .{self.amount});
        defer allocator.free(message);
        return speakerTokens(allocator, message);
    }
};

pub const CrystalGifts = enum { grant_flag, separate_flag };

pub const FloorMenuSource = struct {
    table: u8,
    entry: u8,
    count: usize,
    arms: [4]DirectWarp = undefined,
};

pub const BoatChoice = struct {
    story: [2]u8,
    text_ref: TextRef,
    world_index: u8,
    camera_x: u8,
    camera_y: u8,
};

pub const SceneryStage = struct { guard: [3]u8, object: u8 };

pub const LocalChoice = struct {
    greeting: TextRef,
    options: TextRef,
    greeting_wait: bool = false,
    effect: union(enum) {
        stay: struct { rate_index: u8, save_wait: bool },
        fade,
    },
};

pub const ReplyTiming = struct {
    wait: bool = false,
    ticks: u8 = 0,
};

pub const RecruitLine = struct { text: TextRef, speaker: u8 };
pub const RecruitLines = struct {
    entries: [3]RecruitLine = undefined,
    len: usize = 0,

    pub fn slice(self: *const RecruitLines) []const RecruitLine {
        return self.entries[0..self.len];
    }
};

pub const RecruitOffer = struct {
    character: u8,
    greeting: RecruitLines,
    choices: TextRef,
    accept: RecruitLines,
    confirmation: TextRef,
    decline: RecruitLines,
    before_choices: ReplyTiming,
    before_accept: ReplyTiming,
    after_accept: ReplyTiming,
    before_decline: ReplyTiming,
    join_advances: ?u8,
    decline_service: ?u8,
};

pub const BranchFixup = struct {
    command_index: usize,
    source: union(enum) { target: usize, failure_target: usize, targets: []const usize },
};

pub const Facility = enum {
    window_styles,
    sound_themes,
    music_player,

    pub fn prompt(self: Facility) []const u8 {
        return switch (self) {
            .window_styles => "Change window appearance",
            .sound_themes => "Choose a sound theme",
            .music_player => "Browse the music",
        };
    }
};
pub const FacilitySet = std.EnumSet(Facility);

/// Shared `compile_program` lowering, driven by source opcodes and reachable
/// edges. A supported control-flow graph is not permission to drop effects.
pub const GraphMotion = struct {
    pub const EntryFeatures = std.EnumSet(enum {
        council,
        bathhouse,
        counter_menu,
        counter_reply,
        gift,
        reply_hero_track,
        placed_fade_recruit,
        checks_funds,
        story_choice,
        reset_exit,
        town_recruit_scene,
        audience,
        party_reunion,
        kirinji_reward,
    });

    room: *const RoomGraph,
    entry_features: EntryFeatures = .empty,
    callback_scene: ?CallbackScene = null,
    room_number: u8,
    grid: collision.Grid,
    escape: ?collision.Point,
    interaction: bool,
    owns_interaction: bool = false,
    departure: ?DepartureSource = null,
    main_body: []const u8 = &.{},
    temporary: ?TemporaryCast = null,
    crystal_gift: ?CrystalGifts = null,
    recruit_conversation: ?RecruitConversation = null,
    ordinary_cast_scene: ?OrdinaryCastScene = null,
    reserve_growth_pc: ?usize = null,
    fade_placement: ?FadePlacement = null,
    party_departure: ?PartyDeparture = null,
    battle_directory: ?usize = null,
    seifu_sequence: ?SeifuSequence = null,
    tracks: ?*EventTracks = null,
    section: usize = 0,
    entities: []const region.Entity = &.{},
    slot_join: ?SlotJoin = null,
    gate_swap_pc: ?usize = null,
    count_join: ?CountJoin = null,
    count_reward: ?usize = null,
    scripted_arrival: ?ScriptedArrival = null,
    trace: ?*BlockerTrace = null,
};

pub const ScriptedArrival = struct { warp_pc: usize, point: collision.Point, cast: ?TemporaryCast = null };

pub const required_recruit_party = [_]u8{ 2, 17, 20, 35, 67 };
pub const CountJoin = struct { callback: usize, control: usize, alternate: usize, join: usize, member: u8 };

pub const GateReset = struct { flag: u8, masks: u8 };
pub const GateSwap = struct { body: []const u8, flag: u8, mask: u8 };

pub const SlotJoin = struct { pc: usize, member: u8 };

pub const RecoveryArm = enum { rest, leave, save };
pub const RecoveryMenu = struct { options: TextRef, arms: [3]RecoveryArm };

pub const GraphService = union(enum) {
    none,
    recovery: RecoveryMenu,
    customization: Facility,
};
pub const ActionRoom = struct {
    entities: []const region.Entity,
    party_ids: []const ?[]const u8,
    section: usize,
    half_width: usize,
    half_height: usize,
    scenery_count: u16,
};

pub const QualifiedAction = struct {
    graph: region.FieldGraph,
    service: GraphService,
    reset_exit_masks: ?[]const u8,
    temporary: ?TemporaryCast,
    slot_join: ?SlotJoin,
    count_join: ?CountJoin,
    count_reward: ?usize,
    departure: ?PartyDeparture,
    reserve_growth_pc: ?usize,
};
pub const PartyDeparture = struct { cleanup: usize, leave: usize, member: []const u8 };

pub const FadePlacement = struct { first: usize, second: usize, x: u8, y: u8 };

pub const SceneryRelocation = struct {
    init_pc: usize,
    // Canonical scenery model: static objects precede the relocated copy.
    append_index: usize,
    swap: [7]u8,
    flag: [2]u8,

    pub fn effects(self: SceneryRelocation) [2]InitEffect {
        return .{ .{ .scenery_append = @intCast(self.append_index) }, .{ .scenery_stage = self.swap[6] } };
    }
};

pub const ServiceExtents = struct {
    storage: ?SourceExtent = null,
    tablet: ?SourceExtent = null,
    library: ?SourceExtent = null,
};

pub const TemporaryCast = struct { order_pc: usize, place_pc: usize, release_pc: usize, slots: usize };

pub const CounterMenu = struct { guard: []const u8, choice: []const u8, writes_story: bool };

pub const GraphHandoff = struct { pc: usize, point: ?u8, target: MenuTarget, world_entry: ?[]const u8 = null };
pub const SceneryGate = struct { entry: usize, write_pc: usize, closed: usize, open: usize };

pub const InitEffect = union(enum) {
    story: struct { set: bool, index: u8, mask: u8 },
    actor_axis: struct { entity: u8, x_axis: bool, cell: u8, if_constructed: bool = false },
    actor_point: struct { entity: u8, point: collision.Point },
    actor_facing: struct { entity: u8, transition: u8, if_constructed: bool = false },
    actor_motion: struct { entity: u8, increment: u8, if_constructed: bool = false },
    actor_park: struct { entity: u8, if_constructed: bool = false },
    scenery_stage: u16,
    scenery_append: u16,
    hero_facing: u8,
    hero: collision.Point,
    camera: collision.Point,

    pub fn sceneryCommand(self: InitEffect) CommandBuilder {
        return switch (self) {
            .scenery_stage => |object| .from(.{ .kind = .scenery_stage, .scenery_object = object }),
            .scenery_append => |object| .from(.{ .kind = .scenery_append, .scenery_object = object }),
            else => unreachable,
        };
    }
};

pub const InitEffects = struct {
    effects: std.ArrayList(InitEffect) = .empty,
    positioned: std.StaticBitSet(255) = .empty,
    presentation: bool = false,
};

pub const CameraTransfer = struct {
    entity: usize,
    delay: u8,
    flag: [2]u8,
    point: u8,
    target: MenuTarget,
    pan: ?struct { dx: i32, dy: i32, updates: u16 } = null,
};

pub const DepartureSource = struct {
    request_pc: usize,
    scenery: u8,
    recruit: u8,
    destination: u8,
};

pub const RecruitConversation = choreography.RecruitConversation;

pub const OrdinaryCastScene = choreography.OrdinaryCastScene;

pub const GuardedChoices = enum { challenge, inn_trade };

pub const SceneryScene = enum {
    kwanda_resolution,
    switches,
    conveyors,
    lock,
    mansion_ladder,
    fortress_intro,
    prison_doors,
    vault_entrance,
    shasarazade_arrival,
    castle_relocation,
    teien_gate,
    rockland_mansion,

    pub fn templateCount(self: SceneryScene) u16 {
        return switch (self) {
            .kwanda_resolution => 1,
            .switches => 14,
            .conveyors => 0,
            .lock => 11,
            .mansion_ladder => 1,
            .fortress_intro => 6,
            .prison_doors, .vault_entrance, .shasarazade_arrival, .castle_relocation, .teien_gate => 0,
            .rockland_mansion => 3,
        };
    }
};

pub const StagedChest = choreography.StagedChest;

// Mt. Seifu's existing field packet projects cast blocking and tracks out of
// these six streams. Bind those omissions to the full reviewed stream and
// predicate, not to an opcode allowlist for the entire room.
pub const SeifuSequence = enum { entrance, summit_return, ant_first, ant_second, ant_reply, bandits, bosses, bandit_reply };

pub const SeifuBattle = struct {
    selector: u8,
    directory: usize,
    id: []const u8,
    x: u8,
    y: u8,
};

pub const FlaggedScene = choreography.FlaggedScene;

pub const LinearSpatialReply = enum { pressed, resident_track };

pub const CameraPush = struct {
    transition: u32,
    dx: i64,
    dy: i64,
    updates: u8,
    repeats: u16,
};

pub const GraphDialogueOptions = struct {
    owner: ?[]const u8 = null,
    allow_teleport: bool = false,
    resident_speaker: ?graph_text.ResidentSpeaker = null,
};

pub const ShopCall = struct { selector: u8, index: u8 };
pub const SharedShopOffer = struct {
    character: u8,
    greeting: TextRef,
    preliminary: ?struct { text: TextRef, option: TextRef } = null,
    options: TextRef,
    accept: TextRef,
    pre_accept: ReplyTiming,
    post_accept: ReplyTiming,
    recruitment: ?struct { confirmation: TextRef, advances: ?u8 },
    decline: ?TextRef,
    pre_decline: ReplyTiming = .{},
    service_wait: bool,
    service: ?ShopCall,
    accept_item: ?u8 = null,
    sale: ?struct { item: u8, payment: CommandBuilder } = null,
    fade: bool = false,
    reload: ?DirectWarp,
};

pub const SharedShopEvent = union(enum) {
    offer: SharedShopOffer,
    service: struct { greeting: ?TextRef = null, call: ShopCall },
    talk: TextRef,
};

pub const SourceExtent = struct { lba: u64, size: u64 };

pub const ArrivalCoordinates = enum {
    source_cell,
    travel_sentinels,

    pub fn spawn(self: ArrivalCoordinates, grid: collision.Grid, x: u8, y: u8) ?collision.Point {
        if (self == .source_cell) return grid.nearestWalkable(x, y);
        const px = if (x >= 254) @as(i64, @intCast(grid.width)) * 4 else @as(i64, x) * 8;
        const py = if (y >= 254) @as(i64, @intCast(grid.height)) * 4 else @as(i64, y) * 8;
        return grid.nearestWalkablePixels(px, py);
    }
};

pub const WheelMedia = struct {
    clips: [4]@import("field").Clip,
    cues: [2]bool = @splat(false),
};

pub const wheel_cues = [2]u16{ 0x505, 0x52A };
pub const wheel_monster = "vb3_room_28_actor_06_200";
pub const wheel_sources = [3]struct { first: usize, end: usize, rows: usize, actor: []const u8, tracks: usize }{
    .{ .first = 0x40E38, .end = 0x40F7D, .rows = 132, .actor = "vb3_room_28_spin_2_hero", .tracks = 1 },
    .{ .first = 0x40F80, .end = 0x40FBB, .rows = 21, .actor = "vb3_room_28_return_hero", .tracks = 2 },
    .{ .first = 0x40FBC, .end = 0x41101, .rows = 132, .actor = "vb3_room_28_spin_4_hero", .tracks = 1 },
};

pub const FieldRoom = @import("field_events").BattleRooms.Room;
pub const EventContent = @FieldType(FieldRoom, "content");
pub const EventActor = std.meta.Child(@FieldType(EventContent, "actors"));
pub const EventActors = std.ArrayList(EventActor);
pub const EventStoryValue = std.meta.Child(@FieldType(EventContent, "story_values"));
pub const EventTrack = std.meta.Child(@FieldType(EventContent, "tracks"));
pub const EventTrackCommand = std.meta.Child(@FieldType(EventTrack, "commands"));
pub const EventTracks = std.ArrayList(EventTrack);

pub const RoomActor = std.meta.Child(@FieldType(FieldRoom, "actors"));
pub const ActorList = std.ArrayList(RoomActor);
pub const population_types = @import("scene_population");
pub const PopulationEntities = std.ArrayList(population_types.Entity);
pub const PopulationPrograms = std.ArrayList(population_types.Program);

pub const Packet = @import("field_events").BattleRooms.Packet;
pub const LegacyOutput = struct { packet: Packet, json: []const u8 };

/// Graph candidates own their decoded inputs and lowered output until the packet
/// is written. Rejected candidates release their allocations before fallback.
pub const RoomStorage = struct {
    gpa: std.mem.Allocator,
    head: ?*Entry = null,

    pub const Entry = struct { arena: std.heap.ArenaAllocator, previous: ?*Entry };

    pub fn begin(self: *RoomStorage) !std.mem.Allocator {
        const entry = try self.gpa.create(Entry);
        entry.* = .{ .arena = .init(self.gpa), .previous = self.head };
        self.head = entry;
        return entry.arena.allocator();
    }

    pub fn discardLast(self: *RoomStorage) void {
        const entry = self.head.?;
        self.head = entry.previous;
        entry.arena.deinit();
        self.gpa.destroy(entry);
    }

    pub fn deinit(self: *RoomStorage) void {
        while (self.head != null) self.discardLast();
    }
};
