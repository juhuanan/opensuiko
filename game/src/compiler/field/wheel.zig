//! Wheel of Fortune scene media loader and compiler.
const std = @import("std");
const zon_load = @import("zon_load");
const catalog_reader = @import("../catalog.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const text = @import("../text.zig");
const field_ast = @import("../field_ast.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const WaitBuilder = command_builder.Record(field_ast.Wait);
const messages = @import("../field_message.zig");
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueAnchors = room_dialogue.DialogueAnchors;
const TextList = room_dialogue.TextList;
const internBodyText = room_dialogue.internBodyText;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;

const types_mod = @import("types.zig");
const common_mod = @import("common.zig");
const exits_mod = @import("exits.zig");
const ActorList = types_mod.ActorList;
const Compiled = types_mod.Compiled;
const DirectWarp = types_mod.DirectWarp;
const EventActors = types_mod.EventActors;
const EventTrackCommand = types_mod.EventTrackCommand;
const EventTracks = types_mod.EventTracks;
const ItemBindings = types_mod.ItemBindings;
const RoomActor = types_mod.RoomActor;
const RoomSpec = types_mod.RoomSpec;
const WheelMedia = types_mod.WheelMedia;
const command = types_mod.command;
const wheel_cues = types_mod.wheel_cues;
const wheel_monster = types_mod.wheel_monster;
const wheel_sources = types_mod.wheel_sources;
const acquisitionTokens = common_mod.acquisitionTokens;
const appendHeroAlignment = common_mod.appendHeroAlignment;
const appendReplyTiming = common_mod.appendReplyTiming;
const bodyText = common_mod.bodyText;
const finishChoiceProgram = common_mod.finishChoiceProgram;
const isDirectWarpPredicate = common_mod.isDirectWarpPredicate;
const sourceTail = common_mod.sourceTail;
const reviewedWarpRequest = exits_mod.reviewedWarpRequest;

/// Only the wheel needs canonical room and sound metadata. Absent package
/// metadata does not qualify it; other rooms keep using opening art as before.
pub fn loadWheelMedia(io: std.Io, allocator: std.mem.Allocator, canonical: []const u8, legacy_allowed: bool) !?WheelMedia {
    var dir = std.Io.Dir.cwd().openDir(io, canonical, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer dir.close(io);
    const room_zon = try readOptionalMetadata(dir, io, allocator, "room.zon", 32 * 1024 * 1024);
    const clips = if (room_zon) |bytes| blk: {
        const RoomMedia = struct {
            rooms: []const struct { id: []const u8, wheel_map: ?u32 = null },
            player_clips: []const @import("field").Clip,
        };
        const room = try zon_load.parseFromSliceLeaky(RoomMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
        for (room.rooms) |row| {
            if (std.mem.eql(u8, row.id, "vb3_room_28") and row.wheel_map != null) break;
        } else return null;
        break :blk room.player_clips;
    } else blk: {
        if (!legacy_allowed) return null;
        const bytes = (try readOptionalMetadata(dir, io, allocator, "room.json", 32 * 1024 * 1024)) orelse return null;
        const RoomMedia = struct {
            rooms: []const struct { id: []const u8, wheel_map: ?std.json.Value = null },
            player_clips: ?[]const @import("field").Clip = null,
        };
        const room = try std.json.parseFromSliceLeaky(RoomMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
        for (room.rooms) |row| {
            if (std.mem.eql(u8, row.id, "vb3_room_28") and row.wheel_map != null) break;
        } else return null;
        break :blk room.player_clips orelse return null;
    };
    if (clips.len == 0) return null;
    if (clips.len != 4) return error.ArtClipMissing;

    var result: WheelMedia = .{ .clips = clips[0..4].* };
    const AudioMedia = struct { cues: []const struct { id: u16 } };
    const audio = if (try readOptionalMetadata(dir, io, allocator, "audio/sfx/battle_sfx.zon", 1024 * 1024)) |bytes|
        try zon_load.parseFromSliceLeaky(AudioMedia, allocator, bytes, .{ .ignore_unknown_fields = true })
    else legacy: {
        if (!legacy_allowed) return result;
        const bytes = (try readOptionalMetadata(dir, io, allocator, "audio/sfx/battle_sfx.json", 1024 * 1024)) orelse return result;
        break :legacy try std.json.parseFromSliceLeaky(AudioMedia, allocator, bytes, .{ .ignore_unknown_fields = true });
    };
    for (audio.cues) |row| {
        if (std.mem.indexOfScalar(u16, &wheel_cues, row.id)) |slot| result.cues[slot] = true;
    }
    return result;
}

pub fn readOptionalMetadata(dir: std.Io.Dir, io: std.Io, allocator: std.mem.Allocator, name: []const u8, limit: usize) !?[]const u8 {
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

pub fn wheelActor(selector: u8, proxy: []const u8) ![]const u8 {
    return switch (selector) {
        0 => wheel_monster,
        0x40 => proxy,
        0x80 => "hero",
        else => error.UnsupportedScript,
    };
}

pub fn wheelText(box: u8, text_id: []const u8) CommandBuilder {
    var text_cmd = command(.text);
    text_cmd.set(.box, @intCast(box));
    text_cmd.set(.text, text_id);
    var wait = WaitBuilder.from(.{ .kind = .text });
    wait.set(.id, text_id);
    text_cmd.setRecord(.wait, wait);
    return text_cmd;
}

pub fn wheelBoxRequires(a: std.mem.Allocator, box: u8) !WaitBuilder {
    var requires = WaitBuilder.from(.{ .kind = .box_closed });
    requires.set(.id, try std.fmt.allocPrint(a, "box_{d}", .{box}));
    return requires;
}

pub fn wheelAcquired(a: std.mem.Allocator, main_body: []const u8, room: []const u8, program: []const u8, reward: u8, texts: *TextList, local_anchors: *DialogueAnchors, cmds: *CommandList) !void {
    const hero: []const u8 = "hero";
    try local_anchors.append(a, .{ .program = program, .command = @intCast(cmds.items.len), .box = 0, .actor = hero });
    var open = command(.open_box);
    open.set(.box, 0);
    open.set(.actor, hero);
    open.setRecord(.requires, try wheelBoxRequires(a, 0));
    try cmds.append(a, open);
    const text_id = try internBodyText(a, texts, room, try acquisitionTokens(a, main_body, reward));
    try cmds.append(a, wheelText(0, text_id));
}

pub fn appendWheelActors(a: std.mem.Allocator, data: []const u8, media: WheelMedia, actors: *ActorList, content: *EventActors) !void {
    var poses: @FieldType(RoomActor, "poses") = undefined;
    const clips = media.clips;
    for (clips, [_]@FieldType(RoomActor, "facing"){ .down, .up, .left, .right }, &poses) |clip, direction, *pose| {
        if (clip.direction != direction or clip.idle_frame >= clip.frames.len) return error.ArtClipMissing;
        pose.* = clip.frames[clip.idle_frame];
    }
    for ([_]usize{ 3, 2, 4 }) |index| {
        const source = wheel_sources[index - 2];
        // First alignment, then the single dynamic Hero constructor.
        const spawn = data[source.first + 3 ..][0..6];
        if (!std.mem.startsWith(u8, spawn, &.{ 0x34, 1, 8, 0 })) return error.UnsupportedScript;
        try actors.append(a, .{
            .id = source.actor,
            .entity = @intCast(index),
            .poses = poses,
            .clips = clips,
            .scene_actor = .{ .character = spawn[2], .x = @as(i32, spawn[4]) * 8, .y = @as(i32, spawn[5]) * 8 },
        });
        try content.append(a, .{ .id = source.actor });
    }
}

pub fn compileWheelScene(a: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, spec: RoomSpec, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, bindings: *const ItemBindings, texts: *TextList, tracks: *EventTracks, half_width: usize, half_height: usize) !Compiled {
    const source = wheel_sources[index - 2];
    if (entity.stream_offsets[2] != source.first) return error.UnsupportedScript;
    const rows = try region.decodeStream(a, data[0..source.end], source.first, source.rows + 1);
    defer a.free(rows);
    if (rows.len != source.rows or rows[rows.len - 1].pc + 1 != source.end or rows[0].op != 0x10) return error.UnsupportedScript;

    const returning = index == 3;
    const proxy: []const u8 = source.actor;
    const prog: []const u8 = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    var offsets: [132]?usize = @splat(null);
    const Branch = struct { cmd: usize, targets: [7]usize, count: usize };
    const FullBag = struct { cmd: usize, item: u8, id: []const u8, ticks: u8 };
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
            0x02 => cmd = command(.wait_for_accept),
            0x30 => cmd = command(.continue_tick),
            0x31 => cmd = command(.yield_tick),
            0x33 => cmd = command(.wait_tracks),
            0x46 => cmd = command(.wait_event_flags_low2),
            0xFD => cmd = command(.end_stream),
            0xF0, 0xF8...0xFC => cmd = command(.label),
            0x00 => {
                cmd = command(.open_fixed_box);
                cmd.set(.box, args[0]);
                cmd.set(.x, @intCast(@as(i64, args[1]) * 8 + 10));
                cmd.set(.y, @intCast(@as(i64, args[2]) * 8 + 16));
                cmd.set(.width, @intCast((@as(i64, args[3]) + 8) * 8));
                cmd.set(.height, @intCast(@as(i64, args[4]) * 12));
                cmd.setRecord(.requires, try wheelBoxRequires(a, args[0]));
            },
            0x01, 0x0C => {
                cmd = command(.close_box);
                cmd.set(.box, @intCast(if (row.op == 1) args[0] else 0));
            },
            0x07 => {
                if (i + 1 == rows.len) return error.UnsupportedScript;
                const next = rows[i + 1];
                if (args[1] != 1 or next.op != 7 or next.operands.len != 3 or next.operands[0] != args[0] or next.operands[1] != 2) return error.UnsupportedScript;
                i += 1;
                cmd = command(if (args[0] == 0x80) .place_hero else .place_actor);
                cmd.set(.x, @intCast(@as(i64, args[2]) * 8));
                cmd.set(.y, @intCast(@as(i64, next.operands[2]) * 8));
                if (args[0] != 0x80) cmd.set(.actor, try wheelActor(args[0], proxy));
            },
            0x08 => {
                if (args[0] >= 4) return error.UnsupportedScript;
                cmd = command(.pan);
                cmd.set(.dx, @intCast(@as(i32, @bitCast(try catalog_reader.vword(main_body, items.main_base, 0x80171860 + @as(u32, args[0]) * 4)))));
                cmd.set(.dy, @intCast(@as(i32, @bitCast(try catalog_reader.vword(main_body, items.main_base, 0x80171870 + @as(u32, args[0]) * 4)))));
                cmd.set(.updates, @intCast(@as(i64, args[1]) * 4));
                var wait = WaitBuilder.from(.{ .kind = .pan });
                wait.set(.id, "pan");
                cmd.setRecord(.wait, wait);
            },
            0x0A => {
                try appendReplyTiming(a, &cmds, .{ .ticks = args[0] });
                continue;
            },
            0x10 => {
                try appendHeroAlignment(a, &cmds, .{ .x = @as(i64, args[0]) * 8, .y = @as(i64, args[1]) * 8 });
                continue;
            },
            0x11 => {
                if (args[1] > 3) return error.UnsupportedScript;
                cmd = command(.actor_transition);
                cmd.set(.actor, try wheelActor(args[0], proxy));
                cmd.set(.transition, @intCast(try catalog_reader.vword(main_body, items.main_base, 0x80171B98 + @as(u32, args[1]) * 4)));
            },
            0x1C => cmd = wheelText(args[0], try bodyText(a, data, record, (try messages.Reference.fromRow(row)).overlay, spec.id, texts)),
            0x22 => {
                cmd = command(switch (args[0]) {
                    0 => .wheel_spin,
                    1 => .wheel_restore,
                    2 => .wheel_turn,
                    3 => .wheel_align,
                    else => return error.UnsupportedScript,
                });
                if (args[0] == 2) cmd.set(.updates, args[1]);
            },
            0x2F => {
                var branch: Branch = .{ .cmd = cmds.items.len, .targets = undefined, .count = args.len };
                if (args.len == 7 and args[0] == 0x87) {
                    cmd = command(.branch_wheel);
                    branch.targets[0] = i + 1;
                    for (args[1..], 1..) |label, slot| branch.targets[slot] = try wheelLabel(rows, i + 1, label);
                } else if (args.len == 2 and args[0] == 0x82 and reward != null) {
                    cmd = command(.jump);
                    branch.count = 1;
                    branch.targets[0] = try wheelLabel(rows, i + 1, args[1]);
                } else return error.UnsupportedScript;
                try branches.append(a, branch);
            },
            0x32 => {
                if (args.len != 4 or args[0] != 0x40 or (args[1] != 0 and args[1] != 2) or args[3] != 5) return error.UnsupportedScript;
                const prefix = if (returning) "vb3_room_28_return" else try std.fmt.allocPrint(a, "vb3_room_28_spin_{d}", .{index});
                const track_id = try std.fmt.allocPrint(a, "{s}_track_{x:0>5}", .{ prefix, row.pc });
                const steps = try a.dupe(EventTrackCommand, &.{
                    .{ .kind = .move, .direction = if (args[1] == 0) .up else .down, .cells = args[2] },
                    .{ .kind = .finish },
                });
                try tracks.append(a, .{ .id = track_id, .actor = source.actor, .commands = steps });
                cmd = command(.queue_track);
                cmd.set(.track, track_id);
            },
            0x34, 0x39 => {
                cmd = command(if (row.op == 0x34) .spawn_actor else .release_actor);
                cmd.set(.actor, proxy);
            },
            0x3A => {
                if (args[0] != 0x80) return error.UnsupportedScript;
                // MAIN's ordinary camera focuses at (152,112) and clamps to
                // the (320,240) viewport after moving Hero to the align cell.
                const alignment = rows[0].operands;
                var camera = command(.set_camera);
                camera.set(.x, @intCast(std.math.clamp(@as(i64, alignment[0]) * 8 - 152, 0, @as(i64, @intCast(half_width)) * 8 - 320)));
                camera.set(.y, @intCast(std.math.clamp(@as(i64, alignment[1]) * 8 - 112, 0, @as(i64, @intCast(half_height)) * 8 - 240)));
                try cmds.append(a, camera);
                cmd = command(.hide_hero);
            },
            0x41 => {
                const cue = try catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + @as(u32, args[0]) * 2);
                const cue_index = std.mem.indexOfScalar(u16, &wheel_cues, cue) orelse return error.UnsupportedScript;
                const available = spec.wheel.?.cues[cue_index];
                // Preserve the source command's slot for branch offsets when
                // the cue has not been packaged; never invent playback.
                cmd = command(if (available) .play_sound else .label);
                if (available) cmd.set(.cue, @intCast(cue));
            },
            0x43 => {
                if (!std.mem.eql(u8, args, &.{ 8, 0 })) return error.UnsupportedScript;
                cmd = wheelOverload(bindings.get(reward orelse return error.UnsupportedScript) orelse return error.InvalidService);
            },
            0x47 => {
                if (!std.mem.eql(u8, args, &.{0})) return error.UnsupportedScript;
                cmd = command(.battle);
                cmd.set(.battle, "vb3_wheel_monster");
                cmd.set(.defeat_ends_run, true);
            },
            0x49 => {
                if (args[0] == 0xFE) {
                    try wheelAcquired(a, main_body, spec.id, prog, reward orelse return error.UnsupportedScript, texts, &anchors, &cmds);
                    continue;
                }
                if (i + 5 >= rows.len or rows[i + 1].op != 0x49 or !std.mem.eql(u8, rows[i + 1].operands, &.{0xFE}) or
                    rows[i + 2].op != 2 or rows[i + 3].op != 0x0C or rows[i + 4].op != 0x46) return error.UnsupportedScript;
                reward = args[0];
                const item: []const u8 = bindings.get(args[0]) orelse return error.InvalidService;
                try bags.append(a, .{ .cmd = cmds.items.len, .item = args[0], .id = item, .ticks = if (rows[i + 5].op == 0x0A) rows[i + 5].operands[0] else 0 });
                cmd = command(.chest_grant);
                cmd.set(.item_name, item);
                cmd.set(.failure_target, 0);
            },
            0x4B => {
                if (args.len != 2 or args[1] != 0xFF or (args[0] != 3 and args[0] != 4)) return error.UnsupportedScript;
                cmd = command(if (args[0] == 3) .party_gain_experience else .party_lose_experience);
            },
            else => return error.UnsupportedScript,
        }
        try cmds.append(a, cmd);
    }
    for (branches.items) |branch| {
        const cmd = &cmds.items[branch.cmd];
        if (branch.count == 1) {
            cmd.set(.target, @intCast(offsets[branch.targets[0]] orelse return error.UnsupportedScript));
        } else {
            var targets: std.ArrayList(u16) = .empty;
            for (branch.targets[0..branch.count]) |target|
                try targets.append(a, @intCast(offsets[target] orelse return error.UnsupportedScript));
            cmd.set(.targets, targets.items);
        }
    }
    for (bags.items) |bag| {
        cmds.items[bag.cmd].set(.failure_target, @intCast(cmds.items.len));
        try wheelAcquired(a, main_body, spec.id, prog, bag.item, texts, &anchors, &cmds);
        try cmds.append(a, command(.wait_for_accept));
        var close = command(.close_box);
        close.set(.box, 0);
        try cmds.append(a, close);
        try appendReplyTiming(a, &cmds, .{ .wait = true, .ticks = bag.ticks });
        try cmds.append(a, wheelOverload(bag.id));
        try cmds.append(a, command(.end_stream));
    }
    if (tracks.items.len - initial_tracks != source.tracks or cmds.items.len != (if (returning) @as(usize, 20) else 141) or
        anchors.items.len != (if (returning) @as(usize, 0) else 4)) return error.UnsupportedScript;
    return finishChoiceProgram(a, prog, index, .none, conditions, selection, cmds, &anchors);
}

pub fn wheelLabel(rows: []const region.EventRow, start: usize, label: u8) !usize {
    for (rows[start..], start..) |row, i| {
        if (row.op == label) return i;
    }
    return error.UnsupportedScript;
}

pub fn wheelOverload(item: []const u8) CommandBuilder {
    var overload = command(.item_overload);
    overload.set(.item_name, item);
    return overload;
}
