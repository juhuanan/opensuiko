const std = @import("std");
const validation = @import("validation");
const zon_load = @import("zon_load");
const item_ledger = @import("item_ledger");
pub const field_dialogue_view = @import("field_dialogue_view");
pub const opening_route = @import("route");
const roster = @import("journey_roster");
const battle_flow = @import("journey_battle");
pub const dice = @import("journey_dice.zig");
pub const side_games = @import("journey_side_games.zig");
pub const overload = @import("journey_overload.zig");
pub const party_selection = @import("journey_party.zig");
pub const party_selector_view = @import("party_selector_view");
pub const travel = @import("journey_travel");
const party_session = @import("party_session");
const field = @import("field");
const field_events = @import("field_events");
pub const s1_story_runtime = @import("s1_story_runtime");
pub const s2_event_runtime = @import("s2_event_runtime");
pub const s2_merchants = @import("s2_merchants");
pub const s2_item_catalogue = @import("s2_item_catalogue");
pub const s2_minigames = @import("s2_minigames");
pub const random_custody = @import("s2_random_custody.zig");
pub const field_growth = @import("s2_field_growth.zig");
pub const program_stage = @import("s2_program_stage.zig");
pub const RoomActorDraw = field_events.BattleRooms.ActorDraw;
const battle = @import("battle");
const pause = @import("pause_menu");
const campaign_state = @import("campaign_state");
const hq_state = @import("hq_state");
pub const duel = @import("duel");
pub const war = @import("war");
pub const war_session = @import("war_session");
const endings = @import("endings");
const Flag = field.game_state.StoryFlag;
pub const recruitment = @import("recruitment");

const dispatch = @import("dispatch.zig");
const events_host = @import("events_host.zig");
const exploration = @import("exploration.zig");
const modes = @import("modes.zig");

pub const Trigger = struct { id: []const u8, room: []const u8, x: i32, y: i32, w: i32, h: i32, encounter: []const u8, flag: Flag };
pub const Treasure = struct { npc: []const u8, room: []const u8, item: field.items.Id, uses: u16, flag: Flag };
pub const SpecialBattles = struct {
    wars: []const []const u8 = &.{},
    duels: []const []const u8 = &.{},
    endings: []const []const u8 = &.{"main"},

    pub fn validate(self: SpecialBattles) !void {
        if (self.wars.len > 64 or self.duels.len > 32 or self.endings.len > 16) return error.InvalidJourney;
        for ([_][]const []const u8{ self.wars, self.duels, self.endings }) |list| {
            for (list, 0..) |id, index| {
                if (!validation.isPrintableUtf8(id, 64)) return error.InvalidJourney;
                if (validation.containsString(list[0..index], id)) return error.InvalidJourney;
            }
        }
    }
};
pub const Data = struct {
    pub const max_file_size = 2 * 1024 * 1024;
    pub const canonical_schema = "suikoden-journey/3";
    pub const s2_schema = "suikoden2-journey/1";
    pub const default_s1_wars = [_][]const u8{
        "pannu_yakuta",
        "garan",
        "scarleticia_pollen",
        "scarleticia_antidote",
        "teo_before_fire_spear",
        "teo_fire_spear",
        "northern_checkpoint",
        "shasarazade",
        "gregminster",
    };
    pub const default_s1_duels = [_][]const u8{ "pahn_teo", "shu_kwanda", "shu_teo" };
    pub const default_s1_endings = [_][]const u8{"main"};

    schema: []const u8,
    title: []const u8,
    battle: []const u8,
    encounters: []const Trigger,
    treasures: []const Treasure,
    recruitment: ?recruitment.Definition = null,
    field_encounters: ?battle_flow.FieldEncounters = null,
    new_game_sha256: ?[]const u8 = null,
    special_battles: ?SpecialBattles = null,

    pub fn isSuikoden2(self: Data) bool {
        return std.mem.eql(u8, self.schema, s2_schema);
    }

    pub fn isSpecialBattleId(self: Data, id: []const u8) bool {
        const wars: []const []const u8 = if (self.special_battles) |cfg| cfg.wars else &default_s1_wars;
        const duels: []const []const u8 = if (self.special_battles) |cfg| cfg.duels else &default_s1_duels;
        const endings_list: []const []const u8 = if (self.special_battles) |cfg| cfg.endings else &default_s1_endings;
        if (std.mem.startsWith(u8, id, "war:")) return validation.containsString(wars, id["war:".len..]);
        if (std.mem.startsWith(u8, id, "duel:")) return validation.containsString(duels, id["duel:".len..]);
        if (std.mem.startsWith(u8, id, "ending:")) return validation.containsString(endings_list, id["ending:".len..]);
        return false;
    }

    pub fn validate(self: Data, package: field.Package, content: battle.Content) !void {
        const canonical = std.mem.eql(u8, self.schema, canonical_schema);
        const s2 = self.isSuikoden2();
        if (!canonical and !s2) return error.InvalidJourney;
        if (!std.mem.eql(u8, self.battle, "battle/trial.zon")) return error.InvalidJourney;
        if (s2) {
            const digest = self.new_game_sha256 orelse return error.InvalidJourney;
            if (!validation.isLowerHex64(digest)) return error.InvalidJourney;
        } else if (self.new_game_sha256) |digest| {
            if (!validation.isLowerHex64(digest)) return error.InvalidJourney;
        }
        if (self.special_battles) |cfg| try cfg.validate();
        if (self.title.len == 0 or self.title.len > 80 or self.encounters.len > 32 or self.treasures.len > 32) return error.InvalidJourney;
        if (self.field_encounters) |configured| try configured.validate(package, content);
        for (self.encounters, 0..) |trigger, i| {
            const room = package.rooms[package.roomIndex(trigger.room) orelse return error.UnknownRoom];
            if (trigger.id.len == 0 or trigger.x < 0 or trigger.y < 0 or trigger.w <= 0 or trigger.h <= 0 or trigger.x > room.width - trigger.w or trigger.y > room.height - trigger.h) return error.InvalidTrigger;
            if (battle_flow.encounterIndex(content, trigger.encounter) == null) return error.UnknownEncounter;
            if (validation.containsId(Trigger, self.encounters[0..i], trigger.id) or
                validation.containsScalar(Trigger, "flag", self.encounters[0..i], trigger.flag))
                return error.InvalidTrigger;
        }
        for (self.treasures, 0..) |treasure, i| {
            const room = package.rooms[package.roomIndex(treasure.room) orelse return error.UnknownRoom];
            if (treasure.uses != treasure.item.maxUses()) return error.InvalidTreasure;
            var found = false;
            for (room.npcs) |npc| if (std.mem.eql(u8, npc.id, treasure.npc) and npc.hidden_by == treasure.flag) {
                found = true;
            };
            if (!found) return error.UnknownTreasure;
            if (validation.containsScalar(Treasure, "flag", self.treasures[0..i], treasure.flag)) return error.InvalidTreasure;
        }
        if (self.recruitment) |definition| {
            const room = package.rooms[package.roomIndex("vb6_blacksmith") orelse return error.UnknownRoom];
            var found = false;
            for (room.npcs) |npc| if (std.mem.eql(u8, npc.id, definition.member)) {
                if (npc.recruitment == null or npc.minimum_recruitment_tier != definition.minimum_tier or npc.hidden_by != .maas_recruited or npc.absent_by != .maas_recruitment_blocked) return error.InvalidRecruitment;
                found = true;
            };
            if (!found) return error.InvalidRecruitment;
        }
    }
};
pub const ParsedData = zon_load.Parsed(Data);

pub fn load(allocator: std.mem.Allocator, bytes: []const u8, package: field.Package, content: battle.Content) !ParsedData {
    if (bytes.len > Data.max_file_size) return error.JourneyTooLarge;
    const parsed = try zon_load.parseWire(Data, allocator, bytes, .{});
    errdefer parsed.deinit();
    try parsed.value.validate(package, content);
    return parsed;
}
pub const Mode = enum { field, battle, duel, war, ending, defeat, game_over };
pub const TickSounds = struct {
    field: ?u16 = null,
    party_window_count: u8 = 0,
    /// Borrowed from the simulation state until the next tick.
    battle: []const battle.unite_playback.Sound = &.{},
};

pub const ModalOwner = dispatch.ModalOwner;
pub const SimulationInput = dispatch.SimulationInput;
pub const ActiveDuel = struct {
    parsed: ?duel.ParsedContent = null,
    state: duel.State,
};
pub const ActiveWar = struct {
    session: war_session.Session,
    parsed: ?war.ParsedPacket = null,
    target_cursor: u8 = 0,
};
pub const ActiveEnding = struct {
    parsed: zon_load.Parsed(endings.Asset),
    census: endings.Census,
    recruit_flags: [108]u8,
    phase_index: u8 = 0,
    entry_cursor: u16 = 0,
};
pub const ScriptedBattleResult = field_events.BattleOutcome;
pub const ActiveFieldEvent = struct {
    session: *field_events.Session,
    binding: *const field_events.Binding,
};
pub const S2ActiveBattle = struct {
    site: s2_event_runtime.BattleSite,
    fallback_only: bool = false,
    saved_enemies: []const battle.Profile = &.{},
    saved_encounters: []const battle.Encounter = &.{},
    enemies: [6]battle.Profile = undefined,
    enemy_positions: [6]battle.Position = undefined,
    enemy_rows: [6]battle.Row = undefined,
    enemy_ids: [6][]const u8 = undefined,
    enemy_count: usize = 0,
    encounter_buf: [1]battle.Encounter = undefined,
    title_buf: [64]u8 = @splat(0),
    title_len: u8 = 0,

    pub fn titleSlice(self: *const S2ActiveBattle) []const u8 {
        return if (self.title_len > 0) self.title_buf[0..self.title_len] else "Battle";
    }
};
pub const Reserves = roster.Reserves;
pub const roster_capacity = battle.Party.roster_capacity;
pub const SharedItems = roster.SharedItems;
pub fn initialRoute(package: field.Package) opening_route.Controller {
    return opening_route.initial(package);
}

pub fn roomId(package: field.Package, index: usize) []const u8 {
    return package.rooms[index].id;
}

pub const S2NamingKind = enum { castle, army, hero_alias, nanami_alias };

pub const S2NamingPrompt = struct {
    kind: S2NamingKind,
    buf: [16]u8 = @splat(0),
    len: u8 = 0,

    pub fn open(kind: S2NamingKind, initial: []const u8) S2NamingPrompt {
        var prompt: S2NamingPrompt = .{ .kind = kind };
        prompt.appendText(initial);
        return prompt;
    }

    pub fn slice(self: *const S2NamingPrompt) []const u8 {
        return self.buf[0..self.len];
    }

    pub fn appendText(self: *S2NamingPrompt, text: []const u8) void {
        for (text) |byte| {
            if (byte < 0x20 or byte == 0x7f) continue;
            if (self.len >= self.buf.len) break;
            self.buf[self.len] = byte;
            self.len += 1;
        }
    }

    pub fn backspace(self: *S2NamingPrompt) void {
        while (self.len > 0 and (self.buf[self.len - 1] & 0xC0) == 0x80) {
            self.len -= 1;
        }
        if (self.len > 0) self.len -= 1;
    }

    pub fn promptTitle(self: *const S2NamingPrompt) []const u8 {
        return switch (self.kind) {
            .castle => "Name your HQ Castle",
            .army => "Name the Allied Army",
            .hero_alias => "Choose Hero Alias",
            .nanami_alias => "Choose Nanami Alias",
        };
    }
};

pub const S2TeleportDestination = struct { label: []const u8, room_id: []const u8 };

pub const ActiveMovie = struct {
    id: []const u8,
    tick: u32 = 0,
    max_ticks: u32 = 60 * 30,
};

pub const S2TeleportMenu = struct {
    pub const catalog = [_]S2TeleportDestination{
        .{ .label = "HQ Castle", .room_id = "vk01_room_0" },
        .{ .label = "Kyaro", .room_id = "va03_room_0" },
        .{ .label = "Ryube", .room_id = "va07_room_0" },
        .{ .label = "Toto", .room_id = "va12_room_0" },
        .{ .label = "Muse", .room_id = "vb05_room_0" },
        .{ .label = "Coronet", .room_id = "vb08_room_0" },
        .{ .label = "Kuskus", .room_id = "vb14_room_0" },
        .{ .label = "South Window", .room_id = "vc01_room_0" },
        .{ .label = "Radat", .room_id = "vc10_room_0" },
        .{ .label = "Lakewest", .room_id = "vc12_room_0" },
        .{ .label = "Two River", .room_id = "vd01_room_0" },
        .{ .label = "Greenhill", .room_id = "ve01_room_0" },
        .{ .label = "Gregminster", .room_id = "vf03_room_0" },
        .{ .label = "Matilda", .room_id = "vg01_room_0" },
        .{ .label = "Tinto", .room_id = "vh01_room_0" },
        .{ .label = "Rockaxe", .room_id = "vi01_room_0" },
    };

    destinations: [16]S2TeleportDestination = undefined,
    len: usize = 0,
    cursor: usize = 0,

    pub fn open(package: field.Package) ?S2TeleportMenu {
        var menu: S2TeleportMenu = .{};
        for (catalog) |dest| {
            if (package.roomIndex(dest.room_id) != null and menu.len < menu.destinations.len) {
                menu.destinations[menu.len] = dest;
                menu.len += 1;
            }
        }
        return if (menu.len == 0) null else menu;
    }

    pub fn items(self: *const S2TeleportMenu) []const S2TeleportDestination {
        return self.destinations[0..self.len];
    }

    pub fn selected(self: *const S2TeleportMenu) S2TeleportDestination {
        return self.destinations[self.cursor];
    }

    pub fn moveUp(self: *S2TeleportMenu) void {
        if (self.len == 0) return;
        self.cursor = if (self.cursor == 0) self.len - 1 else self.cursor - 1;
    }

    pub fn moveDown(self: *S2TeleportMenu) void {
        if (self.len == 0) return;
        self.cursor = (self.cursor + 1) % self.len;
    }
};

/// Grouped Suikoden II runtime state owned by `journey.State`.
pub const S2State = struct {
    vm: ?s2_event_runtime.State = null,
    program_stage: ?program_stage.Driver = null,
    growth: ?field_growth.Session = null,
    random: random_custody.Custody = .{},
    bgm_override: ?u16 = null,
    live_battles: bool = false,
    encounter_steps: u16 = 0,
    active_battle: ?S2ActiveBattle = null,
    duel_programs: ?*const duel.s2.Packet = null,
    war_plans: ?*const war.s2.Packet = null,
    merchants: ?*const s2_merchants.Packet = null,
    item_catalogue: ?*const s2_item_catalogue.Packet = null,
    teleport: ?S2TeleportMenu = null,
    naming: ?S2NamingPrompt = null,
    minigame: ?s2_minigames.Session = null,
    active_war: ?war.s2.Session = null,
};

pub const State = struct {
    package: field.Package,
    data: Data,
    /// Value-staged field state. `combat.progress` is the canonical persistent
    /// progress; `field_state.progress` mirrors it so field events can stage
    /// copies (`stageField`) and roll back atomically on error.
    field_state: field.State,
    /// Persistent battle/party/wallet/story owner. Prefer the synchronized
    /// helpers (`progress`, `setMoney`, `addMoney`, `spendMoney`,
    /// `commitProgress`, `stageField`/`commitFieldTransaction`) over editing
    /// one side directly.
    combat: battle.State,
    menu: pause.State = .{},
    mode: Mode = .field,
    encounter_trigger: ?usize = null,
    field_encounter_clock: battle_flow.EncounterClock = .{},
    initialized_room_visit: ?u32 = null,
    checked_arrival_visit: ?u32 = null,
    room_battles: ?*field_events.BattleRooms = null,
    field_event: ?ActiveFieldEvent = null,
    s1_vm: ?s1_story_runtime.State = null,
    s2: S2State = .{},
    active_movie: ?ActiveMovie = null,
    dice_host: ?*dice.games.Host = null,
    dice_model: ?*const dice.visual.Packet = null,
    dice_game: ?dice.Active = null,
    side_game: ?side_games.Active = null,
    teleport_catalogue: ?*const travel.teleport.catalogue.Loaded = null,
    teleport_session: ?travel.teleport.Session = null,
    optional_games: campaign_state.OptionalGames = .{},
    party_selection: ?party_selection.Active = null,
    item_overload: ?overload.Active = null,
    item_overload_sound: ?u16 = null,
    auto_travel: ?travel.Active = null,
    boat_travel: ?travel.Boat = null,
    save_content_hashes: ?*SaveContentHashes = null,
    boat_data: ?*const travel.BoatData = null,
    active_duel: ?ActiveDuel = null,
    active_war: ?ActiveWar = null,
    active_ending: ?ActiveEnding = null,
    scripted_battle: ?struct { owner: *field_events.Session, request: field_events.BattleRequest, opening: bool = false, confirmed: ?ScriptedBattleResult = null } = null,
    suppressed_trigger: ?usize = null,
    checkpoint: ?battle_flow.Checkpoint = null,
    elapsed_ticks: u64 = 0,
    save_name: pause.save_slots.Label = pause.save_slots.defaultLabel(0),
    restored_save_arena: ?*std.heap.ArenaAllocator = null,
    roster: roster.Party = .{},
    shared_items: SharedItems = @splat(null),
    shared_item_catalogue: ?item_ledger.catalogue.Packet = null,
    party_catalog: ?party_session.catalogue.Catalogue = null,
    party_bindings: ?party_session.catalogue.OwnershipBindings = null,
    town_home_ticks: u8 = 0,
    town_room_ticks: u8 = 0,
    town_world_ticks: u8 = 0,
    join_failure_room: ?u16 = null,
    world_battle_enabled: bool = false,
    world_battle_ticks: u8 = 0,
    world_battle_started: bool = false,
    derived_scene_cadence: bool = true,
    opening_event: ?[]const u8 = null,
    route: opening_route.Controller = .{},
    campaign: ?campaign_state.Snapshot = null,
    hq: ?hq_state.HqState = null,
    episode_objectives: bool = false,

    pub const Start = union(enum) {
        episode,
        opening: struct { hero: @import("new_game").Hero, money: u32 },
    };

    pub fn init(package: field.Package, data: Data, content: battle.Content, rules: field.items.Rules, inn: field.inn.Rules, members: []battle.Member, start: Start) !State {
        var out: State = undefined;
        try out.initInPlace(package, data, content, rules, inn, members, start);
        return out;
    }

    pub fn initInPlace(self: *State, package: field.Package, data: Data, content: battle.Content, rules: field.items.Rules, inn: field.inn.Rules, members: []battle.Member, start: Start) !void {
        if (members.len != battle.Party.roster_capacity) return error.InvalidParty;
        try package.validate();
        try data.validate(package, content);
        var initial = content;
        const count: usize = switch (start) {
            .episode => blk: {
                if (!@import("builtin").is_test) return error.TestFixtureOnly;
                if (content.initialPartyCount() != 6) return error.InvalidParty;
                try content.validate();
                const expected = [_][]const u8{ "hero", "gremio", "pahn", "viktor", "yam_koo", "tai_ho" };
                for (expected, 0..) |id, i| if (!std.mem.eql(u8, id, content.initialProfile(i).id)) return error.InvalidEpisodeParty;
                break :blk 6;
            },
            .opening => blk: {
                if (members.len == 0 or content.party_positions.len == 0) return error.InvalidParty;
                initial.initial_party = &.{"hero"};
                initial.party_positions = initial.party_positions[0..1];
                break :blk 1;
            },
        };
        var staged: [6]battle.Member = undefined;
        self.* = .{
            .package = package,
            .data = data,
            .field_state = undefined,
            .combat = try battle.State.init(initial, rules, staged[0..count], battle.trial_seed),
            .route = initialRoute(package),
            .episode_objectives = start == .episode,
        };
        const combat = &self.combat;
        switch (start) {
            .episode => {
                if (data.recruitment) |definition| try definition.validate(combat.content.characterRules());
                combat.progress.money = 1200;
                combat.progress.party.at(0).inventory.slots[2] = .{ .id = .bandanna, .uses = 0 };
                combat.progress.party.at(3).inventory.slots[2] = .{ .id = .headband, .uses = 0 };
                try combat.equipOwned(0, 0);
                combat.characterMut(0).experience = 900;
            },
            .opening => |seed| {
                const hero = seed.hero;
                combat.progress.party.at(0).* = hero.member;
                combat.characterMut(0).rune = null;
                combat.progress.money = seed.money;
                combat.characterMut(0).level = hero.level;
                combat.characterMut(0).experience = hero.experience;
                combat.characterMut(0).stats = .{
                    .attack = hero.base_stats.power,
                    .defense = hero.base_stats.defense,
                    .skill = hero.base_stats.skill,
                    .speed = hero.base_stats.speed,
                    .magic = hero.base_stats.magic,
                    .luck = hero.base_stats.luck,
                    .magic_defense = hero.base_stats.magic_defense,
                };
                combat.characterMut(0).rune_slots = .{};
                inline for (.{ "head", "right_hand", "left_hand" }) |slot_name| {
                    if (@field(hero.runes, slot_name)) |rune_id| {
                        const systems = combat.content.systems orelse return error.InvalidRune;
                        const idx = systems.runeIndex(rune_id) orelse return error.InvalidRune;
                        @field(combat.characterMut(0).rune_slots, slot_name) = idx;
                    }
                }
                combat.characterMut(0).weapon_level = hero.weapon_level;
                inline for (comptime std.enums.values(battle.systems.EquipmentSlot)) |slot| {
                    if (@field(hero.equipped, @tagName(slot))) |item| {
                        const systems = combat.content.systems orelse return error.InvalidEquipment;
                        const equipment = for (systems.equipment, 0..) |gear, index| {
                            if (std.mem.eql(u8, gear.id, @tagName(item))) break index;
                        } else return error.InvalidEquipment;
                        try combat.equipSlotOwned(0, slot, equipment);
                    }
                }
            },
        }
        self.field_state = field.State.init(package, combat.progress);
        if (package.roomIndex(inn.room) != null) try self.field_state.configureInn(package, inn);
        self.field_state.item_rules = rules;
        @memcpy(members[0..count], staged[0..count]);
        combat.progress.party = .selectInitial(members, count);
        self.field_state.progress = combat.progress;
        self.field_encounter_clock = battle_flow.initialFieldEncounterClock(data.field_encounters, self.field_state.progress.story.scenario);
    }

    /// Combat owns persistent progress. Field state mirrors it between transactions.
    pub fn progress(self: *const State) *const field.game_state.Progress {
        return &self.combat.progress;
    }

    pub fn progressInSync(self: *const State) bool {
        return self.combat.progress.equal(self.field_state.progress);
    }

    pub fn syncProgressToField(self: *State) void {
        self.field_state.progress = self.combat.progress;
    }

    pub fn syncProgressFromField(self: *State) void {
        self.combat.progress = self.field_state.progress;
    }

    pub fn commitProgress(self: *State, next: field.game_state.Progress) void {
        self.combat.progress = next;
        self.field_state.progress = next;
    }

    pub fn setMoney(self: *State, amount: u32) void {
        const clamped = @min(field.game_state.max_money, amount);
        self.combat.progress.money = clamped;
        self.field_state.progress.money = clamped;
    }

    pub fn addMoney(self: *State, delta: u32) void {
        self.setMoney(self.combat.progress.money +| delta);
    }

    pub fn spendMoney(self: *State, cost: u32) bool {
        if (self.combat.progress.money < cost) return false;
        self.setMoney(self.combat.progress.money - cost);
        return true;
    }

    pub fn stageField(self: *const State) field.State {
        var staged = self.field_state;
        staged.progress = self.combat.progress;
        return staged;
    }

    pub fn commitFieldTransaction(self: *State, next_field: field.State) void {
        self.field_state = next_field;
        self.combat.progress = next_field.progress;
    }

    pub fn setScenarioStory(self: *State, story: field.game_state.event_runtime.StoryState) void {
        self.combat.progress.story.scenario = story;
        self.field_state.progress.story.scenario = story;
    }

    pub fn completeStoryFlag(self: *State, flag: Flag) void {
        self.combat.progress.story.complete(flag);
        self.syncProgressToField();
    }

    pub fn commitStoryFromField(self: *State) void {
        self.combat.progress.story = self.field_state.progress.story;
        self.syncProgressToField();
    }

    pub fn recordPahnDuel(self: *State, outcome: u8) void {
        if (self.combat.progress.story.scenario) |*story| {
            roster.recordPahnDuel(story, outcome);
            self.field_state.progress.story.scenario = story.*;
        } else if (self.field_state.progress.story.scenario) |*story| {
            roster.recordPahnDuel(story, outcome);
            self.combat.progress.story.scenario = story.*;
        }
    }

    pub const modalOwner = dispatch.modalOwner;

    pub fn enterEncounterRoom(self: *State) void {
        const initial_story = if (self.room_battles) |rooms| rooms.initial_story else null;
        self.field_encounter_clock = battle_flow.initialFieldEncounterClock(self.data.field_encounters, self.field_state.progress.story.scenario orelse initial_story);
    }

    pub fn seedFieldStoryDefaults(self: *State) void {
        if (self.combat.progress.story.scenario != null) return;
        const rooms = self.room_battles orelse return;
        self.combat.progress.story.scenario = rooms.initial_story;
        self.field_state.progress.story.scenario = rooms.initial_story;
    }

    pub fn bind(self: *State) void {
        self.menu.combat = &self.combat;
        self.menu.is_s2 = self.data.isSuikoden2();
    }

    pub const initializeRoomVisit = events_host.initializeRoomVisit;
    pub const deinitActiveModes = modes.deinitActiveModes;

    pub fn restoreS2BattleContent(self: *State) void {
        if (self.s2.active_battle) |active| {
            if (!active.fallback_only) {
                self.combat.content.enemies = active.saved_enemies;
                self.combat.content.encounters = active.saved_encounters;
            }
            self.s2.active_battle = null;
        }
    }

    pub fn releaseRestoredSave(self: *State) void {
        self.restoreS2BattleContent();
        self.deinitActiveModes();
        const arena = self.restored_save_arena orelse return;
        self.restored_save_arena = null;
        const allocator = arena.child_allocator;
        arena.deinit();
        allocator.destroy(arena);
    }

    pub fn fromSnapshot(package: field.Package, data: Data, content: battle.Content, rules: field.items.Rules, inn: field.inn.Rules, snapshot: Snapshot, retry_seed: u64, members: []battle.Member) !State {
        try package.validate();
        if (content.systems == null) return error.MissingBattleSystems;
        try content.validate();
        try data.validate(package, content);
        try rules.validate();
        if (members.len != roster_capacity or snapshot.party_count == 0 or snapshot.party_count > 6) return error.InvalidParty;
        var owned: [roster_capacity]battle.Member = undefined;
        @memcpy(owned[0..snapshot.party_count], snapshot.party[0..snapshot.party_count]);
        const combat: battle.State = .{
            .content = content,
            .rules = rules,
            .progress = .{ .money = snapshot.money, .party = .selectInitial(&owned, snapshot.party_count) },
            .random = snapshot.random,
            .seed = retry_seed,
            .picker = try @FieldType(battle.State, "picker").init(.{ true, true, false, true, false }, .attack),
        };
        var state: State = .{ .package = package, .data = data, .combat = combat, .field_state = field.State.init(package, combat.progress), .route = initialRoute(package) };
        if (package.roomIndex(inn.room) != null) try state.field_state.configureInn(package, inn);
        state.field_state.item_rules = rules;
        try snapshot.apply(&state);
        if (data.recruitment) |definition| try definition.validate(state.combat.content.characterRules());
        // Publish owned storage only after the entire checkpoint validates and references rebind.
        const owned_count = state.combat.partyCount() + state.roster.reserveCount();
        @memcpy(members[0..owned_count], owned[0..owned_count]);
        state.combat.progress.party = .selectInitial(members, snapshot.party_count);
        state.syncProgressToField();
        state.menu.combat = null;
        state.world_battle_enabled = true;
        state.updateOpeningPartyMilestone();
        return state;
    }

    pub fn requireIdleField(self: *const State) !void {
        const world = &self.field_state;
        if (self.mode != .field or self.dice_game != null or self.side_game != null or
            self.teleport_session != null or self.s2.teleport != null or self.s2.naming != null or
            self.s2.minigame != null or self.party_selection != null or self.item_overload != null or
            self.auto_travel != null or world.auto_route_id != null or world.remaining != 0 or
            world.dialogue != null or world.rest_ticks != 0) return error.GameBusy;
    }

    pub fn openS2Naming(self: *State, kind: S2NamingKind) void {
        const initial: []const u8 = if (self.s2.vm) |*vm| switch (kind) {
            .castle => vm.castleName(),
            .army => vm.armyName(),
            .hero_alias => vm.heroAlias(),
            .nanami_alias => vm.nanamiAlias(),
        } else switch (kind) {
            .castle => "Dunan",
            .army => "Allied",
            .hero_alias => "Pete",
            .nanami_alias => "Beth",
        };
        self.s2.naming = S2NamingPrompt.open(kind, initial);
    }

    // Event/service callers must establish recruitment and forced-member rules first.
    pub fn retainReserve(self: *State, owned: battle.OwnedMember) !void {
        return roster.retainReserve(self, owned);
    }

    pub fn swapReserve(self: *State, member_id: []const u8, reserve_id: []const u8) !void {
        return roster.swapReserve(self, member_id, reserve_id);
    }

    pub fn canRecruitMaas(self: *const State) bool {
        const definition = self.data.recruitment orelse return false;
        const story = self.combat.progress.story;
        return story.recruitment_tier >= definition.minimum_tier and !story.maas_recruited and !story.maas_recruitment_blocked;
    }

    pub fn recruitMaas(self: *State) !void {
        const definition = self.data.recruitment orelse return error.MissingRecruitmentData;
        if (!self.canRecruitMaas()) return error.RecruitmentUnavailable;
        // Prepare against copies: a failed join spends no RNG and changes no owned state.
        var random = self.combat.random;
        var draws: [17 * 7]u15 = undefined;
        try definition.validate(self.combat.content.characterRules());
        const count = definition.drawCount();
        for (draws[0..count]) |*draw| draw.* = random.random().int(u15);
        const owned = try recruitment.prepare(definition, self.combat.content.characterRules(), draws[0..count]);
        try self.retainReserve(owned);
        self.combat.random = random;
        self.completeStoryFlag(.maas_recruited);
    }

    pub fn containsLegacyTrigger(self: *const State, trigger: Trigger) bool {
        const world = self.field_state;
        if (!std.mem.eql(u8, self.package.rooms[world.room].id, trigger.room) or
            world.x < trigger.x or world.x >= trigger.x + trigger.w or
            world.y < trigger.y or world.y >= trigger.y + trigger.h) return false;
        return if (self.room_battles) |rooms| !rooms.ownsOpeningEncounter(trigger.room, trigger.encounter) else true;
    }

    pub fn beginEncounter(self: *State, index: usize) !void {
        if (self.field_event != null) return error.GameBusy;
        return battle_flow.beginEncounter(self, index);
    }

    // The scene owner retains its binding and session through the battle return.
    pub const attachFieldEvent = events_host.attachFieldEvent;
    pub const beginScriptedBattle = events_host.beginScriptedBattle;
    pub const resumeScriptedBattle = events_host.resumeScriptedBattle;

    pub fn packagedOpeningRoute(self: *const State) ?field_events.BattleRooms.OpeningRoute {
        return if (self.room_battles) |rooms| rooms.opening_route else null;
    }

    pub fn usesPrototypeWorldExit(self: *const State) bool {
        if (self.package.hasWorldExit()) return false;
        return if (self.room_battles) |rooms| rooms.opening_route == null and rooms.opening_world_exits.len == 0 else true;
    }

    pub fn syncRoute(self: *State) void {
        const id = roomId(self.package, self.field_state.room);
        if (self.usesPrototypeWorldExit() and std.mem.eql(u8, id, "world_a")) {
            if (self.route.stage == .world) return;
            if (self.route.stage == .first_town) {
                _ = self.route.complete(.first_town) catch return;
                return;
            }
            self.route.stage = .world;
            self.route.completed = 4;
            self.route.journal += 1;
            return;
        }
        const route = self.packagedOpeningRoute();
        const next_room = switch (self.route.stage) {
            .opening => if (route) |configured| configured.dungeon else "vaa_room_1",
            .dungeon => if (route) |configured| configured.palace else "vaa_room_0",
            .palace => if (route) |configured| configured.first_town else "va1_room_0",
            else => return,
        };
        if (std.mem.eql(u8, id, next_room)) _ = self.route.complete(self.route.stage) catch return;
    }

    pub fn updateOpeningPartyMilestone(self: *State) void {
        const required = if (self.packagedOpeningRoute()) |route| route.initial_party else &[_][]const u8{ "cleo", "ted" };
        required_members: for (required) |id| {
            for (self.combat.progress.party.items()) |member| {
                if (std.mem.eql(u8, member.id, id)) continue :required_members;
            }
            for (self.roster.reserves) |entry| if (entry) |slot| {
                if (std.mem.eql(u8, self.combat.progress.party.backing()[slot].id, id)) continue :required_members;
            };
            return;
        }
        self.route.noteInitialParty(true);
    }

    pub fn noteInitialParty(self: *State, applied: bool) void {
        self.route.noteInitialParty(applied);
    }

    pub fn defeatEndsRun(self: *const State) bool {
        if (self.scripted_battle) |active| return active.request.defeat_ends_run or (active.opening and active.request.defeat_target == null);
        return false;
    }

    pub fn defeatContinuesScene(self: *const State) bool {
        return if (self.scripted_battle) |active| active.request.defeat_target != null else false;
    }

    pub fn audioScene(self: *const State) @import("audio_route").Scene {
        if (self.active_movie != null) return .title;
        return switch (self.mode) {
            .field => .field,
            .game_over => .title,
            .defeat => .defeat,
            .duel => .duel,
            .war => .war,
            .ending => .ending,
            .battle => switch (self.combat.phase) {
                .victory, .loot, .loot_replace, .confirm_loot_replace, .confirm_leave_loot => .victory,
                else => if (self.combat.content.encounters[self.combat.encounter].music == .boss) .boss else .battle,
            },
        };
    }

    /// The normal compiler obtains these bounds from the original room's
    /// graphics header (+0/+2). A cropped view, a different scene owner,
    /// or an in-flight portable movement may not invent a native scroll.
    pub fn s2FollowView(self: *const State) ?s2_event_runtime.FieldView {
        const vm = if (self.s2.vm) |*live| live else return null;
        if (vm.packet.camera_pans == null or self.field_event != null or self.field_state.scene_view.camera != null or self.field_state.scene_view.hero != null or self.field_state.remaining != 0) return null;
        const room = self.package.rooms[self.field_state.room];
        const source = (if (vm.current_room) |bound| (if (std.mem.eql(u8, bound.room_id, room.id)) bound else vm.packet.findRoom(room.id)) else vm.packet.findRoom(room.id)) orelse return null;
        if (source.crop_x != 0 or source.crop_w != 0 or room.width <= 0 or room.height <= 0 or room.width > 4096 or room.height > 4096) return null;
        return .{ .room_id = room.id, .scroll = s2_event_runtime.followScroll(room.width, room.height, self.field_state.x, self.field_state.y) };
    }

    pub fn fieldCamera(self: *const State) field.CameraOffset {
        const room = self.package.rooms[self.field_state.room];
        const position = self.field_state.position(self.package);
        if (self.s2.vm) |*vm| if (vm.current_room != null and std.mem.eql(u8, vm.current_room.?.room_id, room.id)) if (vm.cameraScroll()) |s| {
            // Keep the shared 512x384 view, clamping and letterbox. This
            // moves the view, not the hero, and isn't a PS1 frame receipt.
            return field.cameraOffset(room.width, room.height, @floatFromInt(@as(i32, s.x) + 160), @floatFromInt(@as(i32, s.y) + 136));
        };
        if (self.field_event) |owner| return owner.session.fieldCamera(self.field_state, self.package);
        if (self.field_state.scene_view.camera) |camera| return .{ .x = -@as(f32, @floatFromInt(camera.x)), .y = -@as(f32, @floatFromInt(camera.y)) };
        if (room.wheel_map != null) {
            const scroll = field.sourceCameraScroll(room.width, room.height, @intFromFloat(position.x), @intFromFloat(position.y));
            return .{ .x = -@as(f32, @floatFromInt(scroll.x)), .y = -@as(f32, @floatFromInt(scroll.y)) };
        }
        return field.cameraOffset(room.width, room.height, position.x, position.y);
    }

    pub fn scriptedFieldHero(self: *const State, camera: field.CameraOffset) !?field_dialogue_view.FollowerDraw {
        if (self.field_event) |owner| return field_dialogue_view.hero(owner.session, self.package, camera);
        const position = self.field_state.scene_view.hero orelse return null;
        const variant: u2 = @intCast(@backingInt(self.field_state.facing));
        const clip = self.package.player_clips[variant];
        const frame = clip.frames[clip.idle_frame];
        return .{ .character = 8, .rect = frame.rect, .x = camera.x + @as(f32, @floatFromInt(position.x - frame.anchor_x)), .y = camera.y + @as(f32, @floatFromInt(position.y - frame.anchor_y)), .depth = @as(f32, @floatFromInt(position.y)) / 8, .variant = variant, .frame = @intCast(clip.idle_frame) };
    }

    pub fn roomActorDraws(self: *const State, camera: field.CameraOffset, out: *[64]RoomActorDraw) []const RoomActorDraw {
        const rooms = self.room_battles orelse return out[0..0];
        const story = if (self.field_state.progress.story.scenario) |*scenario| scenario else &rooms.initial_story;
        if (self.field_event) |owner| return field_events.BattleRooms.drawActors(owner.binding.*, story, owner.session, camera, out);
        const binding = rooms.bindingFor(self.package.rooms[self.field_state.room].id) orelse return out[0..0];
        if (rooms.settledForVisit(binding, self.field_state.room_entries)) |retained|
            return field_events.BattleRooms.drawSettledActors(binding, retained, camera, out);
        return field_events.BattleRooms.drawActors(binding, story, null, camera, out);
    }

    pub fn partyActorDraws(self: *const State, camera: field.CameraOffset, out: *[5]RoomActorDraw) ![]const RoomActorDraw {
        const owner = self.field_event orelse return out[0..0];
        return field_events.BattleRooms.drawPartyActors(owner.binding.*, owner.session, camera, out);
    }

    pub fn composeFieldBattleDialogue(self: *const State, font: anytype, list: *field_dialogue_view.presentation.List) !void {
        list.length = 0;
        list.appearance = if (self.field_state.progress.story.scenario) |story| story.window_appearance else .{};
        if (self.mode != .field) return;
        const owner = self.field_event orelse return;
        const choice_box = if (owner.session.instance) |*instance| instance.choiceBox(owner.binding.content) else null;
        try field_dialogue_view.compose(font, owner.session, owner.binding.dialogue, self.fieldCamera(), list, choice_box, owner.binding.localized_texts);
    }

    pub fn takeTickSounds(self: *State) TickSounds {
        const field_sound = if (self.mode == .field) self.takeFieldSound() else null;
        const queued_battle = self.combat.unite_vm.takeSounds();
        return .{
            .field = field_sound,
            .party_window_count = party_selection.takeWindowOpenCues(self),
            .battle = if (self.mode == .battle or self.mode == .defeat) queued_battle else &.{},
        };
    }

    pub fn takeFieldSound(self: *State) ?u16 {
        if (self.menu.pending_sound) |cue| {
            self.menu.pending_sound = null;
            return cue;
        }
        if (self.item_overload_sound) |cue| {
            self.item_overload_sound = null;
            return cue;
        }
        if (self.s2.vm) |*vm| {
            if (vm.takeSfx()) |cue| return cue;
        }
        const owner = self.field_event orelse return null;
        return owner.session.takeSoundEffect();
    }

    pub fn pendingFieldMusic(self: *const State) ?field.game_state.event_runtime.FieldMusic {
        if (self.mode != .field) return null;
        const owner = self.field_event orelse return null;
        return owner.session.pendingFieldMusic(owner.binding.*);
    }

    pub fn completeFieldMusic(self: *State, music: field.game_state.event_runtime.FieldMusic) !void {
        if (self.pendingFieldMusic() != music) return error.InvalidFieldMusicReceipt;
        const owner = self.field_event orelse return error.MissingFieldMusicOwner;
        try owner.session.resumeFieldMusic(owner.binding.*, &self.field_state, music);
        self.syncProgressFromField();
    }

    pub const validateScenePartyChanges = events_host.validateScenePartyChanges;
    pub const bindSharedItems = events_host.bindSharedItems;
    pub const sharedItemNames = events_host.sharedItemNames;
    pub const advanceSimulation = dispatch.advanceSimulation;
    pub const preTickDiceMusic = dispatch.preTickDiceMusic;

    pub noinline fn tickWithFieldEvents(self: *State, input: pause.Input, combat_input: battle.Input) !pause.Effect {
        // Field-only callers can still read their queued cues directly.
        return (try dispatch.advanceMode(self, .{ .menu = input, .combat = combat_input })).menu_effect;
    }

    pub fn tickPartySelection(self: *State, controls: party_selection.selector.Controls) !void {
        try party_selection.tick(self, controls);
    }

    pub fn joinPartyMember(self: *State, catalog: party_session.catalogue.Catalogue, bindings: ?party_session.catalogue.OwnershipBindings, id: []const u8) !void {
        return roster.joinPartyMember(self, catalog, bindings, id);
    }

    pub fn joinOnRoomEntry(self: *State, catalog: party_session.catalogue.Catalogue, bindings: ?party_session.catalogue.OwnershipBindings, room_id: []const u8) !void {
        return roster.joinOnRoomEntry(self, catalog, bindings, room_id);
    }

    pub fn tick(self: *State, input: pause.Input, combat_input: battle.Input) pause.Effect {
        const step = self.tickWithFieldEvents(input, combat_input) catch |err| {
            std.log.warn("Room setup failed: {s}", .{@errorName(err)});
            self.menu.notify("Room setup failed.");
            return .none;
        };
        return step;
    }

    pub const startDuelById = modes.startDuelById;
    pub const startDuel = modes.startDuel;
    pub const startS2Duel = modes.startS2Duel;
    pub const startS2BattleBridge = @import("s2_battle_bridge.zig").begin;
    pub const chooseDuelCommand = modes.chooseDuelCommand;
    pub const tickDuel = modes.tickDuel;
    pub const startEnding = modes.startEnding;
    pub const tickEnding = modes.tickEnding;
    pub const startWar = modes.startWar;
    pub const startWarById = modes.startWarById;
    pub const tickWar = modes.tickWar;
    pub const episodeObjective = exploration.episodeObjective;
};

pub const Snapshot = @import("journey_save").Snapshot;
pub const SaveContentHashes = @import("journey_save").ContentHashes;

pub const filename = @import("journey_save").filename;
pub const backup_filename = @import("journey_save").backup_filename;
pub const RestoreSource = @import("journey_save").RestoreSource;
pub const decodeSnapshot = @import("journey_save").decodeSnapshot;
pub const encodeSnapshot = @import("journey_save").encodeSnapshot;
pub const slotFilename = @import("journey_save").slotFilename;
pub const save = @import("journey_save").save;
pub const saveSlot = @import("journey_save").saveSlot;
pub const restoreWithSource = @import("journey_save").restoreWithSource;
pub const restoreSlotWithSource = @import("journey_save").restoreSlotWithSource;
pub const restore = @import("journey_save").restore;
pub const summaries = @import("journey_save").summaries;
