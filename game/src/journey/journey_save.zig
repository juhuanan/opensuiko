//! Journey checkpoint format and validation.
const std = @import("std");
const battle = @import("battle");
const field = @import("field");
const character = @import("character");
const pause = @import("pause_menu");
const opening_route = @import("route");
const campaign_state = @import("campaign_state");
const encounter_policy = @import("campaign_policies").encounter;
const hq_state = @import("hq_state");
const travel = @import("journey_travel");
const ordinary = @import("field_actors");
const roster = @import("journey_roster");
const zon = @import("zon_load");

const s2_vm = @import("s2_event_runtime");
// /1 was used by diagnostic builds with a different status/checkpoint layout.
pub const s2_save_schema = "suikoden2-journey-save/2";
const save_schema = "suikoden-journey-save/43";

fn PacketHash(comptime T: type) type {
    return struct {
        packet: ?*const T = null,
        hash: ?[32]u8 = null,

        fn get(self: *@This(), packet: ?*const T) !?[32]u8 {
            const current = packet orelse return null;
            if (self.packet != current) return try current.digest();
            if (self.hash == null) self.hash = try current.digest();
            return self.hash;
        }
    };
}

pub const ContentHashes = struct {
    spells: PacketHash(battle.spell_scene.Packet) = .{},
    unites: PacketHash(battle.actor_host.Bundle) = .{},
};

fn withoutActors(allocator: std.mem.Allocator, rows: anytype, excluded: []const []const u8) !@TypeOf(rows) {
    const retained = try allocator.alloc(@typeInfo(@TypeOf(rows)).pointer.child, rows.len);
    var count: usize = 0;
    rows: for (rows) |row| {
        var parts = std.mem.splitScalar(u8, row.id, '/');
        const first = parts.first();
        const id = parts.next() orelse first;
        for (excluded) |actor| if (std.mem.eql(u8, id, actor)) continue :rows;
        retained[count] = row;
        count += 1;
    }
    return retained[0..count];
}

// Field saves contain no active actor program. Remove known actor additions in
// reverse release order and compare the complete remaining bundle at each step.
fn matchesEarlierActorBundle(bundle: battle.actor_host.Bundle, saved: [32]u8) !bool {
    const packet = bundle.counterPacket() orelse return false;
    const rockland = packet.defenderFor("empire_soldier_2", .parry) != null and packet.defenderFor("empire_soldier_3", .parry) != null;
    const area_c = packet.meleeEnemy("vc1_dwarf_27d5c") != null and packet.meleeEnemy("vc1_eagle_man_25e80") != null;
    if (!rockland and !area_c) return false;
    var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer scratch.deinit();
    const allocator = scratch.allocator();
    var previous = bundle;
    const stages = [_]struct { present: bool, actors: []const []const u8 }{
        .{ .present = rockland, .actors = &.{ "empire_soldier_2", "empire_soldier_3" } },
        .{ .present = area_c and packet.meleeEnemy("vc3_death_boar_366fc") != null, .actors = &.{"vc3_death_boar_366fc"} },
        .{ .present = area_c and packet.meleeEnemy("vc1_death_boar_2987c") != null, .actors = &.{"vc1_death_boar_2987c"} },
        .{ .present = area_c, .actors = &.{ "vc1_dwarf_27d5c", "vc1_eagle_man_25e80" } },
    };
    for (stages) |stage| {
        if (!stage.present) continue;
        const excluded = stage.actors;
        previous.programs.programs = try withoutActors(allocator, previous.programs.programs, excluded);
        previous.animations.resources = try withoutActors(allocator, previous.animations.resources, excluded);
        previous.counter.?.enemies = try withoutActors(allocator, previous.counter.?.enemies, excluded);
        if (previous.counter.?.melee) |*melee| melee.enemies = try withoutActors(allocator, melee.enemies, excluded);
        if (previous.counter.?.parries) |*parries| parries.defenders = try withoutActors(allocator, parries.defenders, excluded);
        if (std.mem.eql(u8, &(try previous.digest()), &saved)) return true;
    }
    return false;
}

pub const Snapshot = struct {
    pub const EncounterClock = encounter_policy.Clock;
    pub const OptionalGames = campaign_state.OptionalGames;
    pub const WorldContext = struct { room: []const u8, entry: ?[]const u8 = null };
    pub const S2BagEntry = struct { category: u8 = 0, index: u8 = 0, price: u32 = 0 };

    s2_events: ?s2_vm.Checkpoint = null,
    s2_bgm_override: ?u16 = null,
    s2_bag_entries: ?[32]S2BagEntry = null,
    s2_bag_len: ?u8 = null,
    s2_storage_entries: ?[64]S2BagEntry = null,
    s2_storage_len: ?u8 = null,
    optional_games: ?OptionalGames = null,
    world_context: ?WorldContext = null,
    room_actors: ?ordinary.State = null,
    save_name: ?pause.save_slots.Label = null,
    elapsed_ticks: ?u64 = null,
    schema: []const u8,
    spell_scene_hash: ?[32]u8 = null,
    unite_actor_hash: ?[32]u8 = null,
    room: []const u8,
    x: i32,
    y: i32,
    facing: field.Direction,
    money: u32,
    story: field.game_state.Story,
    party: [6]character.Member,
    party_count: u8 = 6,
    extras: [6]character.CharacterExtra = @splat(.{ .member_id = "" }),
    world_battle_ticks: u8 = 0,
    world_battle_started: bool = false,
    levels: [6]u8,
    experience: [6]u32,
    stats: [6]character.Stats,
    formation: [6]u8,
    weapon_levels: ?[6]u8 = null,
    equipment: [6]?usize,
    loadouts: ?[6]character.systems.Loadout = null,
    runes: [6]?usize,
    rune_slots: ?[6]character.RuneLoadout = null,
    random: std.Random.DefaultPrng,
    field_music: ?field.game_state.event_runtime.FieldMusic = null,
    auxiliary_party: ?[6]u8 = null,
    field_encounter_clock: ?EncounterClock = null,
    pending_room_arrival: bool = false,
    suppressed_trigger_id: ?[]const u8 = null,
    room_flags: ?field.room_flags.State = null,
    shown_props: ?u64 = null,
    room_scenery: ?field.scenery.State = null,
    ground_layer: ?u8 = null,
    wheel_state: ?field.wheel.Room = null,
    storage: ?field.game_state.storage.Storage = null,
    shared_items: ?roster.SharedItems = null,
    reserves: ?roster.Reserves = null,
    reserve_extras: ?roster.ReserveExtras = null,
    opening_event: ?[]const u8 = null,
    route: ?opening_route.Checkpoint = null,
    campaign: ?campaign_state.Snapshot = null,
    hq: ?hq_state.HqState = null,
    boat_travel: ?travel.Boat = null,
    s1_story_flags: ?[256]u8 = null,

    pub const S1CharacterExtra = struct {
        member_id: []const u8,
        weapon_element: character.systems.WeaponRune = .none,
        weapon_fragments: [5]u8 = @splat(0),
        locked_equipment: [5]bool = @splat(false),
    };
    pub const S1ReserveExtras = [character.reserve_capacity]?S1CharacterExtra;

    fn makeS1WireType(comptime include_s1_story: bool) type {
        const info = @typeInfo(Snapshot).@"struct";
        var start: usize = 0;
        while (start < info.field_names.len and std.mem.startsWith(u8, info.field_names[start], "s2_")) : (start += 1) {}
        for (info.field_names[start..]) |name| if (std.mem.startsWith(u8, name, "s2_")) @compileError("Keep S2-only save fields together");
        var end: usize = info.field_names.len;
        if (!include_s1_story and end > start and std.mem.eql(u8, info.field_names[end - 1], "s1_story_flags")) end -= 1;
        const n = end - start;
        var names: [n][]const u8 = undefined;
        var types: [n]type = undefined;
        const FieldAttr = std.meta.Elem(@TypeOf(info.field_attrs));
        var attrs: [n]FieldAttr = undefined;
        const default_s1_extras: [6]S1CharacterExtra = @splat(.{ .member_id = "" });
        const default_s1_reserve_extras: ?S1ReserveExtras = null;
        for (0..n) |i| {
            const name = info.field_names[start + i];
            names[i] = name;
            types[i] = info.field_types[start + i];
            attrs[i] = info.field_attrs[start + i];
            if (std.mem.eql(u8, name, "extras")) {
                types[i] = [6]S1CharacterExtra;
                attrs[i].default_value_ptr = @ptrCast(&default_s1_extras);
            } else if (std.mem.eql(u8, name, "reserve_extras")) {
                types[i] = ?S1ReserveExtras;
                attrs[i].default_value_ptr = @ptrCast(&default_s1_reserve_extras);
            }
        }
        return @Struct(.auto, null, &names, &types, &attrs);
    }

    /// S1 /43 predates the S2 fields and optional S1 story flags. Keep its
    /// original declarations, defaults, order, and stringify options: older
    /// strict parsers reject unknown nulls.
    pub const S1Wire = makeS1WireType(false);
    pub const S1WireWithStory = makeS1WireType(true);

    fn toS1Extra(e: character.CharacterExtra) S1CharacterExtra {
        return .{
            .member_id = e.member_id,
            .weapon_element = e.weapon_element,
            .weapon_fragments = e.weapon_fragments,
            .locked_equipment = e.locked_equipment,
        };
    }

    fn toS1Wire(self: *const Snapshot, comptime Wire: type) Wire {
        var out: Wire = undefined;
        inline for (@typeInfo(Wire).@"struct".field_names) |key| {
            if (comptime std.mem.eql(u8, key, "extras")) {
                for (&out.extras, self.extras) |*dst, src| dst.* = toS1Extra(src);
            } else if (comptime std.mem.eql(u8, key, "reserve_extras")) {
                out.reserve_extras = if (self.reserve_extras) |res| blk: {
                    var conv: S1ReserveExtras = @splat(null);
                    for (&conv, res) |*dst, maybe| if (maybe) |e| {
                        dst.* = toS1Extra(e);
                    };
                    break :blk conv;
                } else null;
            } else {
                @field(out, key) = @field(self, key);
            }
        }
        return out;
    }

    pub fn capture(state: anytype) !Snapshot {
        const world = &state.field_state;
        try state.requireIdleField();
        const combat = &state.combat;
        if (state.boat_travel) |boat| try boat.validate((state.boat_data orelse return error.MissingBoatOwner).*, state.package.rooms[world.room].id, world.x, world.y, world.facing, combat.progress.story.scenario orelse return error.MissingSourceStoryState);
        const count: u8 = @intCast(combat.partyCount());
        const active = combat.activeCharacters();
        var local_hashes: ContentHashes = .{};
        const hashes = state.save_content_hashes orelse &local_hashes;
        var snapshot: Snapshot = .{ .schema = if (state.data.isSuikoden2()) s2_save_schema else save_schema, .spell_scene_hash = try hashes.spells.get(combat.spell_scenes), .unite_actor_hash = try hashes.unites.get(combat.unite_actors), .party_count = count, .party = @splat(combat.progress.party.at(0).*), .extras = active.extras, .reserves = @as(roster.Reserves, @splat(null)), .reserve_extras = @as(roster.ReserveExtras, @splat(null)), .storage = combat.progress.storage, .save_name = state.save_name, .elapsed_ticks = state.elapsed_ticks, .room = state.package.rooms[world.room].id, .x = world.x, .y = world.y, .facing = world.facing, .field_music = world.music, .money = combat.progress.money, .story = combat.progress.story, .levels = active.levels, .experience = active.experience, .stats = active.base_stats, .formation = active.formation, .weapon_levels = active.weapon_levels, .equipment = combat.headEquipment(), .loadouts = active.loadouts, .runes = active.runes, .random = combat.random, .opening_event = state.opening_event, .route = state.route.checkpoint(), .campaign = state.campaign, .hq = state.hq, .world_battle_ticks = state.world_battle_ticks, .world_battle_started = state.world_battle_started };
        if (state.s1_vm) |vm| {
            snapshot.s1_story_flags = vm.story_flags;
        }
        if (state.data.isSuikoden2()) {
            if (state.s2.random.unsaved()) return error.GameBusy;
            if (state.s2.growth) |*session| if (session.dirty()) return error.GameBusy;
            const vm = state.s2.vm orelse return error.MissingS2CampaignState;
            snapshot.s2_events = try vm.checkpoint(snapshot.room);
            const r = state.package.rooms[world.room];
            snapshot.s2_events.?.validateFollow(r.width, r.height, world.x, world.y) catch return error.GameBusy;
            snapshot.s2_bgm_override = state.s2.bgm_override;
            if (state.menu.s2_bag_len > 0) {
                const bag_len = @min(state.menu.s2_bag_len, state.menu.s2_bag_buf.len);
                var bag_entries: [32]S2BagEntry = @splat(.{});
                for (state.menu.s2_bag_buf[0..bag_len], 0..) |item, i| {
                    bag_entries[i] = .{ .category = item.category, .index = item.index, .price = item.price };
                }
                snapshot.s2_bag_entries = bag_entries;
                snapshot.s2_bag_len = bag_len;
            }
            if (state.menu.s2_storage_len > 0) {
                const storage_len = @min(state.menu.s2_storage_len, state.menu.s2_storage_buf.len);
                var storage_entries: [64]S2BagEntry = @splat(.{});
                for (state.menu.s2_storage_buf[0..storage_len], 0..) |item, i| {
                    storage_entries[i] = .{ .category = item.category, .index = item.index, .price = item.price };
                }
                snapshot.s2_storage_entries = storage_entries;
                snapshot.s2_storage_len = storage_len;
            }
        }
        for (active.rune_slots[0..count]) |slots| {
            if (!slots.isEmpty()) {
                snapshot.rune_slots = active.rune_slots;
                break;
            }
        }
        for (state.roster.reserves, 0..) |entry, i| if (entry) |slot| {
            const record = combat.reserveMember(slot);
            snapshot.reserves.?[i] = record.owned;
            snapshot.reserve_extras.?[i] = record.extra;
        };
        snapshot.auxiliary_party = world.auxiliary_party;
        if (!std.meta.eql(state.optional_games, OptionalGames{})) snapshot.optional_games = state.optional_games;
        snapshot.wheel_state = world.wheel_state;
        if (world.world_context) |context| snapshot.world_context = .{
            .room = state.package.rooms[context.room].id,
            .entry = if (context.entry) |index| state.package.world_entries[index].id else null,
        };

        if (state.data.field_encounters) |encounters| {
            if (encounters.forRoom(snapshot.room) != null) snapshot.field_encounter_clock = state.field_encounter_clock;
        }
        snapshot.boat_travel = state.boat_travel;
        if (state.room_battles) |rooms| {
            snapshot.pending_room_arrival = state.checked_arrival_visit != world.room_entries and rooms.bindingFor(snapshot.room) != null;
            if (rooms.bindingFor(snapshot.room)) |binding| if (rooms.settledForVisit(binding, world.room_entries)) |retained| {
                snapshot.room_actors = retained.state;
            };
        }
        if (state.suppressed_trigger) |index| {
            const trigger = state.data.encounters[index];
            if (state.containsLegacyTrigger(trigger)) snapshot.suppressed_trigger_id = trigger.id;
        }
        if (!std.mem.allEqual(u8, &world.local_flags.values, 0)) snapshot.room_flags = world.local_flags;
        if (world.shown_props != 0) snapshot.shown_props = world.shown_props;
        snapshot.room_scenery = world.room_scenery;
        snapshot.ground_layer = world.ground_layer;
        for (state.shared_items) |item| if (item != null) {
            snapshot.shared_items = state.shared_items;
            break;
        };
        for (0..count) |i| snapshot.party[i] = combat.progress.party.at(i).*;
        return snapshot;
    }
    pub fn validate(self: *const Snapshot, state: anytype) !void {
        _ = try self.validatedMembers(state);
    }

    const RestoredRoster = struct { members: [6]character.OwnedMember, reserves: roster.ReserveRecords };

    fn restoreVisitedActors(self: *const Snapshot, state: anytype, actors: ordinary.State) !ordinary.State {
        const rooms = state.room_battles orelse return error.InvalidSave;
        var binding = rooms.bindingFor(self.room) orelse return error.InvalidSave;
        const packet = binding.ordinary orelse return error.InvalidSave;
        var party: [6]u8 = undefined;
        if (actors.construction_party == null and !std.mem.eql(u8, packet.content_sha256, actors.content_sha256)) {
            const host = state.combat.integrationHost() orelse return error.InvalidSave;
            if (self.party_count == 0 or self.party_count > party.len) return error.InvalidSave;
            for (self.party[0..self.party_count], party[0..self.party_count]) |member, *id| id.* = host.characterId(member.id) orelse return error.InvalidSave;
            binding.party = party[0..self.party_count];
        }
        return binding.restoreVisitedActors(actors);
    }

    fn validatedMembers(self: *const Snapshot, state: anytype) !RestoredRoster {
        if (state.data.isSuikoden2()) {
            if (std.mem.eql(u8, self.schema, save_schema)) return error.LegacyS2SaveMissingCampaignState;
            if (!std.mem.eql(u8, self.schema, s2_save_schema)) return error.UnsupportedSaveVersion;
            const vm = state.s2.vm orelse return error.MissingS2CampaignState;
            const saved = self.s2_events orelse return error.MissingS2CampaignState;
            try saved.validate(vm.packet, self.room);
            if (self.s2_bgm_override) |id| if (id == 0 or id > 255) return error.InvalidSave;
            if ((self.s2_bag_entries != null) != (self.s2_bag_len != null)) return error.InvalidSave;
            if (self.s2_bag_len) |bag_len| if (bag_len > 32) return error.InvalidSave;
            if ((self.s2_storage_entries != null) != (self.s2_storage_len != null)) return error.InvalidSave;
            if (self.s2_storage_len) |storage_len| if (storage_len > 64) return error.InvalidSave;
            if ((vm.character_status != null) != (saved.character_status != null)) return error.IncompatibleS2CampaignState;
        } else {
            if (!std.mem.eql(u8, self.schema, save_schema)) return error.UnsupportedSaveVersion;
            if (self.s2_events != null or self.s2_bgm_override != null or self.s2_bag_entries != null or self.s2_bag_len != null or self.s2_storage_entries != null or self.s2_storage_len != null) return error.InvalidSave;
        }
        if (self.room_actors) |actors| {
            const rooms = state.room_battles orelse return error.InvalidSave;
            const binding = rooms.bindingFor(self.room) orelse return error.InvalidSave;
            const packet = binding.ordinary orelse return error.InvalidSave;
            const restored = try self.restoreVisitedActors(state, actors);
            const quiet = try restored.settle(packet, binding.animations);
            if (!std.meta.eql(quiet.settled_positions, restored.settled_positions) or !std.meta.eql(quiet.slots, restored.slots)) return error.InvalidSave;
        }
        if (self.world_context) |context| {
            _ = state.package.roomIndex(context.room) orelse return error.InvalidSave;
            var known = false;
            for (state.package.world_entries) |entry| if (std.mem.eql(u8, entry.world_room, context.room)) {
                known = true;
                break;
            };
            if (!known) return error.InvalidSave;
            if (context.entry) |id| {
                const entry = state.package.world_entries[state.package.worldEntryIndex(id) orelse return error.InvalidSave];
                if (!std.mem.eql(u8, entry.world_room, context.room)) return error.InvalidSave;
            }
        }

        if (self.wheel_state) |wheel| {
            try wheel.validate();
            if (wheel.clock.phase != null or wheel.clock.alignment != null) return error.InvalidSave;
            const rooms = state.room_battles orelse return error.InvalidSave;
            const binding = rooms.bindingFor(self.room) orelse return error.InvalidSave;
            const room = state.package.rooms[state.package.roomIndex(binding.room) orelse return error.InvalidSave];
            if (room.wheel_map == null) return error.InvalidSave;
        }
        if (self.field_music == .fade) return error.InvalidSave;
        if (self.suppressed_trigger_id) |id| if (id.len == 0) return error.InvalidSave;
        if (self.shown_props) |shown| {
            var known: u64 = 0;
            const room = state.package.rooms[state.package.roomIndex(self.room) orelse return error.InvalidSave];
            for (room.draws) |draw| if (draw.prop) |id| {
                known |= @as(u64, 1) << id;
            };
            if (shown == 0 or shown & ~known != 0) return error.InvalidSave;
        }
        if (self.shared_items) |slots| {
            _ = try state.bindSharedItems(slots);
        }
        var local_hashes: ContentHashes = .{};
        const hashes = state.save_content_hashes orelse &local_hashes;
        const expected_scene_hash = try hashes.spells.get(state.combat.spell_scenes);
        if (!std.meta.eql(self.spell_scene_hash, expected_scene_hash)) return error.SpellSceneContentMismatch;
        const expected_actor_hash = try hashes.unites.get(state.combat.unite_actors);
        if (!std.meta.eql(self.unite_actor_hash, expected_actor_hash)) {
            const packet = state.combat.unite_actors orelse return error.UniteActorContentMismatch;
            const saved = self.unite_actor_hash orelse return error.UniteActorContentMismatch;
            if (!try matchesEarlierActorBundle(packet.*, saved)) return error.UniteActorContentMismatch;
        }
        if (self.save_name == null or self.elapsed_ticks == null) return error.MissingSaveMetadata;
        if (self.storage == null) return error.MissingStorage;
        if (self.reserves == null) return error.MissingReserves;
        if (self.reserve_extras == null) return error.MissingReserveExtras;
        if (self.route) |route| try route.validate();
        try self.save_name.?.validate();
        const room = state.package.roomIndex(self.room) orelse return error.UnknownRoom;
        const destination = state.package.rooms[room];
        if (self.s2_events) |*s2| try s2.validateFollow(destination.width, destination.height, self.x, self.y);
        const scenery = if (self.room_scenery) |*value| value else null;
        if (self.ground_layer) |layer| {
            const model = destination.scenery_model orelse return error.InvalidSave;
            if (layer != 0) {
                for (model.objects) |object| {
                    if (object.layer == layer) break;
                } else return error.InvalidSave;
            }
        }
        if (scenery) |visit| {
            try visit.validate(destination.scenery_model orelse return error.InvalidSave);
        }
        if (self.boat_travel) |boat| {
            try boat.validate((state.boat_data orelse return error.MissingBoatOwner).*, self.room, self.x, self.y, self.facing, self.story.scenario orelse return error.MissingSourceStoryState);
        } else if (std.mem.eql(u8, self.room, travel.source.world_room)) {
            if (self.story.scenario) |story| if (story.world_mode == 1) return error.MissingBoatOwner;
        }
        const source_arrival = state.package.permitsSourceArrival(self.room, self.x, self.y) or if (state.room_battles) |rooms| rooms.permitsSourceArrival(self.room, self.x, self.y) else false;
        const river_boat = self.riverBoat(destination);
        if (destination.boat_rapids != null and self.story.scenario != null and
            self.story.scenario.?.world_mode == 1 and !river_boat) return error.InvalidSave;
        const walkable = river_boat or destination.canStandWithScenery(scenery, self.x, self.y);
        const source_push = if (!walkable and !source_arrival) push: {
            const rooms = state.room_battles orelse break :push false;
            const story = self.story.scenario orelse break :push false;
            const flags = self.room_flags orelse field.room_flags.State{};
            break :push rooms.permitsSourcePush(self.room, self.x, self.y, &story, self.party_count, &flags.values, self.money);
        } else false;
        if (!destination.contains(self.x, self.y) or (!walkable and !source_arrival and !source_push and self.boat_travel == null)) return error.InvalidSave;
        if (self.party_count == 0 or self.party_count > 6) return error.InvalidSave;
        if (self.loadouts == null or self.weapon_levels == null) return error.InvalidEquipment;
        var members: [6]character.OwnedMember = undefined;
        const active = members[0..self.party_count];
        const loadouts = self.loadouts.?;
        for (active, 0..) |*owned, i| {
            if (self.equipment[i] != loadouts[i].head) return error.InvalidEquipment;
            owned.* = .{
                .member = self.party[i],
                .level = self.levels[i],
                .experience = self.experience[i],
                .stats = self.stats[i],
                .weapon_level = self.weapon_levels.?[i],
                .loadout = loadouts[i],
                .rune = self.runes[i],
                .rune_slots = if (self.rune_slots) |slots| slots[i] else .{},
            };
        }
        var reserves: roster.ReserveRecords = @splat(null);
        for (&reserves, 0..) |*record, i| {
            const owned = self.reserves.?[i];
            const extra = self.reserve_extras.?[i];
            if (owned) |member| {
                record.* = .{ .owned = member, .extra = extra orelse .{ .member_id = "" } };
            }
        }
        (roster.Roster{
            .active = active,
            .extras = &self.extras,
            .formation = self.formation,
            .reserves = &reserves,
            .storage = self.storage.?,
            .money = self.money,
            .story = self.story,
        }).validate(roster.validationRules(state)) catch |err| switch (err) {
            error.InvalidMoney, error.InvalidStoryPreferences => return error.InvalidSave,
            else => return err,
        };
        for (reserves, 0..) |record, i| {
            const extra = self.reserve_extras.?[i];
            if (record == null and extra != null) return error.InvalidExtras;
            if (record != null and extra == null) return error.InvalidExtras;
        }
        return .{ .members = members, .reserves = reserves };
    }
    fn riverBoat(self: *const Snapshot, destination: field.Room) bool {
        if (destination.boat_rapids == null) return false;
        const story = self.story.scenario orelse return false;
        // Earlier saves could arrive on the river before the boat mode was wired.
        if (story.world_mode != 1 and (story.world_mode != 0 or destination.canStand(self.x, self.y))) return false;
        return destination.boatPassage(self.x, self.y, &story) == .open;
    }
    // The caller keeps the opening, campaign and headquarters payloads alive while applied.
    pub fn apply(self: *const Snapshot, state: anytype) !void {
        const restored_party = try self.validatedMembers(state);
        const restored_actors = if (self.room_actors) |actors| blk: {
            const binding = state.room_battles.?.bindingFor(self.room).?;
            if (binding.needsFreshRoomActors(actors.construction_story, self.story.scenario)) break :blk null;
            break :blk try self.restoreVisitedActors(state, actors);
        } else null;
        const shared = if (self.shared_items) |slots| try state.bindSharedItems(slots) else @as(roster.SharedItems, @splat(null));
        try roster.restoreParty(state, restored_party.members[0..self.party_count], self.extras, self.formation, &restored_party.reserves);
        state.combat.progress.storage = self.storage.?;
        state.optional_games = self.optional_games orelse .{};
        state.teleport_session = null;
        state.s2.teleport = null;
        state.s2.naming = null;
        if (state.side_game != null) {
            state.dice_host.?.owner = .field;
            state.dice_host.?.session = null;
            state.side_game = null;
        }
        state.shared_items = shared;
        state.combat.progress.money = self.money;
        state.combat.progress.story = self.story;
        if (state.combat.progress.story.scenario) |*story| {
            story.schema = "suikoden-event-story/1";
            // The former banquet recap could be saved in the hall after it set
            // the night flag but before the missing transfer. Replay the original
            // banquet on the next field tick so it can dismiss the party and warp.
            if (std.mem.eql(u8, self.room, "vb5a1_room_0") and story.scenario[19] & 0xF0 == 0x10 and
                story.scenario[15] & 2 == 0 and state.package.roomIndex("vb5a2_room_4") != null)
                story.scenario[19] &= ~@as(u8, 0x10);
        }
        const destination = state.package.roomIndex(self.room).?;
        if (self.riverBoat(state.package.rooms[destination])) state.combat.progress.story.scenario.?.world_mode = 1;
        state.combat.random = self.random;
        state.route = if (self.route) |checkpoint| try opening_route.Controller.restore(checkpoint) else opening_route.initial(state.package);
        if (state.packagedOpeningRoute() != null) state.updateOpeningPartyMilestone();
        state.combat.asleep = @splat(0);
        state.combat.clearTemporaryStats();
        state.combat.unbalanced = @splat(0);
        state.combat.active = null;
        state.combat.source_camera_hold = null;
        state.combat.actor_camera = null;
        state.combat.actions = @splat(null);
        state.combat.quit_requested = false;
        const inn = state.field_state.inn_rules;
        const items = state.field_state.item_rules;
        state.field_state = field.State.init(state.package, state.combat.progress);
        state.field_state.inn_rules = inn;
        state.field_state.item_rules = items;
        state.field_state.room = destination;
        state.field_state.x = self.x;
        state.field_state.y = self.y;
        state.field_state.destination = .{ .x = self.x, .y = self.y };
        state.field_state.facing = self.facing;
        if (state.s1_vm) |*vm| {
            vm.enterRoom(self.room);
            if (self.s1_story_flags) |flags| vm.story_flags = flags;
        }
        if (state.s2.vm) |*vm| if (self.s2_events) |*saved| {
            // All fallible checks (including packet actor identity) preceded the roster commit.
            vm.restoreCheckpoint(self.room, saved) catch unreachable;
            // The card stores neither a field BIOS cursor nor an unformed
            // campaign character. Do not graft either cold loan onto a restore.
            state.s2.growth = null;
            state.s2.random.onRestore();
            // NAME's mutable 180-row table is not a card payload. Only the
            // separately saved hero name exists here; don't cold-fill NPCs
            // or alias 153. Use the validated chosen snapshot, not Boot.
            if (vm.name_table != null) for (self.party[0..self.party_count]) |member| {
                if (std.mem.eql(u8, member.id, "hero")) {
                    vm.current_names = @TypeOf(vm.current_names).restoredHero(member.name);
                    break;
                }
            };
            state.s2.bgm_override = self.s2_bgm_override;
        };
        state.field_state.music = self.field_music;
        state.field_state.auxiliary_party = self.auxiliary_party;
        state.field_state.local_flags = self.room_flags orelse .{};
        state.field_state.shown_props = self.shown_props orelse 0;
        state.field_state.room_scenery = self.room_scenery;
        state.field_state.ground_layer = self.ground_layer;
        state.field_state.wheel_state = self.wheel_state;
        state.field_state.world_context = if (self.world_context) |context| .{
            .room = state.package.roomIndex(context.room).?,
            .entry = if (context.entry) |id| state.package.worldEntryIndex(id).? else null,
        } else null;
        state.field_state.reconcileWorldEntry(state.package, null);

        state.mode = .field;
        state.save_name = self.save_name.?;
        state.elapsed_ticks = self.elapsed_ticks.?;
        state.opening_event = self.opening_event;

        state.campaign = self.campaign;
        state.hq = self.hq;
        state.world_battle_ticks = self.world_battle_ticks;
        state.world_battle_started = self.world_battle_started;
        state.menu = .{ .preferences = state.menu.preferences, .save_slot = state.menu.save_slot, .region_bgm = state.menu.region_bgm };
        if (state.data.isSuikoden2()) {
            if (self.s2_bag_entries) |entries| if (self.s2_bag_len) |bag_len| {
                for (entries[0..bag_len], 0..) |entry, i| {
                    const name: []const u8 = if (state.s2.item_catalogue) |cat|
                        if (cat.named(entry.category, entry.index)) |row| row.name orelse "Item" else "Item"
                    else
                        "Item";
                    state.menu.s2_bag_buf[i] = .{
                        .category = entry.category,
                        .index = entry.index,
                        .name = name,
                        .price = entry.price,
                    };
                }
                state.menu.s2_bag_len = bag_len;
            };
            if (self.s2_storage_entries) |entries| if (self.s2_storage_len) |storage_len| {
                for (entries[0..storage_len], 0..) |entry, i| {
                    const name: []const u8 = if (state.s2.item_catalogue) |cat|
                        if (cat.named(entry.category, entry.index)) |row| row.name orelse "Item" else "Item"
                    else
                        "Item";
                    state.menu.s2_storage_buf[i] = .{
                        .category = entry.category,
                        .index = entry.index,
                        .name = name,
                        .price = entry.price,
                    };
                }
                state.menu.s2_storage_len = storage_len;
            };
        }
        state.encounter_trigger = null;
        state.seedFieldStoryDefaults();
        state.enterEncounterRoom();
        state.initialized_room_visit = state.field_state.room_entries;
        state.checked_arrival_visit = if (self.pending_room_arrival) null else state.field_state.room_entries;
        if (self.field_encounter_clock) |clock| {
            if (state.data.field_encounters) |encounters| {
                if (encounters.forRoom(self.room) != null) state.field_encounter_clock = clock;
            }
        }
        state.field_event = null;
        if (state.room_battles) |rooms| {
            rooms.settled_actors = if (restored_actors) |actors| .{
                .room = rooms.bindingFor(self.room).?.room,
                .visit = state.field_state.room_entries,
                .state = actors,
            } else null;
        }
        state.dice_game = null;
        state.party_selection = null;
        state.item_overload = null;
        state.item_overload_sound = null;
        state.auto_travel = null;
        state.boat_travel = self.boat_travel;
        if (state.boat_travel) |*boat| {
            boat.session.schema = travel.Boat.session_schema;
            state.field_state.step_duration = 16;
        }
        state.field_state.auto_route_id = null;
        if (state.dice_host) |host| {
            host.session = null;
            host.owner = .field;
        }
        state.scripted_battle = null;
        state.suppressed_trigger = if (self.suppressed_trigger_id) |id| for (state.data.encounters, 0..) |trigger, i| {
            if (std.mem.eql(u8, trigger.id, id) and state.containsLegacyTrigger(trigger)) break i;
        } else null else null;
        state.bind();
    }
};

pub const filename = "journey-slot.zon";
pub const backup_filename = "journey-slot.zon.bak";
const max_slot_bytes = 256 * 1024;
pub const RestoreSource = enum { primary, backup };
pub fn encodeSnapshot(allocator: std.mem.Allocator, snapshot: *const Snapshot) ![]u8 {
    if (std.mem.eql(u8, snapshot.schema, save_schema)) {
        if (snapshot.s1_story_flags != null) return zon.stringifyAlloc(allocator, snapshot.toS1Wire(Snapshot.S1WireWithStory));
        return zon.stringifyAlloc(allocator, snapshot.toS1Wire(Snapshot.S1Wire));
    }
    return zon.stringifyAlloc(allocator, snapshot.*);
}
fn atomicWrite(io: std.Io, directory: std.Io.Dir, name: []const u8, bytes: []const u8) !void {
    try @import("save_file").atomicWrite(io, directory, name, bytes);
}
const HeapSnapshot = struct {
    allocator: std.mem.Allocator,
    arena: *std.heap.ArenaAllocator,
    value: *Snapshot,

    pub fn deinit(self: HeapSnapshot) void {
        self.arena.deinit();
        self.allocator.destroy(self.arena);
    }
};

pub fn decodeSnapshot(allocator: std.mem.Allocator, bytes: []const u8, state: anytype) !HeapSnapshot {
    if ((zon.wireFormat(bytes) catch return error.InvalidSave) != .zon) return error.InvalidSave;
    const header = try zon.parseFromSlice(struct { schema: []const u8 }, allocator, bytes, .{ .ignore_unknown_fields = true, .log_errors = false });
    defer header.deinit();
    if (state.data.isSuikoden2() and std.mem.eql(u8, header.value.schema, "suikoden2-journey-save/1")) return error.IncompatibleS2CampaignState;
    if (!std.mem.eql(u8, header.value.schema, save_schema) and !std.mem.eql(u8, header.value.schema, s2_save_schema)) return error.UnsupportedSaveVersion;
    if (state.data.isSuikoden2() and std.mem.eql(u8, header.value.schema, save_schema)) return error.LegacyS2SaveMissingCampaignState;
    if (!state.data.isSuikoden2() and std.mem.eql(u8, header.value.schema, s2_save_schema)) return error.UnsupportedSaveVersion;
    const arena = try allocator.create(std.heap.ArenaAllocator);
    errdefer allocator.destroy(arena);
    arena.* = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const required = struct { story: struct { recruitment_tier: u8, maas_recruited: bool, maas_recruitment_blocked: bool, castle_name: [8]u8 } };
    _ = zon.parseFromSliceLeaky(required, arena.allocator(), bytes, .{ .ignore_unknown_fields = true, .log_errors = false }) catch |err| {
        return if (err == error.ParseZon) error.MissingRecruitmentState else err;
    };
    const snap = try zon.parseFromSliceLeaky(*Snapshot, arena.allocator(), bytes, .{ .log_errors = false });
    try snap.validate(state);
    return .{ .allocator = allocator, .arena = arena, .value = snap };
}

pub fn slotFilename(index: usize, backup: bool) ![]const u8 {
    return switch (index) {
        0 => if (backup) backup_filename else filename,
        1 => if (backup) "journey-slot2.zon.bak" else "journey-slot2.zon",
        2 => if (backup) "journey-slot3.zon.bak" else "journey-slot3.zon",
        else => error.InvalidSaveSlot,
    };
}
pub fn save(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, state: anytype) !void {
    try saveSlot(io, allocator, directory, state, 0, state.save_name);
}

fn canRotateSnapshot(allocator: std.mem.Allocator, bytes: []const u8, state: anytype) !bool {
    const parsed = decodeSnapshot(allocator, bytes, state) catch |err| switch (err) {
        error.OutOfMemory,
        error.UnsupportedSaveVersion,
        error.LegacyS2SaveMissingCampaignState,
        error.MissingS2CampaignState,
        error.IncompatibleS2CampaignState,
        error.UnknownRoom,
        error.SpellSceneContentMismatch,
        error.UniteActorContentMismatch,
        error.MissingSharedItemCatalogue,
        error.SharedItemContentMismatch,
        => return err,
        // Do not replace an unrecognized S2 primary or rotate over an
        // unreadable backup. The other slot might be its only usable copy.
        else => if (state.data.isSuikoden2()) return error.UnreadableS2Slot else return false,
    };
    parsed.deinit();
    return true;
}

pub fn saveSlot(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, state: anytype, index: usize, name: pause.save_slots.Label) !void {
    if (state.field_event != null) return error.GameBusy;
    const primary = try slotFilename(index, false);
    const backup = try slotFilename(index, true);
    const snapshot = try allocator.create(Snapshot);
    defer allocator.destroy(snapshot);
    snapshot.* = try Snapshot.capture(state);
    snapshot.save_name = name;
    try snapshot.validate(state);
    const bytes = try encodeSnapshot(allocator, snapshot);
    defer allocator.free(bytes);
    if (bytes.len >= max_slot_bytes) return error.StreamTooLong;
    var oversized_primary = false;
    const previous = directory.readFileAlloc(io, primary, allocator, .limited(max_slot_bytes)) catch |err| switch (err) {
        error.FileNotFound => null,
        error.StreamTooLong => blk: {
            oversized_primary = true;
            break :blk null;
        },
        else => return err,
    };
    defer if (previous) |old| allocator.free(old);
    const keep_previous = if (previous) |old| try canRotateSnapshot(allocator, old, state) else false;
    const prior_backup = directory.readFileAlloc(io, backup, allocator, .limited(max_slot_bytes)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (prior_backup) |old| allocator.free(old);
    const valid_backup = if (prior_backup) |old| try canRotateSnapshot(allocator, old, state) else false;
    if (oversized_primary and (state.data.isSuikoden2() or !valid_backup)) return error.StreamTooLong;
    if (keep_previous) try atomicWrite(io, directory, backup, previous.?);
    try atomicWrite(io, directory, primary, bytes);
}
fn readSnapshot(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, name: []const u8, state: anytype) !HeapSnapshot {
    const bytes = try directory.readFileAlloc(io, name, allocator, .limited(max_slot_bytes));
    defer allocator.free(bytes);
    const parsed = try decodeSnapshot(allocator, bytes, state);
    errdefer parsed.deinit();
    const backing = state.combat.progress.party.backing();
    if (parsed.value.party_count > backing.len) return error.InvalidParty;
    return parsed;
}

const SlotSnapshot = struct { parsed: HeapSnapshot, source: RestoreSource };

fn readSlotSnapshot(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, state: anytype, index: usize) !SlotSnapshot {
    const primary = try slotFilename(index, false);
    const parsed = readSnapshot(io, allocator, directory, primary, state) catch |primary_error| {
        if (primary_error == error.UnsupportedSaveVersion or primary_error == error.LegacyS2SaveMissingCampaignState or primary_error == error.IncompatibleS2CampaignState) return primary_error;
        const backup = try slotFilename(index, true);
        const previous = readSnapshot(io, allocator, directory, backup, state) catch |backup_error| {
            if (backup_error == error.UnsupportedSaveVersion or primary_error == error.FileNotFound) return backup_error;
            return primary_error;
        };
        return .{ .parsed = previous, .source = .backup };
    };
    return .{ .parsed = parsed, .source = .primary };
}

pub fn restoreWithSource(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, state: anytype) !RestoreSource {
    return restoreSlotWithSource(io, allocator, directory, state, 0);
}
fn applyReadSnapshot(parsed: HeapSnapshot, state: anytype, index: usize) !void {
    errdefer parsed.deinit();
    try parsed.value.apply(state);
    state.checkpoint = null;
    state.releaseRestoredSave();
    const owns_name = for (state.combat.progress.party.backing()[0 .. state.combat.partyCount() + state.roster.reserveCount()]) |member| {
        const profile = state.combat.content.partyProfile(member.id) orelse continue;
        if (std.mem.eql(u8, member.id, "hero") and !std.mem.eql(u8, member.name, profile.name)) break true;
    } else false;
    if (owns_name or parsed.value.opening_event != null or parsed.value.campaign != null or parsed.value.hq != null) {
        state.restored_save_arena = parsed.arena;
    } else parsed.deinit();
    state.menu.save_slot = index;
}
pub fn restoreSlotWithSource(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, state: anytype, index: usize) !RestoreSource {
    const loaded = try readSlotSnapshot(io, allocator, directory, state, index);
    try applyReadSnapshot(loaded.parsed, state, index);
    return loaded.source;
}
pub fn restore(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, state: anytype) !void {
    _ = try restoreWithSource(io, allocator, directory, state);
}

pub fn summaries(io: std.Io, allocator: std.mem.Allocator, directory: std.Io.Dir, state: anytype) [pause.save_slots.count]pause.save_slots.Summary {
    var result = pause.save_slots.emptySummaries();
    for (&result, 0..) |*entry, index| {
        const loaded = readSlotSnapshot(io, allocator, directory, state, index) catch |err| {
            entry.status = switch (err) {
                error.UnsupportedSaveVersion => .future,
                error.FileNotFound => .empty,
                else => .damaged,
            };
            continue;
        };
        defer loaded.parsed.deinit();
        entry.* = summarize(loaded.parsed.value, state);
        if (loaded.source == .backup) entry.status = .backup;
    }
    return result;
}
fn summarize(snapshot: *const Snapshot, state: anytype) pause.save_slots.Summary {
    const leader = snapshot.formation[0];
    var summary: pause.save_slots.Summary = .{
        .status = .ready,
        .name = snapshot.save_name orelse pause.save_slots.defaultLabel(0),
        .scene = state.package.rooms[state.package.roomIndex(snapshot.room).?].title,
        .level = snapshot.levels[leader],
        .seconds = (snapshot.elapsed_ticks orelse 0) / 60,
    };
    const name = snapshot.party[leader].name;
    @memcpy(summary.leader_bytes[0..name.len], name);
    return summary;
}
