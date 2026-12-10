//! Select a spell scene and attach its source-derived screen washes.
const std = @import("std");
const source = @import("battle_spell_source.zig");
const assets = @import("battle_spells/packet.zig");
const fx = @import("battle_spells/scene_tools.zig");
const reactions = @import("battle_spell_reactions.zig");
const support = @import("battle_spells/support.zig");
const water = @import("battle_spells/water.zig");
const earth = @import("battle_spells/earth.zig");
const lightning = @import("battle_spells/lightning.zig");
const wind = @import("battle_spells/wind.zig");
const soul_eater = @import("battle_spells/soul_eater.zig");
const fire = @import("battle_spells/fire.zig");
const sound_and_charm = @import("battle_spells/sound_and_charm.zig");
const ps1 = @import("ps1_release.zig");

fn recognize(spell: *source.SpellSource, in: fx.SpellInput) !?assets.SceneProgram {
    const preferred: ?assets.SceneProgram = switch (in.native) {
        29 => try fire.finalFlameProgram(spell, in),
        32 => try lightning.thunderProgram(spell, in),
        24 => try earth.earthquakeProgram(spell, in),
        4 => try fire.explosionProgram(spell, in),
        3 => try fire.dancingProgram(spell, in),
        else => null,
    };
    if (preferred) |program| return program;
    if (try water.healingOrbitsProgram(spell, in)) |program| return program;
    if (try earth.risingColumnProgram(spell, in)) |program| return program;
    if (try earth.scheduledColumnsProgram(spell, in)) |program| return program;
    if (try support.bandedSupportProgram(spell, in)) |program| return program;
    if (try lightning.recognize(spell, in)) |program| return program;
    if (try wind.stormAndShreddingProgram(spell, in)) |program| return program;
    if (try wind.healingTrailProgram(spell, in)) |program| return program;
    return null;
}

pub fn buildSpellProgram(arena: std.mem.Allocator, main_body: []const u8, in: fx.SpellInput) !?assets.SceneProgram {
    return buildSpellProgramForLayout(arena, main_body, in, .reference);
}

pub fn buildSpellProgramForLayout(arena: std.mem.Allocator, main_body: []const u8, in: fx.SpellInput, layout: ps1.MainLayout) !?assets.SceneProgram {
    var analysis = source.SpellSource{ .arena = arena, .image = .{ .body = main_body, .layout = layout }, .initializer = in.initializer };
    const spell = &analysis;
    const recognized = try recognize(spell, in);
    // These ID-specific generators take precedence even when a source pattern matched.
    var program: assets.SceneProgram = switch (in.native) {
        8 => try sound_and_charm.charmProgram(spell, in),
        5 => try sound_and_charm.scoldingProgram(spell, in),
        22 => try earth.voiceProgram(spell, in),
        25 => try soul_eater.deadlyProgram(spell, in),
        26 => try soul_eater.shadowProgram(spell, in),
        27 => try soul_eater.hellProgram(spell, in),
        31 => try wind.shiningProgram(spell, in),
        28 => try soul_eater.judgmentProgram(spell, in),
        6, 7 => try sound_and_charm.soundProgram(spell, in),
        else => recognized orelse switch (in.native) {
            13 => try wind.sleepProgram(spell, in),
            10 => try water.fogProgram(spell, in),
            1 => try fire.flamingProgram(spell, in),
            2 => try fire.firestormProgram(spell, in),
            else => return null,
        },
    } orelse return null;

    if (in.native != 26 and in.native != 27) {
        const flashes = try source.screenFlashes(spell, null);
        if (flashes.len > 0) {
            var washes: std.ArrayList(assets.ScreenWash) = .empty;
            try washes.appendSlice(arena, program.screen_washes);
            for (flashes) |flash| try washes.append(arena, .{
                .depth = flash.depth,
                .blend = std.meta.stringToEnum(assets.Blend, flash.blend).?,
                .colors = flash.colors,
            });
            program.screen_washes = try washes.toOwnedSlice(arena);
        }
    }
    return program;
}

test "sqrtQ12 matches fixed-point expectations" {
    try std.testing.expectEqual(@as(i32, 0), fx.sqrtQ12(0));
    try std.testing.expect(fx.sqrtQ12(4096) > 4000 and fx.sqrtQ12(4096) < 4200);
}

test "support reaction restarts replay tint and flash through the last release" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // One setup sample, two tinted white flashes, then one unlit sample.
    const script = [_]i16{ 4, 2, 3, 1, 41, 16, 32, 64, 38, 3, 2, 39, 3, 1, 0 };
    const offset = 0x8016F234 - fx.main_base;
    const body = try alloc.alloc(u8, offset + 2 * script.len);
    for (script, 0..) |word, i| std.mem.writeInt(i16, body[offset + 2 * i ..][0..2], word, .little);

    const single = try reactions.supportReaction(alloc, body, 10, 11);
    try std.testing.expectEqualSlices(?u8, &.{ 3, 3, null }, single.flash_frames);
    const repeated = try reactions.supportRestarts(alloc, body, 10, null, &.{ 10, 15 });
    try std.testing.expectEqual(@as(u16, 10), repeated.start);
    try std.testing.expectEqual(@as(?u16, 8), repeated.release);
    try std.testing.expectEqual(@as(u8, 2), repeated.animation);
    try std.testing.expectEqualSlices(?u8, &.{ 3, 3, null, null, null, 3, 3, null }, repeated.flash_frames);
    try std.testing.expectEqual(assets.ReactionTint{ 128, 128, 128 }, repeated.tints[4]);
    try std.testing.expectEqual(assets.ReactionTint{ 16, 32, 64 }, repeated.tints[5]);
    const padded = try reactions.supportRestarts(alloc, body, 10, 20, &.{ 10, 15 });
    try std.testing.expectEqual(repeated.release, padded.release);
    try std.testing.expectEqualSlices(?u8, repeated.flash_frames, padded.flash_frames[0..8]);
    try std.testing.expectEqualSlices(?u8, &.{ null, null }, padded.flash_frames[8..]);
}
