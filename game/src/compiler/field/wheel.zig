//! Kouan wheel media loading, actor setup, and scene lowering.

const std = @import("std");
const zon_load = @import("zon_load");
const catalog_reader = @import("../catalog.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const room_art = @import("../room_art_compose.zig");
const wire = @import("../field_wire.zig");
const object = wire.object;
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const boolean = wire.boolean;
const field_ast = @import("../field_ast.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const common = @import("common.zig");
const Compiled = common.Compiled;
const DirectWarp = common.DirectWarp;
const ItemBindings = common.ItemBindings;
const acquisitionTokens = common.acquisitionTokens;
const add = common.add;
const appendReplyTiming = common.appendReplyTiming;
const bodyText = common.bodyText;
const command = common.command;
const commandWait = common.commandWait;
const finishChoiceProgram = common.finishChoiceProgram;
const graphTextRef = common.graphTextRef;
const internBodyText = common.internBodyText;
const isDirectWarpPredicate = common.isDirectWarpPredicate;
const put = common.put;
const reviewedWarpRequest = common.reviewedWarpRequest;
const sourceTail = common.sourceTail;

pub const WheelMedia = struct {
    clips: std.json.Value,
    cues: [2]bool = @splat(false),
};

const wheel_cues = [2]u16{ 0x505, 0x52A };

const wheel_monster = "vb3_room_28_actor_06_200";

const wheel_sources = [3]struct { first: usize, end: usize, rows: usize, actor: []const u8, tracks: usize }{
    .{ .first = 0x40E38, .end = 0x40F7D, .rows = 132, .actor = "vb3_room_28_spin_2_hero", .tracks = 1 },
    .{ .first = 0x40F80, .end = 0x40FBB, .rows = 21, .actor = "vb3_room_28_return_hero", .tracks = 2 },
    .{ .first = 0x40FBC, .end = 0x41101, .rows = 132, .actor = "vb3_room_28_spin_4_hero", .tracks = 1 },
};

/// Only the wheel needs canonical room and sound metadata. Absent package
/// metadata does not qualify it; other rooms keep using opening art as before.
pub fn loadWheelMedia(io: std.Io, allocator: std.mem.Allocator, canonical: []const u8) !?WheelMedia {
    var dir = std.Io.Dir.cwd().openDir(io, canonical, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer dir.close(io);
    const room_zon = try readOptionalMetadata(dir, io, allocator, "room.zon", 32 * 1024 * 1024);
    const clips = if (room_zon) |bytes| blk: {
        const RoomMedia = struct {
            rooms: []const struct { id: []const u8, wheel_map: ?u32 = null },
            player_clips: []const room_art.CharacterClip,
        };
        const room = try zon_load.parseFromSliceLeaky(RoomMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
        for (room.rooms) |row| {
            if (std.mem.eql(u8, row.id, "vb3_room_28") and row.wheel_map != null) break;
        } else return null;
        const clip_bytes = try std.json.Stringify.valueAlloc(allocator, room.player_clips, .{ .emit_null_optional_fields = false });
        break :blk try std.json.parseFromSliceLeaky(std.json.Value, allocator, clip_bytes, .{});
    } else blk: {
        const bytes = (try readOptionalMetadata(dir, io, allocator, "room.json", 32 * 1024 * 1024)) orelse return null;
        const RoomMedia = struct {
            rooms: []const struct { id: []const u8, wheel_map: ?std.json.Value = null },
            player_clips: ?std.json.Value = null,
        };
        const room = try std.json.parseFromSliceLeaky(RoomMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
        for (room.rooms) |row| {
            if (std.mem.eql(u8, row.id, "vb3_room_28") and row.wheel_map != null) break;
        } else return null;
        break :blk room.player_clips orelse return null;
    };
    if (clips != .array) return error.ArtClipMissing;
    if (clips.array.items.len == 0) return null;

    var result: WheelMedia = .{ .clips = clips };
    const audio_bytes = (try readOptionalMetadata(dir, io, allocator, "audio/sfx/battle_sfx.zon", 1024 * 1024)) orelse
        (try readOptionalMetadata(dir, io, allocator, "audio/sfx/battle_sfx.json", 1024 * 1024)) orelse return result;
    const AudioMedia = struct { cues: []const struct { id: u16 } };
    const audio = (try zon_load.parseWire(AudioMedia, allocator, audio_bytes, .{ .ignore_unknown_fields = true })).value;
    for (audio.cues) |row| {
        if (std.mem.indexOfScalar(u16, &wheel_cues, row.id)) |slot| result.cues[slot] = true;
    }
    return result;
}

fn readOptionalMetadata(dir: std.Io.Dir, io: std.Io, allocator: std.mem.Allocator, name: []const u8, limit: usize) !?[]const u8 {
    return dir.readFileAlloc(io, name, allocator, .limited(limit)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
}

pub fn wheelDoor(data: []const u8, main_body: []const u8, entity: region.Entity, offset: usize) !DirectWarp {
    const tail = sourceTail(data, entity.stream_offsets[2]);
    // The paired music requests are omitted by the reference only at these
    // wheel exits. Do not widen localWarpPrefix for unrelated doors.
    if (entity.stream_offsets[2] != offset or tail.len < 9 or
        !std.mem.startsWith(u8, tail, &.{ 0x41, 7, 0x41, 0x34, 3 }) or tail[8] != 0xFD or
        !reviewedWarpRequest(main_body, 7) or !reviewedWarpRequest(main_body, 0x34) or
        !isDirectWarpPredicate(sourceTail(data, entity.stream_offsets[1]))) return error.UnsupportedScript;
    return .{ .room = tail[5], .x = tail[6], .y = tail[7], .local_prefix = 4 };
}

fn wheelActor(selector: u8, proxy: std.json.Value) !std.json.Value {
    return switch (selector) {
        0 => .{ .string = wheel_monster },
        0x40 => proxy,
        0x80 => .{ .string = "hero" },
        else => error.UnsupportedScript,
    };
}

fn wheelText(a: std.mem.Allocator, box: u8, text_id: std.json.Value) !CommandBuilder {
    var text_cmd = try command(a, "text");
    try put(a, &text_cmd, "box", integer(box));
    try put(a, &text_cmd, "text", text_id);
    var wait = try commandWait(a, "text");
    try put(a, &wait, "id", text_id);
    try put(a, &text_cmd, "wait", .{ .object = wait });
    return text_cmd;
}

fn wheelBoxRequires(a: std.mem.Allocator, box: u8) !CommandBuilder {
    var requires = try command(a, "box_closed");
    try put(a, &requires, "id", try str(a, try std.fmt.allocPrint(a, "box_{d}", .{box})));
    return requires;
}

fn wheelAcquired(a: std.mem.Allocator, main_body: []const u8, room: []const u8, program: std.json.Value, reward: u8, texts: *std.json.Array, local_anchors: *std.json.Array, cmds: *std.json.Array) !void {
    const hero: std.json.Value = .{ .string = "hero" };
    var anchor = object(a);
    try put(a, &anchor, "program", program);
    try put(a, &anchor, "command", integer(@intCast(cmds.items.len)));
    try put(a, &anchor, "box", integer(0));
    try put(a, &anchor, "actor", hero);
    try add(a, local_anchors, .{ .object = anchor });
    var open = try command(a, "open_box");
    try put(a, &open, "box", integer(0));
    try put(a, &open, "actor", hero);
    try put(a, &open, "requires", try wheelBoxRequires(a, 0));
    try add(a, cmds, .{ .object = open });
    const text_id = try internBodyText(a, texts, room, try acquisitionTokens(a, main_body, reward));
    try add(a, cmds, .{ .object = try wheelText(a, 0, text_id) });
}

pub fn appendWheelActors(a: std.mem.Allocator, data: []const u8, media: WheelMedia, actors: *std.json.Array, content: *std.json.Array) !void {
    var poses = array(a);
    if (media.clips != .array or media.clips.array.items.len != 4) return error.ArtClipMissing;
    for (media.clips.array.items, [_][]const u8{ "down", "up", "left", "right" }) |clip, direction| {
        if (clip != .object) return error.ArtClipMissing;
        const name = clip.object.get("direction") orelse return error.ArtClipMissing;
        const frames = clip.object.get("frames") orelse return error.ArtClipMissing;
        const idle = clip.object.get("idle_frame") orelse return error.ArtClipMissing;
        if (name != .string or !std.mem.eql(u8, name.string, direction) or frames != .array or
            idle != .integer or idle.integer < 0 or idle.integer >= frames.array.items.len) return error.ArtClipMissing;
        try add(a, &poses, frames.array.items[@intCast(idle.integer)]);
    }
    for ([_]usize{ 3, 2, 4 }) |index| {
        const source = wheel_sources[index - 2];
        // First alignment, then the single dynamic Hero constructor.
        const spawn = data[source.first + 3 ..][0..6];
        if (!std.mem.startsWith(u8, spawn, &.{ 0x34, 1, 8, 0 })) return error.UnsupportedScript;
        const id: std.json.Value = .{ .string = source.actor };
        var actor = object(a);
        try put(a, &actor, "id", id);
        try put(a, &actor, "entity", integer(@intCast(index)));
        try put(a, &actor, "facing", .{ .string = "down" });
        try put(a, &actor, "poses", .{ .array = poses });
        try put(a, &actor, "clips", media.clips);
        var scene_actor = object(a);
        try put(a, &scene_actor, "character", integer(spawn[2]));
        try put(a, &scene_actor, "x", integer(@as(i64, spawn[4]) * 8));
        try put(a, &scene_actor, "y", integer(@as(i64, spawn[5]) * 8));
        try put(a, &actor, "scene_actor", .{ .object = scene_actor });
        try add(a, actors, .{ .object = actor });
        var ref = object(a);
        try put(a, &ref, "id", id);
        try add(a, content, .{ .object = ref });
    }
}

pub fn compileWheelScene(a: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, room_id: []const u8, wheel_media: ?WheelMedia, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, bindings: *const ItemBindings, texts: *std.json.Array, tracks: *std.json.Array, half_width: usize, half_height: usize) !Compiled {
    const source = wheel_sources[index - 2];
    if (entity.stream_offsets[2] != source.first) return error.UnsupportedScript;
    const rows = try region.decodeStream(a, data[0..source.end], source.first, source.rows + 1);
    defer a.free(rows);
    if (rows.len != source.rows or rows[rows.len - 1].pc + 1 != source.end or rows[0].op != 0x10) return error.UnsupportedScript;

    const returning = index == 3;
    const proxy: std.json.Value = .{ .string = source.actor };
    const prog: std.json.Value = .{ .string = program_id };
    var cmds = array(a);
    var anchors = array(a);
    var offsets: [132]?usize = @splat(null);
    const Branch = struct { cmd: usize, targets: [7]usize, count: usize };
    const FullBag = struct { cmd: usize, item: u8, id: std.json.Value, ticks: u8 };
    var branches: std.ArrayList(Branch) = .empty;
    defer branches.deinit(a);
    var bags: std.ArrayList(FullBag) = .empty;
    defer bags.deinit(a);
    var reward: ?u8 = null;
    var i: usize = 0;
    const initial_tracks = tracks.items.len;
    while (i < rows.len) : (i += 1) {
        const row = rows[i];
        if (row.unknown_layout or row.null_table) return error.UnsupportedScript;
        offsets[i] = cmds.items.len;
        const args = row.operands;
        var cmd: CommandBuilder = undefined;
        switch (row.op) {
            0x02 => cmd = try command(a, "wait_for_accept"),
            0x30 => cmd = try command(a, "continue_tick"),
            0x31 => cmd = try command(a, "yield_tick"),
            0x33 => cmd = try command(a, "wait_tracks"),
            0x46 => cmd = try command(a, "wait_event_flags_low2"),
            0xFD => cmd = try command(a, "end_stream"),
            0xF0, 0xF8...0xFC => cmd = try command(a, "label"),
            0x00 => {
                cmd = try command(a, "open_fixed_box");
                try put(a, &cmd, "box", integer(args[0]));
                try put(a, &cmd, "x", integer(@as(i64, args[1]) * 8 + 10));
                try put(a, &cmd, "y", integer(@as(i64, args[2]) * 8 + 16));
                try put(a, &cmd, "width", integer((@as(i64, args[3]) + 8) * 8));
                try put(a, &cmd, "height", integer(@as(i64, args[4]) * 12));
                try put(a, &cmd, "requires", try wheelBoxRequires(a, args[0]));
            },
            0x01, 0x0C => {
                cmd = try command(a, "close_box");
                try put(a, &cmd, "box", integer(if (row.op == 1) args[0] else 0));
            },
            0x07 => {
                if (i + 1 == rows.len) return error.UnsupportedScript;
                const next = rows[i + 1];
                if (args[1] != 1 or next.op != 7 or next.operands.len != 3 or next.operands[0] != args[0] or next.operands[1] != 2) return error.UnsupportedScript;
                i += 1;
                cmd = try command(a, if (args[0] == 0x80) "place_hero" else "place_actor");
                try put(a, &cmd, "x", integer(@as(i64, args[2]) * 8));
                try put(a, &cmd, "y", integer(@as(i64, next.operands[2]) * 8));
                if (args[0] != 0x80) try put(a, &cmd, "actor", try wheelActor(args[0], proxy));
            },
            0x08 => {
                if (args[0] >= 4) return error.UnsupportedScript;
                cmd = try command(a, "pan");
                try put(a, &cmd, "dx", integer(@as(i32, @bitCast(try catalog_reader.vword(main_body, items.main_base, 0x80171860 + @as(u32, args[0]) * 4)))));
                try put(a, &cmd, "dy", integer(@as(i32, @bitCast(try catalog_reader.vword(main_body, items.main_base, 0x80171870 + @as(u32, args[0]) * 4)))));
                try put(a, &cmd, "updates", integer(@as(i64, args[1]) * 4));
                var wait = try commandWait(a, "pan");
                try put(a, &wait, "id", .{ .string = "pan" });
                try put(a, &cmd, "wait", .{ .object = wait });
            },
            0x0A => {
                try appendReplyTiming(a, &cmds, .{ .ticks = args[0] });
                continue;
            },
            0x10 => {
                cmd = try command(a, "align_hero");
                try put(a, &cmd, "x", integer(@as(i64, args[0]) * 8));
                try put(a, &cmd, "y", integer(@as(i64, args[1]) * 8));
                var wait = try commandWait(a, "alignment");
                try put(a, &wait, "id", .{ .string = "alignment" });
                try put(a, &cmd, "wait", .{ .object = wait });
            },
            0x11 => {
                if (args[1] > 3) return error.UnsupportedScript;
                cmd = try command(a, "actor_transition");
                try put(a, &cmd, "actor", try wheelActor(args[0], proxy));
                try put(a, &cmd, "transition", integer(try catalog_reader.vword(main_body, items.main_base, 0x80171B98 + @as(u32, args[1]) * 4)));
            },
            0x1C => cmd = try wheelText(a, args[0], try bodyText(a, data, record, graphTextRef(row), room_id, texts)),
            0x22 => {
                cmd = try command(a, switch (args[0]) {
                    0 => "wheel_spin",
                    1 => "wheel_restore",
                    2 => "wheel_turn",
                    3 => "wheel_align",
                    else => return error.UnsupportedScript,
                });
                if (args[0] == 2) try put(a, &cmd, "updates", integer(args[1]));
            },
            0x2F => {
                var branch: Branch = .{ .cmd = cmds.items.len, .targets = undefined, .count = args.len };
                if (args.len == 7 and args[0] == 0x87) {
                    cmd = try command(a, "branch_wheel");
                    branch.targets[0] = i + 1;
                    for (args[1..], 1..) |label, slot| branch.targets[slot] = try wheelLabel(rows, i + 1, label);
                } else if (args.len == 2 and args[0] == 0x82 and reward != null) {
                    cmd = try command(a, "jump");
                    branch.count = 1;
                    branch.targets[0] = try wheelLabel(rows, i + 1, args[1]);
                } else return error.UnsupportedScript;
                try branches.append(a, branch);
            },
            0x32 => {
                if (args.len != 4 or args[0] != 0x40 or (args[1] != 0 and args[1] != 2) or args[3] != 5) return error.UnsupportedScript;
                const prefix = if (returning) "vb3_room_28_return" else try std.fmt.allocPrint(a, "vb3_room_28_spin_{d}", .{index});
                const track_id = try str(a, try std.fmt.allocPrint(a, "{s}_track_{x:0>5}", .{ prefix, row.pc }));
                var sub = try command(a, "move");
                try put(a, &sub, "direction", .{ .string = if (args[1] == 0) "up" else "down" });
                try put(a, &sub, "cells", integer(args[2]));
                var track_cmds = array(a);
                try add(a, &track_cmds, .{ .object = sub });
                try add(a, &track_cmds, .{ .object = try command(a, "finish") });
                var track = object(a);
                try put(a, &track, "id", track_id);
                try put(a, &track, "actor", proxy);
                try put(a, &track, "commands", .{ .array = track_cmds });
                try add(a, tracks, .{ .object = track });
                cmd = try command(a, "queue_track");
                try put(a, &cmd, "track", track_id);
            },
            0x34, 0x39 => {
                cmd = try command(a, if (row.op == 0x34) "spawn_actor" else "release_actor");
                try put(a, &cmd, "actor", proxy);
            },
            0x3A => {
                if (args[0] != 0x80) return error.UnsupportedScript;
                // MAIN's ordinary camera focuses at (152,112) and clamps to
                // the (320,240) viewport after moving Hero to the align cell.
                const alignment = rows[0].operands;
                var camera = try command(a, "set_camera");
                try put(a, &camera, "x", integer(std.math.clamp(@as(i64, alignment[0]) * 8 - 152, 0, @as(i64, @intCast(half_width)) * 8 - 320)));
                try put(a, &camera, "y", integer(std.math.clamp(@as(i64, alignment[1]) * 8 - 112, 0, @as(i64, @intCast(half_height)) * 8 - 240)));
                try add(a, &cmds, .{ .object = camera });
                cmd = try command(a, "hide_hero");
            },
            0x41 => {
                const cue = try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + @as(u32, args[0]) * 2);
                const cue_index = std.mem.indexOfScalar(u16, &wheel_cues, cue) orelse return error.UnsupportedScript;
                const available = wheel_media.?.cues[cue_index];
                // Preserve the source command's slot for branch offsets when
                // the cue has not been packaged; never invent playback.
                cmd = try command(a, if (available) "play_sound" else "label");
                if (available) try put(a, &cmd, "cue", integer(cue));
            },
            0x43 => {
                if (!std.mem.eql(u8, args, &.{ 8, 0 })) return error.UnsupportedScript;
                cmd = try wheelOverload(a, .{ .string = bindings.get(reward orelse return error.UnsupportedScript) orelse return error.InvalidService });
            },
            0x47 => {
                if (!std.mem.eql(u8, args, &.{0})) return error.UnsupportedScript;
                cmd = try command(a, "battle");
                try put(a, &cmd, "battle", .{ .string = "vb3_wheel_monster" });
                try put(a, &cmd, "defeat_ends_run", boolean(true));
            },
            0x49 => {
                if (args[0] == 0xFE) {
                    try wheelAcquired(a, main_body, room_id, prog, reward orelse return error.UnsupportedScript, texts, &anchors, &cmds);
                    continue;
                }
                if (i + 5 >= rows.len or rows[i + 1].op != 0x49 or !std.mem.eql(u8, rows[i + 1].operands, &.{0xFE}) or
                    rows[i + 2].op != 2 or rows[i + 3].op != 0x0C or rows[i + 4].op != 0x46) return error.UnsupportedScript;
                reward = args[0];
                const item: std.json.Value = .{ .string = bindings.get(args[0]) orelse return error.InvalidService };
                try bags.append(a, .{ .cmd = cmds.items.len, .item = args[0], .id = item, .ticks = if (rows[i + 5].op == 0x0A) rows[i + 5].operands[0] else 0 });
                cmd = try command(a, "chest_grant");
                try put(a, &cmd, "item_name", item);
                try put(a, &cmd, "failure_target", integer(0));
            },
            0x4B => {
                if (args.len != 2 or args[1] != 0xFF or (args[0] != 3 and args[0] != 4)) return error.UnsupportedScript;
                cmd = try command(a, if (args[0] == 3) "party_gain_experience" else "party_lose_experience");
            },
            else => return error.UnsupportedScript,
        }
        try add(a, &cmds, .{ .object = cmd });
    }
    for (branches.items) |branch| {
        const cmd = &cmds.items[branch.cmd];
        if (branch.count == 1) {
            try put(a, cmd, "target", integer(@intCast(offsets[branch.targets[0]] orelse return error.UnsupportedScript)));
        } else {
            var targets = array(a);
            for (branch.targets[0..branch.count]) |target|
                try add(a, &targets, integer(@intCast(offsets[target] orelse return error.UnsupportedScript)));
            try put(a, cmd, "targets", .{ .array = targets });
        }
    }
    for (bags.items) |bag| {
        try put(a, &cmds.items[bag.cmd], "failure_target", integer(@intCast(cmds.items.len)));
        try wheelAcquired(a, main_body, room_id, prog, bag.item, texts, &anchors, &cmds);
        try add(a, &cmds, .{ .object = try command(a, "wait_for_accept") });
        var close = try command(a, "close_box");
        try put(a, &close, "box", integer(0));
        try add(a, &cmds, .{ .object = close });
        try appendReplyTiming(a, &cmds, .{ .wait = true, .ticks = bag.ticks });
        try add(a, &cmds, .{ .object = try wheelOverload(a, bag.id) });
        try add(a, &cmds, .{ .object = try command(a, "end_stream") });
    }
    if (tracks.items.len - initial_tracks != source.tracks or cmds.items.len != (if (returning) @as(usize, 20) else 141) or
        anchors.items.len != (if (returning) @as(usize, 0) else 4)) return error.UnsupportedScript;
    return finishChoiceProgram(a, prog, index, "none", conditions, selection, cmds, &anchors);
}

fn wheelLabel(rows: []const region.EventRow, start: usize, label: u8) !usize {
    for (rows[start..], start..) |row, i| {
        if (row.op == label) return i;
    }
    return error.UnsupportedScript;
}

fn wheelOverload(a: std.mem.Allocator, item: std.json.Value) !CommandBuilder {
    var overload = try command(a, "item_overload");
    try put(a, &overload, "item_name", item);
    return overload;
}
