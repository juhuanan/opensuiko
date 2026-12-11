//! Build one campaign room's dialogue packet and the commands that display its text.
const std = @import("std");
const field_ast = @import("field_ast.zig");
const field_art = @import("field_art_input.zig");
const identity = @import("identity.zig");
const collision = @import("field_collision.zig");
const tokens_mod = @import("field_tokens.zig");
const EventContent = @FieldType(@import("field_events").BattleRooms.Room, "content");
const command_builder = @import("field_command_builder.zig");
const CommandBuilder = command_builder.Builder;
const CommandList = std.ArrayList(CommandBuilder);
const WaitBuilder = command_builder.Record(field_ast.Wait);
const command = command_builder.command;
const speakerName = tokens_mod.speakerName;
const speakerTokens = tokens_mod.speakerTokens;

pub const DialogueData = @import("field_events").DialogueData;
pub const DialogueImage = std.meta.Child(@FieldType(DialogueData, "images"));
pub const DialogueSpeaker = std.meta.Child(@FieldType(DialogueData, "prefixes"));
pub const DialogueAnchor = std.meta.Child(@FieldType(DialogueData, "anchors"));
pub const DialogueAnchors = std.ArrayList(DialogueAnchor);
const DialogueText = std.meta.Child(@FieldType(DialogueData, "texts"));
const DialogueToken = std.meta.Child(@FieldType(DialogueText, "tokens"));
pub const EventText = std.meta.Child(@FieldType(EventContent, "texts"));
const TokenContext = struct {
    pub fn hash(_: TokenContext, tokens: []const field_ast.Token) u64 {
        var hasher = std.hash.Wyhash.init(0);
        std.hash.autoHashStrat(&hasher, tokens, .DeepRecursive);
        return hasher.final();
    }

    pub fn eql(_: TokenContext, a: []const field_ast.Token, b: []const field_ast.Token) bool {
        return tokens_mod.equalTokens(a, b);
    }
};

pub const TextList = struct {
    rows: std.ArrayList(EventText) = .empty,
    first_id: std.HashMapUnmanaged([]const field_ast.Token, []const u8, TokenContext, std.hash_map.default_max_load_percentage) = .empty,

    pub const empty: TextList = .{};

    // Some leaf compilers assign their own IDs, even for duplicate text.
    // Retain each row while indexing the first ID for subsequent references.
    pub fn append(self: *TextList, allocator: std.mem.Allocator, row: EventText) !void {
        try self.rows.ensureUnusedCapacity(allocator, 1);
        const entry = try self.first_id.getOrPut(allocator, row.tokens);
        if (!entry.found_existing) entry.value_ptr.* = row.id;
        self.rows.appendAssumeCapacity(row);
    }

    pub fn appendBody(self: *TextList, allocator: std.mem.Allocator, room: []const u8, tokens: []const field_ast.Token) ![]const u8 {
        const id = try std.fmt.allocPrint(allocator, "{s}_txt_{d}", .{ room, self.rows.items.len });
        errdefer allocator.free(id);
        try self.append(allocator, .{ .id = id, .tokens = tokens });
        return id;
    }
};
pub const DialogueImages = std.ArrayList(DialogueImage);
pub const DialogueSpeakers = std.ArrayList(DialogueSpeaker);

pub fn dialogueTexts(allocator: std.mem.Allocator, texts: []const EventText) ![]const DialogueText {
    const result = try allocator.alloc(DialogueText, texts.len);
    for (texts, result) |entry, *out| {
        const tokens = try allocator.alloc(DialogueToken, entry.tokens.len);
        for (entry.tokens, tokens) |token, *target| {
            target.* = .{
                .kind = switch (token.kind) {
                    inline else => |kind| @field(@FieldType(DialogueToken, "kind"), @tagName(kind)),
                },
                .text = token.text,
                .value = token.value,
            };
        }
        out.* = .{ .id = entry.id, .tokens = tokens };
    }
    return result;
}

fn dialogueImage(portrait: field_art.Portrait) DialogueImage {
    return .{
        .id = portrait.id,
        .character = portrait.character,
        .width = portrait.width,
        .height = portrait.height,
        .plane_sha256 = portrait.plane_sha256,
        .palette_sha256 = portrait.palette_sha256,
        .domain = .room,
        .atlas_rect = portrait.rect,
    };
}

pub fn dialogueIdentityField(value: anytype, comptime name: []const u8) bool {
    const T = @TypeOf(value);
    if (T == DialogueData and comptime std.mem.eql(u8, name, "content_sha256"))
        return value.content_sha256.len != 0;
    // The historical wire distinguishes absent fields from explicit nulls:
    // speaker text and portrait resource were always emitted.
    if (T == DialogueSpeaker and comptime std.mem.eql(u8, name, "text")) return true;
    if (T == DialogueImage and comptime std.mem.eql(u8, name, "resource")) return true;
    if (T == DialogueSpeaker or T == DialogueImage or T == DialogueAnchor or T == DialogueToken) {
        if (@typeInfo(@FieldType(T, name)) == .optional) return @field(value, name) != null;
    }
    return true;
}

test "typed speaker metadata keeps null text and omits absent portrait fields" {
    const allocator = std.testing.allocator;
    const speaker: DialogueSpeaker = .{ .program = "reply", .command = 2, .box = 0, .absent_character = 255 };
    const bytes = try identity.typedCanonicalBytes(allocator, speaker, dialogueIdentityField);
    defer allocator.free(bytes);
    try std.testing.expectEqualStrings(
        "{\"absent_character\":255,\"box\":0,\"command\":2,\"program\":\"reply\",\"text\":null}\n",
        bytes,
    );
}

pub fn internBodyText(allocator: std.mem.Allocator, texts: *TextList, room: []const u8, tokens: []const field_ast.Token) ![]const u8 {
    if (texts.first_id.get(tokens)) |id| return id;
    return texts.appendBody(allocator, room, tokens);
}

test "typed field text interning reuses equal token values in first-seen order" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var texts: TextList = .empty;
    const first = [_]field_ast.Token{ .{ .kind = .glyph, .text = "A" }, .{ .kind = .pace, .value = 2 } };
    var same = first;
    same[0].text = try allocator.dupe(u8, "A");
    var other = first;
    other[1].value = 3;
    try std.testing.expectEqualStrings("room_txt_0", (try internBodyText(allocator, &texts, "room", &first)));
    try std.testing.expectEqualStrings("room_txt_0", (try internBodyText(allocator, &texts, "room", &same)));
    try std.testing.expectEqualStrings("room_txt_1", (try internBodyText(allocator, &texts, "room", &other)));
    try std.testing.expectEqual(@as(usize, 2), texts.rows.items.len);
    try texts.append(allocator, .{ .id = "explicit_duplicate", .tokens = &same });
    try std.testing.expectEqualStrings("room_txt_0", try internBodyText(allocator, &texts, "room", &same));
    const external = [_]field_ast.Token{.{ .kind = .page }};
    try texts.append(allocator, .{ .id = "explicit_first", .tokens = &external });
    try std.testing.expectEqualStrings("explicit_first", try internBodyText(allocator, &texts, "room", &external));
    const dialogue = try dialogueTexts(allocator, texts.rows.items);
    try std.testing.expectEqualStrings("A", dialogue[0].tokens[0].text.?);
    try std.testing.expectEqual(@as(?u8, 3), dialogue[1].tokens[1].value);
}

pub fn pointAnchor(program: []const u8, command_index: usize, x: i64, y: i64) DialogueAnchor {
    return .{ .program = program, .command = @intCast(command_index), .box = 0, .point = .{ .x = @intCast(x), .y = @intCast(y) } };
}

test "typed dialogue anchors preserve point, actor and interaction identity" {
    const allocator = std.testing.allocator;
    const anchors = [_]DialogueAnchor{
        pointAnchor("reply", 0, 16, 24),
        .{ .program = "reply", .command = 2, .box = 0, .actor = "hero" },
        .{ .program = "reply", .command = 4, .box = 0, .interaction_actor = true },
    };
    const bytes = try identity.typedCanonicalBytes(allocator, anchors, dialogueIdentityField);
    defer allocator.free(bytes);
    try std.testing.expectEqualStrings(
        \\[{"box":0,"command":0,"point":{"x":16,"y":24},"program":"reply"},{"actor":"hero","box":0,"command":2,"program":"reply"},{"box":0,"command":4,"interaction_actor":true,"program":"reply"}]
        \\
    , bytes);
}

pub fn appendBoxDialogue(allocator: std.mem.Allocator, commands: *CommandList, anchors: *DialogueAnchors, program_id: []const u8, text_id: []const u8, point: ?collision.Point, choices: ?usize) !void {
    return appendBoxDialogueWithPrefix(allocator, commands, anchors, program_id, text_id, point, choices, null);
}

fn appendBoxDialogueWithPrefix(allocator: std.mem.Allocator, commands: *CommandList, anchors: *DialogueAnchors, program_id: []const u8, text_id: []const u8, point: ?collision.Point, choices: ?usize, prefix: ?CommandBuilder) !void {
    var open_box = command(.open_box);
    open_box.set(.box, 0);
    if (point) |position| {
        try anchors.append(allocator, pointAnchor(program_id, commands.items.len, position.x, position.y));
        open_box.set(.layout, 0);
    } else {
        try anchors.append(allocator, .{ .program = program_id, .command = @intCast(commands.items.len), .box = 0, .actor = "hero" });
        open_box.set(.actor, @as([]const u8, "hero"));
    }
    var requires = WaitBuilder.from(.{ .kind = .box_closed });
    requires.set(.id, "box_0");
    open_box.setRecord(.requires, requires);
    try commands.append(allocator, open_box);
    try commands.append(allocator, command(.wait_boxes));
    if (prefix) |value| try commands.append(allocator, value);
    var show = command(.text);
    show.set(.box, 0);
    show.set(.text, text_id);
    var wait = WaitBuilder.from(.{ .kind = .text });
    wait.set(.id, text_id);
    show.setRecord(.wait, wait);
    try commands.append(allocator, show);
    if (choices) |count| {
        var choice = command(.choice);
        choice.set(.box, 0);
        choice.set(.options, @intCast(count));
        try commands.append(allocator, choice);
    } else try commands.append(allocator, command(.wait_for_accept));
    var close = command(.close_box);
    close.set(.box, 0);
    try commands.append(allocator, close);
    try commands.append(allocator, command(.wait_boxes));
}

pub const DialoguePool = struct {
    portraits: field_art.PortraitIndex,
    texts: *TextList,
    prefix_texts: *std.ArrayList(EventText),
    prefixes: *DialogueSpeakers,
    images: *DialogueImages,
    image_indices: [256]?usize = @splat(null),
    speaker_indices: [256]?usize = @splat(null),
    japanese_speakers: ?*const [256]?[]const u8 = null,

    fn resolveSpeakerName(self: DialoguePool, code: u8) ?[]const u8 {
        if (self.japanese_speakers) |names| return names[code];
        return speakerName(code);
    }

    pub fn registerImage(self: *DialoguePool, allocator: std.mem.Allocator, speaker: u8) !void {
        if (self.image_indices[speaker] == null) {
            if (self.portraits.get(speaker)) |portrait| {
                self.image_indices[speaker] = self.images.items.len;
                try self.images.append(allocator, dialogueImage(portrait));
            }
        }
    }

    pub fn emit(self: *DialoguePool, allocator: std.mem.Allocator, room: []const u8, id: []const u8, point: ?collision.Point, text_id: []const u8, speaker: u8, choices: ?usize, cmds: *CommandList, anchors: *DialogueAnchors) !void {
        if (speaker == 0 or speaker == 8) return appendBoxDialogue(allocator, cmds, anchors, id, text_id, point, choices);
        try self.registerImage(allocator, speaker);
        if (self.resolveSpeakerName(speaker)) |name| {
            if (self.speaker_indices[speaker] == null) {
                for (self.speaker_indices, 0..) |other, code| {
                    if (other != null and std.mem.eql(u8, name, self.resolveSpeakerName(@intCast(code)).?)) {
                        self.speaker_indices[speaker] = other;
                        break;
                    }
                } else {
                    const prefix_index = self.prefix_texts.items.len;
                    self.speaker_indices[speaker] = prefix_index;
                    try self.prefix_texts.append(allocator, .{
                        .id = try std.fmt.allocPrint(allocator, "{s}_spk_{d}", .{ room, prefix_index }),
                        .tokens = try speakerTokens(allocator, name),
                    });
                }
            }
        }
        const image = self.image_indices[speaker];
        const text_index = self.speaker_indices[speaker];
        if (image == null and text_index == null) return appendBoxDialogue(allocator, cmds, anchors, id, text_id, point, choices);
        try self.prefixes.append(allocator, .{
            .program = id,
            .command = @intCast(cmds.items.len + 2),
            .box = 0,
            .image = if (image) |i| @intCast(i) else null,
            .absent_character = if (image == null) 255 else null,
            .text = if (text_index) |i| @intCast(i) else null,
        });
        var start = command(.start_or_wait_dialogue);
        start.set(.box, 0);
        start.set(.code, @intCast(speaker));
        if (text_index != null) {
            var wait = WaitBuilder.from(.{ .kind = .speaker_prefix });
            wait.set(.id, "box_0");
            start.setRecord(.wait, wait);
        }
        try appendBoxDialogueWithPrefix(allocator, cmds, anchors, id, text_id, point, choices, start);
    }
};
