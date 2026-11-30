//! Shared types, binary readers, wire builders, and dialogue/predicate helpers
//! for the native field-event compiler.

const std = @import("std");
const catalog_reader = @import("../catalog.zig");
const collision = @import("../field_collision.zig");
const identity = @import("../identity.zig");
const items = @import("../items.zig");
const region = @import("../region.zig");
const wire = @import("../field_wire.zig");
const object = wire.object;
const array = wire.array;
const str = wire.str;
const integer = wire.integer;
const field_ast = @import("../field_ast.zig");
const command_builder = @import("../field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const tokens_mod = @import("../field_tokens.zig");
const decodeTextTokens = tokens_mod.decodeTextTokens;
const tokensValue = tokens_mod.tokensValue;
const speakerName = tokens_mod.speakerName;
const speakerTokens = tokens_mod.speakerTokens;
const portraitValue = @import("../field_portraits.zig").portraitValue;
const pred_mod = @import("../field_predicates.zig");
const Term = pred_mod.Term;
const termValue = pred_mod.termValue;
const selectionValue = pred_mod.selectionValue;

pub const overlay_base: u32 = 0x80010000;

pub const pad_direction_masks = [4]u16{ 0x1000, 0x2000, 0x4000, 0x8000 };

pub const last_item_id = 179;

pub const Error = error{
    SourceShort,
    PointerOutsideSource,
    CatalogRowMissing,
    ArtClipMissing,
    PortraitMissing,
    UnsupportedSpeaker,
    UnsupportedRoom,
    UnsupportedPredicate,
    UnsupportedScript,
    MissingText,
    InvalidText,
    InvalidService,
    OutOfMemory,
};

pub const DirectWarp = struct {
    room: u8,
    x: u8,
    y: u8,
    point: ?u8 = null,
    local_prefix: u8 = 0,
    delay_ticks: u8 = 0,
    arrival: ?collision.Point = null,
};

pub const CrossExit = struct { destination: []const u8, warp: DirectWarp, alignment: collision.Point, flag: ?[2]u8 = null, spawn: ?collision.Point = null };

pub const WorldExit = struct {
    retained: ?collision.Point,
    flags: [4][2]u8 = undefined,
    flag_count: usize = 0,
};

pub const MenuTarget = struct { destination: []const u8, spawn: collision.Point };

pub const FloorMenu = struct { text_offset: usize, targets: []const MenuTarget };

pub const BlockerTrace = struct {
    phase: []const u8 = "not_attempted",
    result: []const u8 = "rejected",
    entity: ?usize = null,
    pc: ?usize = null,
    opcode: ?u8 = null,
    related_entity: ?usize = null,
    detail: []const u8 = "",

    pub fn locate(self: *BlockerTrace, phase: []const u8, entity: ?usize, pc: ?usize, opcode: ?u8) void {
        self.* = .{ .phase = phase, .entity = entity, .pc = pc, .opcode = opcode };
    }

    pub fn emit(self: BlockerTrace, room: []const u8, route: []const u8) void {
        std.debug.print("field-blocker\t{s}\t{s}\t{s}\t{s}\t{?d}\t{?d}\t{?d}\t{?d}\t{s}\n", .{
            room, route, self.phase, self.result, self.entity, self.pc, self.opcode, self.related_entity, self.detail,
        });
    }

    pub fn reject(trace: ?*BlockerTrace, reason: []const u8) bool {
        if (trace) |entry| entry.result = reason;
        return false;
    }
};

pub const SimpleInteraction = enum { dialogue, service };

/// Decode the field text table into runtime tokens. Unsupported controls
/// fail loudly rather than producing plausible but wrong dialogue.
/// `export_opening_field_package.SPEAKER_NAMES`: source character IDs are
/// the dialogue code space, not the separate 04_PLAY/Main portrait order.
/// `RoomTextPool.get_image`: copy decoded portrait metadata into the room
/// dialogue packet without composing or promoting any image.
pub const DialoguePrefix = struct {
    command_index: usize,
    code: u8,
    text_value: std.json.Value,
    image_value: std.json.Value,
};

pub const Compiled = struct {
    program: std.json.Value,
    anchors: []const std.json.Value,
    text_value: ?std.json.Value,
    prefix: ?DialoguePrefix,
};

pub const TextRef = struct {
    table: ?u8,
    entry: u8,

    pub fn resolve(self: TextRef, data: []const u8, record: region.RoomRecord) !usize {
        if (self.table) |table| return areaTextOffset(data, table, self.entry);
        const room_text = (try pointerAt(data, record.record_off + 12)) orelse return error.InvalidText;
        return (try pointerAt(data, room_text + 4 * @as(usize, self.entry))) orelse error.InvalidText;
    }
};

pub const ReplyTiming = struct {
    wait: bool = false,
    ticks: u8 = 0,
};

pub const RecruitLine = struct { text: TextRef, speaker: u8 };

pub const RecruitLines = struct {
    entries: [3]RecruitLine = undefined,
    len: usize = 0,

    pub fn slice(self: *const RecruitLines) []const RecruitLine {
        return self.entries[0..self.len];
    }
};

pub const ItemBindings = std.AutoHashMap(u16, []const u8);

pub const DialoguePool = struct {
    portraits: std.json.ObjectMap,
    texts: *std.json.Array,
    prefix_texts: *std.json.Array,
    prefixes: *std.json.Array,
    images: *std.json.Array,
    image_indices: [256]?usize = @splat(null),
    speaker_indices: [256]?usize = @splat(null),

    pub fn registerImage(self: *DialoguePool, allocator: std.mem.Allocator, speaker: u8) !void {
        if (self.image_indices[speaker] == null) {
            if (try portraitValue(allocator, self.portraits, speaker)) |image| {
                self.image_indices[speaker] = self.images.items.len;
                try add(allocator, self.images, image);
            }
        }
    }

    pub fn line(self: *DialoguePool, allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, room: []const u8, id: std.json.Value, point: collision.Point, entry: RecruitLine, cmds: *std.json.Array, anchors: *std.json.Array) !void {
        const text_id = try bodyText(allocator, data, record, entry.text, room, self.texts);
        // The existing bounded recruitment family only admits these two speakers.
        try self.emit(allocator, room, id, point, text_id, if (entry.speaker == 14 or entry.speaker == 70) entry.speaker else 0, null, cmds, anchors);
    }

    pub fn emit(self: *DialoguePool, allocator: std.mem.Allocator, room: []const u8, id: std.json.Value, point: ?collision.Point, text_id: std.json.Value, speaker: u8, choices: ?usize, cmds: *std.json.Array, anchors: *std.json.Array) !void {
        if (speaker == 0 or speaker == 8) return appendBoxDialogue(allocator, cmds, anchors, id, text_id, point, choices);
        try self.registerImage(allocator, speaker);
        if (speakerName(speaker)) |name| {
            if (self.speaker_indices[speaker] == null) {
                for (self.speaker_indices, 0..) |other, code| {
                    if (other != null and std.mem.eql(u8, name, speakerName(@intCast(code)).?)) {
                        self.speaker_indices[speaker] = other;
                        break;
                    }
                } else {
                    const prefix_index = self.prefix_texts.items.len;
                    self.speaker_indices[speaker] = prefix_index;
                    var speaker_text = object(allocator);
                    try put(allocator, &speaker_text, "id", try str(allocator, try std.fmt.allocPrint(allocator, "{s}_spk_{d}", .{ room, prefix_index })));
                    try put(allocator, &speaker_text, "tokens", try speakerTokens(allocator, name));
                    try add(allocator, self.prefix_texts, .{ .object = speaker_text });
                }
            }
        }
        const image = self.image_indices[speaker];
        const text_index = self.speaker_indices[speaker];
        if (image == null and text_index == null) return appendBoxDialogue(allocator, cmds, anchors, id, text_id, point, choices);
        var prefix = object(allocator);
        try put(allocator, &prefix, "program", id);
        try put(allocator, &prefix, "command", integer(@intCast(cmds.items.len + 2)));
        try put(allocator, &prefix, "box", integer(0));
        if (image) |i| try put(allocator, &prefix, "image", integer(@intCast(i))) else try put(allocator, &prefix, "absent_character", integer(255));
        try put(allocator, &prefix, "text", if (text_index) |i| integer(@intCast(i)) else .null);
        try add(allocator, self.prefixes, .{ .object = prefix });
        var start = try command(allocator, "start_or_wait_dialogue");
        try put(allocator, &start, "box", integer(0));
        try put(allocator, &start, "code", integer(speaker));
        if (text_index != null) {
            var wait = try commandWait(allocator, "speaker_prefix");
            try put(allocator, &wait, "id", try str(allocator, "box_0"));
            try put(allocator, &start, "wait", .{ .object = wait });
        }
        try appendBoxDialogueWithPrefix(allocator, cmds, anchors, id, text_id, point, choices, start);
    }
};

pub const BranchFixup = struct { command_index: usize, source_pc: usize, slot: ?usize = null, key: []const u8 = "target" };

pub const Facility = enum {
    window_styles,
    sound_themes,
    music_player,

    pub fn prompt(self: Facility) []const u8 {
        return switch (self) {
            .window_styles => "Change window appearance",
            .sound_themes => "Choose a sound theme",
            .music_player => "Browse the music",
        };
    }
};

pub const FacilitySet = std.EnumSet(Facility);

pub fn readU16(data: []const u8, offset: usize) !u16 {
    if (offset + 2 > data.len) return error.SourceShort;
    return std.mem.readInt(u16, data[offset..][0..2], .little);
}

pub fn readU32(data: []const u8, offset: usize) !u32 {
    if (offset + 4 > data.len) return error.SourceShort;
    return std.mem.readInt(u32, data[offset..][0..4], .little);
}

pub fn pointerAt(data: []const u8, offset: usize) !?usize {
    const address = try readU32(data, offset);
    if (address < overlay_base) return null;
    const target: usize = @intCast(address - overlay_base);
    if (target >= data.len) return null;
    return target;
}

pub fn sourceTail(data: []const u8, offset: ?usize) []const u8 {
    const start = offset orelse return &.{};
    return if (start < data.len) data[start..] else &.{};
}

pub fn takeBytes(raw: *[]const u8, prefix: []const u8) bool {
    if (!std.mem.startsWith(u8, raw.*, prefix)) return false;
    raw.* = raw.*[prefix.len..];
    return true;
}

pub fn callbackWords(data: []const u8, start: usize, words: []const u32) bool {
    if (start > data.len or words.len > (data.len - start) / 4) return false;
    for (words, 0..) |word, i| {
        if ((readU32(data, start + 4 * i) catch return false) != word) return false;
    }
    return true;
}

pub fn graphCallback(data: []const u8, index: u8) !?usize {
    const root = (try pointerAt(data, 0)) orelse return null;
    const table = (try pointerAt(data, root + 16)) orelse return null;
    return pointerAt(data, table + 4 * @as(usize, index));
}

pub fn reviewedWarpRequest(main_body: []const u8, selector: u8) bool {
    const expected: u16 = switch (selector) {
        0x06 => 0x0014,
        0x07 => 0x0015,
        0x12 => 0x0082,
        0x2C => 0x0405,
        0x2D => 0x0406,
        0x2E => 0x0407,
        0x30 => 0x0409,
        0x33 => 0x040C,
        0x34 => 0x040D,
        0x35 => 0x040E,
        0x39 => 0x0412,
        0x3E => 0x0417,
        0x40 => 0x0419,
        0x51 => 0x042A,
        0x54 => 0x042D,
        0x59 => 0x0432,
        0x60 => 0x0439,
        0x64 => 0x043D,
        0x67 => 0x0440,
        0x68 => 0x0441,
        0x75 => 0x0508,
        0xAE => 0x0547,
        else => return false,
    };
    return (catalog_reader.vhalf(main_body, items.main_base, 0x80171C2C + 2 * @as(u32, selector)) catch return false) == expected;
}

pub fn readTextRef(raw: []const u8, cursor: *usize, box: u8) ?TextRef {
    const tail = raw[cursor.*..];
    if (std.mem.startsWith(u8, tail, &.{ 4, box }) and tail.len >= 3) {
        cursor.* += 3;
        return .{ .table = null, .entry = tail[2] };
    }
    if (std.mem.startsWith(u8, tail, &.{ 0x1C, box }) and tail.len >= 4) {
        cursor.* += 4;
        return .{ .table = tail[2], .entry = tail[3] };
    }
    return null;
}

pub fn takeRef(raw: *[]const u8, box: u8) ?TextRef {
    var cursor: usize = 0;
    const ref = readTextRef(raw.*, &cursor, box) orelse return null;
    raw.* = raw.*[cursor..];
    return ref;
}

pub fn areaTextOffset(data: []const u8, table_index: u8, entry: u8) !usize {
    const root = (try pointerAt(data, 0)) orelse return error.InvalidText;
    const tables = (try pointerAt(data, root + 20)) orelse return error.InvalidText;
    const table = (try pointerAt(data, tables + 4 * @as(usize, table_index))) orelse return error.InvalidText;
    return (try pointerAt(data, table + 4 * @as(usize, entry))) orelse error.InvalidText;
}

pub fn takeReplyTiming(raw: *[]const u8) ReplyTiming {
    var timing: ReplyTiming = .{ .wait = takeBytes(raw, &.{0x46}) };
    if (raw.len >= 2 and raw.*[0] == 0x0A and raw.*[1] < 0xF8) {
        timing.ticks = raw.*[1];
        raw.* = raw.*[2..];
    }
    return timing;
}

pub fn appendReplyTiming(allocator: std.mem.Allocator, commands: *std.json.Array, timing: ReplyTiming) !void {
    if (timing.wait) try add(allocator, commands, .{ .object = try command(allocator, "wait_event_flags_low2") });
    if (timing.ticks == 0) return;
    var delay = try command(allocator, "delay");
    try put(allocator, &delay, "updates", integer(@as(i64, timing.ticks) * 5));
    var wait = try commandWait(allocator, "delay");
    try put(allocator, &wait, "id", try str(allocator, "delay"));
    try put(allocator, &delay, "wait", .{ .object = wait });
    try add(allocator, commands, .{ .object = delay });
}

pub fn command(allocator: std.mem.Allocator, kind: []const u8) !CommandBuilder {
    return command_builder.init(allocator, kind);
}

pub fn commandWait(allocator: std.mem.Allocator, kind: []const u8) !CommandBuilder {
    return command_builder.initWait(allocator, kind);
}

pub fn setBuilderValue(target: *CommandBuilder, allocator: std.mem.Allocator, comptime key: []const u8, value: anytype) !void {
    const T = @TypeOf(value);
    if (comptime T == @TypeOf(null)) {
        return target.set(allocator, key, std.json.Value{ .null = {} });
    } else {
        if (comptime T == CommandBuilder) return target.set(allocator, key, value.node);
        if (comptime @typeInfo(T) == .@"struct") {
            if (comptime @hasField(T, "object")) {
                const Inner = @TypeOf(value.object);
                if (comptime Inner == CommandBuilder) return target.set(allocator, key, value.object.node);
                return target.set(allocator, key, value.object);
            }
        }
        return target.set(allocator, key, value);
    }
}

pub fn wireValue(allocator: std.mem.Allocator, value: anytype) !std.json.Value {
    const T = @TypeOf(value);
    if (T == std.json.Value) return value;
    if (T == CommandBuilder) return command_builder.builderValue(allocator, value);
    if (T == std.json.ObjectMap) return .{ .object = value };
    if (T == std.json.Array) return .{ .array = value };
    if (T == @TypeOf(null)) return .{ .null = {} };
    if (T == []const u8) return .{ .string = try allocator.dupe(u8, value) };
    if (T == []u8) return .{ .string = value };
    if (@typeInfo(T) == .int) return .{ .integer = @intCast(value) };
    if (T == bool) return .{ .bool = value };
    if (comptime @typeInfo(T) == .@"struct") {
        if (comptime @hasField(T, "object")) return wireValue(allocator, value.object);
        if (comptime @hasField(T, "array")) return .{ .array = value.array };
        if (comptime @hasField(T, "null")) return .{ .null = {} };
        if (comptime @hasField(T, "string")) return .{ .string = try allocator.dupe(u8, value.string) };
        if (comptime @hasField(T, "integer")) return .{ .integer = value.integer };
        if (comptime @hasField(T, "bool")) return .{ .bool = value.bool };
        if (comptime @hasField(T, "float")) return .{ .float = value.float };
    }
    @compileError("field: unsupported wire value " ++ @typeName(T));
}

pub fn put(allocator: std.mem.Allocator, target: anytype, comptime key: []const u8, value: anytype) !void {
    const T = @TypeOf(target.*);
    if (comptime T == CommandBuilder) {
        try setBuilderValue(target, allocator, key, value);
    } else if (comptime T == std.json.ObjectMap) {
        target.put(allocator, key, try wireValue(allocator, value)) catch return error.OutOfMemory;
    } else if (comptime T == std.json.Value) {
        switch (target.*) {
            .object => |*map| map.put(allocator, key, try wireValue(allocator, value)) catch return error.OutOfMemory,
            else => target.* = try wireValue(allocator, value),
        }
    } else {
        @compileError("field: unsupported put target " ++ @typeName(T));
    }
}

pub fn putDynamic(allocator: std.mem.Allocator, map: *std.json.ObjectMap, key: []const u8, value: anytype) !void {
    map.put(allocator, key, try wireValue(allocator, value)) catch return error.OutOfMemory;
}

pub fn add(allocator: std.mem.Allocator, values: *std.json.Array, value: anytype) !void {
    values.append(try wireValue(allocator, value)) catch return error.OutOfMemory;
}

pub fn identify(allocator: std.mem.Allocator, value: *std.json.ObjectMap) !void {
    const digest = try identity.identifiedHex(allocator, value.*, "content_sha256");
    try put(allocator, value, "content_sha256", try str(allocator, &digest));
}

pub fn mainString(body: []const u8, va: u32) ![]const u8 {
    const off = try catalog_reader.toOffset(items.main_base, va, body.len);
    const len = std.mem.indexOfScalar(u8, body[off..], 0) orelse return error.InvalidText;
    return body[off..][0..len];
}

/// MAIN 0x8013B9D8 (49 FE/FF): capped raw item name + suffix, or the shared
/// antique message. Keep glyph/control bytes intact until token decoding.
pub fn acquisitionTokens(allocator: std.mem.Allocator, body: []const u8, id: u8) !std.json.Value {
    if (id == 0 or id > last_item_id) return error.InvalidText;
    const record = try catalog_reader.vword(body, items.main_base, 0x80167658 + 4 * @as(u32, id));
    if (record < 0x801686CC or record >= 0x8016A0E0) return error.InvalidText;
    const class = try catalog_reader.vhalf(body, items.main_base, record + 0x1C);
    const pointer = try catalog_reader.vword(body, items.main_base, if (class & 0x7000 != 0) 0x80171C20 else 0x80171C1C);
    const message = try mainString(body, pointer);
    const name = if (class & 0x7000 == 0) blk: {
        const offset = try catalog_reader.toOffset(items.main_base, record, body.len);
        if (body.len - offset < 21) return error.InvalidText;
        const capped = body[offset..][0..21];
        break :blk capped[0 .. std.mem.indexOfScalar(u8, capped, 0) orelse capped.len];
    } else "";
    const encoded = try std.mem.concat(allocator, u8, &.{ name, message, &.{0} });
    defer allocator.free(encoded);
    return tokensValue(allocator, try decodeTextTokens(allocator, encoded, 0));
}

pub fn internBodyText(allocator: std.mem.Allocator, texts: *std.json.Array, room: []const u8, tokens: std.json.Value) !std.json.Value {
    const key = try identity.emitCompact(allocator, tokens);
    defer allocator.free(key);
    for (texts.items) |row| {
        const other = try identity.emitCompact(allocator, row.object.get("tokens").?);
        defer allocator.free(other);
        if (std.mem.eql(u8, key, other)) return row.object.get("id").?;
    }
    const id = try str(allocator, try std.fmt.allocPrint(allocator, "{s}_txt_{d}", .{ room, texts.items.len }));
    var row = object(allocator);
    try put(allocator, &row, "id", id);
    try put(allocator, &row, "tokens", tokens);
    try add(allocator, texts, .{ .object = row });
    return id;
}

pub fn bodyText(allocator: std.mem.Allocator, data: []const u8, record: region.RoomRecord, ref: TextRef, room: []const u8, texts: *std.json.Array) !std.json.Value {
    return internBodyText(allocator, texts, room, try tokensValue(allocator, try decodeTextTokens(allocator, data, try ref.resolve(data, record))));
}

pub fn appendBoxDialogue(allocator: std.mem.Allocator, commands: *std.json.Array, anchors: *std.json.Array, program_id: std.json.Value, text_id: std.json.Value, point: ?collision.Point, choices: ?usize) !void {
    return appendBoxDialogueWithPrefix(allocator, commands, anchors, program_id, text_id, point, choices, null);
}

pub fn appendBoxDialogueWithPrefix(allocator: std.mem.Allocator, commands: *std.json.Array, anchors: *std.json.Array, program_id: std.json.Value, text_id: std.json.Value, point: ?collision.Point, choices: ?usize, prefix: ?CommandBuilder) !void {
    const hero = try str(allocator, "hero");
    var anchor = object(allocator);
    try put(allocator, &anchor, "program", program_id);
    try put(allocator, &anchor, "command", integer(@intCast(commands.items.len)));
    try put(allocator, &anchor, "box", integer(0));
    var open_box = try command(allocator, "open_box");
    try put(allocator, &open_box, "box", integer(0));
    if (point) |position| {
        var xy = object(allocator);
        try put(allocator, &xy, "x", integer(position.x));
        try put(allocator, &xy, "y", integer(position.y));
        try put(allocator, &anchor, "point", .{ .object = xy });
        try put(allocator, &open_box, "layout", integer(0));
    } else {
        try put(allocator, &anchor, "actor", hero);
        try put(allocator, &open_box, "actor", hero);
    }
    try add(allocator, anchors, .{ .object = anchor });
    var requires = try command(allocator, "box_closed");
    try put(allocator, &requires, "id", try str(allocator, "box_0"));
    try put(allocator, &open_box, "requires", .{ .object = requires });
    try add(allocator, commands, .{ .object = open_box });
    try add(allocator, commands, .{ .object = try command(allocator, "wait_boxes") });
    if (prefix) |value| try add(allocator, commands, value);
    var show = try command(allocator, "text");
    try put(allocator, &show, "box", integer(0));
    try put(allocator, &show, "text", text_id);
    var wait = try commandWait(allocator, "text");
    try put(allocator, &wait, "id", text_id);
    try put(allocator, &show, "wait", .{ .object = wait });
    try add(allocator, commands, .{ .object = show });
    if (choices) |count| {
        var choice = try command(allocator, "choice");
        try put(allocator, &choice, "box", integer(0));
        try put(allocator, &choice, "options", integer(@intCast(count)));
        try add(allocator, commands, .{ .object = choice });
    } else try add(allocator, commands, .{ .object = try command(allocator, "wait_for_accept") });
    var close = try command(allocator, "close_box");
    try put(allocator, &close, "box", integer(0));
    try add(allocator, commands, .{ .object = close });
    try add(allocator, commands, .{ .object = try command(allocator, "wait_boxes") });
}

pub fn finishChoiceProgram(allocator: std.mem.Allocator, id: std.json.Value, index: usize, trigger: []const u8, conditions: []const Term, selection: []const field_ast.Selection, commands: std.json.Array, anchors: *std.json.Array) !Compiled {
    var program = object(allocator);
    try put(allocator, &program, "id", id);
    try put(allocator, &program, "entry", try str(allocator, "ordinary"));
    try put(allocator, &program, "entity", integer(@intCast(index)));
    try put(allocator, &program, "trigger", try str(allocator, trigger));
    var condition_array = array(allocator);
    for (conditions) |condition| try add(allocator, &condition_array, try termValue(allocator, condition));
    try put(allocator, &program, "conditions", .{ .array = condition_array });
    var selection_array = array(allocator);
    for (selection) |term| try add(allocator, &selection_array, try selectionValue(allocator, term));
    try put(allocator, &program, "selection", .{ .array = selection_array });
    try put(allocator, &program, "commands", .{ .array = commands });
    return .{ .program = .{ .object = program }, .anchors = try anchors.toOwnedSlice(), .text_value = null, .prefix = null };
}

pub fn loadItemBindings(allocator: std.mem.Allocator, bytes: []const u8) !ItemBindings {
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, bytes, .{});
    const ledger = switch (parsed.value) {
        .object => |object_map| object_map,
        else => return error.InvalidService,
    };
    const rows = switch (ledger.get("items") orelse return error.InvalidService) {
        .array => |array_value| array_value.items,
        else => return error.InvalidService,
    };
    var bindings = ItemBindings.init(allocator);
    for (rows) |value| {
        const row = switch (value) {
            .object => |object_map| object_map,
            else => return error.InvalidService,
        };
        const source_id: u16 = @intCast(identity.valueInt(row.get("source_item_id") orelse return error.InvalidService) orelse return error.InvalidService);
        const controller = switch (row.get("controller") orelse return error.InvalidService) {
            .object => |object_map| object_map,
            else => return error.InvalidService,
        };
        const kind = identity.valueString(controller.get("kind") orelse return error.InvalidService) orelse return error.InvalidService;
        if (!std.mem.eql(u8, kind, "items_enum")) continue;
        const tag = identity.valueString(controller.get("tag") orelse return error.InvalidService) orelse return error.InvalidService;
        try bindings.put(source_id, tag);
    }
    return bindings;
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
    var cmd = try command(allocator, "service");
    try put(allocator, &cmd, "selector", integer(selector));
    try put(allocator, &cmd, "index", integer(resolved_index));
    if (selector == 2) {
        const root = (try pointerAt(data, 0)) orelse return error.InvalidService;
        const arguments = (try pointerAt(data, root + 16)) orelse return error.InvalidService;
        const context = (try pointerAt(data, arguments + 12 + 4 * @as(usize, index))) orelse return error.InvalidService;
        const stock = (try pointerAt(data, context)) orelse return error.InvalidService;
        var shop_items = array(allocator);
        var cursor = stock;
        while (cursor < data.len and data[cursor] != 0) : (cursor += 1) {
            if (bindings.get(data[cursor])) |tag| try add(allocator, &shop_items, try str(allocator, tag));
        }
        if (cursor >= data.len) return error.InvalidService;
        try put(allocator, &cmd, "shop_items", .{ .array = shop_items });
    }
    return cmd;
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

/// Python's population rule: an interaction without character-construction
/// flag 0x101 is an event prop even when its raw ID is nonzero. A null
/// classifier on a constructed actor record is an inherited reservation.
pub fn isCharacterRecord(entity: region.Entity, interaction: bool) bool {
    if (entity.id == 0) return false;
    if (interaction and entity.flags & 0x101 == 0) return false;
    if (entity.flags & 0x101 != 0 and entity.stream_offsets[0] == null) return false;
    return true;
}

pub fn gateInitializer(entity: region.Entity) bool {
    return entity.flags == 0x10 and entity.id == 0 and entity.x_half == 0 and entity.y_half == 0 and entity.stream_offsets[0] == null;
}

pub fn graphTextRef(row: region.EventRow) TextRef {
    return if (row.op == 4) .{ .table = null, .entry = row.operands[1] } else .{ .table = row.operands[1], .entry = row.operands[2] };
}

pub fn isFieldBranch(op: u8) bool {
    return switch (op) {
        0x14, 0x15, 0x23, 0x2D, 0x2E, 0x2F => true,
        else => false,
    };
}

pub fn resolveBranchFixups(cmds: *std.json.Array, indices: *const std.AutoHashMap(usize, usize), fixups: []const BranchFixup) !void {
    for (fixups) |fixup| {
        const target = integer(@intCast(indices.get(fixup.source_pc) orelse return error.UnsupportedScript));
        const cmd = &cmds.items[fixup.command_index].object;
        if (fixup.slot) |slot| {
            cmd.getPtr("targets").?.array.items[slot] = target;
        } else {
            cmd.getPtr(fixup.key).?.* = target;
        }
    }
}
