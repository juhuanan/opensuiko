const std = @import("std");
const battle = @import("battle");
const field = @import("field");

pub fn loadSpellScenesAlloc(allocator: std.mem.Allocator) !battle.spell_scene.ParsedPacket {
    return battle.spell_scene.load(allocator, @embedFile("fixtures/spell_scene_library.json"));
}

pub fn loadSpellScenes() !battle.spell_scene.ParsedPacket {
    return loadSpellScenesAlloc(std.testing.allocator);
}

pub fn loadParrySpellScenesAlloc(allocator: std.mem.Allocator) !battle.spell_scene.ParsedPacket {
    return battle.spell_scene.load(allocator, @embedFile("fixtures/parry_spell_scene_library.json"));
}

pub fn loadParrySpellScenes() !battle.spell_scene.ParsedPacket {
    return loadParrySpellScenesAlloc(std.testing.allocator);
}

pub fn loadUnitesBattleAlloc(allocator: std.mem.Allocator) !battle.ParsedContent {
    return battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
}

pub fn loadUnitesBattle() !battle.ParsedContent {
    return loadUnitesBattleAlloc(std.testing.allocator);
}

const ParsedActors = @typeInfo(@typeInfo(@TypeOf(battle.actor_host.loadBundle)).@"fn".return_type.?).error_union.payload;

pub fn loadUnitesActorsAlloc(allocator: std.mem.Allocator) !ParsedActors {
    return battle.actor_host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
}

pub fn loadUnitesActors() !ParsedActors {
    return loadUnitesActorsAlloc(std.testing.allocator);
}

pub const JourneyBattle = struct {
    content: battle.ParsedContent,
    items: field.items.ParsedRules,
    actors: ParsedActors,
    scenes: battle.spell_scene.ParsedPacket,

    pub fn load(allocator: std.mem.Allocator) !JourneyBattle {
        const content = try loadUnitesBattleAlloc(allocator);
        errdefer content.deinit();
        const items = try field.items.load(allocator, field.items.zon);
        errdefer items.deinit();
        const actors = try loadUnitesActorsAlloc(allocator);
        errdefer actors.deinit();
        return .{ .content = content, .items = items, .actors = actors, .scenes = try loadSpellScenesAlloc(allocator) };
    }

    pub fn deinit(self: JourneyBattle) void {
        self.scenes.deinit();
        self.actors.deinit();
        self.items.deinit();
        self.content.deinit();
    }
};

pub fn startEncounter(combat: *battle.State, id: []const u8) !void {
    combat.encounter = for (combat.content.encounters, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.id, id)) break index;
    } else return error.MissingSourceEncounter;
    combat.startEncounter();
}

// Keep spell indices stable when validating a single modified program.
pub fn isolateSpell(packet: *battle.spell_scene.Packet, selected: usize) ![]battle.spell_scene.Spell {
    const spells = try std.testing.allocator.dupe(battle.spell_scene.Spell, packet.spells);
    for (spells, 0..) |*spell, index| {
        if (index == selected) continue;
        spell.program = null;
        spell.blocker = "not under test";
    }
    packet.spells = spells;
    return spells;
}

// Older-schema tests isolate spell fields from newer shared presentation data.
pub fn spellOnlyFixture(original: battle.spell_scene.Packet) battle.spell_scene.Packet {
    var packet = original;
    packet.status_icons = &.{};
    packet.status_anchors = &.{};
    packet.enemy_magic_art = null;
    packet.needle_burst = &.{};
    packet.unite_scenes = &.{};
    packet.unite_impacts = &.{};
    packet.physical_white_poses = &.{};
    packet.unite_reactions = &.{};
    packet.hurt_poses = &.{};
    return packet;
}

pub fn choose(state: *battle.State, command: @FieldType(@FieldType(battle.State, "picker"), "selected")) !void {
    for (0..5) |_| {
        if (state.picker.selected == command) {
            state.tick(.{ .confirm = true });
            return;
        }
        state.tick(.{ .down = true });
    }
    return error.CommandUnavailable;
}
