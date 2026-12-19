const std = @import("std");
const field = @import("field");
const battle = @import("battle");
const journey = @import("journey");
const pause = @import("pause_menu");
const zon = @import("zon_load");
const allocator = std.testing.allocator;
const equal = std.testing.expectEqual;
const expect = std.testing.expect;
const support = @import("journey_fixtures.zig");
const Fixtures = support.Fixtures;
const confirm = support.confirm;

test "Journey ignores legacy JSON slots and rejects invalid recruitment state" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    const before = try journey.Snapshot.capture(state);
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    const legacy = "{\"schema\":\"suikoden-journey-save/43\"}";
    try directory.dir.writeFile(std.testing.io, .{ .sub_path = "journey-slot.json", .data = legacy });
    try std.testing.expectError(error.FileNotFound, journey.restore(std.testing.io, allocator, directory.dir, &state));
    try std.testing.expectError(error.InvalidSave, journey.decodeSnapshot(allocator, legacy, state));
    try journey.save(std.testing.io, allocator, directory.dir, state);
    const retained = try directory.dir.readFileAlloc(std.testing.io, "journey-slot.json", allocator, .limited(1024));
    defer allocator.free(retained);
    try std.testing.expectEqualStrings(legacy, retained);
    var invalid = before;
    invalid.story.recruitment_tier = 5;
    try std.testing.expectError(error.InvalidRecruitmentTier, invalid.apply(&state));
    invalid = before;
    invalid.story.castle_name = .{ 'A', 0, 'B', 0, 0, 0, 0, 0 };
    try std.testing.expectError(error.InvalidCastleName, invalid.apply(&state));
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
}

test "journey saves restore reordered members and owned preparation atomically by identity" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    for (members[0..6], 0..) |*member, i| member.hp = @intCast(30 + i);
    state.combat.characterMut(3).weapon_level = 2;
    const original = try journey.Snapshot.capture(state);
    var saved = original;
    const order = [_]usize{ 3, 2, 0, 5, 1, 4 };
    for (order, 0..) |old, i| {
        saved.party[i] = original.party[old];
        saved.levels[i] = original.levels[old];
        saved.experience[i] = original.experience[old];
        saved.stats[i] = original.stats[old];
        saved.weapon_levels.?[i] = original.weapon_levels.?[old];
        saved.equipment[i] = original.equipment[old];
        saved.loadouts.?[i] = original.loadouts.?[old];
        saved.runes[i] = original.runes[old];
    }
    const bytes = try journey.encodeSnapshot(allocator, &saved);
    defer allocator.free(bytes);
    {
        const parsed = try journey.decodeSnapshot(allocator, bytes, state);
        defer parsed.deinit();
        try parsed.value.apply(&state);
    }
    for (order, 0..) |old, i| {
        try std.testing.expectEqualDeep(original.party[old], members[i]);
        try std.testing.expectEqualStrings(original.party[old].id, state.combat.partyProfile(i).id);
        try equal(state.combat.partyProfile(i).id.ptr, members[i].id.ptr);
        try equal(state.combat.partyProfile(i).name.ptr, members[i].name.ptr);
    }
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
    try equal(@as(?usize, 1), state.combat.unitePartner(4));
    try equal(@as(u8, 2), state.combat.characterAt(0).weapon_level);
    try std.testing.expectError(error.RuneLocked, state.combat.detachRune(1));
    var bad = saved;
    bad.party[0].id = "unknown";
    try std.testing.expectError(error.InvalidMember, bad.apply(&state));
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
    bad = saved;
    bad.party[0].id = saved.party[1].id;
    try std.testing.expectError(error.DuplicateMember, bad.apply(&state));
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));

    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();
    try journey.saveSlot(std.testing.io, allocator, directory.dir, state, 0, state.save_name);
    var summaries = journey.summaries(std.testing.io, allocator, directory.dir, state);
    try std.testing.expectEqualStrings("Viktor", summaries[0].leaderName());
    var profiles: [7]battle.Profile = undefined;
    @memcpy(&profiles, fixtures.content.value.party);
    std.mem.reverse(battle.Profile, &profiles);
    state.combat.content.party = &profiles;
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
    summaries = journey.summaries(std.testing.io, allocator, directory.dir, state);
    try std.testing.expectEqualStrings("Viktor", summaries[0].leaderName());
}

test "journey save owns restored strings, retains all party data and rejects damaged state before mutation" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    members[0].hp = 44;
    state.combat.progress.story.forest_elf_seen = true;
    state.combat.characterMut(2).level = 9;
    state.combat.characterMut(2).experience = 987;
    try state.combat.swapFormation(0, 3);
    const before = try journey.Snapshot.capture(state);
    var directory = std.testing.tmpDir(.{ .iterate = true });
    defer directory.cleanup();
    try journey.save(std.testing.io, allocator, directory.dir, state);
    members[0].hp = 1;
    state.combat.progress.money = 0;
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
    try std.testing.expectEqualStrings("Hero", members[0].name);
    var bad = before;
    bad.formation[1] = bad.formation[0];
    try std.testing.expectError(error.InvalidFormation, bad.apply(&state));
    bad = before;
    bad.equipment[1] = 1;
    try std.testing.expectError(error.InvalidEquipment, bad.apply(&state));
    bad = before;
    bad.runes[0] = 999;
    try std.testing.expectError(error.InvalidRune, bad.apply(&state));
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
    var vtable = std.testing.io.vtable.*;
    vtable.fileSync = struct {
        fn fail(_: ?*anyopaque, _: std.Io.File) std.Io.File.SyncError!void {
            return error.NoSpaceLeft;
        }
    }.fail;
    var failing = std.testing.io;
    failing.vtable = &vtable;
    state.combat.progress.money = 5;
    try std.testing.expectError(error.NoSpaceLeft, journey.save(failing, allocator, directory.dir, state));
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try equal(before.money, state.combat.progress.money);
    try state.beginEncounter(0);
    try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(state));
}

test "journey saves restore all slots and reject missing owned equipment" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    members[0].inventory.slots[3] = .{ .id = .gloves, .uses = 0 };
    members[0].inventory.slots[4] = .{ .id = .tunic, .uses = 0 };
    try state.combat.equipSlotOwned(0, .body, state.combat.gearIndex(.tunic));
    try state.combat.equipSlotOwned(0, .accessory_one, state.combat.gearIndex(.gloves));
    const saved = try journey.Snapshot.capture(state);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try journey.save(std.testing.io, allocator, temp.dir, state);
    for (0..state.combat.partyCount()) |member| state.combat.characterMut(member).loadout = .{};
    try journey.restore(std.testing.io, allocator, temp.dir, &state);
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
    var bad = saved;
    bad.loadouts.?[0].accessory_two = bad.loadouts.?[0].accessory_one;
    try std.testing.expectError(error.InvalidEquipment, bad.apply(&state));
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
    bad = saved;
    bad.loadouts = null;
    try std.testing.expectError(error.InvalidEquipment, bad.apply(&state));
    try std.testing.expectEqualDeep(saved, try journey.Snapshot.capture(state));
}

test "Journey writes native ZON slots and rotates the previous valid save" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    const patrol_enabled = state.world_battle_enabled;

    try journey.save(io, allocator, temp.dir, state);
    const current = try temp.dir.readFileAlloc(io, journey.filename, allocator, .limited(65536));
    defer allocator.free(current);
    try expect(std.mem.startsWith(u8, current, ".{"));
    try equal(.ready, journey.summaries(io, allocator, temp.dir, state)[0].status);
    const snapshot = try journey.Snapshot.capture(state);
    try equal(.primary, try journey.restoreWithSource(io, allocator, temp.dir, &state));
    try equal(patrol_enabled, state.world_battle_enabled);
    try std.testing.expectEqualDeep(snapshot, try journey.Snapshot.capture(state));

    try journey.save(io, allocator, temp.dir, state);
    const primary = try temp.dir.readFileAlloc(io, journey.filename, allocator, .limited(65536));
    defer allocator.free(primary);
    try std.testing.expectEqualStrings(current, primary);
    const backup = try temp.dir.readFileAlloc(io, journey.backup_filename, allocator, .limited(65536));
    defer allocator.free(backup);
    try std.testing.expectEqualStrings(current, backup);
}

test "RNG sequence survives save reload and defeat retry" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var directory = std.testing.tmpDir(.{});
    defer directory.cleanup();

    try journey.save(std.testing.io, allocator, directory.dir, state);
    try state.beginEncounter(0);
    var saved_rolls: [8]u15 = undefined;
    for (&saved_rolls) |*roll| roll.* = state.combat.roll();
    try journey.restore(std.testing.io, allocator, directory.dir, &state);
    try state.beginEncounter(0);
    var reloaded_rolls: [8]u15 = undefined;
    for (&reloaded_rolls) |*roll| roll.* = state.combat.roll();
    try std.testing.expectEqualDeep(saved_rolls, reloaded_rolls);

    for (members[0..6]) |*member| {
        member.hp = 0;
        member.status = .unconscious;
    }
    state.combat.phase = .defeat;
    _ = state.tick(.{}, .{});
    try equal(.defeat, state.mode);
    confirm(&state);
    try equal(.battle, state.mode);
    var retried_rolls: [8]u15 = undefined;
    for (&retried_rolls) |*roll| roll.* = state.combat.roll();
    try std.testing.expectEqualDeep(reloaded_rolls, retried_rolls);
}

test "journey backup recovers damaged or missing primary and never replaces a good backup with corruption" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    state.field_state.progress.money = 1500;
    state.combat.progress.money = 1500;
    try journey.save(io, allocator, temp.dir, state);
    state.field_state.progress.money = 1700;
    state.combat.progress.money = 1700;
    try journey.save(io, allocator, temp.dir, state);
    try equal(journey.RestoreSource.primary, try journey.restoreWithSource(io, allocator, temp.dir, &state));
    try equal(@as(u32, 1700), state.combat.progress.money);
    var malformed = try journey.Snapshot.capture(state);
    malformed.party_count = 1;
    std.mem.swap(u8, &malformed.formation[0], &malformed.formation[5]);
    const bytes = try journey.encodeSnapshot(allocator, &malformed);
    defer allocator.free(bytes);
    try temp.dir.writeFile(io, .{ .sub_path = journey.filename, .data = bytes });
    try equal(.backup, journey.summaries(io, allocator, temp.dir, state)[0].status);
    try equal(journey.RestoreSource.backup, try journey.restoreWithSource(io, allocator, temp.dir, &state));
    try equal(@as(u32, 1500), state.combat.progress.money);
    // Saving after recovery preserves the good backup, rather than copying the corrupt primary.
    try journey.save(io, allocator, temp.dir, state);
    try temp.dir.deleteFile(io, journey.filename);
    try equal(journey.RestoreSource.backup, try journey.restoreWithSource(io, allocator, temp.dir, &state));
    try equal(@as(u32, 1500), state.combat.progress.money);
    try temp.dir.writeFile(io, .{ .sub_path = journey.backup_filename, .data = "invalid" });
    const before = try journey.Snapshot.capture(state);
    try equal(.damaged, journey.summaries(io, allocator, temp.dir, state)[0].status);
    try std.testing.expectError(error.InvalidSave, journey.restore(io, allocator, temp.dir, &state));
    try std.testing.expectEqualDeep(before, try journey.Snapshot.capture(state));
}

test "journey backup recovery can save again after an oversized primary" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try journey.save(io, allocator, temp.dir, state);
    try journey.save(io, allocator, temp.dir, state);
    const backup = try temp.dir.readFileAlloc(io, journey.backup_filename, allocator, .unlimited);
    defer allocator.free(backup);
    const oversized = try allocator.alloc(u8, 256 * 1024 + 1);
    defer allocator.free(oversized);
    @memset(oversized, 'x');
    try temp.dir.writeFile(io, .{ .sub_path = journey.filename, .data = oversized });
    try equal(journey.RestoreSource.backup, try journey.restoreWithSource(io, allocator, temp.dir, &state));
    state.field_state.progress.money = 1843;
    state.combat.progress.money = 1843;
    try journey.save(io, allocator, temp.dir, state);
    try equal(journey.RestoreSource.primary, try journey.restoreWithSource(io, allocator, temp.dir, &state));
    try equal(@as(u32, 1843), state.field_state.progress.money);
    const preserved = try temp.dir.readFileAlloc(io, journey.backup_filename, allocator, .unlimited);
    defer allocator.free(preserved);
    try std.testing.expectEqualSlices(u8, backup, preserved);
    var sole = std.testing.tmpDir(.{});
    defer sole.cleanup();
    try sole.dir.writeFile(io, .{ .sub_path = journey.filename, .data = oversized });
    try std.testing.expectError(error.StreamTooLong, journey.save(io, allocator, sole.dir, state));
    const original = try sole.dir.readFileAlloc(io, journey.filename, allocator, .unlimited);
    defer allocator.free(original);
    try std.testing.expectEqualSlices(u8, oversized, original);
}

test "journey backup replacement failure preserves primary and future schemas cannot be overwritten" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try journey.save(io, allocator, temp.dir, state);
    const old = try temp.dir.readFileAlloc(io, journey.filename, allocator, .limited(65536));
    defer allocator.free(old);
    try temp.dir.createDir(io, journey.backup_filename, .default_dir);
    if (journey.save(io, allocator, temp.dir, state)) |_| return error.ExpectedWriteFailure else |_| {}
    const kept = try temp.dir.readFileAlloc(io, journey.filename, allocator, .limited(65536));
    defer allocator.free(kept);
    try std.testing.expectEqualStrings(old, kept);
    var future = try journey.Snapshot.capture(state);
    future.schema = "suikoden-journey-save/179";
    const bytes = try journey.encodeSnapshot(allocator, &future);
    defer allocator.free(bytes);
    try temp.dir.writeFile(io, .{ .sub_path = journey.filename, .data = bytes });
    try std.testing.expectError(error.UnsupportedSaveVersion, journey.save(io, allocator, temp.dir, state));
    try std.testing.expectError(error.UnsupportedSaveVersion, journey.restore(io, allocator, temp.dir, &state));
    try temp.dir.writeFile(io, .{ .sub_path = journey.filename, .data = ".{ .schema = \"suikoden-journey-save/179\", .future_state = true }" });
    try std.testing.expectError(error.UnsupportedSaveVersion, journey.save(io, allocator, temp.dir, state));
    try std.testing.expectError(error.UnsupportedSaveVersion, journey.restore(io, allocator, temp.dir, &state));

    try temp.dir.deleteDir(io, journey.backup_filename);
    var shared = try journey.Snapshot.capture(state);
    shared.shared_items = @splat(null);
    shared.shared_items.?[0] = "fire_crystal";
    const keyed = try journey.encodeSnapshot(allocator, &shared);
    defer allocator.free(keyed);
    const names = [_][]const u8{ journey.filename, journey.backup_filename };
    for (0..names.len) |protected| {
        for (names, 0..) |name, index| try temp.dir.writeFile(io, .{ .sub_path = name, .data = if (index == protected) keyed else old });
        try std.testing.expectError(error.MissingSharedItemCatalogue, journey.save(io, allocator, temp.dir, state));
        for (names, 0..) |name, index| {
            const saved = try temp.dir.readFileAlloc(io, name, allocator, .limited(65536));
            defer allocator.free(saved);
            try std.testing.expectEqualStrings(if (index == protected) keyed else old, saved);
        }
    }
}

test "Setup persists independently and campaign restoration preserves current preferences" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    const settings = @import("pause_menu").settings;
    state.menu.phase = .root;
    state.menu.selected = .setup;
    confirm(&state);
    try equal(.setup, state.menu.phase);
    try equal(@import("pause_menu").Effect.settings_changed, state.tick(.{ .left = true }, .{}));
    try equal(@as(u8, 7), state.menu.preferences.music);
    _ = state.tick(.{ .field = .{ .menu_direction = .down } }, .{});
    _ = state.tick(.{ .right = true }, .{});
    try equal(@as(u8, 9), state.menu.preferences.effects);
    try settings.write(io, allocator, temp.dir, state.menu.preferences);
    const loaded = try settings.read(io, allocator, temp.dir);
    try equal(@as(f32, 0.7), loaded.musicVolume());
    try equal(@as(f32, 0.9), loaded.effectsVolume());
    for (0..20) |_| state.menu.preferences.adjust(0, false);
    try equal(@as(u8, 0), state.menu.preferences.music);
    for (0..20) |_| state.menu.preferences.adjust(1, true);
    try equal(@as(u8, 10), state.menu.preferences.effects);
    state.menu.preferences.adjust(2, true);
    state.menu.preferences.adjust(3, true);
    try expect(state.menu.preferences.fullscreen);
    try expect(!state.menu.preferences.vsync);
    const before = state.menu.preferences;
    state.menu.phase = .closed;
    const campaign = try journey.Snapshot.capture(state);
    try campaign.apply(&state);
    try std.testing.expectEqualDeep(before, state.menu.preferences);
    var bad = loaded;
    bad.music = 11;
    try std.testing.expectError(error.InvalidVolume, settings.write(io, allocator, temp.dir, bad));
    const retained = try settings.read(io, allocator, temp.dir);
    try equal(loaded.music, retained.music);
    try temp.dir.writeFile(io, .{ .sub_path = settings.filename, .data = "{" });
    try std.testing.expectError(error.ParseZon, settings.read(io, allocator, temp.dir));
}

test "three named slots have independent backups and scene party playtime summaries" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    const names = [_][]const u8{ "Inn camp", "Forest Z X", "../Kobold" };
    const longest: [field.game_state.Member.max_name_bytes]u8 = @splat('A');
    const leaders = [_][]const u8{ "Tir", "Hero", &longest };
    defer state.releaseRestoredSave();
    for (names, 0..) |name, i| {
        state.combat.progress.party.at(0).name = leaders[i];
        state.combat.progress.money = @intCast(2000 + i);
        state.elapsed_ticks = @as(u64, @intCast(i + 1)) * 3600;
        try journey.saveSlot(io, allocator, temp.dir, state, i, try pause.save_slots.Label.init(name));
    }
    var summaries = journey.summaries(io, allocator, temp.dir, state);
    for (summaries, 0..) |entry, i| {
        try equal(.ready, entry.status);
        try std.testing.expectEqualStrings(names[i], entry.name.text());
        try std.testing.expectEqualStrings(state.package.rooms[state.field_state.room].title, entry.scene);
        try std.testing.expectEqualStrings(leaders[i], entry.leaderName());
        try equal(@as(u64, @intCast((i + 1) * 60)), entry.seconds);
        try equal(journey.RestoreSource.primary, try journey.restoreSlotWithSource(io, allocator, temp.dir, &state, i));
        try equal(@as(u32, @intCast(2000 + i)), state.combat.progress.money);
        try std.testing.expectEqualStrings(names[i], state.save_name.text());
    }
    state.combat.progress.money = 5000;
    try journey.saveSlot(io, allocator, temp.dir, state, 1, try pause.save_slots.Label.init("Second visit"));
    try temp.dir.writeFile(io, .{ .sub_path = try journey.slotFilename(1, false), .data = "{" });
    summaries = journey.summaries(io, allocator, temp.dir, state);
    try equal(.backup, summaries[1].status);
    try std.testing.expectEqualStrings(names[1], summaries[1].name.text());
    try equal(journey.RestoreSource.backup, try journey.restoreSlotWithSource(io, allocator, temp.dir, &state, 1));
    try equal(@as(u32, 2001), state.combat.progress.money);
    try equal(journey.RestoreSource.primary, try journey.restoreSlotWithSource(io, allocator, temp.dir, &state, 0));
    try equal(@as(u32, 2000), state.combat.progress.money);
    try std.testing.expectError(error.InvalidSaveSlot, journey.saveSlot(io, allocator, temp.dir, state, 3, try pause.save_slots.Label.init("Invalid")));
    try std.testing.expectError(error.InvalidSaveName, pause.save_slots.Label.init("\n"));
    try std.testing.expectError(error.InvalidSaveName, pause.save_slots.Label.init("   "));
    var invalid = pause.save_slots.Label{};
    invalid.len = 255;
    try std.testing.expectError(error.InvalidSaveName, journey.saveSlot(io, allocator, temp.dir, state, 0, invalid));
}

test "unsupported typed checkpoints leave state intact and future ZON backups are protected" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    const before_rejection = try journey.Snapshot.capture(state);
    var obsolete = before_rejection;
    obsolete.schema = "suikoden-journey-save/1";
    try std.testing.expectError(error.UnsupportedSaveVersion, obsolete.apply(&state));
    try std.testing.expectEqualDeep(before_rejection, try journey.Snapshot.capture(state));
    var missing = try journey.Snapshot.capture(state);
    missing.save_name = null;
    try std.testing.expectError(error.MissingSaveMetadata, missing.apply(&state));
    try journey.save(io, allocator, temp.dir, state);
    try temp.dir.writeFile(io, .{ .sub_path = journey.backup_filename, .data = ".{ .schema = \"suikoden-journey-save/179\", .new_fields = true }" });
    const before = try temp.dir.readFileAlloc(io, journey.filename, allocator, .limited(65536));
    defer allocator.free(before);
    try std.testing.expectError(error.UnsupportedSaveVersion, journey.save(io, allocator, temp.dir, state));
    const after = try temp.dir.readFileAlloc(io, journey.filename, allocator, .limited(65536));
    defer allocator.free(after);
    try std.testing.expectEqualStrings(before, after);
}

test "named save menu requires slot name and final confirmation while load rejects empty slots" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    state.menu.phase = .root;
    state.menu.selected = .save;
    try equal(pause.Effect.inspect_saves, state.tick(.{ .field = .{ .action = true } }, .{}));
    try equal(.save_slots, state.menu.phase);
    _ = state.tick(.{ .field = .{ .menu_direction = .down } }, .{});
    confirm(&state);
    try equal(.name_save, state.menu.phase);
    for (0..32) |_| _ = state.tick(.{ .erase = true }, .{});
    _ = state.tick(.{ .text = "Camp Z X" }, .{});
    try std.testing.expectEqualStrings("Camp Z X", state.menu.save_label.text());
    confirm(&state);
    try equal(.confirm_save, state.menu.phase);
    try expect(!state.menu.yes);
    confirm(&state);
    try equal(.root, state.menu.phase);
    try equal(@as(u64, 0), state.elapsed_ticks);
    try equal(pause.Effect.inspect_saves, state.tick(.{ .field = .{ .action = true } }, .{}));
    confirm(&state);
    confirm(&state);
    _ = state.tick(.{ .right = true }, .{});
    try equal(pause.Effect.save, state.tick(.{ .field = .{ .action = true } }, .{}));
    try equal(@as(usize, 1), state.menu.save_slot);
    state.menu.phase = .root;
    state.menu.selected = .load;
    try equal(pause.Effect.inspect_saves, state.tick(.{ .field = .{ .action = true } }, .{}));
    confirm(&state);
    try equal(.notice, state.menu.phase);
    try std.testing.expectEqualStrings("This slot is empty.", state.menu.message);
    state.menu.phase = .load_slots;
    state.menu.summaries[1].status = .ready;
    confirm(&state);
    try equal(.confirm_load, state.menu.phase);
    try expect(!state.menu.yes);
    _ = state.tick(.{ .right = true }, .{});
    try equal(pause.Effect.load, state.tick(.{ .field = .{ .action = true } }, .{}));
}

test "save counter persists with wrapping and rejects a forged older save" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    state.combat.progress.story.scenario = .{};
    state.combat.progress.story.scenario.?.save_counter = std.math.maxInt(u32) - 1;
    state.combat.progress.story.scenario.?.advanceSaveCounter(4);
    var snapshot = try journey.Snapshot.capture(state);
    try equal(@as(u32, 2), snapshot.story.scenario.?.save_counter);
    const encoded = try journey.encodeSnapshot(allocator, &snapshot);
    defer allocator.free(encoded);
    const decoded = try journey.decodeSnapshot(allocator, encoded, state);
    defer decoded.deinit();
    try decoded.value.validate(state);
    try equal(@as(u32, 2), decoded.value.story.scenario.?.save_counter);
    snapshot.schema = "suikoden-journey-save/27";
    snapshot.auxiliary_party = null;
    try std.testing.expectError(error.UnsupportedSaveVersion, snapshot.validate(state));
    snapshot.story.scenario.?.save_counter = 0;
    try std.testing.expectError(error.UnsupportedSaveVersion, snapshot.validate(state));
}

test "S2 3-slot runes cast spells without primary rune panic and s2_weapon_rune persists in saves" {
    const fixtures = try Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var state = try fixtures.session(&members);
    state.bind();

    // 1. Equip a castable spell-bearing rune ONLY on .head (primary character.rune == null),
    //    plus a second rune on .left_hand to verify multi-slot S2 spell menus.
    const rules = state.combat.content.systems orelse return error.SkipZigTest;
    state.combat.progress.party.at(0).max_rune_charges = .{ 5, 4, 3, 2 };
    state.combat.progress.party.at(0).rune_charges = .{ 5, 4, 3, 2 };
    var spell_rune_idx: ?usize = null;
    var second_rune_idx: ?usize = null;
    for (rules.runes, 0..) |r, ri| {
        for (r.spells) |maybe_sp| if (maybe_sp) |sp| {
            const k = rules.spells[sp].kind;
            if (spell_rune_idx == null and (k == .heal or k == .cure or k == .revive)) {
                spell_rune_idx = ri;
            } else if (second_rune_idx == null and spell_rune_idx != ri) {
                second_rune_idx = ri;
            }
        };
    }
    const r_idx = spell_rune_idx orelse return error.SkipZigTest;
    state.combat.characterMut(0).rune = null;
    state.combat.characterMut(0).rune_slots = .{};
    try state.combat.attachRuneSlot(0, .head, r_idx);
    try expect(state.combat.rune(0) == null);
    try expect(state.combat.primaryOrSlotRune(0) != null);
    try expect(state.combat.hasMagic(0));
    const smenu_single = state.combat.spellMenu(0);
    try expect(smenu_single.len == 4);
    if (second_rune_idx) |r2| {
        try state.combat.attachRuneSlot(0, .left_hand, r2);
        const smenu_multi = state.combat.spellMenu(0);
        try expect(smenu_multi.multi_slot);
        try expect(smenu_multi.len >= 2);
    }

    // Drive battle command -> Rune -> Spell menu -> confirm spell without null unwrap!
    state.combat.encounter = 0;
    state.combat.startEncounter();
    state.combat.phase = .command;
    state.combat.actor = 0;
    state.combat.picker.selected = .rune;
    state.combat.picker.enabled[@backingInt(@TypeOf(state.combat.picker.selected).rune)] = true;
    state.combat.tick(.{ .confirm = true });
    try equal(battle.Phase.spell, state.combat.phase);
    state.combat.tick(.{ .confirm = true });
    try expect(state.combat.phase == .spell_target or state.combat.actions[0] != null);

    // 2. Persist & restore CharacterExtra.s2_weapon_rune and s2_rune_slots through S2 ZON wire,
    //    while verifying S1 /43 wire omits all .s2_* fields.
    state.mode = .field;
    state.combat.refillMagic(0);
    state.combat.setS2WeaponRune(0, .fury);
    try expect(state.combat.hasS2WeaponRune(0, .fury));
    var snap = try journey.Snapshot.capture(state);
    // S1 /43 wire must remain strictly free of .s2_* fields.
    const s1_encoded = try journey.encodeSnapshot(allocator, &snap);
    defer allocator.free(s1_encoded);
    try expect(std.mem.indexOf(u8, s1_encoded, ".s2_") == null);
    // S2 /2 wire preserves both s2_weapon_rune and rune_slots.
    snap.schema = "suikoden2-journey-save/2";
    const s2_encoded = try journey.encodeSnapshot(allocator, &snap);
    defer allocator.free(s2_encoded);
    try expect(std.mem.indexOf(u8, s2_encoded, ".s2_weapon_rune = .fury") != null);
    try expect(std.mem.indexOf(u8, s2_encoded, ".rune_slots") != null);
    const parsed = try zon.parseFromSlice(journey.Snapshot, allocator, s2_encoded, .{ .log_errors = false });
    defer parsed.deinit();
    try equal(@TypeOf(parsed.value.extras[0].s2_weapon_rune).fury, parsed.value.extras[0].s2_weapon_rune);
    try equal(@as(?usize, r_idx), parsed.value.rune_slots.?[0].head);
    state.combat.setS2WeaponRune(0, .none);
    try expect(!state.combat.hasS2WeaponRune(0, .fury));
    var restored = parsed.value;
    restored.schema = "suikoden-journey-save/43";
    try restored.apply(&state);
    try expect(state.combat.hasS2WeaponRune(0, .fury));
}
