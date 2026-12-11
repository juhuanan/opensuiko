//! Cross-area tests for the native status bank; none of these status writes
//! grants an actor, advances a recruitment scene, or unlocks a headquarters.
const std = @import("std");
const battle = @import("battle");
const journey = @import("journey");
const host = @import("journey_boot");
const content = @import("journey_content");
const runtime = @import("s2_event_runtime");
const zon = @import("zon_load");
const a = std.testing.allocator;
const io = std.testing.io;

fn env(key: []const u8) ![]u8 {
    return std.testing.environ.getAlloc(a, key) catch |err| switch (err) {
        error.EnvironmentVariableMissing => error.SkipZigTest,
        else => err,
    };
}

fn physicalWord(data: []const u8, offset: usize) !u32 {
    if (offset > data.len or data.len - offset < 4) return error.InvalidArea;
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}
fn at(data: []const u8, base: usize, p: usize) !usize {
    const ptr = try physicalWord(data, p);
    if (ptr < base or ptr - base >= data.len) return error.InvalidArea;
    return ptr - base;
}
// Resolve the original scene and event pointer; don't search for similar bytes.
fn witness(dir: std.Io.Dir, file: []const u8, scene: u8, event: u16, predicate: bool, pc: usize, expected: []const u8) !void {
    const b = try dir.readFileAlloc(io, file, a, .limited(4 * 1024 * 1024));
    defer a.free(b);
    const h = try physicalWord(b, 0);
    const base = for ([_]usize{ 0x8015dc50, 0x8010dc50 }) |v| {
        if (h >= v and h - v < b.len) break v;
    } else return error.InvalidArea;
    const models = try at(b, base, h - base);
    const sc = try at(b, base, models) + @as(usize, scene) * 24;
    if (scene >= try physicalWord(b, h - base + 4) or sc + 24 > b.len or event >= std.mem.readInt(u16, b[sc + 10 ..][0..2], .little)) return error.InvalidArea;
    const rows = try at(b, base, sc + 20);
    const start = try at(b, base, rows + 12 * @as(usize, event) + @as(usize, if (predicate) 4 else 8));
    const pos = start + pc;
    if (pos > b.len or expected.len > b.len - pos) return error.InvalidArea;
    try std.testing.expectEqualSlices(u8, expected, b[pos..][0..expected.len]);
}

test "campaign state: original event pointers, status writers, queries and removals" {
    const path = try env("SUIKODEN_TEST_S2_AREA_DIR");
    defer a.free(path);
    var d = try std.Io.Dir.cwd().openDir(io, path, .{});
    defer d.close(io);
    try witness(d, "VD02.BIN", 0, 61, false, 0, &.{ 0x54, 64, 30 });
    try witness(d, "VE07.BIN", 0, 83, false, 0, &.{ 0x54, 115, 30 });
    try witness(d, "VG17.BIN", 0, 27, false, 485, &.{ 0x54, 93, 31 });
    try witness(d, "VK05.BIN", 0, 13, false, 32, &.{ 0x54, 92, 35 });
    try witness(d, "VC09.BIN", 0, 74, true, 6, &.{ 0x17, 93, 2 });
    try witness(d, "VC09.BIN", 0, 75, true, 6, &.{ 0x18, 93, 2 });
    try witness(d, "VB12.BIN", 2, 11, false, 0, &.{ 0x3e, 0, 80 });
    try witness(d, "VC21.BIN", 0, 111, false, 23, &.{0x71});
}

const Slice = struct {
    events: [1]runtime.EventEntry = .{.{ .trigger_mask = 2, .predicate_hex = "00ff", .script_hex = "fffe" }},
    room: [1]runtime.RoomEvents = .{.{ .room_id = "", .area_id = "test", .region = 0, .area = 0, .scene_index = 0, .actors = &.{}, .events = &.{} }},
    packet: runtime.Packet = .{ .schema = runtime.schema_id, .rooms = &.{} },
    fn attach(self: *@This(), s: *journey.State) void {
        self.room[0].room_id = s.package.rooms[s.field_state.room].id;
        self.room[0].events = &self.events;
        self.packet.rooms = &self.room;
        // This synthetic packet has no native program registry. Keep the
        // real driver bound to the real package, not to this test slice.
        s.s2_program_stage = null;
        s.s2_vm.?.packet = &self.packet;
    }
    // VC09 events 74/75 are otherwise identical at this condition.
    // Re-run their complete native predicates, with only the post-admission
    // script replaced by an observable test flag. Do not force a recruit.
    fn condition(self: *@This(), s: *journey.State, pred: []const u8) bool {
        const saved = self.events[0];
        defer self.events[0] = saved;
        self.events[0] = .{ .trigger_mask = 1, .predicate_hex = pred, .script_hex = "092704fffe" };
        const vm = &s.s2_vm.?;
        const before = vm.story[0x27];
        defer vm.story[0x27] = before;
        const input: runtime.TickInput = .{ .hero_x = s.field_state.x, .hero_y = s.field_state.y, .hero_facing = s.field_state.facing, .party_slots = runtime.activePartySlots(&s.combat) };
        vm.enterRoomAt(self.room[0].room_id, input);
        vm.story[0x27] = 1;
        vm.local_flags = 1;
        vm.tick(input);
        return vm.story[0x27] & 4 != 0;
    }
    fn run(self: *@This(), s: *journey.State, script: []const u8) void {
        self.events[0].script_hex = script;
        s.s2_vm.?.enterRoomAt(self.room[0].room_id, .{ .hero_x = s.field_state.x, .hero_y = s.field_state.y, .hero_facing = s.field_state.facing, .party_slots = runtime.activePartySlots(&s.combat) });
    }
};

fn expectCurrentName(vm: *const runtime.State, cid: u16, origin: []const u8, name: []const u8) !void {
    const sample = vm.currentName(cid) orelse return error.MissingS2CurrentName;
    try std.testing.expectEqualStrings(origin, @tagName(sample.origin));
    try std.testing.expectEqualStrings(name, sample.text.slice());
}

fn savedNameRoundTrip(boot: *host.Boot, _: std.Io.Dir, _: bool) !void {
    const claimed = boot.bundle.s2_initial_party orelse return error.MissingS2NameCopy;
    if (claimed.name_copy == null) return error.MissingS2NameCopy;
    var legacy = claimed.*;
    legacy.name_copy = null;
    legacy.title_name_input = null; // the older real packet has neither name capability
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();

    // Actual new-game/portable save owners; the no-op room event slice below
    // is diagnostic isolation of a savable boundary, not campaign traversal.
    boot.state = try boot.newStateNamed("Asno");
    const state = &boot.state;
    state.bind();
    var diagnostic: Slice = .{};
    diagnostic.attach(state);
    diagnostic.run(state, "fffe");
    const vm = &state.s2_vm.?;
    try expectCurrentName(vm, 1, "port_choice", "Asno");
    try expectCurrentName(vm, 153, "port_choice", "Asno");
    try expectCurrentName(vm, 80, "cold_table", "Jowy");
    if (claimed.random_origin != null) try std.testing.expect(state.s2_random.status == .missing_title_return and !state.s2_random.unsaved());
    const asno = try journey.Snapshot.capture(state.*);
    try journey.save(io, a, temp.dir, state.*);
    const bytes = try temp.dir.readFileAlloc(io, journey.filename, a, .limited(256 * 1024));
    defer a.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "name_copy") == null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "current_names") == null);

    // The serialized field doesn't gain a seed or phase merely because its
    // immutable title program is known. No native random cursor is on card.
    try std.testing.expect(std.mem.indexOf(u8, bytes, "random_origin") == null);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "s2_random") == null);
    var controlled: host.LevelDraws = .{ .bios_state = 17 };
    var prior = try state.s2_random.diagnostic(vm, vm.room_visit, &controlled);
    _ = try prior.next();

    // Validate a different destination name through the same Snapshot owner;
    // the subsequent real restore must get Asno from disk, not the destination.
    var different = asno;
    try std.testing.expectEqualStrings("hero", different.party[0].id);
    different.party[0].name = "Other";
    try different.apply(state);
    try expectCurrentName(vm, 1, "port_saved", "Other");
    try journey.restore(io, a, temp.dir, state);
    try std.testing.expect(state.s2_random.status == .no_origin_after_restore and !state.s2_random.unsaved() and state.s2_random.entry == null);
    try std.testing.expectError(error.StaleS2FieldDraws, state.s2_random.commit(vm, vm.room_visit, &prior));
    try std.testing.expect(controlled.cursor == 0 and controlled.bios_state == 17);
    try expectCurrentName(vm, 1, "port_saved", "Asno");
    try std.testing.expect(vm.currentName(153) == null);
    try std.testing.expect(vm.currentName(80) == null);

    // Source-compatible older package: same normal Boot path and real save
    // but no NAME claim. Neither New Game nor restore can mint current names.
    boot.bundle.s2_initial_party = &legacy;
    defer boot.bundle.s2_initial_party = claimed;
    state.releaseRestoredSave();
    state.* = try boot.newStateNamed("Legacy");
    state.bind();
    diagnostic.attach(state);
    diagnostic.run(state, "fffe");
    try std.testing.expect(state.s2_vm.?.currentName(1) == null);
    try journey.restore(io, a, temp.dir, state);
    try std.testing.expectEqualStrings("Asno", state.combat.progress.party.at(0).name);
    try std.testing.expect(state.s2_vm.?.currentName(1) == null);
    try std.testing.expect(state.s2_vm.?.currentName(153) == null);
    try std.testing.expect(state.s2_vm.?.currentName(80) == null);
}

fn withBootInput(path: []const u8, canonical: bool, comptime check: anytype) !void {
    const pz = try a.dupeSentinel(u8, path, 0);
    defer a.free(pz);
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var envmap = std.process.Environ.Map.init(a);
    defer envmap.deinit();
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const save_root = try temp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(save_root);
    try envmap.put("SUIKODEN_USER_DATA", save_root);
    const init: std.process.Init = .{ .minimal = .{ .environ = std.testing.environ, .args = std.mem.zeroes(std.process.Args) }, .arena = &arena, .gpa = a, .io = io, .environ_map = &envmap, .preopens = .empty };
    var diag: content.Diagnostic = .{};
    const boot = try a.create(host.Boot);
    defer a.destroy(boot);
    boot.* = try host.load(init, &.{ "suikoden-journey", pz }, false, &diag);
    defer boot.deinit();
    defer boot.state.releaseRestoredSave();
    try std.testing.expectEqual(canonical, boot.bundle.s2_retail_start_origin);
    try @call(.never_inline, check, .{ boot, temp.dir, canonical });
}

fn campaign(boot: *host.Boot, dir: std.Io.Dir, canonical: bool) !void {
    const s = &boot.state;
    s.bind();
    const vm = &s.s2_vm.?;
    try std.testing.expect(vm.currentName(1) == null); // title skipped, even for retail Boot
    try std.testing.expect(vm.currentName(153) == null);
    try std.testing.expectEqual(canonical, vm.character_status != null);
    const formed = [8]u8{ 1, 0, 0, 0, 0, 0, 0, 0 };
    try std.testing.expectEqual(formed, runtime.activePartySlots(&s.combat).?);
    var slice: Slice = .{};
    slice.attach(s);
    const has_emilia = "032701042702175d020601ff";
    const lacks_emilia = "032701042702185d020601ff";
    if (!canonical) {
        try std.testing.expect(!slice.condition(s, has_emilia));
        try std.testing.expect(!slice.condition(s, lacks_emilia));
        slice.run(s, "54731efffe");
        try std.testing.expectEqual(runtime.PartyHold.status, vm.party_hold.?);
        try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(s.*));
        try std.testing.expect(vm.character_status == null);
        return;
    }
    const cold = vm.character_status.?;
    try std.testing.expectEqual(@as(u8, 6), cold.flags[1]);
    try std.testing.expectEqual(@as(u8, 1), cold.active_slot_mask);
    for (cold.flags, 0..) |v, i| if (i != 1) try std.testing.expectEqual(@as(u8, 0), v);
    const other_flags = vm.recruit_flags;
    try std.testing.expect(!slice.condition(s, has_emilia));
    try std.testing.expect(slice.condition(s, lacks_emilia));

    // Staged command slices from the physical events above in the actual host.
    slice.run(s, "2e54401e54731e545d1f545c23fffe");
    try std.testing.expectEqual(@as(u8, 1), vm.character_status.?.flags[64]);
    try std.testing.expectEqual(@as(u8, 1), vm.character_status.?.flags[115]);
    try std.testing.expectEqual(@as(u8, 6), vm.character_status.?.flags[93]);
    try std.testing.expectEqual(@as(u8, 0x30), vm.character_status.?.flags[92]);
    try std.testing.expect(slice.condition(s, has_emilia));
    try std.testing.expect(!slice.condition(s, lacks_emilia));
    try std.testing.expect(!slice.condition(s, "17ff02ff") and !slice.condition(s, "18ff02ff"));
    // Mode,CID versus CID,mode: register never chooses a combat slot.
    slice.run(s, "2e471f31471f3254481fffFe");
    try std.testing.expectEqual(@as(u8, 49), vm.character_status.?.first_selector);
    try std.testing.expectEqual(@as(u8, 72), vm.character_status.?.second_selector);
    try std.testing.expectEqual(other_flags, vm.recruit_flags);
    try std.testing.expectEqual(formed, runtime.activePartySlots(&s.combat).?);
    try std.testing.expectEqual(@as(usize, 0), s.roster.reserveCount());
    const saved = try journey.Snapshot.capture(s.*);
    try journey.save(io, a, dir, s.*);
    const bytes = try dir.readFileAlloc(io, journey.filename, a, .limited(256 * 1024));
    defer a.free(bytes);
    try std.testing.expect(std.mem.indexOf(u8, bytes, "suikoden2-journey-save/2") != null);
    // Rebinding must not execute a room-entry write during restoration.
    slice.run(s, "2e54631fffFe");
    try std.testing.expectEqual(@as(u8, 6), vm.character_status.?.flags[99]);
    try journey.restore(io, a, dir, s);
    try std.testing.expectEqualDeep(saved.s2_events.?.character_status, vm.character_status);
    try std.testing.expect(slice.condition(s, has_emilia));
    try std.testing.expect(!slice.condition(s, lacks_emilia));
    var bad = saved;
    bad.s2_events.?.character_status.?.second_selector = 240;
    try std.testing.expectError(error.InvalidSave, bad.apply(s));
    try std.testing.expectEqualDeep(saved.s2_events.?.character_status, vm.character_status);
    bad = saved;
    bad.s2_events.?.character_status = null;
    try std.testing.expectError(error.IncompatibleS2CampaignState, bad.apply(s));

    // A legal controlled active party, not a scripted recruitment: use the
    // package's actual Jowy identity. His HP distinguishes reserve custody.
    var two = saved;
    two.party_count = 2;
    two.party[1] = two.party[0];
    two.party[1].id = "jowy";
    const pr = for (s.combat.content.party) |profile| {
        if (std.mem.eql(u8, profile.id, "jowy")) break profile;
    } else return error.MissingProfile;
    two.party[1].name = pr.name;
    two.party[1].hp = 13;
    two.levels[1] = two.levels[0];
    two.stats[1] = two.stats[0];
    two.experience[1] = two.experience[0];
    two.weapon_levels.?[1] = two.weapon_levels.?[0];
    two.formation = .{ 1, 0, 2, 3, 4, 5 };
    two.s2_events.?.character_status.?.active_slot_mask = 2;
    try two.apply(s);
    try std.testing.expectEqual([8]u8{ 80, 1, 0, 0, 0, 0, 0, 0 }, runtime.activePartySlots(&s.combat).?);
    try std.testing.expect(slice.condition(s, "175008ff")); // Jowy's real formed slot 0 currently unmarked
    slice.run(s, "2e472550fffe"); // physically mark Jowy, not backing-party index 1
    try std.testing.expectEqual(@as(u8, 3), vm.character_status.?.active_slot_mask);
    try std.testing.expect(!slice.condition(s, "175008ff"));
    slice.run(s, "2e545026fffe"); // reverse-order clear
    try std.testing.expectEqual(@as(u8, 2), vm.character_status.?.active_slot_mask);
    // An absent valid CID returns before native compaction; no fabricated join.
    slice.run(s, "3e0012fffe");
    try std.testing.expect(vm.pending_party_change == null);
    slice.run(s, "3e0050fffe"); // VB12 event 11; mode 0 removes an already present member
    try std.testing.expect(vm.pending_party_change != null);
    try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(s.*));
    s.combat.setFormation(.{ 0, 1, 2, 3, 4, 5 }); // stale request: no partial leave or mark mutation
    try std.testing.expectError(error.UnboundS2Formation, s.advanceSimulation(.{}));
    try std.testing.expectEqual(@as(usize, 0), s.roster.reserveCount());
    try std.testing.expectEqual(@as(u8, 2), vm.character_status.?.active_slot_mask);
    s.combat.setFormation(two.formation);
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(formed, runtime.activePartySlots(&s.combat).?);
    try std.testing.expectEqual(@as(u8, 1), vm.character_status.?.active_slot_mask);
    try std.testing.expectEqual(@as(usize, 1), s.roster.reserveCount());
    const survivor = s.combat.reserveMember(s.roster.reserves[0].?);
    try std.testing.expectEqualStrings("jowy", survivor.owned.member.id);
    try std.testing.expectEqual(@as(u16, 13), survivor.owned.member.hp);
    try journey.save(io, a, dir, s.*);
    try saved.apply(s);
    try journey.restore(io, a, dir, s);
    try std.testing.expectEqualStrings("jowy", s.combat.reserveMember(s.roster.reserves[0].?).owned.member.id);
    try std.testing.expectEqual(@as(u16, 13), s.combat.reserveMember(s.roster.reserves[0].?).owned.member.hp);
    two.formation = .{ 0, 1, 2, 3, 4, 5 };
    two.s2_events.?.character_status.?.active_slot_mask = 3;
    try two.apply(s);
    slice.run(s, "71fffe"); // VC21 event 111; nonhero dismissal
    _ = try s.advanceSimulation(.{});
    try std.testing.expectEqual(formed, runtime.activePartySlots(&s.combat).?);
    try std.testing.expectEqual(@as(u8, 1), vm.character_status.?.active_slot_mask);
    try std.testing.expectEqual(other_flags, vm.recruit_flags);
    const held = vm.character_status.?;
    slice.run(s, "54ff1fffFe");
    try std.testing.expectEqual(runtime.PartyHold.status, vm.party_hold.?);
    try std.testing.expectEqualDeep(held, vm.character_status.?);
    try std.testing.expectError(error.GameBusy, journey.Snapshot.capture(s.*));
    slice.run(s, "4b0250fffe");
    try std.testing.expectEqual(runtime.PartyHold.projection, vm.party_hold.?);
    try std.testing.expectEqual(@as(usize, 1), s.roster.reserveCount());
    slice.run(s, "fffe");
    var legacy = saved;
    legacy.schema = "suikoden-journey-save/43";
    legacy.s2_events = null;
    const old = try journey.encodeSnapshot(a, &legacy);
    defer a.free(old);
    try dir.writeFile(io, .{ .sub_path = journey.filename, .data = old });
    const before = vm.character_status.?;
    const prior_backup = try dir.readFileAlloc(io, journey.backup_filename, a, .limited(256 * 1024));
    defer a.free(prior_backup);
    try std.testing.expectError(error.LegacyS2SaveMissingCampaignState, journey.restore(io, a, dir, s));
    try std.testing.expectError(error.LegacyS2SaveMissingCampaignState, journey.save(io, a, dir, s.*));
    const retained = try dir.readFileAlloc(io, journey.filename, a, .limited(256 * 1024));
    defer a.free(retained);
    try std.testing.expectEqualSlices(u8, old, retained);
    // A differently shaped diagnostic /1 file is recognized from its header.
    // Do not parse/truncate it as /2 or fall back to an unrelated valid backup.
    const debug = ".{.schema=\"suikoden2-journey-save/1\",.s2_events=.{.character_status=.{}}}";
    try dir.writeFile(io, .{ .sub_path = journey.filename, .data = debug });
    try std.testing.expectError(error.IncompatibleS2CampaignState, journey.restore(io, a, dir, s));
    try std.testing.expectError(error.IncompatibleS2CampaignState, journey.save(io, a, dir, s.*));
    const retained_debug = try dir.readFileAlloc(io, journey.filename, a, .limited(256 * 1024));
    defer a.free(retained_debug);
    try std.testing.expectEqualStrings(debug, retained_debug);
    const backup_after = try dir.readFileAlloc(io, journey.backup_filename, a, .limited(256 * 1024));
    defer a.free(backup_after);
    try std.testing.expectEqualSlices(u8, prior_backup, backup_after);
    // An unreadable primary or backup may belong to another build too. Never
    // rotate one over the other, regardless of which file is valid.
    const damaged = "not a recognized journey save";
    try dir.writeFile(io, .{ .sub_path = journey.filename, .data = damaged });
    try std.testing.expectError(error.UnreadableS2Slot, journey.save(io, a, dir, s.*));
    const damaged_primary = try dir.readFileAlloc(io, journey.filename, a, .limited(256 * 1024));
    defer a.free(damaged_primary);
    try std.testing.expectEqualStrings(damaged, damaged_primary);
    const unchanged_backup = try dir.readFileAlloc(io, journey.backup_filename, a, .limited(256 * 1024));
    defer a.free(unchanged_backup);
    try std.testing.expectEqualSlices(u8, prior_backup, unchanged_backup);
    try dir.writeFile(io, .{ .sub_path = journey.filename, .data = bytes });
    try dir.writeFile(io, .{ .sub_path = journey.backup_filename, .data = damaged });
    try std.testing.expectError(error.UnreadableS2Slot, journey.save(io, a, dir, s.*));
    const unchanged_primary = try dir.readFileAlloc(io, journey.filename, a, .limited(256 * 1024));
    defer a.free(unchanged_primary);
    try std.testing.expectEqualSlices(u8, bytes, unchanged_primary);
    const damaged_backup = try dir.readFileAlloc(io, journey.backup_filename, a, .limited(256 * 1024));
    defer a.free(damaged_backup);
    try std.testing.expectEqualStrings(damaged, damaged_backup);
    try std.testing.expectEqualDeep(before, vm.character_status.?);
}

test "campaign state: real retail Boot and explicit preview use different status authority" {
    const retail = try env("SUIKODEN_TEST_S2_CAMPAIGN");
    defer a.free(retail);
    const preview = try env("SUIKODEN_TEST_S2_PREVIEW");
    defer a.free(preview);
    try withBootInput(retail, true, campaign);
    try withBootInput(preview, false, campaign);
}

test "campaign state: portable saved hero name does not restore the live name table" {
    const retail = try env("SUIKODEN_TEST_S2_NAMES");
    defer a.free(retail);
    try withBootInput(retail, true, savedNameRoundTrip);
}

test "campaign state: S1 /43 keeps strict old keys, values, hashes and rotation" {
    const fixtures = try @import("journey_fixtures.zig").Fixtures.init();
    defer fixtures.deinit();
    var members: [battle.Party.roster_capacity]battle.Member = undefined;
    var s = try fixtures.session(&members);
    // Frozen preceding /43 episode fixture, before any S2 wire members existed.
    const unmodified = try journey.Snapshot.capture(s);
    const original = try journey.encodeSnapshot(a, &unmodified);
    defer a.free(original);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(original, &digest, .{});
    try std.testing.expectEqual(@as(usize, 21589), original.len);
    try std.testing.expectEqualStrings("5cbbaf4da2766752374674867dea217320349ba89afd802950f7a34f1dd48554", &std.fmt.bytesToHex(digest, .lower));
    s.elapsed_ticks = 321;
    s.combat.progress.money = 1234;
    const snap = try journey.Snapshot.capture(s);
    const payload = try journey.encodeSnapshot(a, &snap);
    defer a.free(payload);
    try std.testing.expect(std.mem.indexOf(u8, payload, ".s2_") == null);
    const old = try zon.parseFromSlice(journey.Snapshot.S1Wire, a, payload, .{});
    defer old.deinit();
    try std.testing.expectEqualStrings("suikoden-journey-save/43", old.value.schema);
    try std.testing.expectEqual(@as(u32, 1234), old.value.money);
    try std.testing.expectEqual(@as(?u64, 321), old.value.elapsed_ticks);
    try std.testing.expectEqualDeep(snap.spell_scene_hash, old.value.spell_scene_hash);
    const reencoded = try zon.stringifyAlloc(a, old.value);
    defer a.free(reencoded);
    try std.testing.expectEqualSlices(u8, payload, reencoded);
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try journey.save(io, a, tmp.dir, s);
    s.combat.progress.money += 1;
    try journey.save(io, a, tmp.dir, s);
    const prior = try tmp.dir.readFileAlloc(io, journey.backup_filename, a, .limited(256 * 1024));
    defer a.free(prior);
    try std.testing.expectEqualSlices(u8, payload, prior);
}

test "campaign state: missing guest, unknown, split and back-row compaction never guess" {
    try std.testing.expectError(error.UnboundS2Formation, runtime.removalSlots(.{ .before = .{ 1, 80, 3, 2, 0, 0, 0, 0 }, .operation = .{ .leave = 80 } }));
    try std.testing.expectError(error.UnboundS2Formation, runtime.removalSlots(.{ .before = .{ 1, 2, 0, 0, 0, 0, 18, 0 }, .operation = .dismiss_non_hero }));
    try std.testing.expectError(error.UnboundS2Formation, runtime.removalSlots(.{ .before = .{ 1, 200, 0, 0, 0, 0, 0, 0 }, .operation = .compact }));
    try std.testing.expectError(error.UnboundS2Formation, runtime.removalSlots(.{ .before = .{ 1, 1, 0, 0, 0, 0, 0, 0 }, .operation = .compact }));
    try std.testing.expectError(error.UnboundS2Formation, runtime.removalSlots(.{ .before = .{ 1, 0, 0, 0, 0, 0, 0, 0 }, .operation = .{ .leave = 1 } }));
    try std.testing.expectEqual([8]u8{ 1, 80, 3, 0, 0, 0, 0, 0 }, try runtime.removalSlots(.{ .before = .{ 1, 80, 3, 2, 0, 0, 0, 0 }, .operation = .{ .leave = 2 } }));
}
