//! Reusable leaf compilers for conversations, services, transitions, menus, shops, and chests.

const std = @import("std");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const region = @import("../region.zig");
const wire = @import("../field_wire.zig");
const object = wire.object;
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const boolean = wire.boolean;
const storyFlag = wire.storyFlag;
const field_ast = @import("../field_ast.zig");
const CameraRequest = @typeInfo(@FieldType(field_ast.Command, "push")).optional.child;
const tokens_mod = @import("../field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const tokenValue = tokens_mod.tokenValue;
const tokensValue = tokens_mod.tokensValue;
const normalizeMenuText = tokens_mod.normalizeMenuText;
const speakerName = tokens_mod.speakerName;
const speakerTokens = tokens_mod.speakerTokens;
const portraitValue = @import("../field_portraits.zig").portraitValue;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const termValue = pred_mod.termValue;
const selectionRange = pred_mod.selectionRange;
const selectionValue = pred_mod.selectionValue;
const common = @import("common.zig");
const CrossExit = common.CrossExit;
const WorldExit = common.WorldExit;
const MenuTarget = common.MenuTarget;
const DialoguePrefix = common.DialoguePrefix;
const Compiled = common.Compiled;
const ItemBindings = common.ItemBindings;
const DialoguePool = common.DialoguePool;
const Facility = common.Facility;
const pointerAt = common.pointerAt;
const appendReplyTiming = common.appendReplyTiming;
const command = common.command;
const commandWait = common.commandWait;
const put = common.put;
const add = common.add;
const acquisitionTokens = common.acquisitionTokens;
const internBodyText = common.internBodyText;
const bodyText = common.bodyText;
const appendBoxDialogue = common.appendBoxDialogue;
const finishChoiceProgram = common.finishChoiceProgram;
const serviceCommand = common.serviceCommand;
const types_mod = @import("types.zig");
const PointExit = types_mod.PointExit;
const RoomSpec = types_mod.RoomSpec;
const Chest = types_mod.Chest;
const MoneyChest = types_mod.MoneyChest;
const LocalChoice = types_mod.LocalChoice;
const RecruitOffer = types_mod.RecruitOffer;
const RecoveryMenu = types_mod.RecoveryMenu;
const CameraPush = types_mod.CameraPush;
const SharedShopEvent = types_mod.SharedShopEvent;
const story_scenes_mod = @import("story_scenes.zig");
const destinationGrid = story_scenes_mod.destinationGrid;
const appendInventoryTake = story_scenes_mod.appendInventoryTake;
const appendFade = story_scenes_mod.appendFade;
const siblingRoomId = story_scenes_mod.siblingRoomId;

pub fn compileConversation(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, program_trigger: []const u8, alignment: ?collision.Point, placed: bool, half_width: usize, half_height: usize, bindings: *const ItemBindings, portraits: std.json.ObjectMap, text_index: usize) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var text_offset: ?usize = null;
    var text_speaker_code: ?u8 = null;
    var speaker_code: ?u8 = null;
    var ended = false;
    var leading_commands = array(allocator);
    var tail_commands = array(allocator);
    var story_count: usize = 0;
    var wait_event_count: usize = 0;
    var service_count: usize = 0;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        switch (row.op) {
            0x01, 0x02, 0x0C, 0x00, 0x03, 0x0F, 0x07, 0x0B, 0x11, 0x18, 0x1E, 0x20, 0x3E, 0x0D => {},
            0x09 => {
                if (spec.kind != .transition_conversation or text_offset != null or row.operands.len < 2) return error.UnsupportedScript;
                story_count += 1;
                var story = try command(allocator, "story_or");
                try put(allocator, &story, "flag", try storyFlag(allocator, row.operands[0], row.operands[1]));
                try add(allocator, &leading_commands, .{ .object = story });
            },
            0x4C => {
                // Reference-parity exclusion: Python currently drops this
                // +5000 money grant. Keep the omission pinned and explicit.
                if (spec.kind != .transition_conversation or !std.mem.eql(u8, row.operands, &.{ 0, 0x32 })) return error.UnsupportedScript;
            },
            0x41 => {
                // Reference-parity exclusion: Python currently drops source
                // sound selector 0x74. This room is not behavior-complete.
                if (spec.kind != .transition_conversation or !std.mem.eql(u8, row.operands, &.{0x74})) return error.UnsupportedScript;
            },
            0x17 => {
                // Parity-only: source box 1/layout 0 is flattened to the
                // generated box 0/layout 0 dialogue lifecycle.
                if (spec.kind != .transition_conversation or !std.mem.eql(u8, row.operands, &.{0})) return error.UnsupportedScript;
            },
            0x12 => {
                if (spec.kind == .speaker_conversation or spec.kind == .mixed_story) {
                    if (row.operands.len < 2 or text_offset != null) return error.UnsupportedScript;
                    speaker_code = if (row.operands[1] == 0) null else row.operands[1];
                }
            },
            0x04 => {
                if (text_offset != null) return error.UnsupportedScript;
                const index: usize = row.operands[1];
                const rt = (try pointerAt(data, record.record_off + 12)) orelse return error.UnsupportedScript;
                text_offset = try pointerAt(data, rt + 4 * index);
                text_speaker_code = speaker_code;
            },
            0x1C => {
                if (text_offset != null or row.operands.len < 3) return error.UnsupportedScript;
                const root = (try pointerAt(data, 0)) orelse return error.UnsupportedScript;
                const text_tables = (try pointerAt(data, root + 20)) orelse return error.UnsupportedScript;
                const table = (try pointerAt(data, text_tables + 4 * @as(usize, row.operands[1]))) orelse return error.UnsupportedScript;
                text_offset = try pointerAt(data, table + 4 * @as(usize, row.operands[2]));
                text_speaker_code = speaker_code;
            },
            0x46 => {
                if ((spec.kind != .conversation_service and spec.kind != .transition_conversation) or text_offset == null) return error.UnsupportedScript;
                wait_event_count += 1;
                try add(allocator, &tail_commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
            },
            0x43 => {
                if ((spec.kind != .conversation_service and spec.kind != .transition_conversation) or text_offset == null or row.operands.len < 2) return error.UnsupportedScript;
                service_count += 1;
                try add(allocator, &tail_commands, try serviceCommand(allocator, data, row.operands[0], row.operands[1], bindings));
            },
            else => return error.UnsupportedScript,
        }
    }
    if (!ended or text_offset == null) return error.UnsupportedScript;
    if (spec.kind == .conversation_service and (wait_event_count != 1 or service_count != 1)) return error.UnsupportedScript;
    if (spec.kind == .transition_conversation and !((story_count == 1 and wait_event_count == 1 and service_count == 0) or (story_count == 0 and wait_event_count == 1 and service_count == 1))) return error.UnsupportedScript;
    const tokens = try decodeTextTokens(allocator, data, text_offset.?);
    const text_id = try std.fmt.allocPrint(allocator, "{s}_txt_{d}", .{ spec.id, text_index });
    var text_obj = object(allocator);
    try put(allocator, &text_obj, "id", try str(allocator, text_id));
    try put(allocator, &text_obj, "tokens", try tokensValue(allocator, tokens));

    var dialogue_prefix: ?DialoguePrefix = null;
    const speaker_mode = spec.kind == .speaker_conversation or spec.kind == .mixed_story;
    const strict_speaker = spec.kind == .speaker_conversation;
    if (speaker_mode) {
        if (text_speaker_code) |code| {
            if (speakerName(code)) |name| {
                if (try portraitValue(allocator, portraits, code)) |image| {
                    const prefix_text_id = try std.fmt.allocPrint(allocator, "{s}_spk_0", .{spec.id});
                    var prefix_text = object(allocator);
                    try put(allocator, &prefix_text, "id", try str(allocator, prefix_text_id));
                    try put(allocator, &prefix_text, "tokens", try speakerTokens(allocator, name));
                    dialogue_prefix = .{ .command_index = 0, .code = code, .text_value = .{ .object = prefix_text }, .image_value = image };
                } else if (strict_speaker) return error.PortraitMissing;
            } else if (strict_speaker) return error.UnsupportedSpeaker;
        } else if (strict_speaker) return error.UnsupportedSpeaker;
    }

    var commands = array(allocator);
    for (leading_commands.items) |leading_command| try add(allocator, &commands, leading_command);
    const dialogue_command_index = commands.items.len;
    var open_box = try command(allocator, "open_box");
    try put(allocator, &open_box, "box", integer(0));
    try put(allocator, &open_box, "layout", integer(0));
    var requires = try command(allocator, "box_closed");
    try put(allocator, &requires, "id", try str(allocator, "box_0"));
    try put(allocator, &open_box, "requires", requires);
    try add(allocator, &commands, .{ .object = open_box });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_boxes") });
    if (dialogue_prefix) |*prefix| {
        prefix.command_index = commands.items.len;
        var start_dialogue = try command(allocator, "start_or_wait_dialogue");
        try put(allocator, &start_dialogue, "box", integer(0));
        try put(allocator, &start_dialogue, "code", integer(prefix.code));
        var prefix_wait = try commandWait(allocator, "speaker_prefix");
        try put(allocator, &prefix_wait, "id", try str(allocator, "box_0"));
        try put(allocator, &start_dialogue, "wait", .{ .object = prefix_wait });
        try add(allocator, &commands, .{ .object = start_dialogue });
    }
    var text_cmd = try command(allocator, "text");
    try put(allocator, &text_cmd, "box", integer(0));
    try put(allocator, &text_cmd, "text", try str(allocator, text_id));
    var wait = try commandWait(allocator, "text");
    try put(allocator, &wait, "kind", try str(allocator, "text"));
    try put(allocator, &wait, "id", try str(allocator, text_id));
    try put(allocator, &text_cmd, "wait", .{ .object = wait });
    try add(allocator, &commands, .{ .object = text_cmd });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_for_accept") });
    var close_box = try command(allocator, "close_box");
    try put(allocator, &close_box, "box", integer(0));
    try add(allocator, &commands, .{ .object = close_box });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_boxes") });
    if (alignment) |destination| {
        var align_command = try command(allocator, "align_hero");
        try put(allocator, &align_command, "x", integer(destination.x));
        try put(allocator, &align_command, "y", integer(destination.y));
        var alignment_wait = try commandWait(allocator, "alignment");
        try put(allocator, &alignment_wait, "id", try str(allocator, "alignment"));
        try put(allocator, &align_command, "wait", .{ .object = alignment_wait });
        try add(allocator, &commands, .{ .object = align_command });
    }
    for (tail_commands.items) |tail_command| try add(allocator, &commands, tail_command);
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });

    var program = object(allocator);
    try put(allocator, &program, "id", try str(allocator, program_id));
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(entity_index)));
    try put(allocator, &program, "trigger", try str(allocator, program_trigger));
    var condition_array = array(allocator);
    for (conditions) |condition| try add(allocator, &condition_array, try termValue(allocator, condition));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    var selection_array = array(allocator);
    for (selection) |selected| try add(allocator, &selection_array, try selectionValue(allocator, selected));
    try put(allocator, &program, "selection", .{ .array = selection_array });
    try put(allocator, &program, "commands", .{ .array = commands });

    const hw: i64 = @intCast(half_width);
    const hh: i64 = @intCast(half_height);
    var anchor_x: i64 = if (placed) @as(i64, entity.x_half) * 8 else @divTrunc(hw, 2) * 8;
    var anchor_y: i64 = if (placed) @as(i64, entity.y_half) * 8 else @divTrunc(hh, 2) * 8;
    if (!placed) {
        if (selectionRange(selection, .hero_x_inclusive)) |range| {
            anchor_x = @max(0, @min((hw - 1) * 8, @divTrunc(range.first + @min(range.last, hw - 1), 2) * 8));
        }
        if (selectionRange(selection, .hero_y_inclusive)) |range| {
            anchor_y = @max(0, @min((hh - 1) * 8, @divTrunc(range.first + @min(range.last, hh - 1), 2) * 8));
        }
    }
    var point = object(allocator);
    try put(allocator, &point, "x", integer(anchor_x));
    try put(allocator, &point, "y", integer(anchor_y));
    var anchor = object(allocator);
    try put(allocator, &anchor, "program", try str(allocator, program_id));
    try put(allocator, &anchor, "command", integer(@intCast(dialogue_command_index)));
    try put(allocator, &anchor, "box", integer(0));
    try put(allocator, &anchor, "point", .{ .object = point });
    var anchors = array(allocator);
    try add(allocator, &anchors, .{ .object = anchor });
    return .{ .program = .{ .object = program }, .anchors = try anchors.toOwnedSlice(), .text_value = .{ .object = text_obj }, .prefix = dialogue_prefix };
}

pub fn compileService(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, bindings: *const ItemBindings) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var commands = array(allocator);
    var service_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        if (row.op == 0x11) {
            // The service descriptor transition is omitted by Python. The
            // exported actor already starts down; pin each qualified selector.
            if (spec.service_entity != 255 and entity_index == spec.service_entity and !std.mem.eql(u8, row.operands, &.{ spec.service_descriptor_selector, 2 })) return error.UnsupportedScript;
            continue;
        }
        if (row.op == 0x0A) {
            if (row.operands.len < 1) return error.UnsupportedScript;
            if (row.operands[0] > 0) {
                var delay = try command(allocator, "delay");
                try put(allocator, &delay, "updates", integer(@as(i64, row.operands[0]) * 5));
                var wait = try commandWait(allocator, "text");
                try put(allocator, &wait, "kind", try str(allocator, "delay"));
                try put(allocator, &wait, "id", try str(allocator, "delay"));
                try put(allocator, &delay, "wait", .{ .object = wait });
                try add(allocator, &commands, .{ .object = delay });
            }
            continue;
        }
        if (row.op != 0x43 or row.operands.len < 2) return error.UnsupportedScript;
        service_count += 1;
        try add(allocator, &commands, try serviceCommand(allocator, data, row.operands[0], row.operands[1], bindings));
    }
    if (!ended or service_count != 1) return error.InvalidService;
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    var program = object(allocator);
    try put(allocator, &program, "id", try str(allocator, program_id));
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(entity_index)));
    try put(allocator, &program, "trigger", try str(allocator, "interaction"));
    try put(allocator, &program, "conditions", .{ .array = array(allocator) });
    try put(allocator, &program, "selection", .{ .array = array(allocator) });
    try put(allocator, &program, "commands", .{ .array = commands });
    return .{ .program = .{ .object = program }, .anchors = &.{}, .text_value = null, .prefix = null };
}

/// Lower the qualified one-write story subset. `0x09` sets scenario bits;
/// ordinary mixed-story streams may also carry a leading `0x41` request and
/// use `0x29` to clear bits. Unsupported control flow fails loudly.
pub fn compileStoryProgram(allocator: std.mem.Allocator, data: []const u8, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, program_trigger: []const u8, allow_area_request: bool) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var commands = array(allocator);
    var story_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        if (row.op == 0x41 and allow_area_request and row.operands.len >= 1) continue;
        const story_kind: []const u8 = if (row.op == 0x09) "story_or" else if (row.op == 0x29 and allow_area_request) "story_andnot" else return error.UnsupportedScript;
        if (row.operands.len < 2) return error.UnsupportedScript;
        story_count += 1;
        var story = try command(allocator, story_kind);
        try put(allocator, &story, "flag", try storyFlag(allocator, row.operands[0], row.operands[1]));
        try add(allocator, &commands, .{ .object = story });
    }
    if (!ended or story_count != 1) return error.UnsupportedScript;
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    var program = object(allocator);
    try put(allocator, &program, "id", try str(allocator, program_id));
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(entity_index)));
    try put(allocator, &program, "trigger", try str(allocator, program_trigger));
    var condition_array = array(allocator);
    for (conditions) |condition| try add(allocator, &condition_array, try termValue(allocator, condition));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    var selection_array = array(allocator);
    for (selection) |selected| try add(allocator, &selection_array, try selectionValue(allocator, selected));
    try put(allocator, &program, "selection", .{ .array = selection_array });
    try put(allocator, &program, "commands", .{ .array = commands });
    return .{ .program = .{ .object = program }, .anchors = &.{}, .text_value = null, .prefix = null };
}

/// Lower a bounded same-overlay local warp. Discovered rooms use the
/// canonical nearest-cell rule; older explicit specs retain their strict check.
pub fn compileRoomTransition(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, destination_grid: collision.Grid) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 8);
    var destination: ?struct { x: u8, y: u8 } = null;
    var descriptor_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        if (row.op == 0x11 and destination == null and std.mem.eql(u8, row.operands, &.{ 0x80, 2 })) {
            // Reference-parity exclusion: Hero's forced-down descriptor
            // transition is omitted; arrival facing remains a known gap.
            descriptor_count += 1;
            if (descriptor_count > 1) return error.UnsupportedScript;
            continue;
        }
        if (destination != null or row.op != 0x03 or row.operands.len < 3) return error.UnsupportedScript;
        if (row.operands[0] != spec.transition_room) return error.UnsupportedScript;
        destination = .{ .x = row.operands[1], .y = row.operands[2] };
    }
    const target = destination orelse return error.UnsupportedScript;
    if (!ended) return error.UnsupportedScript;
    const arrival = if (spec.direct_warps.len != 0) spec.direct_warps[entity_index].?.arrival else null;
    const spawn: collision.Point = if (arrival) |point| point else if (target.x < destination_grid.width and target.y < destination_grid.height and
        destination_grid.cells[@as(usize, target.y) * destination_grid.width + target.x] == 1)
        .{ .x = @as(i64, target.x) * 8, .y = @as(i64, target.y) * 8 }
    else if (spec.direct_warps.len != 0)
        destination_grid.nearestWalkable(target.x, target.y) orelse return error.UnsupportedScript
    else
        return error.UnsupportedScript;

    var commands = array(allocator);
    if (spec.direct_warps.len != 0 and spec.direct_warps[entity_index].?.delay_ticks != 0) {
        var delay = try command(allocator, "delay");
        try put(allocator, &delay, "updates", integer(@as(i64, spec.direct_warps[entity_index].?.delay_ticks) * 5));
        var wait = try commandWait(allocator, "delay");
        try put(allocator, &wait, "id", try str(allocator, "delay"));
        try put(allocator, &delay, "wait", .{ .object = wait });
        try add(allocator, &commands, .{ .object = delay });
    }
    var transition = try command(allocator, "room_transition");
    try put(allocator, &transition, "destination", try str(allocator, spec.transition_destination));
    try put(allocator, &transition, "x", integer(spawn.x));
    try put(allocator, &transition, "y", integer(spawn.y));
    try add(allocator, &commands, .{ .object = transition });

    var program = object(allocator);
    try put(allocator, &program, "id", try str(allocator, program_id));
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(entity_index)));
    try put(allocator, &program, "trigger", try str(allocator, "none"));
    var condition_array = array(allocator);
    for (conditions) |condition| try add(allocator, &condition_array, try termValue(allocator, condition));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    var selection_array = array(allocator);
    for (selection) |selected| try add(allocator, &selection_array, try selectionValue(allocator, selected));
    try put(allocator, &program, "selection", .{ .array = selection_array });
    try put(allocator, &program, "commands", .{ .array = commands });
    return .{ .program = .{ .object = program }, .anchors = &.{}, .text_value = null, .prefix = null };
}

/// Strict parity lowering for the qualified VA7 money interaction. The source
/// text is generated from the amount, so this path cannot accept an arbitrary
/// conversation stream. Known reference omissions are pinned below.
pub fn compileMoneyConversation(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, text_index: usize) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 16);
    var leading_commands = array(allocator);
    var tail_commands = array(allocator);
    var story_count: usize = 0;
    var money_count: usize = 0;
    var wait_count: usize = 0;
    var amount: ?i64 = null;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        switch (row.op) {
            0x09 => {
                if (!std.mem.eql(u8, row.operands, &.{ 0xAA, 0x10 })) return error.UnsupportedScript;
                story_count += 1;
                var story = try command(allocator, "story_or");
                try put(allocator, &story, "flag", try storyFlag(allocator, 0xAA, 0x10));
                try add(allocator, &leading_commands, .{ .object = story });
            },
            0x41 => {
                // Reference-parity exclusion: sound selector 0x74 is omitted.
                if (!std.mem.eql(u8, row.operands, &.{0x74})) return error.UnsupportedScript;
            },
            0x4C => {
                // Operation 3 computes a + 100*b + 10000*c. The Python
                // reference normalizes the generated text to one flat line.
                if (!std.mem.eql(u8, row.operands, &.{ 3, 0, 10, 0 })) return error.UnsupportedScript;
                money_count += 1;
                amount = 1000;
                // PARITY-ONLY: the runtime clamps money additions to 999999,
                // while source 0x4C operation 3 performs an uncapped 32-bit
                // add. Packet parity does not imply behavior parity here.
                var money = try command(allocator, "money_edit");
                try put(allocator, &money, "parameter", integer(3));
                try put(allocator, &money, "amount", integer(amount.?));
                try add(allocator, &leading_commands, .{ .object = money });
            },
            0x02 => {
                // Python abstracts the source pad-edge wait as wait_for_accept.
            },
            0x0C => {
                // Reference-parity exclusion: indexed sprite setup is omitted.
            },
            0x46 => {
                wait_count += 1;
                try add(allocator, &tail_commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
            },
            else => return error.UnsupportedScript,
        }
    }
    if (!ended or story_count != 1 or money_count != 1 or wait_count != 1 or amount == null) return error.UnsupportedScript;

    const text_id = try std.fmt.allocPrint(allocator, "{s}_txt_{d}", .{ spec.id, text_index });
    const generated_text = try std.fmt.allocPrint(allocator, "{d} bits acquired!", .{amount.?});
    var text_obj = object(allocator);
    try put(allocator, &text_obj, "id", try str(allocator, text_id));
    try put(allocator, &text_obj, "tokens", try speakerTokens(allocator, generated_text));

    var commands = array(allocator);
    for (leading_commands.items) |leading| try add(allocator, &commands, leading);
    const dialogue_command_index = commands.items.len;
    var open_box = try command(allocator, "open_box");
    try put(allocator, &open_box, "box", integer(0));
    try put(allocator, &open_box, "layout", integer(0));
    var requires = try command(allocator, "box_closed");
    try put(allocator, &requires, "id", try str(allocator, "box_0"));
    try put(allocator, &open_box, "requires", requires);
    try add(allocator, &commands, .{ .object = open_box });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_boxes") });
    var text_cmd = try command(allocator, "text");
    try put(allocator, &text_cmd, "box", integer(0));
    try put(allocator, &text_cmd, "text", try str(allocator, text_id));
    var text_wait = try commandWait(allocator, "text");
    try put(allocator, &text_wait, "id", try str(allocator, text_id));
    try put(allocator, &text_cmd, "wait", .{ .object = text_wait });
    try add(allocator, &commands, .{ .object = text_cmd });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_for_accept") });
    var close_box = try command(allocator, "close_box");
    try put(allocator, &close_box, "box", integer(0));
    try add(allocator, &commands, .{ .object = close_box });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_boxes") });
    for (tail_commands.items) |tail| try add(allocator, &commands, tail);
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });

    var program = object(allocator);
    try put(allocator, &program, "id", try str(allocator, program_id));
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(entity_index)));
    try put(allocator, &program, "trigger", try str(allocator, "interaction"));
    var condition_array = array(allocator);
    for (conditions) |condition| try add(allocator, &condition_array, try termValue(allocator, condition));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    var selection_array = array(allocator);
    for (selection) |selected| try add(allocator, &selection_array, try selectionValue(allocator, selected));
    try put(allocator, &program, "selection", .{ .array = selection_array });
    try put(allocator, &program, "commands", .{ .array = commands });

    var point = object(allocator);
    try put(allocator, &point, "x", integer(@as(i64, entity.x_half) * 8));
    try put(allocator, &point, "y", integer(@as(i64, entity.y_half) * 8));
    var anchor = object(allocator);
    try put(allocator, &anchor, "program", try str(allocator, program_id));
    try put(allocator, &anchor, "command", integer(@intCast(dialogue_command_index)));
    try put(allocator, &anchor, "box", integer(0));
    try put(allocator, &anchor, "point", .{ .object = point });
    var anchors = array(allocator);
    try add(allocator, &anchors, .{ .object = anchor });
    return .{ .program = .{ .object = program }, .anchors = try anchors.toOwnedSlice(), .text_value = .{ .object = text_obj }, .prefix = null };
}

/// Strict ordinary-event lowering for VG1 room 1. Python abstracts source
/// box 1/layout 0x80 to box 0/layout 0, omits Hero's code-8 image header and
/// box setup, preserves only the delay duration, and synthesizes a safe-exit
/// alignment. Those parity-only abstractions are pinned here.
pub fn compileOrdinaryDialogue(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, alignment: collision.Point, half_width: usize, half_height: usize, text_index: usize) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 32);
    var leading_commands = array(allocator);
    var tail_commands = array(allocator);
    var text_offset: ?usize = null;
    var story_count: usize = 0;
    var delay_count: usize = 0;
    var wait_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        switch (row.op) {
            0x09 => {
                if (!std.mem.eql(u8, row.operands, &.{ 0xA2, 0x02 })) return error.UnsupportedScript;
                story_count += 1;
                var story = try command(allocator, "story_or");
                try put(allocator, &story, "flag", try storyFlag(allocator, 0xA2, 0x02));
                try add(allocator, &leading_commands, .{ .object = story });
            },
            0x0A => {
                // Duration is preserved; the source event-state timer flag is
                // not represented by EventIR delay.
                if (!std.mem.eql(u8, row.operands, &.{5})) return error.UnsupportedScript;
                delay_count += 1;
                var delay = try command(allocator, "delay");
                try put(allocator, &delay, "updates", integer(25));
                var delay_wait = try commandWait(allocator, "delay");
                try put(allocator, &delay_wait, "id", try str(allocator, "delay"));
                try put(allocator, &delay, "wait", .{ .object = delay_wait });
                try add(allocator, &leading_commands, .{ .object = delay });
            },
            0x17 => {
                // Source opens box 1 with layout 0x80; Python emits box 0/layout 0.
                if (!std.mem.eql(u8, row.operands, &.{0x80})) return error.UnsupportedScript;
            },
            0x12 => {
                // Source speaker code 8 is Hero's image-only header. Python
                // intentionally emits no prefix, portrait or start command.
                if (!std.mem.eql(u8, row.operands, &.{ 1, 8 })) return error.UnsupportedScript;
            },
            0x1C => {
                if (text_offset != null or row.operands.len < 3) return error.UnsupportedScript;
                const root = (try pointerAt(data, 0)) orelse return error.UnsupportedScript;
                const text_tables = (try pointerAt(data, root + 20)) orelse return error.UnsupportedScript;
                const table = (try pointerAt(data, text_tables + 4 * @as(usize, row.operands[1]))) orelse return error.UnsupportedScript;
                text_offset = try pointerAt(data, table + 4 * @as(usize, row.operands[2]));
            },
            0x02 => {
                // Abstracted as the generated wait_for_accept command.
            },
            0x18 => {
                // Reference-parity exclusion: source box-1 setup has no direct command.
            },
            0x46 => {
                wait_count += 1;
                try add(allocator, &tail_commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
            },
            else => return error.UnsupportedScript,
        }
    }
    if (!ended or text_offset == null or story_count != 1 or delay_count != 1 or wait_count != 1) return error.UnsupportedScript;

    const tokens = try decodeTextTokens(allocator, data, text_offset.?);
    const text_id = try std.fmt.allocPrint(allocator, "{s}_txt_{d}", .{ spec.id, text_index });
    var text_obj = object(allocator);
    try put(allocator, &text_obj, "id", try str(allocator, text_id));
    try put(allocator, &text_obj, "tokens", try tokensValue(allocator, tokens));

    var commands = array(allocator);
    for (leading_commands.items) |leading| try add(allocator, &commands, leading);
    const dialogue_command_index = commands.items.len;
    var open_box = try command(allocator, "open_box");
    try put(allocator, &open_box, "box", integer(0));
    try put(allocator, &open_box, "layout", integer(0));
    var requires = try command(allocator, "box_closed");
    try put(allocator, &requires, "id", try str(allocator, "box_0"));
    try put(allocator, &open_box, "requires", requires);
    try add(allocator, &commands, .{ .object = open_box });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_boxes") });
    var text_cmd = try command(allocator, "text");
    try put(allocator, &text_cmd, "box", integer(0));
    try put(allocator, &text_cmd, "text", try str(allocator, text_id));
    var text_wait = try commandWait(allocator, "text");
    try put(allocator, &text_wait, "id", try str(allocator, text_id));
    try put(allocator, &text_cmd, "wait", .{ .object = text_wait });
    try add(allocator, &commands, .{ .object = text_cmd });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_for_accept") });
    var close_box = try command(allocator, "close_box");
    try put(allocator, &close_box, "box", integer(0));
    try add(allocator, &commands, .{ .object = close_box });
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_boxes") });
    for (tail_commands.items) |tail| try add(allocator, &commands, tail);
    var align_command = try command(allocator, "align_hero");
    try put(allocator, &align_command, "x", integer(alignment.x));
    try put(allocator, &align_command, "y", integer(alignment.y));
    var alignment_wait = try commandWait(allocator, "alignment");
    try put(allocator, &alignment_wait, "id", try str(allocator, "alignment"));
    try put(allocator, &align_command, "wait", .{ .object = alignment_wait });
    try add(allocator, &commands, .{ .object = align_command });
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });

    var program = object(allocator);
    try put(allocator, &program, "id", try str(allocator, program_id));
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(entity_index)));
    try put(allocator, &program, "trigger", try str(allocator, "none"));
    var condition_array = array(allocator);
    for (conditions) |condition| try add(allocator, &condition_array, try termValue(allocator, condition));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    var selection_array = array(allocator);
    for (selection) |selected| try add(allocator, &selection_array, try selectionValue(allocator, selected));
    try put(allocator, &program, "selection", .{ .array = selection_array });
    try put(allocator, &program, "commands", .{ .array = commands });

    const hw: i64 = @intCast(half_width);
    const hh: i64 = @intCast(half_height);
    const x_range = selectionRange(selection, .hero_x_inclusive) orelse return error.UnsupportedScript;
    const y_range = selectionRange(selection, .hero_y_inclusive) orelse return error.UnsupportedScript;
    const anchor_x = @max(0, @min((hw - 1) * 8, @divTrunc(x_range.first + @min(x_range.last, hw - 1), 2) * 8));
    const anchor_y = @max(0, @min((hh - 1) * 8, @divTrunc(y_range.first + @min(y_range.last, hh - 1), 2) * 8));
    var point = object(allocator);
    try put(allocator, &point, "x", integer(anchor_x));
    try put(allocator, &point, "y", integer(anchor_y));
    var anchor = object(allocator);
    try put(allocator, &anchor, "program", try str(allocator, program_id));
    try put(allocator, &anchor, "command", integer(@intCast(dialogue_command_index)));
    try put(allocator, &anchor, "box", integer(0));
    try put(allocator, &anchor, "point", .{ .object = point });
    var anchors = array(allocator);
    try add(allocator, &anchors, .{ .object = anchor });
    return .{ .program = .{ .object = program }, .anchors = try anchors.toOwnedSlice(), .text_value = .{ .object = text_obj }, .prefix = null };
}

pub fn compileCrossExit(allocator: std.mem.Allocator, exit: CrossExit, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    // The Python packet retains the FD alignment tail but jumps over it
    // to the terminal handoff when the cross-area destination resolves.
    var commands = array(allocator);
    if (exit.flag) |flag| {
        var write = try command(allocator, "story_or");
        try put(allocator, &write, "flag", try storyFlag(allocator, flag[0], flag[1]));
        try add(allocator, &commands, .{ .object = write });
    }
    var jump = try command(allocator, "jump");
    try put(allocator, &jump, "target", integer(@as(i64, @intCast(commands.items.len)) + 3));
    try add(allocator, &commands, .{ .object = jump });
    var align_cmd = try command(allocator, "align_hero");
    try put(allocator, &align_cmd, "x", integer(exit.alignment.x));
    try put(allocator, &align_cmd, "y", integer(exit.alignment.y));
    var wait = try commandWait(allocator, "alignment");
    try put(allocator, &wait, "id", try str(allocator, "alignment"));
    try put(allocator, &align_cmd, "wait", .{ .object = wait });
    try add(allocator, &commands, .{ .object = align_cmd });
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    var transition = try command(allocator, "room_transition");
    try put(allocator, &transition, "destination", try str(allocator, exit.destination));
    const spawn = exit.spawn orelse collision.Point{ .x = @as(i64, exit.warp.x) * 8, .y = @as(i64, exit.warp.y) * 8 };
    try put(allocator, &transition, "x", integer(spawn.x));
    try put(allocator, &transition, "y", integer(spawn.y));
    if (exit.warp.point) |point| try put(allocator, &transition, "world_point", integer(point));
    try add(allocator, &commands, .{ .object = transition });
    var program = object(allocator);
    try put(allocator, &program, "id", try str(allocator, program_id));
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(index)));
    try put(allocator, &program, "trigger", try str(allocator, "none"));
    var condition_array = array(allocator);
    for (conditions) |term| try add(allocator, &condition_array, try termValue(allocator, term));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    var terms = array(allocator);
    for (selection) |term| try add(allocator, &terms, try selectionValue(allocator, term));
    try put(allocator, &program, "selection", .{ .array = terms });
    try put(allocator, &program, "commands", .{ .array = commands });
    return .{ .program = .{ .object = program }, .anchors = &.{}, .text_value = null, .prefix = null };
}

pub fn compilePointExit(allocator: std.mem.Allocator, exit: PointExit, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands = array(allocator);
    try appendReplyTiming(allocator, &commands, .{ .ticks = exit.delay });
    const route = exit.handoff;
    var transition = try command(allocator, "room_transition");
    try put(allocator, &transition, "destination", try str(allocator, route.target.destination));
    try put(allocator, &transition, "x", integer(route.target.spawn.x));
    try put(allocator, &transition, "y", integer(route.target.spawn.y));
    try put(allocator, &transition, "world_entry", try str(allocator, route.world_entry.?));
    try add(allocator, &commands, .{ .object = transition });
    var anchors = array(allocator);
    return finishChoiceProgram(allocator, try str(allocator, id), index, "none", conditions, selection, commands, &anchors);
}

pub fn compileWorldExit(allocator: std.mem.Allocator, exit: WorldExit, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands = array(allocator);
    for (exit.flags[0..exit.flag_count]) |flag| {
        var story = try command(allocator, "story_or");
        try put(allocator, &story, "flag", try storyFlag(allocator, flag[0], flag[1]));
        try add(allocator, &commands, .{ .object = story });
    }
    var transition = try command(allocator, "world_transition");
    if (exit.retained) |cell| {
        try put(allocator, &transition, "retain_world_region", boolean(true));
        try put(allocator, &transition, "x", integer(cell.x + 10));
        try put(allocator, &transition, "y", integer(cell.y + 8));
    } else try put(allocator, &transition, "return_to_entry", boolean(true));
    try add(allocator, &commands, .{ .object = transition });
    var anchors = array(allocator);
    return finishChoiceProgram(allocator, try str(allocator, id), index, "none", conditions, selection, commands, &anchors);
}

pub fn compileFixedDiceRoute(allocator: std.mem.Allocator, target: MenuTarget, index: usize, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands = array(allocator);
    try add(allocator, &commands, .{ .object = try command(allocator, "fixed_dice") });
    var transition = try command(allocator, "room_transition");
    try put(allocator, &transition, "destination", try str(allocator, target.destination));
    try put(allocator, &transition, "x", integer(target.spawn.x));
    try put(allocator, &transition, "y", integer(target.spawn.y));
    try add(allocator, &commands, .{ .object = transition });
    var anchors = array(allocator);
    return finishChoiceProgram(allocator, try str(allocator, id), index, "none", conditions, selection, commands, &anchors);
}

pub fn compileBoatChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, spec: RoomSpec, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *std.json.Array) !Compiled {
    const boat = spec.boat.?;
    const x = selectionRange(selection, .hero_x_inclusive) orelse return error.UnsupportedPredicate;
    const y = selectionRange(selection, .hero_y_inclusive) orelse return error.UnsupportedPredicate;
    const point: collision.Point = .{ .x = @divTrunc(x.first + x.last, 2) * 8, .y = @divTrunc(y.first + y.last, 2) * 8 };
    const id = try str(allocator, program_id);
    var cmds = array(allocator);
    var anchors = array(allocator);
    var story = try command(allocator, "story_or");
    try put(allocator, &story, "flag", try storyFlag(allocator, boat.menu.story[0], boat.menu.story[1]));
    try add(allocator, &cmds, .{ .object = story });
    const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try boat.menu.text_ref.resolve(data, record)), 2, false);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, spec.id, try tokensValue(allocator, options)), point, 2);
    try appendReplyTiming(allocator, &cmds, .{ .wait = true });
    const branch_index = cmds.items.len;
    var branch = try command(allocator, "branch_choice");
    try put(allocator, &branch, "target", null);
    try add(allocator, &cmds, .{ .object = branch });
    try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
    var mode = try command(allocator, "world_mode");
    try put(allocator, &mode, "code", integer(12));
    try add(allocator, &cmds, .{ .object = mode });
    const jump_index = cmds.items.len;
    var jump = try command(allocator, "jump");
    try put(allocator, &jump, "target", null);
    try add(allocator, &cmds, .{ .object = jump });
    try put(allocator, &cmds.items[branch_index], "target", integer(@intCast(cmds.items.len)));
    try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
    var align_hero = try command(allocator, "align_hero");
    try put(allocator, &align_hero, "x", integer(boat.alignment.x));
    try put(allocator, &align_hero, "y", integer(boat.alignment.y));
    var wait = try commandWait(allocator, "alignment");
    try put(allocator, &wait, "id", try str(allocator, "alignment"));
    try put(allocator, &align_hero, "wait", .{ .object = wait });
    try add(allocator, &cmds, .{ .object = align_hero });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    try put(allocator, &cmds.items[jump_index], "target", integer(@intCast(cmds.items.len)));
    var transition = try command(allocator, "world_transition");
    try put(allocator, &transition, "destination", try str(allocator, boat.target.destination));
    try put(allocator, &transition, "x", integer(boat.target.spawn.x));
    try put(allocator, &transition, "y", integer(boat.target.spawn.y));
    try add(allocator, &cmds, .{ .object = transition });
    return finishChoiceProgram(allocator, id, index, "none", conditions, selection, cmds, &anchors);
}

pub fn compileFloorMenu(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, texts: *std.json.Array) !Compiled {
    const menu = spec.floor_menus[index];
    const id = try str(allocator, program_id);
    const tokens = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, menu.text_offset), menu.targets.len, false);
    const text_id = try internBodyText(allocator, texts, spec.id, try tokensValue(allocator, tokens));
    var commands = array(allocator);
    var anchors = array(allocator);
    try appendBoxDialogue(allocator, &commands, &anchors, id, text_id, point, menu.targets.len);
    var branch = try command(allocator, "branch_choice");
    const first_label = commands.items.len + 1;
    if (menu.targets.len == 2) {
        try put(allocator, &branch, "target", integer(@intCast(first_label + 3)));
    } else {
        var targets = array(allocator);
        for (1..menu.targets.len) |arm| try add(allocator, &targets, integer(@intCast(first_label + 3 * arm)));
        try put(allocator, &branch, "targets", .{ .array = targets });
    }
    try add(allocator, &commands, .{ .object = branch });
    for (menu.targets) |target| {
        try add(allocator, &commands, .{ .object = try command(allocator, "label") });
        var transition = try command(allocator, "room_transition");
        try put(allocator, &transition, "destination", try str(allocator, target.destination));
        try put(allocator, &transition, "x", integer(target.spawn.x));
        try put(allocator, &transition, "y", integer(target.spawn.y));
        try add(allocator, &commands, .{ .object = transition });
        try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    }
    return finishChoiceProgram(allocator, id, index, "none", conditions, selection, commands, &anchors);
}

pub fn innPrice(data: []const u8, rate_index: u8) !i64 {
    const root = (try pointerAt(data, 0)) orelse return error.UnsupportedScript;
    const arguments = (try pointerAt(data, root + 16)) orelse return error.UnsupportedScript;
    const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, rate_index))) orelse return error.UnsupportedScript;
    const rate = (try pointerAt(data, context)) orelse return error.UnsupportedScript;
    if (data.len - rate < 2) return error.UnsupportedScript;
    return @as(i64, data[rate]) * data[rate + 1];
}

pub fn compileLocalChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, menu: LocalChoice, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, texts: *std.json.Array) !Compiled {
    const id = try str(allocator, program_id);
    var commands = array(allocator);
    var anchors = array(allocator);
    var greeting = array(allocator);
    for (try decodeTextTokens(allocator, data, try menu.greeting.resolve(data, record))) |token| try add(allocator, &greeting, try tokenValue(allocator, token));
    try appendBoxDialogue(allocator, &commands, &anchors, id, try internBodyText(allocator, texts, room, .{ .array = greeting }), point, null);
    if (menu.greeting_wait) try add(allocator, &commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
    // Parity: staying and declining are offered here; Save is in the pause
    // menu. Keep the source save arm's structure/wait, but not its service.
    const stay_menu = menu.effect == .stay;
    const choices = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try menu.options.resolve(data, record)), 2, stay_menu);
    try appendBoxDialogue(allocator, &commands, &anchors, id, try internBodyText(allocator, texts, room, try tokensValue(allocator, choices)), point, 2);
    if (stay_menu) try add(allocator, &commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
    var branch = try command(allocator, "branch_choice");
    const branch_index = commands.items.len;
    try put(allocator, &branch, "target", null);
    try add(allocator, &commands, .{ .object = branch });
    try add(allocator, &commands, .{ .object = try command(allocator, "label") });
    switch (menu.effect) {
        .stay => |stay_menu_args| {
            var stay = try command(allocator, "inn_stay");
            try put(allocator, &stay, "amount", integer(try innPrice(data, stay_menu_args.rate_index)));
            try add(allocator, &commands, .{ .object = stay });
        },
        .fade => {
            try appendFade(allocator, &commands, true);
            try appendFade(allocator, &commands, false);
        },
    }
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    try put(allocator, &commands.items[branch_index], "target", integer(@intCast(commands.items.len)));
    try add(allocator, &commands, .{ .object = try command(allocator, "label") });
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    if (stay_menu) {
        try add(allocator, &commands, .{ .object = try command(allocator, "label") });
        if (menu.effect.stay.save_wait) try add(allocator, &commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
        try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    }
    return finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, commands, &anchors);
}

pub fn compileGraphCustomization(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, facility: Facility) !Compiled {
    var tokens = array(allocator);
    try tokens.appendSlice((try speakerTokens(allocator, facility.prompt())).array.items);
    try add(allocator, &tokens, .{ .object = try command(allocator, "newline") });
    try tokens.appendSlice((try speakerTokens(allocator, "Leave")).array.items);
    const text_id = try internBodyText(allocator, dialogue.texts, room, .{ .array = tokens });
    const id = try str(allocator, program_id);
    var cmds = array(allocator);
    var anchors = array(allocator);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, null, 2);
    var branch = try command(allocator, "branch_choice");
    try put(allocator, &branch, "target", integer(@intCast(cmds.items.len + 2)));
    try add(allocator, &cmds, .{ .object = branch });
    var service = try command(allocator, "service");
    try put(allocator, &service, "facility", try str(allocator, @tagName(facility)));
    try add(allocator, &cmds, .{ .object = service });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    return finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &anchors);
}

pub fn compileGraphClosedInn(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
    const text_id = try internBodyText(allocator, dialogue.texts, room, try speakerTokens(allocator, "No rooms are available tonight."));
    const id = try str(allocator, program_id);
    var cmds = array(allocator);
    var anchors = array(allocator);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, null, null);
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    return finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &anchors);
}

pub fn compileGraphRecovery(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, menu: RecoveryMenu, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *std.json.Array) !Compiled {
    const source = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try menu.options.resolve(data, record)), 3, false);
    var choices = array(allocator);
    var expected = array(allocator);
    for (menu.arms, 0..) |arm, i| {
        if (i != 0) {
            try add(allocator, &choices, .{ .object = try command(allocator, "newline") });
            try add(allocator, &expected, .{ .object = try command(allocator, "newline") });
        }
        const label: []const u8 = switch (arm) {
            .rest => "Rest",
            .leave => "Leave",
            .save => "Save",
        };
        try choices.appendSlice((try speakerTokens(allocator, label)).array.items);
        try expected.appendSlice((try speakerTokens(allocator, if (arm != .leave) label else if (i == 0) "Don't save" else "Don't rest")).array.items);
    }
    const actual_bytes = try identity.emitCompact(allocator, try tokensValue(allocator, source));
    defer allocator.free(actual_bytes);
    const expected_bytes = try identity.emitCompact(allocator, .{ .array = expected });
    defer allocator.free(expected_bytes);
    if (!std.mem.eql(u8, actual_bytes, expected_bytes)) return error.InvalidText;
    const id = try str(allocator, program_id);
    var cmds = array(allocator);
    var anchors = array(allocator);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, room, .{ .array = choices }), null, 3);
    const branch_index = cmds.items.len;
    try add(allocator, &cmds, .{ .object = try command(allocator, "branch_choice") });
    var targets = array(allocator);
    for (menu.arms, 0..) |arm, i| {
        if (i != 0) try add(allocator, &targets, integer(@intCast(cmds.items.len)));
        switch (arm) {
            .rest => try add(allocator, &cmds, .{ .object = try command(allocator, "party_restore") }),
            .save => {
                var save = try command(allocator, "service");
                try put(allocator, &save, "facility", try str(allocator, "save_point"));
                try add(allocator, &cmds, .{ .object = save });
            },
            .leave => {},
        }
        try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    }
    try put(allocator, &cmds.items[branch_index], "targets", .{ .array = targets });
    return finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &anchors);
}

pub fn compileHarborSailingChoice(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, landing: [2]u8, texts: *std.json.Array) !Compiled {
    var cmds = array(allocator);
    var anchors = array(allocator);
    var options = (try speakerTokens(allocator, "Set sail")).array;
    try add(allocator, &options, .{ .object = try command(allocator, "newline") });
    try options.appendSlice((try speakerTokens(allocator, "Stay ashore")).array.items);
    const id = try str(allocator, program_id);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, room, .{ .array = options }), null, 2);
    var branch = try command(allocator, "branch_choice");
    var jump = try command(allocator, "jump");
    try put(allocator, &branch, "target", integer(@intCast(cmds.items.len + 2)));
    try put(allocator, &jump, "target", integer(@intCast(cmds.items.len + 3)));
    try add(allocator, &cmds, .{ .object = branch });
    try add(allocator, &cmds, .{ .object = jump });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    var mode = try command(allocator, "world_mode");
    try put(allocator, &mode, "code", integer(12));
    try add(allocator, &cmds, .{ .object = mode });
    var transition = try command(allocator, "world_transition");
    try put(allocator, &transition, "destination", try str(allocator, "world_j"));
    try put(allocator, &transition, "x", integer(landing[0]));
    try put(allocator, &transition, "y", integer(landing[1]));
    try add(allocator, &cmds, .{ .object = transition });
    return finishChoiceProgram(allocator, id, index, "none", conditions, selection, cmds, &anchors);
}

pub fn compileCameraPush(allocator: std.mem.Allocator, push: CameraPush, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands = array(allocator);
    var facing = try command(allocator, "actor_transition");
    try put(allocator, &facing, "actor", try str(allocator, "hero"));
    try put(allocator, &facing, "transition", integer(push.transition));
    try add(allocator, &commands, .{ .object = facing });
    const profile: CameraRequest = .{
        .dx = @intCast(push.dx),
        .dy = @intCast(push.dy),
        .updates = @intCast(push.updates),
        .repeats = @intCast(push.repeats),
    };
    var wait = try commandWait(allocator, "camera_push");
    try put(allocator, &wait, "id", try str(allocator, "camera_push"));
    var camera = try command(allocator, "camera_push");
    try put(allocator, &camera, "push", profile);
    try put(allocator, &camera, "wait", .{ .object = wait });
    try add(allocator, &commands, .{ .object = camera });
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    var anchors = array(allocator);
    return finishChoiceProgram(allocator, try str(allocator, program_id), index, "none", conditions, selection, commands, &anchors);
}

pub fn compileRecruitChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, offer: RecruitOffer, room: []const u8, entity: region.Entity, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, bindings: *const ItemBindings) !Compiled {
    const id = try str(allocator, program_id);
    const point: collision.Point = .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    var cmds = array(allocator);
    var anchors = array(allocator);
    for (offer.greeting.slice()) |line| try dialogue.line(allocator, data, record, room, id, point, line, &cmds, &anchors);
    try appendReplyTiming(allocator, &cmds, offer.before_choices);
    const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try offer.choices.resolve(data, record)), 2, false);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, dialogue.texts, room, try tokensValue(allocator, options)), point, 2);
    const branch_index = cmds.items.len;
    var branch = try command(allocator, "branch_choice");
    try put(allocator, &branch, "target", null);
    try add(allocator, &cmds, .{ .object = branch });
    try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
    try appendReplyTiming(allocator, &cmds, offer.before_accept);
    for (offer.accept.slice()) |line| try dialogue.line(allocator, data, record, room, id, point, line, &cmds, &anchors);
    try appendReplyTiming(allocator, &cmds, offer.after_accept);
    try appendReplyTiming(allocator, &cmds, .{ .ticks = 3 });
    try dialogue.line(allocator, data, record, room, id, point, .{ .text = offer.confirmation, .speaker = offer.character }, &cmds, &anchors);
    try appendReplyTiming(allocator, &cmds, .{ .wait = true });
    var toggle = try command(allocator, "recruit_toggle");
    try put(allocator, &toggle, "index", integer(offer.character));
    try add(allocator, &cmds, .{ .object = toggle });
    if (offer.join_advances) |advances| {
        var join = try command(allocator, "party_join");
        // These are 04_PLAY IDs, not MAIN portrait indices.
        try put(allocator, &join, "character", try str(allocator, if (offer.character == 69) "meese" else "maas"));
        if (advances != 0) try put(allocator, &join, "level_advances", integer(advances));
        try add(allocator, &cmds, .{ .object = join });
    }
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    try put(allocator, &cmds.items[branch_index], "target", integer(@intCast(cmds.items.len)));
    try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
    try appendReplyTiming(allocator, &cmds, offer.before_decline);
    for (offer.decline.slice()) |line| try dialogue.line(allocator, data, record, room, id, point, line, &cmds, &anchors);
    if (offer.decline_service) |service| {
        try appendReplyTiming(allocator, &cmds, .{ .wait = true });
        try add(allocator, &cmds, try serviceCommand(allocator, data, 3, service, bindings));
    }
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    return finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &anchors);
}

pub fn compileSharedShop(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, evt: SharedShopEvent, spec: RoomSpec, entity: region.Entity, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *std.json.Array, bindings: *const ItemBindings, owner: ?usize, reload: ?MenuTarget) !Compiled {
    const id = try str(allocator, program_id);
    const point: collision.Point = .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    var cmds = array(allocator);
    var anchors = array(allocator);
    switch (evt) {
        .offer => |offer| {
            if (offer.preliminary) |first| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, first.text, spec.id, texts), point, null);
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, first.option, spec.id, texts), point, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            }
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, offer.greeting, spec.id, texts), point, null);
            const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try offer.options.resolve(data, record)), 2, false);
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, spec.id, try tokensValue(allocator, options)), point, 2);
            try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            const branch_index = cmds.items.len;
            var branch = try command(allocator, "branch_choice");
            try put(allocator, &branch, "target", null);
            try add(allocator, &cmds, .{ .object = branch });
            try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
            try appendReplyTiming(allocator, &cmds, offer.pre_accept);
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, offer.accept, spec.id, texts), point, null);
            try appendReplyTiming(allocator, &cmds, offer.post_accept);
            if (offer.accept_item) |item| try appendInventoryTake(allocator, &cmds, bindings, item);
            if (offer.recruitment) |recruitment| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, recruitment.confirmation, spec.id, texts), point, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
                var toggle = try command(allocator, "recruit_toggle");
                try put(allocator, &toggle, "index", integer(spec.shop_character));
                try add(allocator, &cmds, .{ .object = toggle });
                if (recruitment.advances) |advances| {
                    var join = try command(allocator, "party_join");
                    try put(allocator, &join, "character", try str(allocator, "moose"));
                    if (advances != 0) try put(allocator, &join, "level_advances", integer(advances));
                    try add(allocator, &cmds, .{ .object = join });
                }
            }
            if (offer.fade) {
                try appendFade(allocator, &cmds, true);
                try appendFade(allocator, &cmds, false);
            }
            if (offer.reload) |w| try appendReplyTiming(allocator, &cmds, .{ .ticks = w.delay_ticks });
            const jump_index = cmds.items.len;
            var jump = try command(allocator, "jump");
            try put(allocator, &jump, "target", null);
            try add(allocator, &cmds, .{ .object = jump });
            try put(allocator, &cmds.items[branch_index], "target", integer(@intCast(cmds.items.len)));
            try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
            try appendReplyTiming(allocator, &cmds, offer.pre_decline);
            if (offer.decline) |decline| try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, decline, spec.id, texts), point, null);
            if (offer.service_wait) try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            if (offer.service) |call| try add(allocator, &cmds, try serviceCommand(allocator, data, call.selector, call.index, bindings));
            if (offer.decline_item) |item| try appendInventoryTake(allocator, &cmds, bindings, item);
            if (reload != null) try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
            try put(allocator, &cmds.items[jump_index], "target", integer(@intCast(cmds.items.len)));
            if (reload) |target| {
                var transition = try command(allocator, "room_transition");
                try put(allocator, &transition, "destination", try str(allocator, target.destination));
                try put(allocator, &transition, "x", integer(target.spawn.x));
                try put(allocator, &transition, "y", integer(target.spawn.y));
                try add(allocator, &cmds, .{ .object = transition });
            } else try add(allocator, &cmds, .{ .object = try command(allocator, "label") });
        },
        .service => |service| {
            if (service.greeting) |greeting| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, greeting, spec.id, texts), point, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            }
            try add(allocator, &cmds, try serviceCommand(allocator, data, service.call.selector, service.call.index, bindings));
        },
        .talk => |ref| try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, ref, spec.id, texts), point, null),
    }
    if (reload == null) try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    if (owner != null) for (anchors.items) |*entry| {
        _ = entry.object.orderedRemove("point");
        try put(allocator, &entry.object, "interaction_actor", boolean(true));
    };
    var compiled = try finishChoiceProgram(allocator, id, index, "interaction", conditions, selection, cmds, &anchors);
    if (owner) |owner_index| {
        var owners = array(allocator);
        try add(allocator, &owners, try str(allocator, try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, owner_index, spec.shop_character })));
        try put(allocator, &compiled.program.object, "owner_actors", .{ .array = owners });
    }
    return compiled;
}

pub fn compileChest(allocator: std.mem.Allocator, main_body: []const u8, chest: Chest, bindings: *const ItemBindings, room: []const u8, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, texts: *std.json.Array) !Compiled {
    const tag = bindings.get(chest.item) orelse return error.UnsupportedScript;
    const id = try str(allocator, program_id);
    const acquisition = try internBodyText(allocator, texts, room, try acquisitionTokens(allocator, main_body, chest.item));
    const full = try internBodyText(allocator, texts, room, try speakerTokens(allocator, "Carrying too many items."));
    var commands = array(allocator);
    var anchors = array(allocator);
    var grant = try command(allocator, "chest_grant");
    try put(allocator, &grant, "item_name", try str(allocator, tag));
    try put(allocator, &grant, "failure_target", integer(0));
    if (chest.flag) |flag| try put(allocator, &grant, "flag", try storyFlag(allocator, flag[0], flag[1]));
    try add(allocator, &commands, .{ .object = grant });
    // Parity: source 41 74 is omitted by Python; setup/waits are normalized.
    try appendBoxDialogue(allocator, &commands, &anchors, id, acquisition, null, null);
    try add(allocator, &commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
    var delay = try command(allocator, "delay");
    try put(allocator, &delay, "updates", integer(25));
    var wait = try commandWait(allocator, "delay");
    try put(allocator, &wait, "id", try str(allocator, "delay"));
    try put(allocator, &delay, "wait", .{ .object = wait });
    try add(allocator, &commands, .{ .object = delay });
    const jump = commands.items.len;
    var success = try command(allocator, "jump");
    try put(allocator, &success, "target", integer(0));
    try add(allocator, &commands, .{ .object = success });

    try put(allocator, &commands.items[0], "failure_target", integer(@intCast(commands.items.len)));
    try add(allocator, &commands, .{ .object = try command(allocator, "label") });
    try appendBoxDialogue(allocator, &commands, &anchors, id, acquisition, null, null);
    try appendBoxDialogue(allocator, &commands, &anchors, id, full, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, null);
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });
    try put(allocator, &commands.items[jump], "target", integer(@intCast(commands.items.len)));
    try add(allocator, &commands, .{ .object = try command(allocator, "label") });
    try add(allocator, &commands, .{ .object = try command(allocator, "end_stream") });

    var program = object(allocator);
    try put(allocator, &program, "id", id);
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(index)));
    try put(allocator, &program, "trigger", try str(allocator, "interaction"));
    var condition_array = array(allocator);
    for (conditions) |condition| try add(allocator, &condition_array, try termValue(allocator, condition));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    try put(allocator, &program, "selection", .{ .array = array(allocator) });
    try put(allocator, &program, "commands", .{ .array = commands });
    return .{ .program = .{ .object = program }, .anchors = try anchors.toOwnedSlice(), .text_value = null, .prefix = null };
}

pub fn compileMoneyChest(allocator: std.mem.Allocator, chest: MoneyChest, room: []const u8, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, texts: *std.json.Array) !Compiled {
    const id = try str(allocator, program_id);
    var cmds = array(allocator);
    var anchors = array(allocator);
    var story = try command(allocator, "story_or");
    try put(allocator, &story, "flag", try storyFlag(allocator, chest.flag[0], chest.flag[1]));
    try add(allocator, &cmds, .{ .object = story });
    var money = try command(allocator, "money_edit");
    try put(allocator, &money, "parameter", integer(3));
    try put(allocator, &money, "amount", integer(chest.amount));
    try add(allocator, &cmds, .{ .object = money });
    const message = try std.fmt.allocPrint(allocator, "{d} bits acquired!", .{chest.amount});
    const text_id = try internBodyText(allocator, texts, room, try speakerTokens(allocator, message));
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, null);
    try appendReplyTiming(allocator, &cmds, .{ .wait = true });
    try add(allocator, &cmds, .{ .object = try command(allocator, "end_stream") });
    return finishChoiceProgram(allocator, id, index, "interaction", conditions, &.{}, cmds, &anchors);
}

pub fn compileQualifiedWarp(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, explicit_grid: ?collision.Grid) !Compiled {
    if (spec.direct_warps.len == 0)
        return compileRoomTransition(allocator, data, spec, index, entity, program_id, conditions, selection, explicit_grid.?);
    const warp = spec.direct_warps[index] orelse return error.UnsupportedScript;
    const grid = (try destinationGrid(allocator, data, warp.room)) orelse return error.UnsupportedRoom;
    defer grid.deinit(allocator);
    var exit_spec = spec;
    exit_spec.transition_room = warp.room;
    exit_spec.transition_destination = try siblingRoomId(allocator, spec.id, warp.room);
    var normalized_entity = entity;
    normalized_entity.stream_offsets[2] = entity.stream_offsets[2].? + warp.local_prefix;
    return compileRoomTransition(allocator, data, exit_spec, index, normalized_entity, program_id, conditions, selection, grid);
}
