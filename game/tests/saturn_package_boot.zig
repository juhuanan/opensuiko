//! End-to-end headless boot test for a standalone Sega Saturn content package.
//! Loads `kit/work/build/saturn_pack` strictly through the runtime
//! `saturn_package` loader (zero PS1 disc or PS1 canonical assets) and boots a
//! live headless new-game session. Skips cleanly on disc-free checkouts.
const std = @import("std");
const saturn_package = @import("saturn_package");

test "standalone Sega Saturn package loads, validates every domain, and boots a headless new game" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    const pack_path = "../kit/work/build/saturn_pack";

    if (!saturn_package.isSaturnPack(io, allocator, pack_path)) return;

    var dir = try std.Io.Dir.cwd().openDir(io, pack_path, .{});
    defer dir.close(io);

    var diag: saturn_package.Diagnostic = .{};
    var pkg = saturn_package.Package.load(allocator, io, dir, true, &diag) catch |err| {
        std.debug.print("Saturn package load failed at {s}: {s}\n", .{ diag.path, @errorName(err) });
        return err;
    };
    defer pkg.deinit();

    // Verify all standalone Saturn gameplay & media domains loaded cleanly.
    try std.testing.expectEqualStrings("sega-saturn", pkg.header.platform);
    try std.testing.expectEqual(@as(usize, 78), pkg.roster.templates.len);
    try std.testing.expectEqual(@as(usize, 181), pkg.items.len);
    try std.testing.expectEqual(@as(usize, 34), pkg.magic.runes.len);
    try std.testing.expectEqual(@as(usize, 32), pkg.unites.len);
    try std.testing.expectEqual(@as(usize, 54), pkg.encounter_bank_count);
    try std.testing.expectEqual(@as(usize, 6), pkg.coliseum_bank_count);
    try std.testing.expect(pkg.world_portal_count >= 100);
    try std.testing.expectEqual(@as(usize, 32), pkg.world_monster_count);
    try std.testing.expect(pkg.world_formation_count >= 80);
    try std.testing.expect(pkg.service_call_count > 50);
    try std.testing.expect(pkg.bestiary_monster_count >= 150);
    try std.testing.expect(pkg.sfx_waveform_count >= 240);
    try std.testing.expectEqual(@as(usize, 89), pkg.field_index.sub_areas.len);
    try std.testing.expectEqual(@as(usize, 1148), pkg.field_index.total_rooms);
    try std.testing.expect(pkg.battle_audio != null);
    try std.testing.expect(pkg.video != null);
    try std.testing.expectEqual(@as(u32, 1855), pkg.video.?.frames);

    // Boot a live headless Saturn new-game state from the loaded package!
    const state = try pkg.bootNewGame();
    try std.testing.expectEqual(@as(u32, 8), state.hero_id);
    try std.testing.expectEqualStrings("hero", state.hero_name);
    try std.testing.expectEqual(@as(u8, 1), state.hero_level);
    try std.testing.expectEqual(@as(u16, 17), state.hero_hp_max);
    try std.testing.expectEqual(@as(u32, 1500), state.money);
    try std.testing.expectEqualStrings("MURA_A1.BIN", state.start_area_container);
    try std.testing.expectEqual(@as(u32, 20), state.start_room_count);
    try std.testing.expectEqual(@as(usize, 3), state.available_duels);
    try std.testing.expectEqual(@as(usize, 9), state.available_war_scenarios);
}
