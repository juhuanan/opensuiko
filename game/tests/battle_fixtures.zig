const std = @import("std");
const battle = @import("battle");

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
