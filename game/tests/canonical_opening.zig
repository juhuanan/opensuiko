const std = @import("std");
const battle = @import("battle");
const journey = @import("journey");
const pause_menu = @import("pause_menu");
const canonical_field_input = @import("canonical/field_input.zig");
const currentRoomName = canonical_field_input.currentRoomName;
const canonical_harness = @import("canonical/harness.zig");
const CanonicalHarness = canonical_harness.CanonicalHarness;

test "native palace landing save resumes the walk into the dungeon" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try harness.newState(&members);
    try std.testing.expectEqualStrings("vaa_room_2", currentRoomName(&state));
    try canonical_field_input.walkTo(allocator, &state, "vaa_room_1", 448, 208, &.{});
    try std.testing.expectEqualStrings("vaa_room_1", currentRoomName(&state));
    try std.testing.expectEqual(@as(i32, 40), state.field_state.x);
    try std.testing.expectEqual(@as(i32, 128), state.field_state.y);
    const facing = state.field_state.facing;

    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try journey.saveSlot(io, allocator, temp.dir, state, 0, try pause_menu.save_slots.Label.init("Palace landing"));
    var fresh_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var restored = try harness.newState(&fresh_members);
    defer restored.releaseRestoredSave();
    try std.testing.expectEqual(journey.RestoreSource.primary, try journey.restoreSlotWithSource(io, allocator, temp.dir, &restored, 0));
    try std.testing.expectEqualStrings("vaa_room_1", currentRoomName(&restored));
    try std.testing.expectEqual(state.field_state.x, restored.field_state.x);
    try std.testing.expectEqual(state.field_state.y, restored.field_state.y);
    try std.testing.expectEqual(facing, restored.field_state.facing);
    try canonical_field_input.walkTo(allocator, &restored, "vaa_room_0", 256, 832, &.{});
    try std.testing.expectEqualStrings("vaa_room_0", currentRoomName(&restored));
}

test "canonical package seed matches source and named New Game saves and restores" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var harness = try CanonicalHarness.load(allocator, io);
    defer harness.deinit();
    const seed = harness.seed.value;
    const Witness = struct {
        room: []const u8,
        position: @import("field").Point,
        money: u32,
        hero: @TypeOf(seed.hero),
    };
    const witness = try @import("zon_load").parseFromSlice(Witness, allocator, @import("opening_data").zon, .{ .ignore_unknown_fields = true });
    defer witness.deinit();
    try std.testing.expectEqualStrings(witness.value.room, seed.room);
    try std.testing.expectEqual(witness.value.position, seed.spawn);
    try std.testing.expectEqual(witness.value.money, seed.money);
    try std.testing.expectEqualDeep(witness.value.hero, seed.hero);
    var wrong_spawn = seed;
    wrong_spawn.spawn.x += 8;
    try std.testing.expectError(error.NewGameEntryMismatch, wrong_spawn.validate(harness.bundle.package));
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var boot = harness.bootFor(&members);
    defer if (boot.hero_name_override) |name| allocator.free(name);
    const state = try boot.newStateNamed("Jaster");
    try std.testing.expectEqualStrings(seed.room, currentRoomName(&state));
    try std.testing.expectEqual(seed.spawn.x, state.field_state.x);
    try std.testing.expectEqual(seed.spawn.y, state.field_state.y);
    try std.testing.expectEqualStrings("Jaster", state.combat.progress.party.at(0).name);
    try std.testing.expectEqual(@as(usize, 1), state.combat.progress.party.len);
    try std.testing.expectEqual(seed.money, state.combat.progress.money);
    try std.testing.expectEqual(seed.hero.member.max_hp, state.combat.progress.party.at(0).max_hp);
    try std.testing.expectEqual(seed.hero.level, state.combat.characterAt(0).level);
    try std.testing.expect(state.field_state.progress.story.scenario != null);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try journey.saveSlot(io, allocator, temp.dir, state, 0, try pause_menu.save_slots.Label.init("New Game"));
    var rebuilt_members: [battle.Party.roster_capacity]battle.Member = undefined;
    var rebuilt = try harness.newState(&rebuilt_members);
    defer rebuilt.releaseRestoredSave();
    _ = try journey.restoreSlotWithSource(io, allocator, temp.dir, &rebuilt, 0);
    try std.testing.expectEqualStrings("Jaster", rebuilt.combat.progress.party.at(0).name);
    try std.testing.expectEqual(seed.money, rebuilt.combat.progress.money);
}
