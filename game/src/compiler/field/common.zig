//! Low-level binary readers, command builders, chest/service/dialogue helpers, and predicates.
const std = @import("std");
const zon_load = @import("zon_load");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const items = @import("../items.zig");
const ps1 = @import("../ps1_release.zig");
const ps1_reader = @import("../ps1_reader.zig");
const region = @import("../region.zig");
const text = @import("../text.zig");
const field_ast = @import("../field_ast.zig");
const choreography = @import("../field_graph_choreography.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const CommandKind = field_ast.CommandKind;
const WaitBuilder = command_builder.Record(field_ast.Wait);
const AreaAction = @typeInfo(@FieldType(field_ast.Command, "area")).optional.child;
const AreaBuilder = command_builder.Record(AreaAction);
const InventoryBuilder = command_builder.Record(field_ast.InventoryEdit);
const CameraRequest = @typeInfo(@FieldType(field_ast.Command, "push")).optional.child;
const messages = @import("../field_message.zig");
const TextRef = messages.OverlayRef;
const readTextRef = messages.readOverlay;
const takeRef = messages.takeOverlay;
const areaTextOffset = messages.areaTextOffset;
const room_dialogue = @import("../field_dialogue_pool.zig");
const DialogueAnchors = room_dialogue.DialogueAnchors;
const TextList = room_dialogue.TextList;
const internBodyText = room_dialogue.internBodyText;
const appendBoxDialogue = room_dialogue.appendBoxDialogue;
const DialoguePool = room_dialogue.DialoguePool;
const tokens_mod = @import("../field_tokens.zig");
const normalizeMenuText = tokens_mod.normalizeMenuText;
const speakerTokens = tokens_mod.speakerTokens;

pub fn decodeTextTokens(allocator: std.mem.Allocator, data: []const u8, offset: usize) ![]field_ast.Token {
    if (main_layout.id.isJapanese()) return tokens_mod.decodeJapaneseTokens(allocator, data, offset);
    return tokens_mod.decodeTextTokens(allocator, data, offset);
}
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const storyFlagTyped = pred_mod.storyFlagTyped;
const selectionRange = pred_mod.selectionRange;
const runtime_field = @import("field");
const runtime_events = @import("field_events");
const overlay_base: u32 = 0x80010000;
comptime {
    _ = runtime_field.Package;
    _ = runtime_events.BattleRooms.Packet;
}

const types_mod = @import("types.zig");
const BoatChoice = types_mod.BoatChoice;
const BranchFixup = types_mod.BranchFixup;
const CameraPush = types_mod.CameraPush;
const CameraTransfer = types_mod.CameraTransfer;
const Chest = types_mod.Chest;
const Compiled = types_mod.Compiled;
const DirectWarp = types_mod.DirectWarp;
const DiscoveredInteraction = types_mod.DiscoveredInteraction;
const EventTrackCommand = types_mod.EventTrackCommand;
const EventTracks = types_mod.EventTracks;
const Facility = types_mod.Facility;
const FloorMenuSource = types_mod.FloorMenuSource;
const GateSwap = types_mod.GateSwap;
const GraphHandoff = types_mod.GraphHandoff;
const ItemBindings = types_mod.ItemBindings;
const LocalChoice = types_mod.LocalChoice;
const MenuTarget = types_mod.MenuTarget;
const MoneyChest = types_mod.MoneyChest;
const ProgramBuild = types_mod.ProgramBuild;
const ProgramTrigger = types_mod.ProgramTrigger;
const RecoveryArm = types_mod.RecoveryArm;
const RecoveryMenu = types_mod.RecoveryMenu;
const RecruitLine = types_mod.RecruitLine;
const RecruitLines = types_mod.RecruitLines;
const RecruitOffer = types_mod.RecruitOffer;
const ReplyTiming = types_mod.ReplyTiming;
const RoomSpec = types_mod.RoomSpec;
const SceneryStage = types_mod.SceneryStage;
const SharedShopEvent = types_mod.SharedShopEvent;
const SharedShopOffer = types_mod.SharedShopOffer;
const ShopCall = types_mod.ShopCall;
const SourceExtent = types_mod.SourceExtent;
const TokenList = types_mod.TokenList;
const chest_reward_tail = types_mod.chest_reward_tail;
const command = types_mod.command;
const last_item_id = types_mod.last_item_id;
const pad_direction_masks = types_mod.pad_direction_masks;

pub fn hasQualifiedEntity(spec: RoomSpec, index: usize) bool {
    if (spec.qualified_entities.len > 0) {
        for (spec.qualified_entities) |entity_index| if (entity_index == index) return true;
        return false;
    }
    return index == spec.qualified_entity;
}

pub fn qualifiesEntity(spec: RoomSpec, index: usize, interaction: bool) bool {
    if (spec.kind == .boat_choice) return !interaction;
    if (spec.direct_warps.len != 0)
        return if (interaction) hasQualifiedEntity(spec, index) else spec.direct_warps[index] != null;
    return switch (spec.kind) {
        .floor_menu => !interaction and index < spec.floor_menus.len,
        .boat_choice => unreachable,
        .doorway => hasQualifiedEntity(spec, index) and !interaction,
        .conversation_service, .money_chest, .speaker_conversation, .story_interaction => hasQualifiedEntity(spec, index) and interaction,
        .mixed_story, .transition_conversation, .ordinary_dialogue_transition, .conversation_transition, .chest_transition, .cross_transition, .local_choice_transition => hasQualifiedEntity(spec, index),
        .transition => hasQualifiedEntity(spec, index) and !interaction,
        .service => if (spec.qualified_entity == 255) interaction else index == spec.qualified_entity and interaction,
        .conversation => interaction,
    };
}

/// Python's population rule: an interaction without character-construction
/// flag 0x101 is an event prop even when its raw ID is nonzero. A null
/// classifier on a constructed actor record is an inherited reservation.
pub fn isCharacterRecord(entity: region.Entity, interaction: bool) bool {
    if (entity.id == 0) return false;
    if (interaction and entity.flags & 0x101 == 0) return false;
    if (entity.flags & 0x101 != 0 and entity.stream_offsets[0] == null) return false;
    return true;
}

pub const readU16 = ps1_reader.readU16;
pub const readU32 = ps1_reader.readU32;

pub fn pointerAt(data: []const u8, offset: usize) !?usize {
    return ps1_reader.pointerOpt(data, offset, overlay_base);
}

pub fn catalogSource(entries: []const catalog_reader.CatalogEntry, path: []const u8) !SourceExtent {
    for (entries) |entry| {
        if (!entry.dir and std.mem.eql(u8, entry.path, path)) return .{ .lba = entry.lba, .size = entry.size };
    }
    return error.CatalogRowMissing;
}

pub fn makeProgram(allocator: std.mem.Allocator, id: []const u8, index: usize, trigger: ProgramTrigger, conditions: []const Term, selection: []const field_ast.Selection, commands: CommandList) !ProgramBuild {
    const guards = try allocator.alloc(field_ast.Condition, conditions.len);
    for (conditions, guards) |term, *guard| guard.* = .{
        .kind = switch (term.kind) {
            .story_mask_set => .story_mask_set,
            .story_mask_clear => .story_mask_clear,
            else => return error.UnsupportedPredicate,
        },
        .flag = term.flag orelse return error.UnsupportedPredicate,
    };
    return .{
        .id = id,
        .entity = @intCast(index),
        .trigger = trigger,
        .conditions = guards,
        .selection = try allocator.dupe(field_ast.Selection, selection),
        .commands = commands.items,
    };
}

pub fn auxiliaryPartyCommand(args: []const u8) !CommandBuilder {
    if (args.len != 2) return error.UnsupportedScript;
    const kind: @FieldType(AreaAction, "kind") = if (args[0] == 0) .auxiliary_party_add else .auxiliary_party_remove;
    var cmd = command(.area_action);
    cmd.setRecord(.area, AreaBuilder.from(.{ .kind = kind, .character = args[1] }));
    return cmd;
}

pub fn recruitFlagCommand(args: []const u8) !CommandBuilder {
    if (args.len == 1 and args[0] < 108) return .from(.{ .kind = .recruit_toggle, .index = args[0] });
    if (args.len == 2 and args[0] == 0xFF and args[1] < 108)
        return .from(.{ .kind = .recruit_toggle, .index = args[1], .mask = 1 });
    return error.UnsupportedScript;
}

pub fn storyFlagEdit(allocator: std.mem.Allocator, edit: enum { set, clear }, index: u8, mask: u8) !CommandBuilder {
    return .from(.{ .kind = if (edit == .set) CommandKind.story_or else CommandKind.story_andnot, .flag = try storyFlagTyped(allocator, index, mask) });
}

pub fn storyFlagCommand(allocator: std.mem.Allocator, row: region.EventRow) !CommandBuilder {
    if ((row.op != 0x09 and row.op != 0x29) or row.operands.len != 2) return error.UnsupportedScript;
    return storyFlagEdit(allocator, if (row.op == 0x09) .set else .clear, row.operands[0], row.operands[1]);
}

// MAIN's 4C handler reads the amount from the instruction itself. A balance
// predicate can live on the actor, on a preceding branch, or nowhere at all.
pub fn fieldMoneyCommand(args: []const u8) !CommandBuilder {
    if (args.len < 2) return error.UnsupportedScript;
    const amount: u32 = switch (args[0]) {
        0 => if (args[1] == 0 and args.len == 3) @as(u32, args[2]) * 10000 else if (args[1] != 0 and args.len == 2) @as(u32, args[1]) * 100 else return error.UnsupportedScript,
        1 => if (args.len == 2) @as(u32, args[1]) * 100 else return error.UnsupportedScript,
        3 => if (args.len == 4) args[1] + @as(u32, args[2]) * 100 + @as(u32, args[3]) * 10000 else return error.UnsupportedScript,
        else => return error.UnsupportedScript,
    };
    return .from(.{ .kind = .money_edit, .parameter = args[0], .amount = amount });
}

/// Lower the shared `0x43` service selectors. Selector 3 resolves its limit
/// byte through the argument/context table; selector 2 maps shop stock through
/// the canonical item ledger. Selectors 4/5 carry their source index directly.
pub fn serviceCommand(allocator: std.mem.Allocator, data: []const u8, selector: u8, index: u8, bindings: *const ItemBindings) !CommandBuilder {
    if (selector < 2 or selector > 5) return error.InvalidService;
    var resolved_index = index;
    if (selector == 3) {
        const root = (try pointerAt(data, 0)) orelse return error.InvalidService;
        const arguments = (try pointerAt(data, root + 16)) orelse return error.InvalidService;
        const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, index))) orelse return error.InvalidService;
        const limit = (try pointerAt(data, context)) orelse return error.InvalidService;
        if (limit >= data.len or data[limit] == 0) return error.InvalidService;
        resolved_index = data[limit];
    }
    var cmd = command(.service);
    cmd.set(.selector, selector);
    cmd.set(.index, resolved_index);
    if (selector == 2) {
        const root = (try pointerAt(data, 0)) orelse return error.InvalidService;
        const arguments = (try pointerAt(data, root + 16)) orelse return error.InvalidService;
        const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, index))) orelse return error.InvalidService;
        const stock = (try pointerAt(data, context)) orelse return error.InvalidService;
        var shop_items: std.ArrayList([]const u8) = .empty;
        var cursor = stock;
        while (cursor < data.len and data[cursor] != 0) : (cursor += 1) {
            if (bindings.get(data[cursor])) |tag| try shop_items.append(allocator, tag);
        }
        if (cursor >= data.len) return error.InvalidService;
        cmd.set(.shop_items, shop_items.items);
    }
    return cmd;
}

pub fn conversationAnchor(entity: region.Entity, placed: bool, selection: []const field_ast.Selection, half_width: usize, half_height: usize) collision.Point {
    if (placed) return .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    const width: i64 = @intCast(half_width);
    const height: i64 = @intCast(half_height);
    const x = if (selectionRange(selection, .hero_x_inclusive)) |range|
        std.math.clamp(@divTrunc(range.first + @min(range.last, width - 1), 2), 0, width - 1)
    else
        @divTrunc(width, 2);
    const y = if (selectionRange(selection, .hero_y_inclusive)) |range|
        std.math.clamp(@divTrunc(range.first + @min(range.last, height - 1), 2), 0, height - 1)
    else
        @divTrunc(height, 2);
    return .{ .x = x * 8, .y = y * 8 };
}

pub fn compileConversation(allocator: std.mem.Allocator, data: []const u8, main_body: []const u8, record: region.RoomRecord, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, program_trigger: ProgramTrigger, alignment: ?collision.Point, placed: bool, half_width: usize, half_height: usize, bindings: *const ItemBindings, texts: *TextList) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var message: ?messages.Record = null;
    var ended = false;
    var leading_commands: CommandList = .empty;
    var tail_commands: CommandList = .empty;
    var story_count: usize = 0;
    var wait_event_count: usize = 0;
    var service_count: usize = 0;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        switch (row.op) {
            0x01, 0x02, 0x0C, 0x00, 0x03, 0x0F, 0x07, 0x0B, 0x11, 0x18, 0x1E, 0x20, 0x3E, 0x0D, 0x12 => {},
            0x09 => {
                if (spec.kind != .transition_conversation or message != null or row.operands.len < 2) return error.UnsupportedScript;
                story_count += 1;
                try leading_commands.append(allocator, try storyFlagCommand(allocator, row));
            },
            0x4C => {
                if (spec.kind != .transition_conversation or !std.mem.eql(u8, row.operands, &.{ 0, 0x32 })) return error.UnsupportedScript;
                try leading_commands.append(allocator, try fieldMoneyCommand(row.operands));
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
            0x04, 0x1C => {
                if (message != null) return error.UnsupportedScript;
                const ref = try messages.Reference.fromRow(row);
                message = try ref.englishRecord(data, record, main_body, main_layout);
            },
            0x46 => {
                if ((spec.kind != .conversation_service and spec.kind != .transition_conversation) or message == null) return error.UnsupportedScript;
                wait_event_count += 1;
                try tail_commands.append(allocator, command(.wait_event_flags_low2));
            },
            0x43 => {
                if ((spec.kind != .conversation_service and spec.kind != .transition_conversation) or message == null or row.operands.len < 2) return error.UnsupportedScript;
                service_count += 1;
                try tail_commands.append(allocator, try serviceCommand(allocator, data, row.operands[0], row.operands[1], bindings));
            },
            else => return error.UnsupportedScript,
        }
    }
    if (!ended or message == null) return error.UnsupportedScript;
    if (spec.kind == .conversation_service and (wait_event_count != 1 or service_count != 1)) return error.UnsupportedScript;
    if (spec.kind == .transition_conversation and !((story_count == 1 and wait_event_count == 1 and service_count == 0) or (story_count == 0 and wait_event_count == 1 and service_count == 1))) return error.UnsupportedScript;
    const tokens = try decodeTextTokens(allocator, message.?.bytes, message.?.start);
    const text_id = try texts.appendBody(allocator, spec.id, tokens);

    var commands: CommandList = .empty;
    try commands.appendSlice(allocator, leading_commands.items);
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &commands, &anchors, program_id, text_id, conversationAnchor(entity, placed, selection, half_width, half_height), null);
    if (alignment) |destination| try appendHeroAlignment(allocator, &commands, destination);
    try commands.appendSlice(allocator, tail_commands.items);
    try commands.append(allocator, command(.end_stream));

    return finishChoiceProgram(allocator, program_id, entity_index, program_trigger, conditions, selection, commands, &anchors);
}

pub fn loadItemBindings(allocator: std.mem.Allocator, bytes: []const u8) !ItemBindings {
    const Ledger = struct {
        schema: []const u8,
        items: []const struct {
            source_item_id: u16,
            controller: struct { kind: enum { unbound, items_enum }, tag: ?[]const u8 = null },
        },
    };
    const ledger = try zon_load.parseFromSliceLeaky(Ledger, allocator, bytes, .{ .ignore_unknown_fields = true });
    if (!std.mem.eql(u8, ledger.schema, "suikoden-item-shared-ledger/1")) return error.InvalidService;
    var bindings = ItemBindings.init(allocator);
    errdefer bindings.deinit();
    for (ledger.items) |item| {
        if (item.controller.kind != .items_enum) continue;
        const tag = item.controller.tag orelse return error.InvalidService;
        const entry = try bindings.getOrPut(item.source_item_id);
        if (entry.found_existing) return error.InvalidService;
        entry.value_ptr.* = tag;
    }
    return bindings;
}

pub fn compileService(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, bindings: *const ItemBindings) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var commands: CommandList = .empty;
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
            try appendReplyTiming(allocator, &commands, .{ .ticks = row.operands[0] });
            continue;
        }
        if (row.op != 0x43 or row.operands.len < 2) return error.UnsupportedScript;
        service_count += 1;
        try commands.append(allocator, try serviceCommand(allocator, data, row.operands[0], row.operands[1], bindings));
    }
    if (!ended or service_count != 1) return error.InvalidService;
    try commands.append(allocator, command(.end_stream));
    return .{ .program = try makeProgram(allocator, program_id, entity_index, .interaction, &.{}, &.{}, commands), .anchors = &.{} };
}

/// Lower the qualified one-write story subset. `0x09` sets scenario bits;
/// ordinary mixed-story streams may also carry a leading `0x41` request and
/// use `0x29` to clear bits. Unsupported control flow fails loudly.
pub fn compileStoryProgram(allocator: std.mem.Allocator, data: []const u8, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, program_trigger: ProgramTrigger, allow_area_request: bool) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const rows = try region.decodeStream(allocator, data, start, 128);
    var commands: CommandList = .empty;
    var story_count: usize = 0;
    var ended = false;
    for (rows) |row| {
        if (row.op == 0xFD) {
            ended = true;
            break;
        }
        if (row.op == 0x41 and allow_area_request and row.operands.len >= 1) continue;
        if (row.op == 0x29 and !allow_area_request) return error.UnsupportedScript;
        story_count += 1;
        try commands.append(allocator, try storyFlagCommand(allocator, row));
    }
    if (!ended or story_count != 1) return error.UnsupportedScript;
    try commands.append(allocator, command(.end_stream));
    return .{ .program = try makeProgram(allocator, program_id, entity_index, program_trigger, conditions, selection, commands), .anchors = &.{} };
}

pub fn roomTransition(destination: []const u8, spawn: collision.Point) CommandBuilder {
    return .from(.{ .kind = .room_transition, .destination = destination, .x = @as(i32, @intCast(spawn.x)), .y = @as(i32, @intCast(spawn.y)) });
}

pub fn worldTransition(destination: []const u8, half_x: i64, half_y: i64) CommandBuilder {
    return .from(.{ .kind = .world_transition, .destination = destination, .x = @as(i32, @intCast(half_x)), .y = @as(i32, @intCast(half_y)) });
}

/// Strict ordinary-event lowering for VG1 room 1. Python abstracts source
/// box 1/layout 0x80 to box 0/layout 0, omits Hero's code-8 image header and
/// box setup, preserves only the delay duration, and synthesizes a safe-exit
/// alignment. Those parity-only abstractions are pinned here.
pub fn compileOrdinaryDialogue(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, entity_index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, alignment: collision.Point, half_width: usize, half_height: usize, texts: *TextList) !Compiled {
    const start = entity.stream_offsets[2] orelse return error.UnsupportedScript;
    const ops = [_]u8{ 0x09, 0x0A, 0x17, 0x12, 0x1C, 0x02, 0x18, 0x46, 0xFD };
    const rows = try region.decodeStream(allocator, data, start, ops.len);
    defer allocator.free(rows);
    if (rows.len != ops.len) return error.UnsupportedScript;
    for (rows, ops) |row, op| if (row.op != op) return error.UnsupportedScript;
    if (!std.mem.eql(u8, rows[0].operands, &.{ 0xA2, 0x02 }) or
        !std.mem.eql(u8, rows[1].operands, &.{5}) or
        !std.mem.eql(u8, rows[2].operands, &.{0x80}) or
        !std.mem.eql(u8, rows[3].operands, &.{ 1, 8 }) or
        rows[4].operands[0] != 1) return error.UnsupportedScript;
    if (selectionRange(selection, .hero_x_inclusive) == null or selectionRange(selection, .hero_y_inclusive) == null) return error.UnsupportedScript;
    const anchor = conversationAnchor(entity, false, selection, half_width, half_height);
    const offset = try areaTextOffset(data, rows[4].operands[1], rows[4].operands[2]);
    const text_id = try texts.appendBody(allocator, spec.id, try decodeTextTokens(allocator, data, offset));

    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try commands.append(allocator, try storyFlagCommand(allocator, rows[0]));
    try appendReplyTiming(allocator, &commands, .{ .ticks = rows[1].operands[0] });
    try appendBoxDialogue(allocator, &commands, &anchors, program_id, text_id, anchor, null);
    try commands.append(allocator, command(.wait_event_flags_low2));
    try appendHeroAlignment(allocator, &commands, alignment);
    try commands.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, program_id, entity_index, .none, conditions, selection, commands, &anchors);
}

pub fn destinationGrid(allocator: std.mem.Allocator, data: []const u8, room: u8) !?collision.Grid {
    const record = (try region.roomRecord(data, room)) orelse return null;
    const section = (try region.sectionOffset(data, record.section)) orelse return null;
    return try collision.loadGroundGrid(allocator, data, section);
}

pub fn fortressChest(raw: []const u8) bool {
    return std.mem.startsWith(u8, raw, &.{ 9, 0xBB, 0x10, 0x29, 0xDC, 0x80, 0x49, 0x6D, 0x49, 0xFE, 2, 0x0C, 0x46, 0x0A, 5, 0x2F, 0x82, 0xFC, 0x43, 8, 0, 0xFD, 0xFC, 0xFD });
}

pub fn isDirectWarpPredicate(terms: []const u8) bool {
    var cursor: usize = 0;
    var axes: u2 = 0;
    var direction = false;
    var stage = false;
    for (0..20) |_| {
        if (cursor >= terms.len) return false;
        const op = terms[cursor];
        switch (op) {
            6 => return axes != 0,
            4 => {
                if (direction or terms.len - cursor < 2 or terms[cursor + 1] >= pad_direction_masks.len) return false;
                direction = true;
                cursor += 2;
            },
            1, 2, 0x0B, 0x0C => {
                const axis: u2 = if (op == 1 or op == 0x0B) 1 else 2;
                if (axes & axis != 0 or terms.len - cursor < 3) return false;
                if (@as(u16, terms[cursor + 1]) + (if (op <= 2) @as(u16, 2) else 0) > terms[cursor + 2]) return false;
                axes |= axis;
                cursor += 3;
            },
            7, 8 => {
                if (terms.len - cursor < 3 or terms[cursor + 2] == 0) return false;
                cursor += 3;
            },
            0x14 => {
                if (stage or terms.len - cursor < 3 or terms[cursor + 1] != 0xFF or
                    terms[cursor + 2] == 0 or terms[cursor + 2] > 4) return false;
                stage = true;
                cursor += 3;
            },
            else => return false,
        }
    }
    return false;
}

pub fn sourceTail(data: []const u8, offset: ?usize) []const u8 {
    const start = offset orelse return &.{};
    return if (start < data.len) data[start..] else &.{};
}

pub fn discoveredInertProp(data: []const u8, entity: region.Entity) bool {
    if (entity.id != 0 or entity.flags != 2 or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const event = sourceTail(data, entity.stream_offsets[1]);
    if (event.len < 4 or event[0] != 8 or event[2] == 0) return false;
    if (entity.stream_offsets[0] == null)
        return event[3] == 6 or std.mem.startsWith(u8, event[3..], &.{ 5, 6 });
    const classification = sourceTail(data, entity.stream_offsets[0]);
    return classification.len >= 4 and classification[3] == 6 and
        std.mem.eql(u8, classification[0..3], event[0..3]) and
        std.mem.startsWith(u8, event[3..], &.{ 5, 6 });
}

pub fn chestGuard(data: []const u8, entity: region.Entity) ?[2]u8 {
    if (entity.flags != 0x20 or entity.id != 0) return null;
    const class = sourceTail(data, entity.stream_offsets[0]);
    const event = sourceTail(data, entity.stream_offsets[1]);
    if (class.len < 4 or event.len < 5 or class[0] != 8 or class[2] == 0 or class[3] != 6 or
        !std.mem.eql(u8, class[0..3], event[0..3]) or !std.mem.eql(u8, event[3..5], &.{ 5, 6 })) return null;
    return class[1..3].*;
}

pub fn discoveredChest(data: []const u8, entity: region.Entity) ?Chest {
    const guard = chestGuard(data, entity) orelse return null;
    var action = sourceTail(data, entity.stream_offsets[2]);
    var flag: ?[2]u8 = null;
    if (std.mem.startsWith(u8, action, &.{9})) {
        if (action.len < 3 or !std.mem.eql(u8, action[1..3], &guard)) return null;
        flag = action[1..3].*;
        action = action[3..];
    }
    // Exact mode-0 failure body and mode-1 FC label. Other switch layouts,
    // sounds and extra story writes are outside this recognized family.
    if (action.len < 4 or !std.mem.startsWith(u8, action, &.{ 0x41, 0x74, 0x49 }) or
        action[3] == 0 or action[3] > last_item_id or
        !std.mem.startsWith(u8, action[4..], &chest_reward_tail)) return null;
    return .{ .item = action[3], .flag = flag };
}

pub fn chestStoryProp(data: []const u8, entity: region.Entity, width: usize, height: usize) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        entity.x_half > 0 and entity.x_half < width and entity.y_half > 0 and entity.y_half < height and
        std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) and
        raw.len >= 4 and raw[0] == 9 and raw[2] != 0 and raw[3] == 0xFD;
}

pub fn discoveredMoneyChest(data: []const u8, entity: region.Entity) ?MoneyChest {
    const guard = chestGuard(data, entity) orelse return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 14 or !std.mem.startsWith(u8, raw, &.{ 9, guard[0], guard[1], 0x41, 0x74, 0x4C, 3 }) or
        !std.mem.eql(u8, raw[10..14], &.{ 2, 0x0C, 0x46, 0xFD })) return null;
    const amount = @as(i64, raw[7]) + @as(i64, raw[8]) * 100 + @as(i64, raw[9]) * 10000;
    return if (amount > 0) .{ .flag = guard, .amount = amount } else null;
}

pub fn chestRecruitGuard(data: []const u8, entity: region.Entity) ?u8 {
    if (entity.flags != 3 or entity.id == 0 or entity.id >= 108) return null;
    const id: u8 = @intCast(entity.id);
    const guard = sourceTail(data, entity.stream_offsets[1]);
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 0x11, id, 6 }) or
        guard.len < 5 or guard[0] != 0x14 or guard[1] != 0xFF or guard[2] == 0 or guard[3] != 5 or guard[4] != 6) return null;
    return id;
}

pub fn graphChestRecruit(data: []const u8, entity: region.Entity, graph: region.FieldGraph) bool {
    const id = chestRecruitGuard(data, entity) orelse return false;
    for (graph.instructions, 0..) |instruction, i| {
        if (instruction.row.op != 0x45 or i + 1 >= graph.instructions.len) continue;
        const track = graph.instructions[i + 1].row;
        if (instruction.row.operands[0] == id and instruction.end == track.pc and track.op == 0x32 and
            choreography.reviewedMotion(track, .{}) and std.mem.startsWith(u8, data[graph.instructions[i + 1].end..], &.{ 0x33, 0x3A, track.operands[0], 0xFD })) return true;
    }
    return false;
}

pub threadlocal var main_layout: ps1.MainLayout = .reference;
pub threadlocal var jp_speaker_names: ?*const [256]?[]const u8 = null;
pub threadlocal var jp_money_suffix: ?[]const field_ast.Token = null;

pub fn mapMainVa(va: u32) u32 {
    if (main_layout.id == .north_america_1_1) return va;
    if (va >= 0x800C1800 and va < 0x800C3000) return main_layout.fieldTable(va);
    if (va >= 0x800C0800 and va < 0x800C1800) return main_layout.earlyTable(va);
    if (va >= 0x8012F000 and va < 0x80134000) return main_layout.fieldEarlyCode(va);
    if (va >= 0x80134000 and va < 0x80141000) return main_layout.fieldCode(va);
    if (va >= 0x80163A00 and va < 0x80171100) return main_layout.data(va);
    if (va >= 0x80171400 and va < 0x80172000) return main_layout.lateData(va);
    return va;
}

pub fn mainWord(body: []const u8, va: u32) !u32 {
    return catalog_reader.vword(body, items.main_base, mapMainVa(va));
}

pub fn mainHalf(body: []const u8, va: u32) !u16 {
    return catalog_reader.vhalf(body, items.main_base, mapMainVa(va));
}

pub fn mainOffset(body: []const u8, va: u32) !usize {
    return catalog_reader.toOffset(items.main_base, mapMainVa(va), body.len);
}

pub fn mainTableDispatch(body: []const u8, table_va: u32, expected_na11: u32) bool {
    const dispatch = mainWord(body, table_va) catch return false;
    if (main_layout.id == .north_america_1_1) return dispatch == expected_na11;
    if (expected_na11 >= 0x80134000 and expected_na11 < 0x80141000) return dispatch == main_layout.fieldCode(expected_na11);
    return dispatch >= items.main_base and dispatch < items.main_base + body.len;
}

pub fn mainDispatchWords(body: []const u8, table_va: u32, expected_na11: u32, expected_words: []const u32) bool {
    const dispatch = mainWord(body, table_va) catch return false;
    if (main_layout.id == .north_america_1_1) {
        return dispatch == expected_na11 and callbackWords(body, expected_na11 - items.main_base, expected_words);
    }
    if (dispatch < items.main_base or (dispatch - items.main_base) + expected_words.len * 4 > body.len) return false;
    const base_off: usize = dispatch - items.main_base;
    for (expected_words, 0..) |exp, i| {
        const got = readU32(body, base_off + i * 4) catch return false;
        const op = exp >> 26;
        if (op == 2) {
            if ((got >> 26) != 2) return false;
        } else if (op == 15 or op == 35 or ((op == 36 or op == 40) and (exp & 0xFFFF) >= 0x1000)) {
            if ((got >> 16) != (exp >> 16)) return false;
        } else if (got != exp) {
            return false;
        }
    }
    return true;
}

pub fn mainString(body: []const u8, va: u32) ![]const u8 {
    const off = try catalog_reader.toOffset(items.main_base, va, body.len);
    const len = std.mem.indexOfScalar(u8, body[off..], 0) orelse return error.InvalidText;
    return body[off..][0..len];
}

/// MAIN 0x8013B9D8 (49 FE/FF): capped raw item name + suffix, or the shared
/// antique message. Keep glyph/control bytes intact until token decoding.
pub fn acquisitionTokens(allocator: std.mem.Allocator, body: []const u8, id: u8) ![]const field_ast.Token {
    if (id == 0 or id > last_item_id) return error.InvalidText;
    if (main_layout.id.isJapanese()) {
        const jp = @import("../japanese_text.zig");
        const record = try catalog_reader.vword(body, items.main_base, main_layout.data(0x80167658) + 4 * @as(u32, id));
        const offset = try catalog_reader.toOffset(items.main_base, record, body.len);
        if (body.len - offset < 0x18) return error.InvalidText;
        const class = try catalog_reader.vhalf(body, items.main_base, record + 0x14);
        const antique = (class & 0x7000) != 0;
        const suffix_ptr = try mainWord(body, if (antique) 0x80171C20 else 0x80171C1C);
        const suffix_off = try catalog_reader.toOffset(items.main_base, suffix_ptr, body.len);
        const suffix = try tokens_mod.decodeJapaneseTokens(allocator, body, suffix_off);
        if (antique) return suffix;
        const name = try jp.itemName(allocator, body[offset..][0..16]);
        var out: TokenList = .empty;
        try out.appendSlice(allocator, try speakerTokens(allocator, name));
        try out.appendSlice(allocator, suffix);
        return out.toOwnedSlice(allocator);
    }
    const record = try mainWord(body, 0x80167658 + 4 * @as(u32, id));
    if (record < mapMainVa(0x801686CC) or record >= mapMainVa(0x8016A0E0)) return error.InvalidText;
    const class = try catalog_reader.vhalf(body, items.main_base, record + 0x1C);
    const pointer = try mainWord(body, if (class & 0x7000 != 0) 0x80171C20 else 0x80171C1C);
    const message = try mainString(body, pointer);
    const name = if (class & 0x7000 == 0) blk: {
        const offset = try catalog_reader.toOffset(items.main_base, record, body.len);
        if (body.len - offset < 21) return error.InvalidText;
        const capped = body[offset..][0..21];
        break :blk capped[0 .. std.mem.indexOfScalar(u8, capped, 0) orelse capped.len];
    } else "";
    const encoded = try std.mem.concat(allocator, u8, &.{ name, message, &.{0} });
    defer allocator.free(encoded);
    return tokens_mod.decodeTextTokens(allocator, encoded, 0);
}

pub fn carryingTooManyTokens(allocator: std.mem.Allocator, body: []const u8) ![]const field_ast.Token {
    if (main_layout.id.isJapanese()) {
        const ptr = try mainWord(body, 0x80171C14);
        const off = try catalog_reader.toOffset(items.main_base, ptr, body.len);
        const full = try tokens_mod.decodeJapaneseTokens(allocator, body, off);
        for (full, 0..) |tok, i| if (tok.kind == .newline) return full[0..i];
        return full;
    }
    return speakerTokens(allocator, "Carrying too many items.");
}

pub fn moneyChestTokens(allocator: std.mem.Allocator, chest: MoneyChest) ![]const field_ast.Token {
    if (main_layout.id.isJapanese()) {
        const suffix = jp_money_suffix orelse return error.InvalidText;
        const digits = try std.fmt.allocPrint(allocator, "{d}", .{chest.amount});
        var out: TokenList = .empty;
        try out.appendSlice(allocator, try speakerTokens(allocator, digits));
        try out.appendSlice(allocator, suffix);
        return out.toOwnedSlice(allocator);
    }
    return chest.englishTokens(allocator);
}

pub fn floorMenuSource(data: []const u8, entity: region.Entity) ?FloorMenuSource {
    if (entity.id != 0 or entity.flags != 0 or entity.stream_offsets[0] != null) return null;
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    if (!std.mem.startsWith(u8, predicate, &.{ 0x10, 0x5C })) return null;
    var end: usize = 2;
    for (0..3) |_| {
        if (end >= predicate.len) return null;
        if (predicate[end] == 6) break;
        if (predicate.len - end < 4 or (predicate[end] != 7 and predicate[end] != 8) or predicate[end + 2] == 0) return null;
        end += 3;
    }
    if (end >= predicate.len or predicate[end] != 6) return null;

    const raw = sourceTail(data, entity.stream_offsets[2]);
    // The canonical elevator projection abstracts mode/facing, box 1
    // allocation, Hero's speaker code and sprite setup.
    const prefix = [_]u8{ 0x42, 0x1B, 0x11, 0x80, 2, 0x17, 0x80, 0x12, 1, 8, 0x1C, 1 };
    if (raw.len < 21 or !std.mem.startsWith(u8, raw, &prefix) or raw[14] != 5 or raw[15] != 0 or
        !std.mem.eql(u8, raw[17..20], &.{ 1, 0x18, 0x2F })) return null;
    const count = raw[16];
    if ((count != 2 and count != 4) or raw[20] != (0x80 | count)) return null;
    const labels = [_]u8{ 0xFB, 0xFA, 0xF9 };
    var cursor: usize = 21 + @as(usize, count) - 1;
    if (raw.len < cursor or !std.mem.eql(u8, raw[21..cursor], labels[0 .. count - 1])) return null;
    var result: FloorMenuSource = .{ .table = raw[12], .entry = raw[13], .count = count };
    for (result.arms[0..count], 0..) |*arm, index| {
        if (index != 0) {
            if (cursor == raw.len or raw[cursor] != labels[index - 1]) return null;
            cursor += 1;
        }
        if (raw.len - cursor < 7) return null;
        const warp = raw[cursor..][0..7];
        if (!std.mem.startsWith(u8, warp, &.{ 3, 0xFC }) or warp[6] != 0xFD) return null;
        // Source 2F searches for the first matching byte. No arm operand
        // may shadow a later label.
        for (labels[index .. count - 1]) |label| {
            if (std.mem.indexOfScalar(u8, warp, label) != null) return null;
        }
        arm.* = .{ .point = warp[2], .room = warp[3], .x = warp[4], .y = warp[5] };
        cursor += 7;
    }
    return result;
}

pub fn boatChoiceSource(data: []const u8, entity: region.Entity) ?BoatChoice {
    if (entity.flags != 0 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    if (predicate.len < 9 or predicate[0] != 0x0B or predicate[3] != 0x0C or
        !isDirectWarpPredicate(predicate) or !std.mem.eql(u8, predicate[6..9], &.{ 4, 2, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 3 or raw[0] != 9 or raw[2] == 0) return null;
    const story: [2]u8 = raw[1..3].*;
    raw = raw[3..];
    // Preserve the write before the prompt, but not the first 42 0C or
    // forced facing: the reference emits mode only at the source handoff.
    if (!takeBytes(&raw, &.{ 0x42, 0x0C, 0x11, 0x80, 2, 0x17, 0x80, 0x12, 1, 8 })) return null;
    const text_ref = takeRef(&raw, 1) orelse return null;
    if (!takeBytes(&raw, &.{ 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC, 0x42, 0x0C, 3, 0xFB })) return null;
    if (raw.len < 6 or !std.mem.eql(u8, raw[3..6], &.{ 0xFD, 0xFC, 0xFD }) or std.mem.indexOfScalar(u8, raw[0..3], 0xFC) != null) return null;
    return .{ .story = story, .text_ref = text_ref, .world_index = raw[0], .camera_x = raw[1], .camera_y = raw[2] };
}

pub fn sceneryStageSource(data: []const u8, entity: region.Entity) ?SceneryStage {
    if (entity.flags != 0x10 or entity.id != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    if (predicate.len < 4 or (predicate[0] != 7 and predicate[0] != 8) or predicate[2] == 0 or predicate[3] != 6) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 5 or raw[0] != 0x30 or raw[1] != 0x0F or !std.mem.eql(u8, raw[3..5], &.{ 0x31, 0xFD })) return null;
    return .{ .guard = predicate[0..3].*, .object = raw[2] };
}

pub fn compileBoatChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, spec: RoomSpec, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList) !Compiled {
    const boat = spec.boat.?;
    const x = selectionRange(selection, .hero_x_inclusive) orelse return error.UnsupportedPredicate;
    const y = selectionRange(selection, .hero_y_inclusive) orelse return error.UnsupportedPredicate;
    const point: collision.Point = .{ .x = @divTrunc(x.first + x.last, 2) * 8, .y = @divTrunc(y.first + y.last, 2) * 8 };
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try cmds.append(allocator, try storyFlagEdit(allocator, .set, boat.menu.story[0], boat.menu.story[1]));
    const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try boat.menu.text_ref.resolve(data, record)), 2, false);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, spec.id, options), point, 2);
    try appendReplyTiming(allocator, &cmds, .{ .wait = true });
    const branch_index = cmds.items.len;
    var branch = command(.branch_choice);
    branch.set(.target, null);
    try cmds.append(allocator, branch);
    try cmds.append(allocator, command(.label));
    var mode = command(.world_mode);
    mode.set(.code, 12);
    try cmds.append(allocator, mode);
    const jump_index = cmds.items.len;
    var jump = command(.jump);
    jump.set(.target, null);
    try cmds.append(allocator, jump);
    cmds.items[branch_index].set(.target, @intCast(cmds.items.len));
    try cmds.append(allocator, command(.label));
    try appendHeroAlignment(allocator, &cmds, boat.alignment);
    try cmds.append(allocator, command(.end_stream));
    cmds.items[jump_index].set(.target, @intCast(cmds.items.len));
    try cmds.append(allocator, worldTransition(boat.target.destination, boat.target.spawn.x, boat.target.spawn.y));
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, cmds, &anchors);
}

pub fn localChoiceSource(data: []const u8, entity: region.Entity) ?LocalChoice {
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags == 3 and entity.id != 0 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, raw, &.{ 0x0B, 0 }))
    {
        var i: usize = 2;
        const greeting = readTextRef(raw, &i, 0) orelse return null;
        if (!std.mem.startsWith(u8, raw[i..], &.{ 2, 0x0C, 0x17, 0x80 })) return null;
        i += 4;
        const options = readTextRef(raw, &i, 1) orelse return null;
        // Parity only: the reference emits the fades but omits 4C 02 FF.
        if (!std.mem.startsWith(u8, raw[i..], &.{ 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFC, 0x24, 0x4C, 2, 0xFF, 0x25, 0xFD, 0xFC, 0xFD })) return null;
        return .{ .greeting = greeting, .options = options, .effect = .fade };
    }
    if (entity.id != 0 or entity.flags != 2 or entity.stream_offsets[0] != null) return null;
    if (raw.len < 2 or raw[0] != 0x17 or (raw[1] > 1 and raw[1] != 0x80)) return null;
    var i: usize = 2;
    const greeting = readTextRef(raw, &i, 1) orelse return null;
    if (!std.mem.startsWith(u8, raw[i..], &.{ 2, 0x18 })) return null;
    i += 2;
    const greeting_wait = std.mem.startsWith(u8, raw[i..], &.{0x46});
    i += @intFromBool(greeting_wait);
    if (!std.mem.startsWith(u8, raw[i..], &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    i += 5;
    const options = readTextRef(raw, &i, 1) orelse return null;
    // Exactly three source arms: stay, decline, save. The selector searches
    // for raw label bytes; the rate index must not shadow either label.
    const prefix = [_]u8{ 5, 0, 3, 1, 0x18, 0x46, 0x2F, 0x83, 0xFC, 0xFB, 0x43, 6 };
    if (!std.mem.startsWith(u8, raw[i..], &prefix)) return null;
    i += prefix.len;
    if (i == raw.len or raw[i] > 4) return null;
    const rate = raw[i];
    i += 1;
    if (!std.mem.startsWith(u8, raw[i..], &.{ 0xFD, 0xFC, 0xFD, 0xFB })) return null;
    i += 4;
    const save_wait = std.mem.startsWith(u8, raw[i..], &.{0x46});
    i += @intFromBool(save_wait);
    if (!std.mem.startsWith(u8, raw[i..], &.{ 0x43, 7, 0xFF, 0xFD })) return null;
    return .{ .greeting = greeting, .options = options, .greeting_wait = greeting_wait, .effect = .{ .stay = .{ .rate_index = rate, .save_wait = save_wait } } };
}

pub fn compileFloorMenu(allocator: std.mem.Allocator, data: []const u8, spec: RoomSpec, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, texts: *TextList) !Compiled {
    const menu = spec.floor_menus[index];
    const id = program_id;
    const tokens = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, menu.text_offset), menu.targets.len, false);
    const text_id = try internBodyText(allocator, texts, spec.id, tokens);
    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &commands, &anchors, id, text_id, point, menu.targets.len);
    var branch = command(.branch_choice);
    const first_label = commands.items.len + 1;
    if (menu.targets.len == 2) {
        branch.set(.target, @intCast(first_label + 3));
    } else {
        var targets: std.ArrayList(u16) = .empty;
        for (1..menu.targets.len) |arm| try targets.append(allocator, @intCast(first_label + 3 * arm));
        branch.set(.targets, targets.items);
    }
    try commands.append(allocator, branch);
    for (menu.targets) |target| {
        try commands.append(allocator, command(.label));
        try commands.append(allocator, roomTransition(target.destination, target.spawn));
        try commands.append(allocator, command(.end_stream));
    }
    return finishChoiceProgram(allocator, id, index, .none, conditions, selection, commands, &anchors);
}

pub fn finishChoiceProgram(allocator: std.mem.Allocator, id: []const u8, index: usize, trigger: ProgramTrigger, conditions: []const Term, selection: []const field_ast.Selection, commands: CommandList, anchors: *DialogueAnchors) !Compiled {
    return .{
        .program = try makeProgram(allocator, id, index, trigger, conditions, selection, commands),
        .anchors = try anchors.toOwnedSlice(allocator),
    };
}

pub fn innPrice(data: []const u8, rate_index: u8) !i64 {
    const root = (try pointerAt(data, 0)) orelse return error.UnsupportedScript;
    const arguments = (try pointerAt(data, root + 16)) orelse return error.UnsupportedScript;
    const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, rate_index))) orelse return error.UnsupportedScript;
    const rate = (try pointerAt(data, context)) orelse return error.UnsupportedScript;
    if (data.len - rate < 2) return error.UnsupportedScript;
    // SadNES cITy Italian v1.1's text inserter overwrote VB6.BIN + 0x346E4
    // (Great Forest inn rate 30x1) with "Non hai abbastanza\ndenaro." (0x38, 0x96 = 8400).
    if (text.active_pal_translation == .italian and rate_index == 4 and rate == 0x346E4 and
        data[rate] == 0x38 and data[rate + 1] == 0x96) return 30;
    return @as(i64, data[rate]) * data[rate + 1];
}

pub fn compileLocalChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, menu: LocalChoice, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, point: collision.Point, texts: *TextList) !Compiled {
    const id = program_id;
    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    const greeting = try decodeTextTokens(allocator, data, try menu.greeting.resolve(data, record));
    try appendBoxDialogue(allocator, &commands, &anchors, id, try internBodyText(allocator, texts, room, greeting), point, null);
    if (menu.greeting_wait) try commands.append(allocator, command(.wait_event_flags_low2));
    // Parity: staying and declining are offered here; Save is in the pause
    // menu. Keep the source save arm's structure/wait, but not its service.
    const stay_menu = menu.effect == .stay;
    const choices = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try menu.options.resolve(data, record)), 2, stay_menu);
    try appendBoxDialogue(allocator, &commands, &anchors, id, try internBodyText(allocator, texts, room, choices), point, 2);
    if (stay_menu) try commands.append(allocator, command(.wait_event_flags_low2));
    var branch = command(.branch_choice);
    const branch_index = commands.items.len;
    branch.set(.target, null);
    try commands.append(allocator, branch);
    try commands.append(allocator, command(.label));
    switch (menu.effect) {
        .stay => |stay_menu_args| {
            var stay = command(.inn_stay);
            stay.set(.amount, @intCast(try innPrice(data, stay_menu_args.rate_index)));
            try commands.append(allocator, stay);
        },
        .fade => {
            try appendFade(allocator, &commands, true);
            try appendFade(allocator, &commands, false);
        },
    }
    try commands.append(allocator, command(.end_stream));
    commands.items[branch_index].set(.target, @intCast(commands.items.len));
    try commands.append(allocator, command(.label));
    try commands.append(allocator, command(.end_stream));
    if (stay_menu) {
        try commands.append(allocator, command(.label));
        if (menu.effect.stay.save_wait) try commands.append(allocator, command(.wait_event_flags_low2));
        try commands.append(allocator, command(.end_stream));
    }
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, commands, &anchors);
}

pub fn takeBytes(raw: *[]const u8, prefix: []const u8) bool {
    if (!std.mem.startsWith(u8, raw.*, prefix)) return false;
    raw.* = raw.*[prefix.len..];
    return true;
}

pub fn recruitLine(raw: *[]const u8, character: u8) ?RecruitLine {
    var rest = raw.*;
    if (rest.len < 5 or rest[0] != 0x0B or (rest[1] > 1 and rest[1] != 0x80) or rest[2] != 0x12 or rest[3] != 0) return null;
    const speaker = rest[4];
    if (speaker != character and !(character == 80 and speaker == 14)) return null;
    rest = rest[5..];
    const ref = takeRef(&rest, 0) orelse return null;
    if (!takeBytes(&rest, &.{ 2, 0x0C })) return null;
    raw.* = rest;
    return .{ .text = ref, .speaker = speaker };
}

pub fn recruitLines(raw: *[]const u8, character: u8) ?RecruitLines {
    var lines: RecruitLines = .{};
    while (recruitLine(raw, character)) |line| {
        if (lines.len == lines.entries.len) return null;
        lines.entries[lines.len] = line;
        lines.len += 1;
    }
    return if (lines.len != 0) lines else null;
}

pub fn takeReplyTiming(raw: *[]const u8) ReplyTiming {
    var timing: ReplyTiming = .{ .wait = takeBytes(raw, &.{0x46}) };
    if (raw.len >= 2 and raw.*[0] == 0x0A and raw.*[1] < 0xF8) {
        timing.ticks = raw.*[1];
        raw.* = raw.*[2..];
    }
    return timing;
}

pub fn recruitOfferSource(data: []const u8, entity: region.Entity) ?RecruitOffer {
    if (entity.x_half == 0 or entity.y_half == 0) return null;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    if (classifier.len < 3 or classifier[0] != 0x11) return null;
    const character = classifier[1];
    if (character != 69 and character != 70 and character != 80 and character != 89 and character != 95) return null;
    if (character == 70) {
        if (entity.flags != 2 or entity.id != 0) return null;
    } else if (entity.flags != 3 or entity.id != character) return null;
    if (character == 80) {
        if (!std.mem.startsWith(u8, classifier[2..], &.{ 7, 19, 8, 6 })) return null;
    } else if (classifier[2] != 6) return null;
    var predicate = sourceTail(data, entity.stream_offsets[1]);
    if (character == 70 and !takeBytes(&predicate, &.{ 0x11, character })) return null;
    if (character == 80 and !takeBytes(&predicate, &.{ 0x0E, 14 })) return null;
    if (!takeBytes(&predicate, &.{ 0x14, 0xFF, if (character == 80) 2 else 1 })) return null;
    if (predicate.len >= 2 and predicate[0] == 0x10 and predicate[1] < 108) predicate = predicate[2..];
    if (!takeBytes(&predicate, &.{ 5, 6 })) return null;

    var raw = sourceTail(data, entity.stream_offsets[2]);
    const greeting = recruitLines(&raw, character) orelse return null;
    const before_choices = takeReplyTiming(&raw);
    if (!takeBytes(&raw, &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    const choices = takeRef(&raw, 1) orelse return null;
    if (!takeBytes(&raw, &.{ 5, 0, 2, 1, 0x18, 0x2F, 0x82, 0xFC })) return null;
    const default = raw;
    const before_accept = takeReplyTiming(&raw);
    const accept = recruitLines(&raw, character) orelse return null;
    const after_accept = takeReplyTiming(&raw);
    // The reference omits the sound/setup and movement/callback tail, not
    // the two delays, confirmation text or recruitment effects.
    if (!takeBytes(&raw, &.{ 0x41, 0x96, 0x0A, 3, 0, 0 })) return null;
    if (text.active_pal_translation == .german) {
        if (raw.len < 4) return null;
        raw = raw[4..];
    } else if (!takeBytes(&raw, &.{ 0x0A, 0x0A, 0x0C, 2 })) return null;
    if (!takeBytes(&raw, &.{ 0x12, 0, character })) return null;
    const confirmation = takeRef(&raw, 0) orelse return null;
    if (!takeBytes(&raw, &.{ 2, 1, 0, 0x46, 0x45, character })) return null;
    var advances: ?u8 = null;
    if (raw.len >= 4 and std.mem.startsWith(u8, raw, &.{ 0x4B, 0, character })) {
        if ((character != 69 and character != 70) or raw[3] > 99) return null;
        advances = raw[3];
        raw = raw[4..];
    }
    if (character == 70) {
        if (advances == null or !takeBytes(&raw, &.{ 0x42, 0x15 })) return null;
    } else {
        // The canonical projection does not emit this exact 4B 02 operation.
        if (character == 80 and !takeBytes(&raw, &.{ 0x4B, 2, 80, 5 })) return null;
        if (!takeBytes(&raw, &.{0x32}) or raw.len < 2 or raw[0] > 1) return null;
        raw = raw[1..]; // source descriptor selector
        var pairs: usize = 0;
        while (raw.len >= 2 and raw[0] != 5 and pairs < 4) : (pairs += 1) {
            if (raw[0] > 4 or raw[1] == 0 or raw[1] >= 0xF8) return null;
            raw = raw[2..];
        }
        if (pairs == 0 or !takeBytes(&raw, &.{ 5, 0x33, 0x3A }) or raw.len == 0 or raw[0] > 1) return null;
        raw = raw[1..];
    }
    if (!takeBytes(&raw, &.{ 0xFD, 0xFC })) return null;
    // Pin the handler's first-label search; a text selector or another
    // operand must not redirect decline into the middle of the first arm.
    if (std.mem.indexOfScalar(u8, default[0 .. default.len - raw.len - 1], 0xFC) != null) return null;
    const before_decline = takeReplyTiming(&raw);
    const decline = recruitLines(&raw, character) orelse return null;
    var decline_service: ?u8 = null;
    if (character == 70) {
        if (!takeBytes(&raw, &.{ 0x46, 0x43, 3 }) or raw.len == 0) return null;
        decline_service = raw[0];
        raw = raw[1..];
    }
    if (!takeBytes(&raw, &.{0xFD})) return null;
    return .{
        .character = character,
        .greeting = greeting,
        .choices = choices,
        .accept = accept,
        .confirmation = confirmation,
        .decline = decline,
        .before_choices = before_choices,
        .before_accept = before_accept,
        .after_accept = after_accept,
        .before_decline = before_decline,
        .join_advances = advances,
        .decline_service = decline_service,
    };
}

pub fn appendReplyTiming(allocator: std.mem.Allocator, commands: *CommandList, timing: ReplyTiming) !void {
    if (timing.wait) try commands.append(allocator, command(.wait_event_flags_low2));
    if (timing.ticks == 0) return;
    var delay = CommandBuilder.from(.{ .kind = .delay, .updates = @as(u16, timing.ticks) * 5 });
    delay.setRecord(.wait, .from(.{ .kind = .delay, .id = "delay" }));
    try commands.append(allocator, delay);
}

pub fn bodyText(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, ref: TextRef, room: []const u8, texts: *TextList) ![]const u8 {
    return internBodyText(allocator, texts, room, try decodeTextTokens(allocator, data, try ref.resolve(data, record)));
}

pub fn emitRecruitLine(pool: *DialoguePool, allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, room: []const u8, id: []const u8, point: collision.Point, entry: RecruitLine, cmds: *CommandList, anchors: *DialogueAnchors) !void {
    const text_id = try bodyText(allocator, data, record, entry.text, room, pool.texts);
    // The existing bounded recruitment family only admits these two speakers.
    try pool.emit(allocator, room, id, point, text_id, if (entry.speaker == 14 or entry.speaker == 70) entry.speaker else 0, null, cmds, anchors);
}

pub fn graphCustomization(data: []const u8, graph: region.FieldGraph) ?Facility {
    const rows = graph.instructions;
    if (rows.len < 12) return null;
    // The source first displays a greeting. The Python service adapter uses
    // a normalized prompt instead, then dispatches the selector on accept.
    const prefix = [_]u8{ 0x0B, 0x12, 0x1C, 2, 0x0C, 0x17, 0x12, 0x1C, 5, 0x18, 0x46, 0x2F };
    const start: usize = if (rows[0].row.op == 0x41) 1 else 0;
    if (rows.len < start + prefix.len) return null;
    for (prefix, rows[start..][0..prefix.len]) |op, instruction| if (op != instruction.row.op) return null;
    const branch = rows[start + prefix.len - 1].row.pc;
    const tail = data[branch..];
    const format = struct {
        facility: Facility,
        suffix: []const u8,
    };
    for ([_]format{
        .{ .facility = .window_styles, .suffix = &.{ 0x24, 0x47, 0xFF, 0x0C } },
        .{ .facility = .sound_themes, .suffix = &.{ 0x24, 0x47, 0xFF, 0x0D } },
        .{ .facility = .sound_themes, .suffix = &.{ 0x41, 6, 0x24, 0x47, 0xFF, 0x0D } },
        .{ .facility = .music_player, .suffix = &.{ 0x46, 0x24, 0x47, 0xFF, 0x0E } },
    }) |entry| {
        var raw = tail;
        if (!takeBytes(&raw, &.{ 0x2F, 0x82, 0xFC }) or !takeBytes(&raw, entry.suffix) or
            !takeBytes(&raw, &.{ 0xFD, 0xFC, 0xFD })) continue;
        return entry.facility;
    }
    return null;
}

pub fn hasTeleportCallback(data: []const u8) !bool {
    const root = (try pointerAt(data, 0)) orelse return false;
    const table = (try pointerAt(data, root + 16)) orelse return false;
    const target = (try pointerAt(data, table + 12)) orelse return false;
    const signature = [_]u8{ 0xE8, 0xFF, 0xBD, 0x27, 0x14, 0, 0xBF, 0xAF, 0x10, 0, 0xB0, 0xAF, 0x21, 0x80, 0x80, 0, 0x1C, 0x80, 3, 0x3C, 0xC4, 0x9B, 0x63, 0x8C, 0x1B, 0x80, 2, 0x3C, 0, 0xA0, 0x42, 0x34 };
    if (std.mem.startsWith(u8, data[target..], &signature)) return true;
    const jp10_head = [_]u8{ 0xE8, 0xFF, 0xBD, 0x27, 0x10, 0, 0xB0, 0xAF, 0x21, 0x80, 0x80, 0, 0x1B, 0x80, 3, 0x3C, 0, 0xA0, 0x63, 0x34, 0x1B, 0x80, 2, 0x3C };
    const jp10_tail = [_]u8{ 0x1C, 0x80, 3, 0x3C, 0xC4, 0x9B, 0x63, 0x8C };
    return main_layout.id == .japan_original and
        std.mem.startsWith(u8, data[target..], &jp10_head) and
        target + 0x28 <= data.len and std.mem.startsWith(u8, data[target + 0x20 ..], &jp10_tail);
}

pub fn graphHasTeleport(graph: region.FieldGraph, entity: region.Entity, data: []const u8) !bool {
    if (entity.id != 97) return false;
    for (graph.instructions) |instruction| {
        if (instruction.row.op == 0x43 and std.mem.eql(u8, instruction.row.operands, &.{ 0xFF, 3 }))
            return hasTeleportCallback(data);
    }
    return false;
}

pub fn isFieldBranch(op: u8) bool {
    return switch (op) {
        0x14, 0x15, 0x23, 0x2D, 0x2E, 0x2F => true,
        else => false,
    };
}

pub fn branchIndex(indices: *const std.AutoHashMap(usize, usize), pc: usize) !u16 {
    return std.math.cast(u16, indices.get(pc) orelse return error.UnsupportedScript) orelse error.UnsupportedScript;
}

pub fn resolveBranchFixups(allocator: std.mem.Allocator, cmds: *CommandList, indices: *const std.AutoHashMap(usize, usize), fixups: []const BranchFixup) !void {
    for (fixups) |fixup| {
        const cmd = &cmds.items[fixup.command_index];
        switch (fixup.source) {
            .target => |pc| cmd.set(.target, try branchIndex(indices, pc)),
            .failure_target => |pc| cmd.set(.failure_target, try branchIndex(indices, pc)),
            .targets => |pcs| {
                const targets = try allocator.alloc(u16, pcs.len);
                for (pcs, targets) |pc, *out| out.* = try branchIndex(indices, pc);
                cmd.set(.targets, targets);
            },
        }
    }
}

pub fn graphHasInn(graph: region.FieldGraph) bool {
    for (graph.instructions) |instruction| {
        const row = instruction.row;
        if (row.op == 0x43 and row.operands[0] == 6) return true;
    }
    return false;
}

pub fn graphClosedInn(data: []const u8, entity: region.Entity) bool {
    // The reference replaces this terminal save-call reply with a
    // Hero-anchored closed-inn message. Other save calls are not omitted.
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return raw.len >= 12 and raw[0] == 0x17 and raw[1] < 0x40 and
        std.mem.startsWith(u8, raw[2..], &.{ 4, 1, 31, 2, 0x18, 0x46, 0x43, 7, 255, 0xFD });
}

pub fn compileGraphClosedInn(allocator: std.mem.Allocator, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool) !Compiled {
    const notice = if (main_layout.id.isJapanese()) "今は 泊まれません。" else "No rooms are available tonight.";
    const text_id = try internBodyText(allocator, dialogue.texts, room, try speakerTokens(allocator, notice));
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, null, null);
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

pub fn gateSwap(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize) ?GateSwap {
    const init = gateInitializer(entity);
    if (!init and (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null)) return null;
    return gateSwapWithGuard(data, entity, count, width, height, if (init) 7 else 8);
}

pub fn gateSwapWithGuard(data: []const u8, entity: region.Entity, count: usize, width: usize, height: usize, guard_op: u8) ?GateSwap {
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    const init = gateInitializer(entity);
    if (guard.len < 4 or guard[0] != guard_op or @popCount(guard[2]) != 1) return null;
    if (init and guard[3] != 6 or !init and !isDirectWarpPredicate(guard)) return null;
    if (!init and !std.mem.startsWith(u8, raw, &.{ 9, guard[1], guard[2] })) return null;
    const body = raw[if (init) @as(usize, 0) else 3..];
    if (body.len < 10 or !std.mem.startsWith(u8, body, &.{ 0x30, 0x40, 0xFE }) or body[6] != 0x0F or body[8] != 0x31 or
        body[3] == body[7] or @max(body[3], body[7]) >= count or body[4] >= width or body[5] >= height) return null;
    if (init and body[9] != 0xFD or !init and !std.mem.startsWith(u8, body[9..], &.{ 0x0B, 0x80, 0x1C, 0 })) return null;
    return .{ .body = body[0..9], .flag = guard[1], .mask = guard[2] };
}

pub fn graphRecoveryMenu(data: []const u8, graph: region.FieldGraph) ?RecoveryMenu {
    const rows = graph.instructions;
    if (rows.len == 0) return null;
    const raw = data[rows[0].row.pc..];
    const first_prompt = std.mem.startsWith(u8, raw, &.{ 0x17, 0x80, 4, 1, 0, 2, 0x18, 0x46 });
    const second_prompt = raw.len >= 8 and std.mem.startsWith(u8, raw, &.{ 0x0B, 2, 0x1C, 0, 0 }) and std.mem.eql(u8, raw[6..8], &.{ 2, 0x0C });
    if ((!first_prompt and !second_prompt) or !std.mem.startsWith(u8, raw[8..], &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    var cursor: usize = 13;
    const options = readTextRef(raw, &cursor, 1) orelse return null;
    if (!std.mem.startsWith(u8, raw[cursor..], &.{ 5, 0, 3, 1, 0x18, 0x46, 0x2F, 0x83, 0xFC, 0xFB })) return null;
    const switch_pc = rows[0].row.pc + cursor + 6;
    for (rows) |instruction| {
        if (instruction.row.pc != switch_pc) continue;
        if (instruction.successors.len != 3) return null;
        var arms: [3]RecoveryArm = undefined;
        var seen: [3]bool = @splat(false);
        for (instruction.successors, 0..) |target, i| {
            const body = data[target + @intFromBool(i != 0) ..];
            const arm: RecoveryArm = if (std.mem.startsWith(u8, body, &.{0xFD})) .leave else if (std.mem.startsWith(u8, body, &.{ 0x46, 0x43, 7, 0xFF, 0xFD })) .save else if (std.mem.startsWith(u8, body, &.{ 0x24, 0x4C, 2, 0, 0x0A, 3, 0x25, 0xFD }) or
                std.mem.startsWith(u8, body, &.{ 0x4C, 2, 0, 0x24, 0x0A, 60, 0x25, 0xFD })) .rest else return null;
            if (seen[@backingInt(arm)]) return null;
            seen[@backingInt(arm)] = true;
            arms[i] = arm;
        }
        return .{ .options = options, .arms = arms };
    }
    return null;
}

pub fn compileGraphRecovery(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, menu: RecoveryMenu, room: []const u8, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList) !Compiled {
    const source = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try menu.options.resolve(data, record)), 3, false);
    const prompt_tokens: []const field_ast.Token = if (main_layout.id.isJapanese() or text.active_pal_translation != null) source else western: {
        var choices: TokenList = .empty;
        var expected: TokenList = .empty;
        defer expected.deinit(allocator);
        for (menu.arms, 0..) |arm, i| {
            if (i != 0) {
                try choices.append(allocator, .{ .kind = .newline });
                try expected.append(allocator, .{ .kind = .newline });
            }
            const label: []const u8 = switch (arm) {
                .rest => "Rest",
                .leave => "Leave",
                .save => "Save",
            };
            try choices.appendSlice(allocator, try speakerTokens(allocator, label));
            try expected.appendSlice(allocator, try speakerTokens(allocator, if (arm != .leave) label else if (i == 0) "Don't save" else "Don't rest"));
        }
        if (!tokens_mod.equalTokens(source, expected.items)) return error.InvalidText;
        break :western try choices.toOwnedSlice(allocator);
    };
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, room, prompt_tokens), null, 3);
    const branch_index = cmds.items.len;
    try cmds.append(allocator, command(.branch_choice));
    var targets: std.ArrayList(u16) = .empty;
    for (menu.arms, 0..) |arm, i| {
        if (i != 0) try targets.append(allocator, @intCast(cmds.items.len));
        switch (arm) {
            .rest => try cmds.append(allocator, command(.party_restore)),
            .save => {
                var save = command(.service);
                save.set(.facility, .save_point);
                try cmds.append(allocator, save);
            },
            .leave => {},
        }
        try cmds.append(allocator, command(.end_stream));
    }
    cmds.items[branch_index].set(.targets, targets.items);
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

pub fn simpleSavePoint(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        (std.mem.startsWith(u8, raw, &.{ 0x43, 7, 0xFF, 0xFD }) or
            std.mem.startsWith(u8, raw, &.{ 0x46, 0x43, 7, 0xFF, 0xFD }));
}

pub fn mansionSavePoint(data: []const u8, entity: region.Entity) bool {
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null and
        std.mem.startsWith(u8, raw, &.{ 0x17, 0x80, 0x12, 1, 8, 4, 1, 2, 2, 0x18, 0x46, 0x43, 7, 0xFF, 0xFD });
}

pub fn gateInitializer(entity: region.Entity) bool {
    return entity.flags == 0x10 and entity.id == 0 and entity.x_half == 0 and entity.y_half == 0 and entity.stream_offsets[0] == null;
}

pub fn graphCallback(data: []const u8, index: u8) !?usize {
    const root = (try pointerAt(data, 0)) orelse return null;
    const table = (try pointerAt(data, root + 16)) orelse return null;
    return pointerAt(data, table + 4 * @as(usize, index));
}

pub fn callbackWords(data: []const u8, start: usize, words: []const u32) bool {
    if (start > data.len or words.len > (data.len - start) / 4) return false;
    for (words, 0..) |word, i| {
        if ((readU32(data, start + 4 * i) catch return false) != word) return false;
    }
    return true;
}

pub fn initializerActor(entities: []const region.Entity, selector: u8) ?usize {
    if (selector >= 0x40) return null;
    var slot: usize = 0;
    for (entities, 0..) |candidate, i| {
        if (candidate.flags & 0x101 == 0 or candidate.stream_offsets[0] == null) continue;
        if (slot == selector) return if (candidate.id != 0 and candidate.flags & ~@as(u16, 7) == 0) i else null;
        slot += 1;
    }
    return null;
}

// Compact selectors count constructors, including Krin (character zero).
pub fn toranNightActor(entities: []const region.Entity, selector: u8) !u8 {
    var slot: usize = 0;
    for (entities, 0..) |entity, i| {
        if (entity.flags != 3 or entity.stream_offsets[0] == null) continue;
        if (selector == slot) return @intCast(i);
        slot += 1;
    }
    return error.UnsupportedScript;
}

pub fn toranNightActorName(allocator: std.mem.Allocator, room: []const u8, entities: []const region.Entity, selector: u8) ![]const u8 {
    if (selector == 0x80) return "hero";
    const actor = try toranNightActor(entities, selector);
    return std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, actor, entities[actor].id });
}

pub fn toranFacing(main_body: []const u8, direction: u8) !u2 {
    if (direction > 3) return error.UnsupportedScript;
    const transition = try mainWord(main_body, 0x80171B98 + 4 * @as(u32, direction));
    return std.math.cast(u2, transition) orelse error.UnsupportedScript;
}

pub fn cameraTransferSource(data: []const u8, entity: region.Entity) ?struct { delay: u8, flag: [2]u8, warp: DirectWarp, guarded: bool } {
    if (entity.id != 0 or entity.flags != 0 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    // Both variants have the same vertical-pan instruction. The legacy
    // packet retains it only in the paired, story-guarded arrival.
    if (raw.len < 17 or raw[0] != 0x0A or raw[1] == 0 or
        !std.mem.eql(u8, raw[2..8], &.{ 8, 0, 0x24, 0x0A, raw[1], 9 }) or
        @popCount(raw[9]) != 1 or raw[10] != 3 or raw[11] != 0xFC or raw[16] != 0xFD) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const guarded = std.mem.startsWith(u8, guard, &.{ 8, raw[8], raw[9], 6 });
    if (!guarded and !std.mem.startsWith(u8, guard, &.{6})) return null;
    return .{ .delay = raw[1], .flag = raw[8..10].*, .warp = .{ .point = raw[12], .room = raw[13], .x = raw[14], .y = raw[15] }, .guarded = guarded };
}

pub fn compileCameraTransfer(allocator: std.mem.Allocator, transfer: CameraTransfer, id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    try appendReplyTiming(allocator, &commands, .{ .ticks = transfer.delay });
    if (transfer.pan) |pan| {
        var camera = command(.pan);
        camera.set(.dx, @intCast(pan.dx));
        camera.set(.dy, @intCast(pan.dy));
        camera.set(.updates, @intCast(pan.updates));
        var wait = WaitBuilder.from(.{ .kind = .pan });
        wait.set(.id, "pan");
        camera.setRecord(.wait, wait);
        try commands.append(allocator, camera);
    }
    try appendReplyTiming(allocator, &commands, .{ .ticks = transfer.delay });
    try commands.append(allocator, try storyFlagEdit(allocator, .set, transfer.flag[0], transfer.flag[1]));
    if (transfer.pan == null) {
        var jump = command(.jump);
        jump.set(.target, @intCast(@as(i64, @intCast(commands.items.len)) + 2));
        try commands.append(allocator, jump);
        try commands.append(allocator, command(.end_stream));
    }
    var transition = roomTransition(transfer.target.destination, transfer.target.spawn);
    if (transfer.pan == null) transition.set(.world_point, @intCast(transfer.point));
    try commands.append(allocator, transition);
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, id, transfer.entity, .none, conditions, selection, commands, &anchors);
}

pub fn appendHeroAlignment(allocator: std.mem.Allocator, cmds: *CommandList, point: collision.Point) !void {
    var align_cmd = CommandBuilder.from(.{ .kind = .align_hero, .x = @as(i32, @intCast(point.x)), .y = @as(i32, @intCast(point.y)) });
    align_cmd.setRecord(.wait, .from(.{ .kind = .alignment, .id = "alignment" }));
    try cmds.append(allocator, align_cmd);
}

pub fn graphBranchesForward(programs: []const ProgramBuild) bool {
    for (programs) |program| {
        for (program.commands, 0..) |builder, i| if (!builder.value.targetsAreForward(i)) return false;
    }
    return true;
}

pub fn joinGraphTransitions(allocator: std.mem.Allocator, cmds: *CommandList, transitions: []const usize) !void {
    if (transitions.len == 0 or (transitions.len == 1 and transitions[0] + 1 == cmds.items.len)) return;
    const transition = cmds.items[transitions[0]];
    const terminal = std.math.cast(u16, cmds.items.len) orelse return error.UnsupportedScript;
    for (transitions) |at| {
        if (!@import("event_runtime").semanticEqual(transition.value, cmds.items[at].value)) return error.UnsupportedScript;
    }
    const jump = CommandBuilder.from(.{ .kind = .jump, .target = terminal });
    try cmds.ensureUnusedCapacity(allocator, 1);
    for (transitions) |at| cmds.items[at] = jump;
    cmds.appendAssumeCapacity(transition);
}

pub fn partyJoin(member: []const u8, advances: ?u8) CommandBuilder {
    var join = CommandBuilder.from(.{ .kind = .party_join, .character = member });
    if (advances) |count| join.set(.level_advances, count);
    return join;
}

pub fn startsWithAny(bytes: []const u8, prefixes: []const []const u8) bool {
    for (prefixes) |prefix| {
        if (std.mem.startsWith(u8, bytes, prefix)) return true;
    }
    return false;
}

pub fn authoredText(line: []const u8) []const u8 {
    if (!main_layout.id.isJapanese()) return line;
    const Pair = struct { en: []const u8, jp: []const u8 };
    const table = [_]Pair{
        .{ .en = "Change window appearance", .jp = "ウィンドウをかえる" },
        .{ .en = "Choose a sound theme", .jp = "サウンドをかえる" },
        .{ .en = "Browse the music", .jp = "おんがくをきく" },
        .{ .en = "Leave", .jp = "やめる" },
        .{ .en = "Set sail", .jp = "ふねをだす" },
        .{ .en = "Stay ashore", .jp = "やめる" },
        .{ .en = "Rest for the night?", .jp = "やすみますか？" },
        .{ .en = "Rest now", .jp = "やすむ" },
        .{ .en = "Later", .jp = "またあとで" },
        .{
            .en = "Take my letter to Antei.\nKimberly and Tesla can help us\nget inside Soniere Prison.",
            .jp = "てがみをアンテイへもっていってくれ。\nキンバリーとテスラがちからになるはずだ。",
        },
        .{
            .en = "The forged orders are ready.\nShow them to the prison guard.",
            .jp = "にせのめいれいしょができた。\nかんしゅにみせてくれ。",
        },
        .{
            .en = "Make room for the papers,\nthen come see me again.",
            .jp = "もちものをあけてから\nまたきてくれ。",
        },
        .{ .en = "The Black Rune is broken.", .jp = "くろきもんしょうはこわれた。" },
        .{ .en = "What will you do with me?", .jp = "おれをどうするつもりだ？" },
        .{ .en = "Execute Kwanda", .jp = "クワンダをきる" },
        .{ .en = "Recruit Kwanda", .jp = "なかまにする" },
        .{ .en = "Gen and Kamandol are ready to", .jp = "ゲンとカマンドールのふねの" },
        .{ .en = "test the upgraded boat.", .jp = "かいぞうがおわったぞ。" },
        .{ .en = "Take the boat out", .jp = "ふねをだす" },
        .{ .en = "Leave it at the dock", .jp = "やめておく" },
        .{ .en = "Bring Tai Ho along to pilot", .jp = "ふねをうごかすにはタイ・ホーが" },
        .{ .en = "the new boat.", .jp = "ひつようだ。" },
        .{ .en = "The boat will be here when", .jp = "じゅんびができたらまたきてくれ。" },
        .{ .en = "you are ready.", .jp = "ふねはここにおいておく。" },
        .{ .en = "Tai Ho has the helm.", .jp = "タイ・ホーがじゅんびできたぞ。" },
        .{ .en = "Ready to launch.", .jp = "しゅっぱつできる。" },
        .{ .en = "Left Right Right Left", .jp = "ひだり みぎ みぎ ひだり" },
        .{ .en = "Right Left Left Right", .jp = "みぎ ひだり ひだり みぎ" },
        .{ .en = "A wrong step resets the lock.", .jp = "まちがえるともどってしまう。" },
        .{ .en = "Enemy troops are at the fortress.", .jp = "とりでに てきのぶたいがいる。" },
        .{ .en = "Kuromimi and the village guard", .jp = "クロミミたちも" },
        .{ .en = "will join your army.", .jp = "なかまになってくれる。" },
        .{ .en = "Milich took Liukan to prison.", .jp = "リュウカンはミリッヒにつれていかれた。" },
        .{ .en = "We should tell Mathiu before", .jp = "たすけにいくまえに" },
        .{ .en = "we attempt a rescue.", .jp = "マッシュにしらせよう。" },
        .{ .en = "Gremio stays to hold the door.", .jp = "グレミオがとびらをおさえている。" },
        .{ .en = "You lead Liukan to safety.", .jp = "リュウカンをつれてにげよう。" },
        .{ .en = "We need a way past the pollen.", .jp = "かふんをぬけるほうほうがひつようだ。" },
        .{ .en = "Viktor, Flik, and Gremio will", .jp = "ビクトール、フリック、グレミオと" },
        .{ .en = "join the scouting party.", .jp = "いっしょにでかけよう。" },
        .{ .en = "The Fire Spears are ready.", .jp = "かえんそうができたぞ。" },
        .{ .en = "Ask Kun To about shipping them.", .jp = "はこびかたはクン・トーにきいてくれ。" },
        .{ .en = "Received the Fire Spears.", .jp = "かえんそうをうけとった。" },
        .{ .en = "There is no room for the cargo.", .jp = "もちものがいっぱいだ。" },
    };
    for (table) |entry| {
        if (std.mem.eql(u8, entry.en, line)) return entry.jp;
    }
    return line;
}

pub fn authoredDialogue(allocator: std.mem.Allocator, dialogue: *DialoguePool, room: []const u8, id: []const u8, lines: []const []const u8, choice: bool, cmds: *CommandList, anchors: *DialogueAnchors) !void {
    var tokens: TokenList = .empty;
    for (lines, 0..) |line, i| {
        if (i != 0) try tokens.append(allocator, .{ .kind = .newline });
        try tokens.appendSlice(allocator, try speakerTokens(allocator, authoredText(line)));
    }
    const message = try internBodyText(allocator, dialogue.texts, room, try tokens.toOwnedSlice(allocator));
    try appendBoxDialogue(allocator, cmds, anchors, id, message, null, if (choice) lines.len else null);
}

pub fn appendPartyChange(allocator: std.mem.Allocator, cmds: *CommandList, kind: CommandKind, member: []const u8) !void {
    var cmd = command(kind);
    cmd.set(.character, member);
    try cmds.append(allocator, cmd);
}

pub fn appendHeroTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, program_id: []const u8, row: region.EventRow) !void {
    const id = try std.fmt.allocPrint(allocator, "{s}_hero_track_{x:0>5}", .{ program_id, row.pc });
    try appendNamedHeroTrack(allocator, tracks, cmds, id, row.operands);
}

pub fn appendNamedHeroTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, track_id: []const u8, data: []const u8) !void {
    if (data.len == 0 or data[0] != 0x80) return error.UnsupportedScript;
    try queueActorTrack(allocator, tracks, cmds, track_id, "hero", data);
    try cmds.append(allocator, command(.wait_tracks));
}

pub fn queueActorTrack(allocator: std.mem.Allocator, tracks: *EventTracks, cmds: *CommandList, track_id: []const u8, actor: []const u8, data: []const u8) !void {
    if (data.len < 2 or data.len % 2 != 0 or data[data.len - 1] != 5) return error.UnsupportedScript;
    var commands: std.ArrayList(EventTrackCommand) = .empty;
    const Direction = std.meta.Child(@FieldType(EventTrackCommand, "direction"));
    const directions = [_]Direction{ .up, .right, .down, .left };
    var i: usize = 1;
    while (i + 1 < data.len) : (i += 2) {
        const op = data[i];
        const value = data[i + 1];
        const sub: EventTrackCommand = switch (op) {
            0...3 => .{ .kind = .move, .direction = directions[op], .cells = value },
            4 => if (value < 255) .{ .kind = .set_motion, .motion = value } else return error.UnsupportedScript,
            6 => if (value == 0) .{ .kind = .hop } else .{ .kind = .hold, .updates = @as(u16, value) * 5 },
            7 => if (value != 0) .{ .kind = .advance, .cells = value } else return error.UnsupportedScript,
            else => return error.UnsupportedScript,
        };
        try commands.append(allocator, sub);
    }
    try commands.append(allocator, .{ .kind = .finish });
    try tracks.append(allocator, .{ .id = track_id, .actor = actor, .commands = try commands.toOwnedSlice(allocator) });
    var queue = command(.queue_track);
    queue.set(.track, track_id);
    try cmds.append(allocator, queue);
}

pub fn cameraPushSource(data: []const u8, main_body: []const u8, entity: region.Entity) ?CameraPush {
    if (entity.flags != 0 or entity.id != 0 or entity.stream_offsets[0] != null) return null;
    const guard = sourceTail(data, entity.stream_offsets[1]);
    const raw = sourceTail(data, entity.stream_offsets[2]);
    if (guard.len < 9 or guard[0] != 0x0B or guard[3] != 0x0C or guard[6] != 4 or
        guard[7] > 3 or guard[8] != 6 or guard[1] > guard[2] or guard[4] > guard[5] or
        raw.len < 7 or !std.mem.startsWith(u8, raw, &.{ 0x11, 0x80 }) or raw[2] > 3 or
        raw[3] != 0x21 or raw[4] >= 8 or raw[6] != 0xFD) return null;
    const transition = mainWord(main_body, 0x80171B98 + 4 * @as(u32, raw[2])) catch return null;
    const directions = [_]u32{ 1, 3, 0, 2 };
    if (transition != directions[raw[2]]) return null;
    const start = mainOffset(main_body, 0x801718D4 + 5 * @as(u32, raw[4])) catch return null;
    if (main_body.len - start < 5) return null;
    const profile = main_body[start..][0..5];
    const dx = @as(i64, @as(i8, @bitCast(profile[0]))) * 8;
    const dy = @as(i64, @as(i8, @bitCast(profile[1]))) * 8;
    const ox: i64 = @as(i8, @bitCast(profile[2]));
    const oy: i64 = @as(i8, @bitCast(profile[3]));
    const updates = profile[4];
    if ((@abs(dx) != 8 and @abs(dx) != 16) or @abs(dy) != 8 or updates != 8 or
        ox * updates != -dx or oy * updates != -dy) return null;
    return .{ .transition = transition, .dx = dx, .dy = dy, .updates = updates, .repeats = if (raw[5] == 0) 256 else raw[5] };
}

pub fn compileCameraPush(allocator: std.mem.Allocator, push: CameraPush, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection) !Compiled {
    var commands: CommandList = .empty;
    var facing = command(.actor_transition);
    facing.set(.actor, "hero");
    facing.set(.transition, @intCast(push.transition));
    try commands.append(allocator, facing);
    const profile: CameraRequest = .{
        .dx = @intCast(push.dx),
        .dy = @intCast(push.dy),
        .updates = @intCast(push.updates),
        .repeats = @intCast(push.repeats),
    };
    var wait = WaitBuilder.from(.{ .kind = .camera_push });
    wait.set(.id, "camera_push");
    var camera = command(.camera_push);
    camera.set(.push, profile);
    camera.setRecord(.wait, wait);
    try commands.append(allocator, camera);
    try commands.append(allocator, command(.end_stream));
    var anchors: DialogueAnchors = .empty;
    return finishChoiceProgram(allocator, program_id, index, .none, conditions, selection, commands, &anchors);
}

pub fn appendFieldBattle(allocator: std.mem.Allocator, cmds: *CommandList, encounter: []const u8) !void {
    var battle = command(.battle);
    battle.set(.battle, encounter);
    battle.set(.defeat_ends_run, true);
    try cmds.append(allocator, battle);
}

pub fn handoffAt(handoffs: []const GraphHandoff, pc: usize) !GraphHandoff {
    for (handoffs) |route| if (route.pc == pc) return route;
    return error.UnsupportedScript;
}

pub fn appendWarHandoff(allocator: std.mem.Allocator, cmds: *CommandList, transitions: *std.ArrayList(usize), handoffs: []const GraphHandoff, pc: usize) !void {
    const route = try handoffAt(handoffs, pc);
    var transition = roomTransition(route.target.destination, route.target.spawn);
    transition.set(.world_entry, route.world_entry orelse return error.UnsupportedScript);
    try transitions.append(allocator, cmds.items.len);
    try cmds.append(allocator, transition);
}

pub fn appendRecruitment(allocator: std.mem.Allocator, cmds: *CommandList, character: u8, member: []const u8, advances: ?u8) !void {
    try cmds.append(allocator, command(.wait_event_flags_low2));
    try cmds.append(allocator, .from(.{ .kind = .recruit_toggle, .index = character }));
    if (advances) |count| try cmds.append(allocator, partyJoin(member, if (count == 0) null else count));
}

pub fn compileRecruitChoice(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, offer: RecruitOffer, room: []const u8, entity: region.Entity, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, dialogue: *DialoguePool, bindings: *const ItemBindings) !Compiled {
    const id = program_id;
    const point: collision.Point = .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    for (offer.greeting.slice()) |line| try emitRecruitLine(dialogue, allocator, data, record, room, id, point, line, &cmds, &anchors);
    try appendReplyTiming(allocator, &cmds, offer.before_choices);
    const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try offer.choices.resolve(data, record)), 2, false);
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, dialogue.texts, room, options), point, 2);
    const branch_index = cmds.items.len;
    var branch = command(.branch_choice);
    branch.set(.target, null);
    try cmds.append(allocator, branch);
    try cmds.append(allocator, command(.label));
    try appendReplyTiming(allocator, &cmds, offer.before_accept);
    for (offer.accept.slice()) |line| try emitRecruitLine(dialogue, allocator, data, record, room, id, point, line, &cmds, &anchors);
    try appendReplyTiming(allocator, &cmds, offer.after_accept);
    try appendReplyTiming(allocator, &cmds, .{ .ticks = 3 });
    try emitRecruitLine(dialogue, allocator, data, record, room, id, point, .{ .text = offer.confirmation, .speaker = offer.character }, &cmds, &anchors);
    // These are 04_PLAY IDs.
    try appendRecruitment(allocator, &cmds, offer.character, if (offer.character == 69) "meese" else "maas", offer.join_advances);
    try cmds.append(allocator, command(.end_stream));
    cmds.items[branch_index].set(.target, @intCast(cmds.items.len));
    try cmds.append(allocator, command(.label));
    try appendReplyTiming(allocator, &cmds, offer.before_decline);
    for (offer.decline.slice()) |line| try emitRecruitLine(dialogue, allocator, data, record, room, id, point, line, &cmds, &anchors);
    if (offer.decline_service) |service| {
        try appendReplyTiming(allocator, &cmds, .{ .wait = true });
        try cmds.append(allocator, try serviceCommand(allocator, data, 3, service, bindings));
    }
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

pub fn inheritedRecruitReply(data: []const u8, entity: region.Entity, owner: region.Entity) ?TextRef {
    if (entity.id != owner.id or entity.flags != 3 or entity.x_half != 0 or entity.y_half != 0 or entity.stream_offsets[0] != null) return null;
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    const reply = recruitLine(&raw, @intCast(owner.id)) orelse return null;
    return if (reply.speaker == owner.id and takeBytes(&raw, &.{0xFD})) reply.text else null;
}

pub fn compileRecruitReply(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, reply: TextRef, room: []const u8, owner_index: usize, owner: region.Entity, index: usize, program_id: []const u8, texts: *TextList) !Compiled {
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, reply, room, texts), .{ .x = 0, .y = 0 }, null);
    anchors.items[0].point = null;
    anchors.items[0].interaction_actor = true;
    try cmds.append(allocator, command(.end_stream));
    var compiled = try finishChoiceProgram(allocator, id, index, .interaction, &.{}, &.{}, cmds, &anchors);
    const actor_id = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ room, owner_index, owner.id });
    compiled.program.owner_actors = try allocator.dupe([]const u8, &.{actor_id});
    return compiled;
}

pub fn boundedService(data: []const u8, entity: region.Entity) ?u8 {
    if (!((entity.flags == 3 and entity.id != 0 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6})) or
        (entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null)) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const raw = sourceTail(data, entity.stream_offsets[2]);
    return if (raw.len >= 4 and raw[0] == 0x43 and raw[1] == 3 and raw[3] == 0xFD) raw[2] else null;
}

pub fn recruitShopGreeting(data: []const u8, entity: region.Entity, character: u8) ?struct { line: RecruitLine, service: u8 } {
    if (character != 70 or entity.flags != 2 or entity.id != 0 or entity.stream_offsets[0] != null or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 0x11, character, 5, 6 })) return null;
    var raw = sourceTail(data, entity.stream_offsets[2]);
    const line = recruitLine(&raw, character) orelse return null;
    if (!takeBytes(&raw, &.{ 0x46, 0x43, 3 }) or raw.len < 2 or raw[1] != 0xFD) return null;
    return .{ .line = line, .service = raw[0] };
}

pub fn recruitResident(data: []const u8, entity: region.Entity, character: u8) bool {
    if (character != 70 or entity.flags != 3 or !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    return (entity.id == character and (entity.stream_offsets[0] == null or std.mem.startsWith(u8, classifier, &.{ 0x11, character, 6 }))) or
        (entity.id == 146 and std.mem.startsWith(u8, classifier, &.{ 0x10, character, 6 }));
}

pub fn takeShopCall(raw: *[]const u8) ?ShopCall {
    if (raw.len < 3 or raw.*[0] != 0x43 or raw.*[1] < 2 or raw.*[1] > 5) return null;
    const service: ShopCall = .{ .selector = raw.*[1], .index = raw.*[2] };
    raw.* = raw.*[3..];
    return service;
}

pub fn sharedShopOffer(data: []const u8, entity: region.Entity) ?SharedShopOffer {
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (raw.len < 5 or !std.mem.startsWith(u8, raw, &.{ 0x0B, 0, 0x12, 0 })) return null;
    const character = raw[4];
    if (character != 72 and character != 87 and character != 96 and character != 99 and character != 104) return null;
    const primary = if (character == 72 or character == 87) blk: {
        if (entity.id != character or (entity.flags != 3 and entity.flags != 1)) return null;
        if (entity.flags == 3) {
            if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{ 0x11, character, 6 }) or
                !std.mem.startsWith(u8, predicate, if (character == 72) &.{ 0x14, 0xFF, 2, 0x0E, 70, 0x0E, 69, 0x0E, 5, 5, 6 } else &.{ 0x14, 0xFF, 3, 0x17, 0xAC, 5, 6 })) return null;
            break :blk true;
        }
        if (character != 72 or entity.stream_offsets[0] != null or entity.x_half != 0 or entity.y_half != 0 or !std.mem.startsWith(u8, predicate, &.{ 5, 6 })) return null;
        break :blk false;
    } else blk: {
        if (entity.flags != 2 or entity.id != 0 or entity.stream_offsets[0] != null) return null;
        if (character == 96) {
            if (!std.mem.startsWith(u8, predicate, &.{ 0x11, 96, 0x14, 0xFF, 2, 0x17, 0x9A, 5, 6 })) return null;
            break :blk true;
        }
        if (std.mem.startsWith(u8, predicate, &.{ 0x11, character, 0x14, 0xFF, if (character == 104) 2 else 3, 5, 6 })) break :blk true;
        if (!std.mem.startsWith(u8, predicate, &.{ 0x11, character, 5, 6 })) return null;
        break :blk false;
    };
    var greeting = (recruitLine(&raw, character) orelse return null).text;
    var preliminary: @FieldType(SharedShopOffer, "preliminary") = null;
    if (character == 96) {
        if (!takeBytes(&raw, &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
        const option = takeRef(&raw, 1) orelse return null;
        if (!takeBytes(&raw, &.{ 5, 0, 1, 1, 0x18, 0x46 })) return null;
        preliminary = .{ .text = greeting, .option = option };
        greeting = (recruitLine(&raw, character) orelse return null).text;
    }
    if (!takeBytes(&raw, &.{ 0x17, 0x80, 0x12, 1, 8 })) return null;
    const options = takeRef(&raw, 1) orelse return null;
    if (!takeBytes(&raw, &.{ 5, 0, 2, 1, 0x18, 0x46, 0x2F, 0x82, 0xFC })) return null;
    const default = raw;
    const pre_accept = takeReplyTiming(&raw);
    const accept = (recruitLine(&raw, character) orelse return null).text;
    const post_accept = takeReplyTiming(&raw);
    var recruitment: @FieldType(SharedShopOffer, "recruitment") = null;
    var reload: ?DirectWarp = null;
    var accept_item: ?u8 = null;
    var fade = false;
    if (primary) {
        if (character == 87) {
            if (!takeBytes(&raw, &.{ 0x49, 0xFD, 0xAC })) return null;
            accept_item = 0xAC;
        }
        if (!takeBytes(&raw, &.{ 0x41, 0x96, 0, 0 })) return null;
        if (text.active_pal_translation == .german) {
            if (raw.len < 4) return null;
            raw = raw[4..];
        } else if (!takeBytes(&raw, &.{ 0x0A, 0x0A, 0x0C, 2 })) return null;
        if (!takeBytes(&raw, &.{ 0x12, 0, character })) return null;
        const confirmation = takeRef(&raw, 0) orelse return null;
        if (!takeBytes(&raw, &.{ 2, 1, 0, 0x46, 0x45, character })) return null;
        var advances: ?u8 = null;
        if (character == 72) {
            if (!takeBytes(&raw, &.{ 0x4B, 0, 72 }) or raw.len == 0 or raw[0] >= 100) return null;
            advances = raw[0];
            raw = raw[1..];
            if (!takeBytes(&raw, &.{ 0x32, 0, 1, 10, 2, 12, 5, 0x33, 0x3A, 0 })) return null;
        } else if (character == 87) {
            if (!takeBytes(&raw, &.{ 0x24, 0x3A, 0, 0x25 })) return null;
            fade = true;
        } else {
            if (!takeBytes(&raw, &.{ 0x0A, 5, 3, 0 }) or raw.len < 2 or raw[0] >= 0xF8 or raw[1] >= 0xF8) return null;
            reload = .{ .room = 0, .x = raw[0], .y = raw[1], .delay_ticks = 5 };
            raw = raw[2..];
        }
        recruitment = .{ .confirmation = confirmation, .advances = advances };
    }
    if (!takeBytes(&raw, &.{ 0x2E, 0xFB })) return null;
    const decline_label = raw;
    if (std.mem.indexOfScalar(u8, default[0 .. default.len - raw.len], 0xFC) != null or !takeBytes(&raw, &.{0xFC})) return null;
    const pre_decline = if (character == 96) takeReplyTiming(&raw) else ReplyTiming{};
    const decline: ?TextRef = if (character == 72) null else (recruitLine(&raw, character) orelse return null).text;
    const service_wait = takeBytes(&raw, &.{0x46});
    var sale: @FieldType(SharedShopOffer, "sale") = null;
    const service = switch (character) {
        87 => null,
        96 => blk: {
            if (!takeBytes(&raw, &.{ 0x49, 0xFD, 0x9A, 0x4C }) or raw.len < 2 or raw[0] != 0 or raw[1] == 0) return null;
            sale = .{ .item = 0x9A, .payment = fieldMoneyCommand(raw[0..2]) catch return null };
            raw = raw[2..];
            break :blk null;
        },
        else => takeShopCall(&raw) orelse return null,
    };
    if (std.mem.indexOfScalar(u8, decline_label[0 .. decline_label.len - raw.len], 0xFB) != null or !takeBytes(&raw, &.{ 0xFB, 0xFD })) return null;
    return .{ .character = character, .greeting = greeting, .preliminary = preliminary, .options = options, .accept = accept, .pre_accept = pre_accept, .post_accept = post_accept, .recruitment = recruitment, .decline = decline, .pre_decline = pre_decline, .service_wait = service_wait, .service = service, .accept_item = accept_item, .sale = sale, .fade = fade, .reload = reload };
}

pub fn sharedShopCompanion(data: []const u8, entity: region.Entity, character: u8) ?SharedShopEvent {
    const predicate = sourceTail(data, entity.stream_offsets[1]);
    var raw = sourceTail(data, entity.stream_offsets[2]);
    if (entity.flags == 2 and entity.id == 0 and entity.stream_offsets[0] == null) {
        const plain = std.mem.startsWith(u8, predicate, &.{ 0x11, character, 5, 6 });
        const greeted = std.mem.startsWith(u8, predicate, &.{ 0x10, character, 5, 6 });
        if (plain) {
            const greeting = if (character == 96) blk: {
                const line = recruitLine(&raw, character) orelse return null;
                if (!takeBytes(&raw, &.{0x46})) return null;
                break :blk line.text;
            } else null;
            const call = takeShopCall(&raw) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .service = .{ .greeting = greeting, .call = call } } else null;
        }
        if (greeted and raw.len >= 2 and raw[0] == 0x17 and raw[1] <= 1) {
            raw = raw[2..];
            const ref = takeRef(&raw, 1) orelse return null;
            if (!takeBytes(&raw, &.{ 2, 0x18, 0x46 })) return null;
            const call = takeShopCall(&raw) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .service = .{ .greeting = ref, .call = call } } else null;
        }
    }
    if (character == 87 and std.mem.startsWith(u8, predicate, &.{ 5, 6 })) {
        if (entity.flags == 1 and entity.id == character and entity.x_half == 0 and entity.y_half == 0 and entity.stream_offsets[0] == null) {
            const reply = recruitLine(&raw, character) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .talk = reply.text } else null;
        }
        if (entity.flags == 3 and entity.id == 129 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6})) {
            const call = takeShopCall(&raw) orelse return null;
            return if (takeBytes(&raw, &.{0xFD})) .{ .service = .{ .call = call } } else null;
        }
    }
    if (character == 72 and entity.flags == 7 and entity.id == 125 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6}) and
        std.mem.startsWith(u8, predicate, &.{ 5, 6 }))
    {
        if (!takeBytes(&raw, &.{ 0x0B, 1 })) return null;
        const ref = takeRef(&raw, 0) orelse return null;
        return if (takeBytes(&raw, &.{ 2, 0x0C, 0xFD })) .{ .talk = ref } else null;
    }
    return null;
}

pub fn sharedShopResident(data: []const u8, entity: region.Entity, character: u8) bool {
    if (character == 72 or entity.flags != 3 or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 }) or
        !std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[2]), &.{0xFD})) return false;
    const classifier = sourceTail(data, entity.stream_offsets[0]);
    return (entity.id == character and std.mem.startsWith(u8, classifier, &.{ 0x11, character, 6 })) or
        ((entity.id == 119 or entity.id == 146) and std.mem.startsWith(u8, classifier, &.{ 0x10, character, 6 }));
}

pub fn appendInventoryTake(allocator: std.mem.Allocator, cmds: *CommandList, bindings: *const ItemBindings, item: u8) !void {
    return appendInventoryEdit(allocator, cmds, bindings, item, "take");
}

pub fn appendInventoryEdit(allocator: std.mem.Allocator, cmds: *CommandList, bindings: *const ItemBindings, item: u8, verb: []const u8) !void {
    const tag = bindings.get(item) orelse return error.UnsupportedScript;
    var inventory = InventoryBuilder.from(.{ .failure_target = @as(u16, @intCast(cmds.items.len + 1)) });
    if (std.mem.eql(u8, verb, "take")) inventory.set(.take, tag) else inventory.set(.give, tag);
    // Canonical projection: success and failure both advance to the next command.
    var edit = command(.shared_inventory_edit);
    edit.setRecord(.inventory, inventory);
    try cmds.append(allocator, edit);
}

pub fn appendFade(allocator: std.mem.Allocator, cmds: *CommandList, fade_out: bool) !void {
    var fade = command(if (fade_out) .fade_out else .fade_in);
    if (fade_out) {
        fade.set(.blend_mode, 2);
        fade.set(.draw_slot, 10);
    }
    var wait = WaitBuilder.from(.{ .kind = .fade });
    wait.set(.id, "fade");
    fade.setRecord(.wait, wait);
    try cmds.append(allocator, fade);
}

pub fn compileSharedShop(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, evt: SharedShopEvent, spec: RoomSpec, entity: region.Entity, index: usize, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList, bindings: *const ItemBindings, owner: ?usize, reload: ?MenuTarget) !Compiled {
    const id = program_id;
    const point: collision.Point = .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 };
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    switch (evt) {
        .offer => |offer| {
            if (offer.preliminary) |first| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, first.text, spec.id, texts), point, null);
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, first.option, spec.id, texts), point, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            }
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, offer.greeting, spec.id, texts), point, null);
            const options = try normalizeMenuText(allocator, try decodeTextTokens(allocator, data, try offer.options.resolve(data, record)), 2, false);
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try internBodyText(allocator, texts, spec.id, options), point, 2);
            try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            const branch_index = cmds.items.len;
            var branch = command(.branch_choice);
            branch.set(.target, null);
            try cmds.append(allocator, branch);
            try cmds.append(allocator, command(.label));
            try appendReplyTiming(allocator, &cmds, offer.pre_accept);
            try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, offer.accept, spec.id, texts), point, null);
            try appendReplyTiming(allocator, &cmds, offer.post_accept);
            if (offer.accept_item) |item| try appendInventoryTake(allocator, &cmds, bindings, item);
            if (offer.recruitment) |recruitment| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, recruitment.confirmation, spec.id, texts), point, null);
                try appendRecruitment(allocator, &cmds, spec.shop_character, "moose", recruitment.advances);
            }
            if (offer.fade) {
                try appendFade(allocator, &cmds, true);
                try appendFade(allocator, &cmds, false);
            }
            if (offer.reload) |w| try appendReplyTiming(allocator, &cmds, .{ .ticks = w.delay_ticks });
            const jump_index = cmds.items.len;
            var jump = command(.jump);
            jump.set(.target, null);
            try cmds.append(allocator, jump);
            cmds.items[branch_index].set(.target, @intCast(cmds.items.len));
            try cmds.append(allocator, command(.label));
            try appendReplyTiming(allocator, &cmds, offer.pre_decline);
            if (offer.decline) |decline| try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, decline, spec.id, texts), point, null);
            if (offer.service_wait) try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            if (offer.service) |call| try cmds.append(allocator, try serviceCommand(allocator, data, call.selector, call.index, bindings));
            if (offer.sale) |sale| {
                try appendInventoryTake(allocator, &cmds, bindings, sale.item);
                try cmds.append(allocator, sale.payment);
            }
            if (reload != null) try cmds.append(allocator, command(.end_stream));
            cmds.items[jump_index].set(.target, @intCast(cmds.items.len));
            if (reload) |target| {
                try cmds.append(allocator, roomTransition(target.destination, target.spawn));
            } else try cmds.append(allocator, command(.label));
        },
        .service => |service| {
            if (service.greeting) |greeting| {
                try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, greeting, spec.id, texts), point, null);
                try appendReplyTiming(allocator, &cmds, .{ .wait = true });
            }
            try cmds.append(allocator, try serviceCommand(allocator, data, service.call.selector, service.call.index, bindings));
        },
        .talk => |ref| try appendBoxDialogue(allocator, &cmds, &anchors, id, try bodyText(allocator, data, record, ref, spec.id, texts), point, null),
    }
    if (reload == null) try cmds.append(allocator, command(.end_stream));
    if (owner != null) for (anchors.items) |*entry| {
        entry.point = null;
        entry.interaction_actor = true;
    };
    var compiled = try finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
    if (owner) |owner_index| {
        const actor_id = try std.fmt.allocPrint(allocator, "{s}_actor_{d:0>2}_{d:0>3}", .{ spec.id, owner_index, spec.shop_character });
        compiled.program.owner_actors = try allocator.dupe([]const u8, &.{actor_id});
    }
    return compiled;
}

pub fn compileChest(allocator: std.mem.Allocator, main_body: []const u8, chest: Chest, bindings: *const ItemBindings, room: []const u8, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, texts: *TextList) !Compiled {
    const tag = bindings.get(chest.item) orelse return error.UnsupportedScript;
    const id = program_id;
    const acquisition = try internBodyText(allocator, texts, room, try acquisitionTokens(allocator, main_body, chest.item));
    const full = try internBodyText(allocator, texts, room, try carryingTooManyTokens(allocator, main_body));
    var commands: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    var grant = command(.chest_grant);
    grant.set(.item_name, tag);
    grant.set(.failure_target, 0);
    if (chest.flag) |flag| grant.set(.flag, try storyFlagTyped(allocator, flag[0], flag[1]));
    try commands.append(allocator, grant);
    // Parity: source 41 74 is omitted by Python; setup/waits are normalized.
    try appendBoxDialogue(allocator, &commands, &anchors, id, acquisition, null, null);
    try appendReplyTiming(allocator, &commands, .{ .wait = true, .ticks = 5 });
    const jump = commands.items.len;
    var success = command(.jump);
    success.set(.target, 0);
    try commands.append(allocator, success);

    commands.items[0].set(.failure_target, @intCast(commands.items.len));
    try commands.append(allocator, command(.label));
    try appendBoxDialogue(allocator, &commands, &anchors, id, acquisition, null, null);
    try appendBoxDialogue(allocator, &commands, &anchors, id, full, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, null);
    try commands.append(allocator, command(.end_stream));
    commands.items[jump].set(.target, @intCast(commands.items.len));
    try commands.append(allocator, command(.label));
    try commands.append(allocator, command(.end_stream));

    return finishChoiceProgram(allocator, id, index, .interaction, conditions, &.{}, commands, &anchors);
}

pub fn compileMoneyChest(allocator: std.mem.Allocator, chest: MoneyChest, room: []const u8, index: usize, entity: region.Entity, program_id: []const u8, conditions: []const Term, selection: []const field_ast.Selection, texts: *TextList) !Compiled {
    const id = program_id;
    var cmds: CommandList = .empty;
    var anchors: DialogueAnchors = .empty;
    try cmds.append(allocator, try storyFlagEdit(allocator, .set, chest.flag[0], chest.flag[1]));
    var money = command(.money_edit);
    money.set(.parameter, 3);
    money.set(.amount, @intCast(chest.amount));
    try cmds.append(allocator, money);
    const text_id = try internBodyText(allocator, texts, room, try moneyChestTokens(allocator, chest));
    try appendBoxDialogue(allocator, &cmds, &anchors, id, text_id, .{ .x = @as(i64, entity.x_half) * 8, .y = @as(i64, entity.y_half) * 8 }, null);
    try appendReplyTiming(allocator, &cmds, .{ .wait = true });
    try cmds.append(allocator, command(.end_stream));
    return finishChoiceProgram(allocator, id, index, .interaction, conditions, selection, cmds, &anchors);
}

pub fn discoveredInteraction(data: []const u8, entity: region.Entity, allow_flag7: bool) ?DiscoveredInteraction {
    if (!std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[1]), &.{ 5, 6 })) return null;
    const action = sourceTail(data, entity.stream_offsets[2]);
    if ((entity.flags == 3 or (allow_flag7 and entity.flags == 7)) and entity.id != 0 and std.mem.startsWith(u8, sourceTail(data, entity.stream_offsets[0]), &.{6})) {
        if (std.mem.startsWith(u8, action, &.{0xFD})) return .resident;
        // Static actor dialogue: the established lowerer abstracts the
        // box-slot selector, sprite setup and pad wait to its static lifecycle.
        if (action.len >= 8 and action[0] == 0x0B and action[1] <= 2 and action[2] == 4 and action[3] == 0 and
            std.mem.eql(u8, action[5..8], &.{ 2, 0x0C, 0xFD })) return .dialogue;
        return null;
    }
    if (entity.flags != 2 or entity.id != 0 or entity.stream_offsets[0] != null or action.len < 12) return null;
    // Proven stock/context selectors following a room-text greeting.
    if (std.mem.startsWith(u8, action, &.{ 0x0B, 0, 4, 0 }) and
        std.mem.eql(u8, action[5..9], &.{ 2, 0x0C, 0x46, 0x43 }) and
        action[9] >= 2 and action[9] <= 5 and action[11] == 0xFD) return .service_dialogue;
    return null;
}
