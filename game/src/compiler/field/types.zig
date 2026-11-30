//! Shared room specs, graph-motion state, and scene data types for the field compiler.

const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const region = @import("../region.zig");
const text = @import("../text.zig");
const wire = @import("../field_wire.zig");
const object = wire.object;
const common = @import("common.zig");
const wheel = @import("wheel.zig");
const WheelMedia = wheel.WheelMedia;
const DirectWarp = common.DirectWarp;
const CrossExit = common.CrossExit;
const WorldExit = common.WorldExit;
const MenuTarget = common.MenuTarget;
const FloorMenu = common.FloorMenu;
const BlockerTrace = common.BlockerTrace;
const SimpleInteraction = common.SimpleInteraction;
const TextRef = common.TextRef;
const ReplyTiming = common.ReplyTiming;
const RecruitLines = common.RecruitLines;
const FacilitySet = common.FacilitySet;

pub const PointExit = struct { handoff: GraphHandoff, delay: u8 };

pub const RoomSpec = struct {
    wheel: ?WheelMedia = null,
    file: []const u8,
    number: u8,
    id: []const u8,
    trace: ?*BlockerTrace = null,
    kind: enum { conversation, speaker_conversation, service, conversation_service, money_conversation, doorway, story_interaction, mixed_story, transition, transition_conversation, ordinary_dialogue_transition, conversation_transition, chest_transition, cross_transition, floor_menu, local_choice_transition, boat_choice },
    simple_composition: ?SimpleInteraction = null,
    camera_composition: bool = false,
    scene_initializers: []const []const InitEffect = &.{},
    staged_actors: []const bool = &.{},
    initializer_presentation: bool = false,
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
    graph_owners: []const ?usize = &.{},
    graph_dialogue: bool = false,
    graph_scenery: bool = false,
    graph_scenery_scene: ?SceneryScene = null,
    toran_welcome_hall: bool = false,
    toran_intruder_landing: ?collision.Point = null,
    graph_gregminster_opening: bool = false,
    graph_customization: bool = false,
    graph_teleport: bool = false,
    graph_motion: bool = false,
    graph_closed_inn: bool = false,
    graph_keyaki: bool = false,
    graph_departure: bool = false,
    graph_crystal_gifts: ?CrystalGifts = null,
    graph_counter: bool = false,
    graph_temporary: bool = false,
    graph_recruit_effect: bool = false,
    graph_reserve_growth: bool = false,
    graph_chests: bool = false,
    graph_staged_chest: ?StagedChest = null,
    graph_rikon: bool = false,
    graph_currency_chest: bool = false,
    graph_money_chest: bool = false,
    graph_party_departure: bool = false,
    graph_recovery: bool = false,
    graph_gate_reset: bool = false,
    graph_count_join: bool = false,
    graph_count_reward: bool = false,
    graph_relocation: ?SceneryRelocation = null,
    graph_fade_placement: bool = false,
    graph_town_recruit_scene: bool = false,
    graph_audience: bool = false,
    graph_town_performance: bool = false,
    graph_party_reunion: bool = false,
    graph_harbor_briefing: bool = false,
    graph_dock_upgrade: bool = false,
    graph_manor_recruit: bool = false,
    graph_palace_library: bool = false,
    graph_mansion_reunion: bool = false,
    graph_night_inn: bool = false,
    graph_manor_inn: bool = false,
    graph_kirinji_reward: bool = false,
    graph_kouan_rescue: bool = false,
    graph_mina_dance: bool = false,
    graph_hydra_return: ?collision.Point = null,
    graph_hideout_raid: bool = false,
    graph_castle_muster: bool = false,
    graph_capital_departure: bool = false,
    graph_later_castle: bool = false,
    graph_founding_council: bool = false,
    founding_overnight: bool = false,
    founding_prison_grants: bool = false,
    graph_checkpoint_departure: bool = false,
    graph_flagged_scene: ?FlaggedScene = null,
    graph_ending_battle: bool = false,
    graph_final_court: bool = false,
    graph_warriors_house: bool = false,
    graph_valeria_return: bool = false,
    graph_toran_departure: bool = false,
    graph_dragon_return: bool = false,
    graph_castle_dock: bool = false,
    graph_late_toran_departure: bool = false,
    graph_ruined_dock: bool = false,
    graph_ruined_capital: bool = false,
    graph_alternate_dice: bool = false,
    graph_hall_departure: bool = false,
    graph_late_village: bool = false,
    graph_hermitage: bool = false,
    graph_moravia_gates: bool = false,
    graph_soniere_escape: bool = false,
    graph_scouting: bool = false,
    graph_qlon: bool = false,
    graph_lorimar: bool = false,
    graph_warriors: bool = false,
    graph_kirov: bool = false,
    graph_early_manor: bool = false,
    graph_gallery_rehearsal: bool = false,
    graph_seek_back_exit: bool = false,
    graph_early_inn_visit: bool = false,
    graph_forest_gate: bool = false,
    graph_manor_departure: bool = false,
    graph_pannu_search: bool = false,
    graph_kalekka_watch: bool = false,
    graph_milich_town: bool = false,
    graph_battle_directory: ?usize = null,
    graph_track_battle_directory: ?usize = null,
    graph_linear_spatial_reply: ?LinearSpatialReply = null,
    graph_placed_fade_recruit: bool = false,
    graph_recruit_conversation: ?RecruitConversation = null,
    graph_ordinary_cast_scene: ?OrdinaryCastScene = null,
    graph_guarded_choices: ?GuardedChoices = null,
    graph_guarded_challenge: ?usize = null,
    graph_seifu: bool = false,
    graph_castle_gate_reset: bool = false,
    graph_vz1_delay_only: bool = false,
    graph_gate: ?SceneryGate = null,
    service_extents: ServiceExtents = .{},
    graph_handoffs: []const GraphHandoff = &.{},
    graph_party_ids: []const ?[]const u8 = &.{},
    facilities: FacilitySet = .{},
    /// Entity lowered as the ordinary dialogue program in a mixed room.
    dialogue_entity: u8 = 255,
    /// Entity lowered as a service inside a conversation/transition room.
    service_entity: u8 = 255,
    /// Source actor selector on the omitted service descriptor transition.
    service_descriptor_selector: u8 = 0,
};

pub fn hasQualifiedEntity(spec: RoomSpec, index: usize) bool {
    if (spec.qualified_entities.len > 0) {
        for (spec.qualified_entities) |entity_index| if (entity_index == index) return true;
        return false;
    }
    return index == spec.qualified_entity;
}

pub fn qualifiesEntity(spec: RoomSpec, index: usize, interaction: bool) bool {
    if (spec.kind == .boat_choice) return !interaction;
    if (spec.direct_warps.len != 0)
        return if (interaction) hasQualifiedEntity(spec, index) else spec.direct_warps[index] != null;
    return switch (spec.kind) {
        .floor_menu => !interaction and index < spec.floor_menus.len,
        .boat_choice => unreachable,
        .doorway => hasQualifiedEntity(spec, index) and !interaction,
        .conversation_service, .money_conversation, .speaker_conversation, .story_interaction => hasQualifiedEntity(spec, index) and interaction,
        .mixed_story, .transition_conversation, .ordinary_dialogue_transition, .conversation_transition, .chest_transition, .cross_transition, .local_choice_transition => hasQualifiedEntity(spec, index),
        .transition => hasQualifiedEntity(spec, index) and !interaction,
        .service => if (spec.qualified_entity == 255) interaction else index == spec.qualified_entity and interaction,
        .conversation => interaction,
    };
}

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
    .{ .file = "DATA/01_AREA.A/VA7.BIN", .number = 4, .id = "va7_room_4", .kind = .money_conversation, .qualified_entity = 1 },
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

pub fn catalogSource(entries: []const catalog_reader.CatalogEntry, path: []const u8) !SourceExtent {
    for (entries) |entry| {
        if (!entry.dir and std.mem.eql(u8, entry.path, path)) return .{ .lba = entry.lba, .size = entry.size };
    }
    return error.CatalogRowMissing;
}

pub const DiscoveredInteraction = enum { resident, dialogue, service_dialogue };

pub const Chest = struct { item: u8, flag: ?[2]u8 };

pub const MoneyChest = struct { flag: [2]u8, amount: i64 };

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

/// Shared `compile_program` lowering, driven by source opcodes and reachable
/// edges. A supported control-flow graph is not permission to drop effects.
pub const GraphMotion = struct {
    warriors_house: bool = false,
    room_number: u8,
    scenery_scene: ?SceneryScene = null,
    gregminster_opening: bool = false,
    grid: collision.Grid,
    escape: ?collision.Point,
    interaction: bool,
    party_ids: []const ?[]const u8 = &.{},
    departure: ?DepartureSource = null,
    council: bool = false,
    headquarters: bool = false,
    service_extents: ServiceExtents = .{},
    main_body: []const u8 = &.{},
    bathhouse: bool = false,
    handoffs: []const GraphHandoff = &.{},
    counter: bool = false,
    counter_menu: bool = false,
    toran_welcome_hall: bool = false,
    counter_reply: bool = false,
    temporary: ?TemporaryCast = null,
    gift: bool = false,
    crystal_gift: ?CrystalGifts = null,
    reply_hero_track: bool = false,
    placed_fade_recruit: bool = false,
    recruit_conversation: ?RecruitConversation = null,
    ordinary_cast_scene: ?OrdinaryCastScene = null,
    vz1_delay_only: bool = false,
    guarded_choice: ?GuardedChoices = null,
    reserve_growth_pc: ?usize = null,
    chest_room: bool = false,
    staged_chest: ?StagedChest = null,
    keyaki: bool = false,
    rikon: bool = false,
    gate: ?SceneryGate = null,
    currency_choice: bool = false,
    story_choice: bool = false,
    relocation: ?SceneryRelocation = null,
    reset_exit: bool = false,
    fade_placement: ?FadePlacement = null,
    party_departure: ?PartyDeparture = null,
    recovery_room: bool = false,
    town_recruit_scene: bool = false,
    audience: bool = false,
    town_performance: bool = false,
    party_reunion: bool = false,
    harbor_briefing: bool = false,
    dock_upgrade: bool = false,
    manor_recruit: bool = false,
    palace_library: bool = false,
    mansion_reunion: bool = false,
    night_inn: bool = false,
    manor_inn: bool = false,
    kirinji_reward: bool = false,
    hydra_return: ?collision.Point = null,
    hideout_raid: bool = false,
    castle_muster: bool = false,
    capital_departure: bool = false,
    checkpoint_departure: bool = false,
    flagged_scene: ?FlaggedScene = null,
    battle_directory: ?usize = null,
    seifu_sequence: ?SeifuSequence = null,
    later_castle: bool = false,
    founding_council: bool = false,
    tracks: ?*std.json.Array = null,
    section: usize = 0,
    entities: []const region.Entity = &.{},
    slot_join: ?SlotJoin = null,
    gate_swap_pc: ?usize = null,
    gate_reset: bool = false,
    count_join: ?CountJoin = null,
    count_reward: ?usize = null,
    scripted_arrival: ?ScriptedArrival = null,
    trace: ?*BlockerTrace = null,
};

pub const ScriptedArrival = struct { warp_pc: usize, point: collision.Point, cast: ?TemporaryCast = null };

pub const CountJoin = struct { callback: usize, switch_pc: usize, control: usize, alternate: usize, join: usize, member: u8 };

pub const GateReset = struct { flag: u8, masks: u8 };

pub const GateSwap = struct { body: []const u8, flag: u8, mask: u8 };

pub const SlotJoin = struct { pc: usize, member: u8 };

pub const RecoveryArm = enum { rest, leave, save };

pub const RecoveryMenu = struct { options: TextRef, arms: [3]RecoveryArm };

pub const PartyDeparture = struct { cleanup: usize, leave: usize, member: []const u8 };

pub const FadePlacement = struct { first: usize, second: usize, x: u8, y: u8 };

pub const SceneryRelocation = struct {
    init_pc: usize,
    // Canonical scenery model: static objects precede the relocated copy.
    append_index: usize,
    swap: [7]u8,
    flag: [2]u8,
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
    actor_motion: struct { entity: u8, increment: u8 },
    actor_park: u8,
    scenery_stage: u16,
    scenery_append: u16,
    hero_facing: u8,
    hero: collision.Point,
    camera: collision.Point,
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

pub const RecruitConversation = enum { retreat, return_to_town };

pub const OrdinaryCastScene = enum { forest, party_visit, kouan_storehouse, sarady_arrival, kwaba_gate };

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

pub const StagedChest = enum { golem, reserve, neclord, fire_spear, juppo };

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

pub const FlaggedScene = enum { scripted_battle, chest_with_battle, vault_reward, moravia_chest, moravia_recruit };

pub const LinearSpatialReply = enum { pressed, resident_track };

pub const CameraPush = struct {
    transition: u32,
    dx: i64,
    dy: i64,
    updates: u8,
    repeats: u16,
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
    decline_item: ?u8 = null,
    fade: bool = false,
    reload: ?DirectWarp,
};

pub const SharedShopEvent = union(enum) {
    offer: SharedShopOffer,
    service: struct { greeting: ?TextRef = null, call: ShopCall },
    talk: TextRef,
};

pub const SourceExtent = struct { lba: u64, size: u64 };
