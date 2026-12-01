const std = @import("std");
const h = @import("battle_systems/helpers.zig");
const scene_fixtures = @import("battle_systems/unite_scene_fixtures.zig");
const loadSpellScenes = @import("battle_fixtures.zig").loadSpellScenes;
const allocator = h.allocator;
const battle = h.battle;
const rules = h.rules;
const field = h.field;

test "journey Eileen uses source ranged art and projectile on an ordinary attack" {
    const content = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    var view = content.value;
    view.initial_party = &.{ "eileen", "lepant", "hero", "gremio", "pahn", "viktor" };
    try expectRangedAttack(view, items.value, &library.value, &effects.value, battle.Content.ordinaryActorGraphic);
}

test "journey Trick members use source ranged art and projectiles on ordinary attacks" {
    const content = try battle.load(allocator, @embedFile("fixtures/journey_unites_battle.json"));
    defer content.deinit();
    const library = try battle.actor_host.loadBundle(allocator, @embedFile("fixtures/journey_unites_actor_library.json"));
    defer library.deinit();
    const effects = try loadSpellScenes();
    defer effects.deinit();
    const items = try field.items.load(allocator, field.items.zon);
    defer items.deinit();
    const Impact = struct { clip: battle.spell_scene.UniteImpact, entries: []const battle.spell_scene.Entry };
    const impact = try std.json.parseFromSlice(Impact, allocator, @embedFile("fixtures/trick_ranged_impact.json"), .{});
    defer impact.deinit();
    const arena = effects.arena.allocator();
    const frames = try arena.dupe(@TypeOf(impact.value.clip.frames[0]), impact.value.clip.frames);
    for (frames) |*frame| frame.entry += @intCast(effects.value.entries.len);
    var packet = try scene_fixtures.withArt(effects, .{ .schema = "suikoden-spell-scenes/48", .impact = .{ .id = 3, .frames = frames } });
    packet.entries = try std.mem.concat(arena, battle.spell_scene.Entry, &.{ effects.value.entries, impact.value.entries });
    for ([_][]const u8{ "meg", "juppo" }) |identifier| {
        var view = content.value;
        view.initial_party = &.{ identifier, "hero", "gremio", "pahn", "viktor", "tai_ho" };
        try expectRangedAttack(view, items.value, &library.value, &packet, battle.Content.uniteGraphic);
    }
}

fn expectRangedAttack(
    view: battle.Content,
    items: field.items.Rules,
    actors: *const battle.actor_host.Bundle,
    scenes: *const battle.spell_scene.Packet,
    comptime graphicFor: @TypeOf(battle.Content.ordinaryActorGraphic),
) !void {
    var members: [6]battle.Member = undefined;
    var combat = try battle.State.init(view, items, &members, 17);
    combat.encounter = try h.encounterIndex(view, "area_a_4");
    combat.startEncounter();
    try combat.attachUniteActors(actors);
    try combat.attachSpellScenes(scenes);
    var preflight = combat;
    try preflight.beginRanged(0, 6, true, false);
    preflight = combat;
    try preflight.beginRanged(0, 6, false, false);
    try std.testing.expect(combat.canAttackTarget(0, 0));
    preflight = combat;
    preflight.unite_actors = null;
    try std.testing.expect(!preflight.canAttackTarget(0, 0));
    combat.enterRoundMenu();
    combat.choose(0);
    combat.queue(.{ .attack = 0 });
    try std.testing.expect(combat.actions[0] != null and combat.actions[0].? == .attack);
    combat.phase = .resolving;
    combat.acted = @splat(true);
    combat.acted[0] = false;
    combat.coordinator = .{ .stage = .dispatch, .current_actor = 0 };
    var values: [256]u15 = @splat(99);
    values[0] = 0;
    values[2] = 24;
    var draws = rules.Draws{ .values = &values };
    const hp = combat.enemy_hp[0];
    var projectile = false;
    var selected_packet_pose = false;
    for (0..400) |_| {
        try combat.tickReplay(.{}, &draws);
        if (combat.unite_vm.hasAuxiliary()) projectile = true;
        if (combat.unite_vm.scripted_actors[0] != null) {
            const pose = combat.unite_vm.actors[0].currentFrame().pose;
            if (graphicFor(view, view.initial_party.?[0], pose)) |expected| {
                try std.testing.expectEqualDeep(expected, combat.physicalRunePose(0).?);
                selected_packet_pose = true;
            }
        }
        if (combat.enemy_hp[0] < hp and !combat.unite_vm.hasCounter()) break;
    }
    try std.testing.expect(projectile);
    try std.testing.expect(selected_packet_pose);
    try std.testing.expect(combat.enemy_hp[0] < hp);
}
