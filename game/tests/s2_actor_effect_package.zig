//! Retail VA14 source-backed effect lifecycle through a normal Boot and
//! Journey. The room and preceding actor/flag boundary are controlled; this
//! does not claim the preceding VA14 cutscene or PS1 sprite timing is replayed.
const std = @import("std");
const boot_host = @import("journey_boot");
const content = @import("journey_content");
const stage_test = @import("s2_journey_module_stage.zig");
const t = std.testing;
const a = t.allocator;
const io = t.io;
const current_key = "SUIKODEN_TEST_S2_ACTOR_EFFECT";
const previous_key = "SUIKODEN_TEST_S2_ACTOR_EFFECT_OLD";
const id = "va14_room_0";
const slot = 9;
const event = 4;
const art_dir = "field";
const filename = "s2_actor_effects.png";
const atlas = art_dir ++ "/" ++ filename;

fn admit(state: anytype) !void {
    try t.expectEqualStrings("va01_room_0", state.s2_vm.?.current_room.?.room_id);
    try t.expect(state.field_state.x == 392 and state.field_state.y == 304);
    const ix = state.package.roomIndex(id) orelse return error.MissingVA14EffectRoom;
    // Actual native VA14 default. There is no claimed cross-area gameplay here.
    try t.expect(state.package.rooms[ix].canStand(344, 760));
    state.field_state.enterRoom(ix, .{ .x = 344, .y = 760 });
    const vm = &state.s2_vm.?;
    vm.enterRoomAt(id, .{
        .entry_view = state.s2FollowView(),
        .actor_port = .{ .hero = &state.field_state, .package = state.package },
        .hero_x = 344,
        .hero_y = 760,
        .hero_facing = state.field_state.facing,
    });
    const room = vm.current_room.?;
    try t.expect(room.region == 0 and room.area == 13 and room.scene_index == 0);
    const source = room.events[event];
    try t.expect(source.trigger_mask == 0x80);
    try t.expectEqualStrings("0604ff", source.predicate_hex);
    try t.expectEqualStrings("48010906490f4800092504fffefffe", source.script_hex);
    const prior = room.events[0].script_hex;
    try t.expectEqualStrings("02092522", prior[25 * 2 ..][0..8]); // A02 slot 9 at (296,272)
    try t.expectEqualStrings("0009", prior[73 * 2 ..][0..4]); // A00 shows slot 9
    try t.expectEqualStrings("2404", prior[562 * 2 ..][0..4]); // later sets e4's trigger bit
    const npc = &vm.actors[slot];
    try t.expect(npc.present and npc.char_id == 153 and !npc.visible);
    // These are explicit authored states from e0, not a simulation of e0's
    // intervening paths. Room entry owns the actual resident type/id lease.
    npc.x = 296;
    npc.y = 272;
    npc.visible = true;
    vm.local_flags = 0x04;
}

fn running(vm: anytype) ?usize {
    for (vm.fibers, 0..) |f, i| if (f.active and f.event_index == event) return i;
    return null;
}

test "VA14 e4 attaches actual preset 6, waits and closes only its own actor effect" {
    try stage_test.withBootInput(current_key, current);
}

fn current(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    state.bind();
    try admit(&state);
    const vm = &state.s2_vm.?;
    const visit = vm.room_visit;
    const empty = vm.effects[slot]; // exact clean resident slot
    try t.expect(empty.handle == null and empty.playback == null);
    try t.expect((try vm.effectPart(slot, 0)) == null and running(vm) == null);

    _ = try state.advanceSimulation(.{});
    const fi = running(vm) orelse return error.MissingVA14EffectTrigger;
    try t.expect(vm.fibers[fi].pc == 0 and vm.effects[slot].handle == null);
    try t.expect((try vm.effectPart(slot, 0)) == null); // issue is not attach
    _ = try state.advanceSimulation(.{});
    const handle = vm.effects[slot].handle orelse return error.MissingVA14EffectHandle;
    try t.expect(handle.preset == 6 and handle.issued != 0 and handle.key.slot == slot and handle.key.visit == visit);
    try t.expect(vm.fibers[fi].pc == 4 and vm.local_flags & 0x04 != 0);
    const play = vm.effects[slot].playback orelse return error.MissingVA14EffectClock;
    try t.expect(play.issued == handle.issued and play.frame == 0 and play.piece == 19 and play.remaining == 4 and play.passes == 1);
    // Original preset 6 begins with a 5-tick 32x16 piece at (-16,-12);
    // VA14's actor (296,272) and 97FD0's -52 give (280,208), not the
    // actor sprite's top edge. Reading twice is not an animation callback.
    const first = (try vm.effectPart(slot, 0)) orelse return error.MissingVA14EffectPose;
    try t.expect(first.x == 280 and first.y == 208 and first.width == 32 and first.height == 16 and first.ground_y == 272);
    try t.expect(first.rect.x == 32 and first.rect.y == 48 and first.rect.w == 32 and first.rect.h == 16 and first.additive == null);
    try t.expect(std.meta.eql(first, (try vm.effectPart(slot, 0)).?) and vm.effects[slot].playback.?.passes == 1);

    // Isolate save admission without changing the live Journey. No fiber,
    // cutscene controls, or program queue is responsible for the rejection.
    var quiet = vm.*;
    try t.expectError(error.StaleS2EffectOwner, quiet.effectPart(slot, 0));
    quiet.fibers = @splat(.{});
    quiet.controls_locked = false;
    try t.expectError(error.GameBusy, quiet.checkpoint(id));
    quiet.effects[slot] = empty;
    _ = try quiet.checkpoint(id);

    var saw_draw = false;
    var saw_close = false;
    var age: usize = 0;
    var saw_tail = false;
    for (0..96) |_| {
        const f = &vm.fibers[fi];
        if (vm.effects[slot].handle) |live| {
            try t.expect(live.issued == handle.issued and std.meta.eql(live.key, handle.key) and live.preset == 6);
            try t.expect(vm.local_flags & 0x04 != 0 and !saw_close);
            if (try vm.effectPart(slot, 0)) |part| {
                try t.expect(part.width > 0 and part.height > 0 and part.rect.w > 0 and part.rect.h > 0);
                saw_draw = true; // the source-backed logical part, not screenshot parity
            }
        } else {
            try t.expect(f.pc >= 9 and age >= 16);
            saw_close = true;
            try t.expect((try vm.effectPart(slot, 0)) == null);
        }
        if (vm.local_flags & 0x04 == 0) {
            try t.expect(saw_close and !f.active and f.pc == 13);
            saw_tail = true;
            break;
        }
        _ = try state.advanceSimulation(.{});
        age += 1;
        try t.expect(vm.room_visit == visit and vm.actors[slot].char_id == 153);
    }
    try t.expect(saw_draw and saw_close and saw_tail);
    for (0..3) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(running(vm) == null and vm.effects[slot].handle == null and vm.effects[slot].playback == null);
    }
}

test "genuine older VA14 event bytes neither require nor fabricate A48 art or an actor handle" {
    try stage_test.withBootInput(previous_key, previous);
}
fn previous(_: std.process.Init, boot: *boot_host.Boot) !void {
    var state = try boot.newState();
    state.bind();
    try admit(&state);
    const vm = &state.s2_vm.?;
    try t.expect(vm.packet.actor_effects == null);
    for (0..96) |_| {
        _ = try state.advanceSimulation(.{});
        try t.expect(vm.effects[slot].handle == null and vm.effects[slot].playback == null);
        try t.expect((try vm.effectPart(slot, 0)) == null);
        if (vm.local_flags & 0x04 == 0) return;
    }
    return error.MissingVA14LegacyTail;
}

fn reject(dir: std.Io.Dir, expected: anyerror) !void {
    var diagnostic: content.Diagnostic = .{};
    if (content.Bundle.loadNative(a, io, dir, &diagnostic)) |value| {
        var bundle = value;
        defer bundle.deinit();
        return error.AcceptedInvalidS2ActorEffectAtlas;
    } else |actual| {
        try t.expectEqual(expected, actual);
        try t.expectEqualStrings(atlas, diagnostic.path);
    }
}

test "claimed A48 atlas cannot be missing or replaced" {
    var real = try stage_test.openInput(current_key);
    defer real.close(io);
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try stage_test.linkOthers(real, tmp.dir, art_dir);
    var source = try real.openDir(io, art_dir, .{ .iterate = true });
    defer source.close(io);
    var dest = try tmp.dir.createDirPathOpen(io, art_dir, .{});
    defer dest.close(io);
    try stage_test.linkOthers(source, dest, filename);
    try reject(tmp.dir, error.FileNotFound);
    const art = try source.readFileAlloc(io, filename, a, .limited(1024 * 1024));
    defer a.free(art);
    try t.expect(art.len > 8);
    art[art.len - 1] ^= 1;
    try dest.writeFile(io, .{ .sub_path = filename, .data = art });
    try reject(tmp.dir, error.InvalidS2ActorEffectAtlas);
}
