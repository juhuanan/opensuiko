//! One continued resident attempt. The immutable program/area/material data
//! is retail; the two-party formation, two field-bank priors, audio owner,
//! original-layout RAM and RNG input are explicitly controlled test state.
const std = @import("std");
const battle = @import("battle");
const Resident = @import("s2_research/root.zig").resident_list;
const phase = Resident.loss_phase;
const xp = phase.io;
const slots = phase.party;
const expect = std.testing.expect;
const eq = std.testing.expectEqual;
const err = std.testing.expectError;
const same = std.meta.eql;

pub const Observer = struct {
    context: *anyopaque,
    inspect: ?*const fn (*anyopaque, phase.frames.Request) anyerror!void = null,
    materials: ?*const fn (*anyopaque, *Resident, *const phase.Handoff, phase.frames.Request) anyerror!void = null,
};
pub const Inputs = struct {
    observer: ?Observer = null,
    all: []const u8,
    directory: [2]xp.Area,

    pub fn fromOriginal(a: std.mem.Allocator, all: []const u8, exe: []const u8, files: std.Io.Dir) !Inputs {
        const Evidence = struct { path: []const u8, digest: []const u8, pair: xp.Pair, lba: u32, descriptor: u32 };
        const source = [_]Evidence{
            .{ .path = "areas/VB17.BIN", .digest = "806a0dafbb8c13bbdac71344e4c1b54d9f10b93ccee918e50760764ffbf2e511", .pair = .{ .region = 1, .area = 16 }, .lba = 59445, .descriptor = 0x800e8674 },
            .{ .path = "areas/VC02.BIN", .digest = "dd6f151032d193ddec926b0ce9871c676b2513a0fba71823309b198971e058c2", .pair = .{ .region = 2, .area = 1 }, .lba = 62142, .descriptor = 0x800e87ec },
        };
        var result: Inputs = .{ .all = all, .directory = undefined };
        for (source, &result.directory) |e, *row| {
            const raw = try files.readFileAlloc(std.testing.io, e.path, a, .limited(1024 * 1024));
            var digest: [32]u8 = undefined;
            std.crypto.hash.sha2.Sha256.hash(raw, &digest, .{});
            try std.testing.expectEqualStrings(e.digest, &std.fmt.bytesToHex(digest, .lower));
            row.* = try xp.Area.fromOriginal(e.pair, exe, .{ .lba = e.lba, .bytes = @intCast(raw.len) });
            try eq(e.descriptor, row.descriptor);
        }
        const base = std.mem.readInt(u32, exe[24..28], .little) - 2048;
        // Outer post-before-interpolation; minus-one main; draw-record flag,
        // not visibility; physical KO writes then the two unowned GPU moves.
        for ([_][2]u32{
            .{ 0x8006d87c, 0x0c023c47 }, .{ 0x8008f20c, 0x24050002 }, .{ 0x8008f308, 0x00620018 }, .{ 0x8008f374, 0xa462122e },
            .{ 0x800bc13c, 0xa482034a }, .{ 0x800bc180, 0xa0400000 }, .{ 0x800bc1bc, 0xac602178 }, .{ 0x800cfc0c, 0xa2220000 },
            .{ 0x800d03ec, 0xac62001c }, .{ 0x800d000c, 0x92020000 }, .{ 0x800bb4d8, 0x0c02eed8 }, .{ 0x800bbc84, 0x0c01cbf4 },
            .{ 0x800bbc98, 0xa062002c }, .{ 0x800bbca4, 0xa4400032 }, .{ 0x8006d904, 0xac8200e0 }, .{ 0x8006d954, 0x0c035bc2 },
            .{ 0x8008eaec, 0x24050240 }, .{ 0x8008eaf8, 0x24060100 }, .{ 0x8008eb0c, 0x8c4300e0 }, .{ 0x8008eb10, 0x240200c0 },
            .{ 0x8008eb2c, 0xa7a20012 }, .{ 0x8008eb34, 0x24050300 }, .{ 0x8008eb40, 0x24020080 }, .{ 0x8008eb50, 0xa7a30010 },
            .{ 0x800bb4e0, 0x0c023ab9 }, .{ 0x8008eb28, 0x0c035c9d }, .{ 0x8008eb4c, 0x0c035c9d },
        }) |r| try eq(r[1], std.mem.readInt(u32, exe[r[0] - base ..][0..4], .little));
        return result;
    }
};

pub fn verify(r: *Resident, bag: anytype, input: *const Inputs, vb: bool) !void {
    const all = input.all;
    const dir = &input.directory;
    const b = try phase.Handoff.forAttempt(r);
    const n = &r.continuation.?;
    const l = &r.loss.?;
    const q = r.source;
    const end = r.ordinal + 1;
    const first_draw = r.draws.cursor;
    const first_word = r.draws.bios_state.?;
    const people = q.people;
    const opponents = q.enemies;
    const actions = r.traces;
    const old_uses = q.uses;
    const music_service: u8 = 0;
    const cd: u8 = 0;
    var sound = xp.Music{ .binding = b, .service = &music_service, .prior = .unbound };
    var field = xp.Field{ .binding = b, .reader = &cd, .directory = dir, .current_bank = if (vb) 0 else 1, .banks = .{ .unbound, .unbound } };
    field.banks[field.current_bank] = .{ .loaded = &dir[field.current_bank] };
    var h: phase.Handoff = .{ .music = &sound, .field = &field };
    try err(error.UnboundS2LossAudio, r.continueDefeatWith(end, &h));
    sound.prior = if (vb) .portable_fresh else .{ .native_disabled = 0 };
    try err(error.UnboundS2LossFieldBank, r.continueDefeatWith(end, &h));
    try expect(h.anchor == null and sound.anchor == null and l.freed == null and q.count == 2 and r.draws.cursor == first_draw);
    // These are the actual two banks of this *controlled* portable visit.
    // VB17 has VC02 resident in the other slot. VC02 explicitly has no
    // other bank. Neither is an inference about a natural campaign route.
    field.banks[field.current_bank ^ 1] = if (vb) .{ .loaded = &dir[1] } else .empty;
    try r.continueDefeatWith(end, &h);
    try expect(r.stage == .loss_fading and h.callback == 0x800bc118 and h.phase == .callback and r.delay == 70 and l.freed_nodes == 2 and q.count == 0);
    try expect(h.fade.remaining == 69 and h.fade.submissions == 1 and h.fade.layer.?.frame == end and h.fade.layer.?.rgb[0] == 0);
    if (vb) {
        try expect(sound.observed.? == .no_sequence_portable and field.observed.? == .issued);
        try eq(dir[1], field.pending.?.area);
        try expect(field.pending.?.directory_row == &dir[1]);
    } else try expect(sound.observed.?.disabled_native == 0 and field.observed.?.empty == 0 and field.pending == null);
    var fake = h;
    try err(error.StaleS2ResidentFrame, r.advanceDefeat(end + 1, &fake));
    try err(error.StaleS2ResidentFrame, r.advanceDefeat(end + 2, &h));
    try err(error.StaleS2ResidentFrame, r.advance(end + 1));
    const real_rem = h.fade.remaining;
    h.fade.remaining -= 1;
    try err(error.StaleS2LossFade, r.advanceDefeat(end + 1, &h));
    h.fade.remaining = real_rem;
    try expect(r.ordinal == end and r.draws.cursor == if (vb) @as(usize, 160) else 95);

    const rc = @as(usize, q.n) + q.m;
    try eq(rc, h.lighting.items().len);
    for (h.lighting.items(), 0..) |record, i| {
        try expect(record.control0 == 1 and record.actor == &r.runtime.actors[i] and record.row == &r.view.rows[i]);
        if (i < q.n) try expect(record.sprite.sequence == 3 and record.sprite.piece == if (q.people[i].cid == 1) @as(u8, 23) else 24);
    }

    const hp0 = @as(usize, 0x886e) + 36 * @as(usize, q.people[0].cid) + 4;
    const hp1 = @as(usize, 0x886e) + 36 * @as(usize, q.people[1].cid) + 4;
    // Borrowed image, never serialized: original BOOT material at its real
    // address. Explicitly set the current physical party map of this visit,
    // with holes in one witness (formation position is a *different* field).
    var image: [0x94fc]u8 = @splat(0);
    @memcpy(image[0x80f4..][0..all.len], all);
    const map: [2]u8 = if (vb) .{ 0, 1 } else .{ 1, 4 };
    var participants: [2]slots.Participant = undefined;
    for (q.people[0..2], map, &participants) |p, slot, *dst| {
        image[0x9465 + @as(usize, slot)] = p.cid;
        dst.* = .{ .cid = p.cid, .slot = slot, .max_hp = p.max_hp };
    }
    // Resource account is unchanged by defeat; no placeholder award call.
    std.mem.writeInt(u32, image[0x94f8..0x94fc], 200, .little);
    image[0x9490 + @as(usize, map[1])] = 3;
    std.mem.writeInt(u16, image[0x9496 + 2 * @as(usize, map[1]) ..][0..2], 150, .little);
    const before = image;
    var w: slots.Writeback = .{};
    try w.bind(try phase.Handoff.stamp(r), &image, &h.compact_ko, participants);

    for (1..71) |raw| {
        const i: u32 = @intCast(raw);
        const old_level = h.fade.level;
        try r.advanceDefeat(end + i, &h);
        try eq(end + i, r.ordinal);
        try eq(end + i, h.fade.layer.?.frame);
        try eq([3]u8{ old_level, old_level, old_level }, h.fade.layer.?.rgb);
        try eq(@as(i16, 70) - @as(i16, @intCast(raw)), r.delay);
        try eq(@as(u32, i + 1), h.fade.submissions);
        const expected: u8 = if (i >= 69) 255 else @intCast(i * 255 / 70);
        try eq(expected, h.fade.level);
        try expect(h.fade.layer.?.blend == 2 and h.fade.layer.?.slot == 0 and same(h.fade.layer.?.edges, [4]i16{ -160, -120, 160, 120 }));
        for (h.lighting.items(), 0..) |record, j| {
            try expect(record.control0 == @intFromBool(i < 69) and record.row.flags & 2 != 0);
            try expect(record.sprite.position_q12[0] == r.runtime.actors[j].position_q12[0] and record.sprite.frame == r.runtime.actors[j].frame);
        }
        try expect(r.stage == .loss_fading and h.callback == 0x800bc118 and h.returned_zero == null and h.release == null and !w.used and h.compact_ko[0] == 0);
    }
    try expect(h.fade.remaining == 0 and h.fade.layer.?.rgb[0] == 255 and h.light_clear == end + 69 and h.cleared_rows == rc);
    const completed = r.ordinal;
    const tail_count = r.effects.passes;
    const phase71 = end + 71;
    try err(error.StaleS2ResidentFrame, r.finishDefeatCallback(phase71, &h, &w));
    try r.advanceDefeat(phase71, &h);
    try expect(r.stage == .loss_cleanup and h.phase == .sound17 and h.callback == null and h.returned_zero == phase71 and r.delay == -1);
    try expect(r.ordinal == completed and r.effects.passes == tail_count and h.fade.submissions == 71 and h.lighting.captured_at == completed);
    const stopped = r.draws.*;
    try err(error.StaleS2ResidentFrame, r.advanceDefeat(phase71, &h));
    if (vb) {
        // Knowing there was no music in channel 1 does not prove command
        // 17 can release every audio service or SPU transfer. Stay suspended.
        try err(error.UnboundS2LossAudioRelease, r.finishDefeatCallback(phase71, &h, &w));
        try expect(sound.observed_release == null and h.phase == .sound17 and !w.used);
        sound.release_prior = .portable_no_owners;
    }
    try err(error.UnboundS2LossPartyMemory, r.finishDefeatCallback(phase71, &h, null));
    try expect(h.phase == .party_write and h.release != null and same(h.display_rgb.?, [3]u8{ 8, 8, 8 }) and !w.used);
    try expect(std.mem.eql(u8, &image, &before));
    const last_slot = @as(usize, map[1]);
    image[0x9490 + last_slot] ^= 1;
    try err(error.StaleS2LossPartyMemory, r.finishDefeatCallback(phase71, &h, &w));
    try expect(!w.used and same(h.compact_ko, [2]u8{ 0, 0 }) and image[hp0] == before[hp0]);
    image[0x9490 + last_slot] ^= 1;
    try err(error.StaleS2LossPhase, h.pendingFrame(r, phase71));
    try r.finishDefeatCallback(phase71, &h, &w);
    const capture = try h.pendingFrame(r, phase71);
    try eq(completed, capture.previous_submission);
    if (input.observer) |o| {
        if (o.inspect) |inspect| try inspect(o.context, capture);
        if (o.materials) |materials| try materials(o.context, r, &h, capture);
    }
    try expect(capture.attempt == @as(*const anyopaque, @ptrCast(r)) and capture.handoff == @as(*const anyopaque, @ptrCast(&h)));
    try err(error.StaleS2LossPhase, h.pendingFrame(r, phase71 - 1));
    try expect(w.used and h.phase == .frame_capture and same(h.saved.?.physical_slots, map) and h.saved.?.frame == phase71 and same(h.compact_ko, [2]u8{ 1, 1 }));
    var expected = before;
    @memset(expected[hp0..][0..2], 0);
    @memset(expected[hp1..][0..2], 0);
    for (map) |slot| {
        expected[0x9490 + @as(usize, slot)] = 0;
        @memset(expected[0x9496 + 2 * @as(usize, slot) ..][0..2], 0);
    }
    try std.testing.expectEqualSlices(u8, &expected, &image);
    try err(error.UnboundS2LossFrameCapture, r.finishDefeatCallback(phase71, &h, &w));
    try err(error.StaleS2ResidentFrame, r.advance(phase71));
    try expect(r.ordinal == completed and h.fade.submissions == 71 and same(stopped, r.draws.*) and r.effects.passes == tail_count);
    try expect(q.phase == .disposed and try q.disposition() == .no_party_control and q.count == 0);
    try expect(same(actions, r.traces) and same(old_uses, q.uses) and same(bag, n.saved.bag.*));
    for (people[0..q.n], q.people[0..q.n]) |a, z| try expect(same(a, z));
    for (opponents[0..q.m], q.enemies[0..q.m]) |a, z| try expect(same(a, z));
    var word = first_word;
    for (first_draw..r.draws.cursor) |_| word = word *% 0x41c64e6d +% 12345;
    try eq(word, r.draws.bios_state.?);
    try eq(if (vb) @as(usize, 167) else 99, r.draws.cursor);
    try eq(if (vb) @as(u32, 0xa3b30fc6) else 0x3e31f5e9, word);
    std.debug.print("BC118 {s}: loss request {d}, {d} source-bound lighting flags cleared {d}, black posthook {d}, zero return {d}; BBB60 physical {any}, HP 0/0; idle stream {d}:{x}->{d}:{x}. Held at original 8EAE4, no reward/game-over/field.\n", .{ if (vb) @as([]const u8, "VB17") else "VC02", end, rc, h.light_clear.?, h.fade.layer.?.frame, phase71, map, first_draw, first_word, r.draws.cursor, word });
}
