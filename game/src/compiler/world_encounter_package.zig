//! Canonical Journey encounter assembly. Battle discovery owns qualified
//! field groups and the trial catalogue; this join does not discover battle
//! actors, resample selectors, or run encounter admission.
//!
//! Every document crossing this module is a named type parsed from ZON (the
//! emitted form) or legacy JSON (`nav.parseWire`), never a `std.json.Value`
//! tree. The emitted Journey document is ZON as well.
const std = @import("std");
const admission = @import("world_encounter_admission.zig");
const maps = @import("world_maps.zig");
const nav = @import("world_navigation.zig");

/// The runtime story-flag catalogue (`game_state.StoryFlag`). Tags are the wire
/// names; they must stay identical to the runtime enum.
pub const StoryFlag = enum {
    village_south_exit_reached,
    heard_forest_warning,
    forest_elf_seen,
    forest_entered,
    forest_battle_one_won,
    forest_battle_two_won,
    forest_battle_three_won,
    forest_treasure_needle,
    forest_treasure_water,
    forest_returned,
    kobold_world_exit_reached,
    maas_recruited,
    maas_recruitment_blocked,
    vaa_dungeon_rumor,
    vaa_dungeon_greeting,
    world_patrol_won,
};

pub const Trigger = struct {
    id: []const u8,
    room: []const u8,
    x: i32,
    y: i32,
    w: i32,
    h: i32,
    encounter: []const u8,
    flag: StoryFlag,
};

pub const Treasure = struct {
    npc: []const u8,
    room: []const u8,
    /// Interaction item identity. The generated `items.Id` catalogue belongs to
    /// the gameplay compiler; Journey only forwards the wire name, which is the
    /// runtime enum tag.
    item: []const u8,
    uses: u16,
    flag: StoryFlag,
};

pub const MemberStatus = enum { healthy, poisoned, unconscious };

pub const Stack = struct { id: []const u8, uses: u16, identified: bool = true };

pub const Inventory = struct { slots: [9]?Stack = .{ null, null, null, null, null, null, null, null, null } };

pub const Stats = struct {
    attack: u16,
    defense: u16,
    skill: u16,
    speed: u16,
    magic: u16 = 0,
    luck: u16 = 0,
};

pub const Loadout = struct {
    head: ?usize = null,
    body: ?usize = null,
    shield: ?usize = null,
    accessory_one: ?usize = null,
    accessory_two: ?usize = null,
};

pub const Member = struct {
    id: []const u8,
    name: []const u8,
    hp: u16,
    max_hp: u16,
    status: MemberStatus,
    balloons: u8 = 0,
    rune_charges: [4]u16,
    max_rune_charges: [4]u16,
    inventory: Inventory = .{},
};

pub const OwnedMember = struct {
    member: Member,
    level: u8,
    experience: u32,
    stats: Stats,
    weapon_level: u8,
    loadout: Loadout,
    rune: ?usize,
};

pub const Recruitment = struct {
    schema: []const u8,
    member: []const u8,
    minimum_tier: u8,
    level_advances: u8,
    seed: OwnedMember,
};

pub const SuppressionKind = enum { story_mask_set, story_mask_clear };

/// `game_state.event_runtime.Flag`: a scenario id and its bit mask.
pub const StoryFlagRef = struct { id: []const u8, mask: u8 };

pub const Suppression = struct { kind: SuppressionKind, flag: StoryFlagRef };

/// `journey_battle.FieldEncounters`. No defaults: this document is emitted and
/// every field is part of the wire contract.
pub const FieldEncounters = struct {
    schema: []const u8,
    suppress_when: Suppression,
    clear_suppression_on_world_entry: bool,
    rooms: []const admission.RoomBinding,
};

pub const canonical_field_schema = "suikoden-field-movement-encounters/3";
pub const canonical_suppression: Suppression = .{
    .kind = .story_mask_set,
    .flag = .{ .id = "scenario_0043", .mask = 64 },
};

/// `journey.Data`. Field order matches the runtime declaration so the emitted
/// ZON reads like the loader's definition.
pub const Journey = struct {
    schema: []const u8,
    title: []const u8,
    battle: []const u8,
    encounters: []const Trigger,
    treasures: []const Treasure,
    recruitment: ?Recruitment = null,
    field_encounters: ?FieldEncounters = null,
};

pub const Group = struct {
    rooms: []const []const u8,
    rate: u8,
    counter_threshold: u8,
    encounters: []const []const u8,
};

pub const TrialEnemy = struct { id: []const u8, level: u32 };

pub const TrialEncounter = struct { id: []const u8, enemies: []const []const u8 };

pub const Trial = struct {
    enemies: []const TrialEnemy,
    encounters: []const TrialEncounter,
};

pub const BattleDiscovery = struct {
    disc_encounters: struct { room_groups: []const Group },
};

fn numbered(comptime prefix: []const u8, comptime first: usize, comptime count: usize) [count][]const u8 {
    @setEvalBranchQuota(100_000);
    var rows: [count][]const u8 = undefined;
    for (&rows, first..) |*row, i| row.* = std.fmt.comptimePrint("{s}{d}", .{ prefix, i });
    return rows;
}

// Explicit canonical qualifications from export_route_battles. These take
// precedence over discovery (including the exact A/B selector inventory).
const fixed_groups = [_]Group{
    .{ .rooms = &.{ "va8_room_0", "va8_room_1", "va8_room_3", "va8_room_6", "va8_room_8", "va8_room_9" }, .rate = 2, .counter_threshold = 60, .encounters = &numbered("va8_ord_", 1, 5) },
    .{ .rooms = &.{ "va8_room_2", "va8_room_4", "va8_room_7" }, .rate = 3, .counter_threshold = 60, .encounters = &numbered("va8_ord_", 1, 5) },
    .{ .rooms = &.{ "va4_room_1", "va4_room_2", "va4_room_3", "va4_room_12" }, .rate = 4, .counter_threshold = 50, .encounters = &numbered("va4_ord_", 1, 9) },
    .{ .rooms = &.{ "va7_room_0", "va7_room_12" }, .rate = 2, .counter_threshold = 60, .encounters = &numbered("va7_ord_r0_", 1, 5) },
    .{ .rooms = &numbered("va7_room_", 1, 11), .rate = 2, .counter_threshold = 60, .encounters = &numbered("va7_ord_", 1, 5) },
    .{ .rooms = &numbered("vb6_room_", 1, 5), .rate = 2, .counter_threshold = 60, .encounters = &numbered("vb6_ord_", 1, 8) },
    .{ .rooms = &.{"world_a"}, .rate = 8, .counter_threshold = 4, .encounters = &numbered("area_a_", 1, 9) },
    .{ .rooms = &.{"world_b"}, .rate = 8, .counter_threshold = 4, .encounters = &numbered("area_b_", 1, 8) },
};

const LevelMap = std.StringHashMapUnmanaged(u32);
const Set = std.StringHashMapUnmanaged(void);

fn insertUnique(allocator: std.mem.Allocator, map: anytype, key: []const u8, value: anytype) !void {
    const entry = try map.getOrPut(allocator, key);
    if (key.len == 0 or entry.found_existing) return error.InvalidEncounterAssemblyIdentity;
    entry.value_ptr.* = value;
}

const TrialIndex = struct { sums: LevelMap = .empty, encounters: Set = .empty };

fn levelsForTrial(arena: std.mem.Allocator, trial: Trial) !TrialIndex {
    var levels: LevelMap = .empty;
    for (trial.enemies) |enemy| try insertUnique(arena, &levels, enemy.id, enemy.level);
    var result: TrialIndex = .{};
    encounter: for (trial.encounters) |encounter| {
        try insertUnique(arena, &result.encounters, encounter.id, {});
        var sum: u32 = 0;
        for (encounter.enemies) |id| {
            const level = levels.get(id) orelse continue :encounter;
            sum = std.math.add(u32, sum, level) catch return error.InvalidEncounterLevelSum;
        }
        try insertUnique(arena, &result.sums, encounter.id, sum);
    }
    return result;
}

const Assembly = struct {
    arena: std.mem.Allocator,
    known: Set = .empty,
    covered: Set = .empty,
    trial_index: TrialIndex,
    rows: std.ArrayList(admission.RoomBinding) = .empty,

    fn add(self: *Assembly, group: Group, required: bool) !void {
        if (group.rooms.len == 0 or group.encounters.len == 0) {
            if (!required) return;
            return error.EmptyRequiredEncounterGroup;
        }
        var eligible: std.ArrayList([]const u8) = .empty;
        for (group.rooms) |room| {
            if (!required and (!self.known.contains(room) or self.covered.contains(room))) continue;
            if (!self.known.contains(room)) return error.UnknownQualifiedEncounterRoom;
            try eligible.append(self.arena, room);
        }
        if (eligible.items.len == 0) return;
        for (group.encounters) |id| {
            if (!self.trial_index.encounters.contains(id)) {
                if (!required) return; // Production skips the whole discovered group.
                return error.UnknownQualifiedEncounter;
            }
        }
        if (group.rate == 0 or group.encounters.len > 64) return error.InvalidEncounterGroupSettings;
        const candidates = try self.arena.alloc(admission.Candidate, group.encounters.len);
        for (candidates, group.encounters) |*candidate, id| {
            candidate.* = .{ .id = id, .enemy_level_sum = self.trial_index.sums.get(id) orelse return error.UnknownTrialEnemy };
        }
        for (eligible.items) |room| {
            try insertUnique(self.arena, &self.covered, room, {});
            try self.rows.append(self.arena, .{
                .room = room,
                .rate = group.rate,
                .counter_threshold = group.counter_threshold,
                .candidates = candidates,
            });
        }
    }

    fn addWorld(self: *Assembly, region: maps.Region, trial: Trial) !void {
        if (!self.known.contains(region.roomId()) or self.covered.contains(region.roomId())) return;
        const prefix = switch (region) {
            .a, .b, .j, .k => return,
            .c => "world_c_encounter_",
            inline else => |r| "area_" ++ @tagName(r) ++ "_",
        };
        var candidates: std.ArrayList(admission.Candidate) = .empty;
        for (trial.encounters) |encounter| if (std.mem.startsWith(u8, encounter.id, prefix)) {
            try candidates.append(self.arena, .{
                .id = encounter.id,
                .enemy_level_sum = self.trial_index.sums.get(encounter.id) orelse return error.UnknownTrialEnemy,
            });
        };
        if (candidates.items.len == 0) return;
        const binding = try admission.bindWorld(self.arena, region, candidates.items);
        try self.rows.append(self.arena, binding);
        try insertUnique(self.arena, &self.covered, binding.room, {});
    }
};

pub fn assemble(arena: std.mem.Allocator, rooms: []const []const u8, trial: Trial, discovery: BattleDiscovery) !FieldEncounters {
    var result: Assembly = .{ .arena = arena, .trial_index = try levelsForTrial(arena, trial) };
    for (rooms) |room| try insertUnique(arena, &result.known, room, {});
    for (fixed_groups) |group| try result.add(group, true);
    for (std.enums.values(maps.Region)) |region| try result.addWorld(region, trial);
    for (discovery.disc_encounters.room_groups) |group| try result.add(group, false);
    return .{
        .schema = canonical_field_schema,
        .suppress_when = canonical_suppression,
        .clear_suppression_on_world_entry = true,
        .rooms = try result.rows.toOwnedSlice(arena),
    };
}

/// Update the package metadata while retaining unrelated Journey fields and
/// trigger order. File creation, validation and publication are P5's job.
pub fn bindJourney(arena: std.mem.Allocator, journey: *Journey, packet: FieldEncounters) !void {
    var world_a = false;
    for (packet.rooms) |room| {
        if (std.mem.eql(u8, room.room, "world_a")) world_a = true;
    }
    var retained: std.ArrayList(Trigger) = .empty;
    for (journey.encounters) |trigger| {
        if (world_a and std.mem.eql(u8, trigger.id, "world_patrol") and std.mem.eql(u8, trigger.room, "world_a")) continue;
        try retained.append(arena, trigger);
    }
    journey.field_encounters = packet;
    journey.encounters = try retained.toOwnedSlice(arena);
}

/// Parse the trial catalogue and the battle discovery packet in either wire
/// format, then join them against the already-parsed room identities.
pub fn parseAndAssemble(arena: std.mem.Allocator, rooms: []const []const u8, trial: []const u8, discovery: []const u8) !FieldEncounters {
    return assemble(
        arena,
        rooms,
        try nav.parseWire(Trial, arena, trial),
        try nav.parseWire(BattleDiscovery, arena, discovery),
    );
}

test "trial join counts repeats and does not assign levels to incomplete encounters" {
    var pool = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer pool.deinit();
    const arena = pool.allocator();
    const trial: Trial = .{
        .enemies = &.{.{ .id = "enemy", .level = 23 }},
        .encounters = &.{.{ .id = "formation", .enemies = &.{ "enemy", "enemy" } }},
    };
    const index = try levelsForTrial(arena, trial);
    try std.testing.expectEqual(46, index.sums.get("formation").?);
    const incomplete = try levelsForTrial(arena, .{
        .enemies = trial.enemies,
        .encounters = &.{.{ .id = "formation", .enemies = &.{"missing"} }},
    });
    try std.testing.expect(incomplete.encounters.contains("formation"));
    try std.testing.expect(!incomplete.sums.contains("formation"));
}

test "journey documents parse from ZON and legacy JSON into the same type" {
    var pool = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer pool.deinit();
    const arena = pool.allocator();
    const json =
        \\{"schema":"suikoden-journey/3","title":"Suikoden","battle":"battle/trial.json","encounters":[{"id":"world_patrol","room":"world_a","x":1,"y":2,"w":3,"h":4,"encounter":"enc","flag":"world_patrol_won"}],"treasures":[],"recruitment":null,"field_encounters":null,"unknown":1}
    ;
    const zoned =
        \\.{ .schema = "suikoden-journey/3", .title = "Suikoden", .battle = "battle/trial.json", .encounters = .{.{ .id = "world_patrol", .room = "world_a", .x = 1, .y = 2, .w = 3, .h = 4, .encounter = "enc", .flag = .world_patrol_won }}, .treasures = .{}, .recruitment = null, .field_encounters = null }
    ;
    const from_json = try nav.parseWire(Journey, arena, json);
    try std.testing.expectEqual(@as(usize, 1), from_json.encounters.len);
    try std.testing.expectEqual(StoryFlag.world_patrol_won, from_json.encounters[0].flag);
    const from_zon = try nav.parseWire(Journey, arena, zoned);
    try std.testing.expectEqualStrings(from_json.schema, from_zon.schema);
    try std.testing.expectEqual(@as(i32, 3), from_zon.encounters[0].w);
    try std.testing.expect(from_zon.field_encounters == null);
}
