//! Drive the shared title owner with physical BOOT24 key routes. Shared
//! prompts are portable host behavior, not an observed native BOOT98.
const std = @import("std");
const host = @import("journey_boot");
const content = @import("journey_content");
const journey = @import("journey");
const title = @import("pause_menu").title;
const vm = @import("s2_event_runtime");
const t = std.testing;
const a = t.allocator;
const io = t.io;

fn withBoot(key: []const u8, comptime verify: anytype) !void {
    const path = t.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return err,
    };
    defer a.free(path);
    const pz = try a.dupeSentinel(u8, path, 0);
    defer a.free(pz);
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var envmap = std.process.Environ.Map.init(a);
    defer envmap.deinit();
    var temp = t.tmpDir(.{});
    defer temp.cleanup();
    const user = try temp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(user);
    try envmap.put("SUIKODEN_USER_DATA", user);
    const init: std.process.Init = .{
        .minimal = .{ .environ = t.environ, .args = std.mem.zeroes(std.process.Args) },
        .arena = &arena,
        .gpa = a,
        .io = io,
        .environ_map = &envmap,
        .preopens = .empty,
    };
    var diag: content.Diagnostic = .{};
    var boot = host.load(init, &.{ "suikoden-journey", pz }, false, &diag) catch |err| {
        std.debug.print("named title package {s}: {s}\n", .{ diag.path, @errorName(err) });
        return err;
    };
    defer boot.deinit();
    try verify(&boot);
}

fn still(boot: *host.Boot, menu: *title.State, input: title.Input) !void {
    const tick = try boot.tickTitle(menu, input);
    try t.expect(tick.effect == .none and tick.opening == null);
}

fn press(boot: *host.Boot, menu: *title.State, input: title.Input) !void {
    try still(boot, menu, .{});
    try still(boot, menu, input);
}

fn throughMenu(boot: *host.Boot, menu: *title.State) !void {
    try t.expect(menu.awaiting_start);
    if (boot.titleNameProfile() == null) {
        try t.expect(menu.phase == .movie);
        try press(boot, menu, .{ .confirm = true }); // legacy shared movie skip
    }
    try t.expect(menu.phase == .title and menu.awaiting_start);
    try press(boot, menu, .{ .confirm = true }); // press start
    try t.expect(menu.phase == .title and !menu.awaiting_start and menu.selection == 1);
    try press(boot, menu, .{ .confirm = true }); // New Game
    try t.expect(menu.phase == .hero_name);
}

fn pulse(bits: u16) title.Input {
    return switch (bits) {
        0x0004 => .{ .confirm = true },
        0x0800 => .{ .shortcut = true },
        0x1000 => .{ .up = true },
        0x2000 => .{ .right = true },
        0x4000 => .{ .down = true },
        0x8000 => .{ .left = true },
        else => unreachable,
    };
}

const az = [_]u16{ 0x0004, 0x8000, 0x4000, 0x4000, 0x4000, 0x0004, 0x8000, 0x8000, 0x8000, 0x4000, 0x0004, 0x2000, 0x0004 };
const punctuation = [_]u16{ 0x8000, 0x4000, 0x4000, 0x4000, 0x0004, 0x2000, 0x1000, 0x1000, 0x1000, 0x0004, 0x8000, 0x4000, 0x4000, 0x4000, 0x4000, 0x4000, 0x0004, 0x2000, 0x2000, 0x2000, 0x0004, 0x2000, 0x2000, 0x2000, 0x2000, 0x2000, 0x0004 };

fn toImport(boot: *host.Boot, menu: *title.State, keys: []const u16, expected: [9]u8) !void {
    const profile = boot.titleNameProfile() orelse return error.MissingNamedTitleProfile;
    try throughMenu(boot, menu);
    try t.expect(menu.s2_name_keys == profile and menu.s2_prompt == .board);
    try t.expectEqual(@as(u4, 0), menu.s2_name.draft.len);
    for (keys) |key| {
        try press(boot, menu, pulse(key));
        // Physical held keys are not a second press. Check only accept and
        // Start here; a repeat clock for directions is a different owner.
        if (key == 0x0004) {
            const before = menu.s2_name;
            try still(boot, menu, pulse(key));
            try t.expectEqualDeep(before, menu.s2_name);
        }
    }
    try t.expectEqualSlices(u8, &expected, &menu.s2_name.draft.encoded);
    try press(boot, menu, pulse(0x0800));
    try t.expect(menu.s2_prompt == .board and menu.s2_name.position.atEnd());
    try still(boot, menu, pulse(0x0800)); // holding Start cannot submit
    try t.expect(menu.s2_prompt == .board);
    try press(boot, menu, pulse(0x0800));
    try t.expect(menu.s2_prompt == .confirm_name and menu.yes);
    try press(boot, menu, .{ .confirm = true });
    try t.expect(menu.s2_prompt == .import_save and !menu.yes);
    try still(boot, menu, .{ .confirm = true }); // cannot answer both prompts
    try t.expect(menu.s2_prompt == .import_save);
}

fn currentName(state: *const journey.State, cid: u16, origin: []const u8, expected: []const u8) !void {
    const sample = state.s2_vm.?.currentName(cid) orelse return error.MissingCurrentTitleName;
    try t.expectEqualStrings(origin, @tagName(sample.origin));
    try t.expectEqualStrings(expected, sample.text.slice());
}

test "normal S2 title: literal mixed-case name, fresh edges, cold aliases and real save readback" {
    try withBoot("SUIKODEN_TEST_S2_NAMED_TITLE", roundTrip);
}

fn roundTrip(boot: *host.Boot) !void {
    var menu = boot.prepareTitle();
    try toImport(boot, &menu, &az, .{ 0x3b, 0x2a, 0xa1, 0x6b, 0, 0, 0, 0, 0 });
    try still(boot, &menu, .{});
    const accepted = try boot.tickTitle(&menu, .{ .confirm = true });
    try t.expect(accepted.effect == .start_opening and menu.phase == .playing);
    var state = (accepted.opening orelse return error.MissingNamedOpening).*;
    defer state.releaseRestoredSave();
    state.bind();
    try still(boot, &menu, .{ .confirm = true });
    try t.expectEqualStrings("Az9+", state.combat.progress.party.at(0).name);
    try currentName(&state, 1, "port_choice", "Az9+");
    try currentName(&state, 153, "port_choice", "Az9+");
    try currentName(&state, 80, "cold_table", "Jowy");
    try t.expect(state.s2_random.status == .missing_title_return and !state.s2_random.unsaved());

    // Diagnostic isolation of a savable boundary: retain the actual
    // accepted title/party/NAME data but replace initial camp fibers with
    // an empty script. This is not a claim that the intro can save here.
    const room_id = state.package.rooms[state.field_state.room].id;
    const events = [_]vm.EventEntry{.{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = "fffe" }};
    const rooms = [_]vm.RoomEvents{.{ .room_id = room_id, .area_id = "test", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &events }};
    const packet: vm.Packet = .{ .schema = vm.schema_id, .rooms = &rooms };
    state.s2_program_stage = null;
    state.s2_vm.?.packet = &packet;
    state.s2_vm.?.enterRoomAt(room_id, .{ .hero_x = state.field_state.x, .hero_y = state.field_state.y, .hero_facing = state.field_state.facing, .party_slots = vm.activePartySlots(&state.combat) });
    var save_dir = t.tmpDir(.{});
    defer save_dir.cleanup();
    try journey.save(io, a, save_dir.dir, state);
    var other = try journey.Snapshot.capture(state);
    other.party[0].name = "Other";
    try other.apply(&state);
    try currentName(&state, 1, "port_saved", "Other");
    try journey.restore(io, a, save_dir.dir, &state);
    try currentName(&state, 1, "port_saved", "Az9+");
    try t.expect(state.s2_vm.?.currentName(153) == null and state.s2_vm.?.currentName(80) == null);
    try t.expect(state.s2_random.status == .no_origin_after_restore and !state.s2_random.unsaved());
}

test "normal S2 title: high punctuation bytes and copied profile refuse final acceptance" {
    try withBoot("SUIKODEN_TEST_S2_NAMED_TITLE", staleProfile);
}

fn staleProfile(boot: *host.Boot) !void {
    var menu = boot.prepareTitle();
    try toImport(boot, &menu, &punctuation, .{ 0x2a, 0x3b, 0x68, 0xa4, 0xa6, 0, 0, 0, 0 });
    const decoded = try menu.s2_name.draft.toText();
    try t.expectEqualStrings("zA?\"'", decoded.slice());
    try still(boot, &menu, .{});
    const copy = boot.titleNameProfile().?.*;
    menu.s2_name_keys = &copy;
    const before = menu.s2_name;
    try t.expectError(error.UnboundS2TitleProfile, boot.tickTitle(&menu, .{ .confirm = true }));
    try t.expect(menu.s2_prompt == .import_save and menu.phase == .hero_name and !menu.yes);
    try t.expectEqualDeep(before, menu.s2_name);
}

test "old S2 title retains shared fallback board" {
    try withBoot("SUIKODEN_TEST_S2_NAMED_OLD", fallback);
}

test "S2 title: unclaimed preview cannot mint native title profile" {
    try withBoot("SUIKODEN_TEST_S2_CALL_PREVIEW", fallback);
}

test "S1 title retains shared fallback board" {
    try withBoot("SUIKODEN_TEST_S1_CALL", fallback);
}

fn fallback(boot: *host.Boot) !void {
    try t.expect(boot.titleNameProfile() == null);
    var menu = boot.prepareTitle();
    try t.expect(menu.s2_name_keys == null);
    try throughMenu(boot, &menu);
    try t.expect(menu.s2_name_keys == null and menu.name_cursor_row == 6 and menu.name_cursor_col == 6);
}

test "normal S2 title: correction, random and import holds; same real named session reaches the unsatisfied camp level floor" {
    try withBoot("SUIKODEN_TEST_S2_NAMED_TITLE", throughCold);
}

fn throughCold(boot: *host.Boot) !void {
    var menu = boot.prepareTitle();
    try throughMenu(boot, &menu);
    try press(boot, &menu, .{ .cancel = true });
    try t.expect(menu.phase == .hero_name and menu.s2_name.draft.len == 0);
    try press(boot, &menu, .{ .text = "NOT A KEY" });
    try t.expect(menu.s2_name.draft.len == 0);
    try press(boot, &menu, .{ .shortcut = true });
    try press(boot, &menu, .{ .confirm = true });
    try t.expect(menu.s2_prompt == .board and menu.s2_name.draft.len == 0 and std.mem.indexOf(u8, menu.message, "random-name") != null);
    try press(boot, &menu, .{ .down = true }); // actual wrap from END to F
    try press(boot, &menu, .{ .confirm = true });
    try press(boot, &menu, .{ .shortcut = true });
    try press(boot, &menu, .{ .confirm = true });
    try t.expect(menu.s2_prompt == .confirm_name and menu.yes);
    try press(boot, &menu, .{ .down = true });
    try press(boot, &menu, .{ .confirm = true }); // Edit retains draft and reopens at (0,0)
    try t.expect(menu.s2_prompt == .board and menu.s2_name.position.col == 0 and menu.s2_name.position.row == 0);
    try t.expectEqualStrings("F", menu.heroName());
    try press(boot, &menu, .{ .confirm = true });
    try press(boot, &menu, .{ .shortcut = true });
    try press(boot, &menu, .{ .confirm = true });
    try press(boot, &menu, .{ .confirm = true }); // use FA
    try t.expect(menu.s2_prompt == .import_save and !menu.yes);
    try press(boot, &menu, .{ .up = true }); // import YES
    try press(boot, &menu, .{ .confirm = true });
    try t.expect(menu.phase == .hero_name and menu.yes and menu.message.len != 0 and boot.hero_name_override == null);
    try still(boot, &menu, .{});
    const accepted = try boot.tickTitle(&menu, .{ .cancel = true }); // native import Cancel selects No
    var state = (accepted.opening orelse return error.MissingNamedOpening).*;
    defer state.releaseRestoredSave();
    state.bind();
    try currentName(&state, 1, "port_choice", "FA");
    const v = &state.s2_vm.?;
    for (0..1280) |_| {
        if (v.level_hold != null) break;
        _ = try state.advanceSimulation(.{});
    }
    try t.expectEqualStrings("va01_room_1", v.current_room.?.room_id);
    try t.expect(v.level_hold == @as(?anyerror, error.UnboundS2FieldDraws));
    for (&v.fibers) |*f| if (f.active and f.event_index == 10 and f.pc == 13 and f.peekByte(13) == 0x73) {
        try t.expectError(error.GameBusy, v.checkpoint(v.current_room.?.room_id));
        try t.expect(state.s2_random.status == .missing_title_return and state.s2_random.entry == null and !state.s2_random.unsaved());
        try t.expect(state.combat.ownedMember(0).level == 1 and state.combat.ownedMember(0).member.hp == 24);
        try currentName(&state, 1, "port_choice", "FA");
        return;
    };
    return error.MissingNamedColdLevelHold;
}
