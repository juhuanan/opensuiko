//! Lower decoded field messages and queued menu rows into one room's dialogue.
const std = @import("std");
const region = @import("region.zig");
const dialogue = @import("field_dialogue_pool.zig");
const Token = @import("field_ast.zig").Token;
const Builder = @import("field_command_builder.zig").Builder;
const Point = @import("field_collision.zig").Point;
const text = @import("field_tokens.zig");

pub fn feedsChoice(following: []const region.FieldInstruction, targets: *const std.AutoHashMap(usize, void)) bool {
    for (following) |instruction| {
        if (targets.contains(instruction.row.pc)) return false;
        switch (instruction.row.op) {
            0x04, 0x1C, 0x0B, 0x17, 0x12 => continue,
            else => return instruction.row.op == 5,
        }
    }
    return false;
}

/// Presentation rules for resident replies whose text IDs are assigned per box.
pub const ResidentSpeaker = enum {
    unlabelled,
    named_portrait,
    required_named_portrait,

    fn resolve(self: ResidentSpeaker, speaker: u8, portraits: @import("field_art_input.zig").PortraitIndex) !u8 {
        switch (self) {
            .unlabelled => return 0,
            .named_portrait, .required_named_portrait => {
                if (text.speakerName(speaker) == null) return if (self == .named_portrait) 0 else error.UnsupportedSpeaker;
                if (!portraits.contains(speaker)) return if (self == .named_portrait) 0 else error.PortraitMissing;
                return speaker;
            },
        }
    }
};

pub const Writer = struct {
    allocator: std.mem.Allocator,
    pool: *dialogue.DialoguePool,
    room: []const u8,
    program: []const u8,
    point: Point,
    commands: *std.ArrayList(Builder),
    anchors: *dialogue.DialogueAnchors,
    resident_speaker: ?ResidentSpeaker = null,
    speaker: u8 = 0,
    queued_speaker: u8 = 0,
    rows: [4][]const Token = undefined,
    queued: usize = 0,

    fn emit(self: *Writer, tokens: []const Token, speaker: u8, options: ?usize) !void {
        const displayed = if (self.resident_speaker) |mode| try mode.resolve(speaker, self.pool.portraits) else speaker;
        const id = if (self.resident_speaker != null)
            try self.pool.texts.appendBody(self.allocator, self.room, tokens)
        else
            try dialogue.internBodyText(self.allocator, self.pool.texts, self.room, tokens);
        try self.pool.emit(self.allocator, self.room, self.program, self.point, id, displayed, options, self.commands, self.anchors);
    }

    pub fn message(self: *Writer, tokens: []const Token, is_option: bool) !void {
        if (tokens.len == 0 and self.resident_speaker == null) return;
        if (!is_option) return self.emit(tokens, self.speaker, null);
        if (self.queued == self.rows.len) return error.InvalidText;
        self.rows[self.queued] = tokens;
        self.queued += 1;
        self.queued_speaker = self.speaker;
    }

    /// A single option displays each queued record as ordinary dialogue.
    /// A menu returns the number of arms available to the next script switch.
    pub fn choice(self: *Writer, source_count: u8, policy: text.MenuPolicy) !?usize {
        const count = policy.displayedCount(source_count);
        if (count == 0 or count > self.rows.len or self.queued == 0) return error.UnsupportedScript;
        const rows = self.rows[0..self.queued];
        if (count == 1) {
            for (rows) |tokens| try self.emit(tokens, self.queued_speaker, null);
            self.queued = 0;
            return null;
        }
        const options = try text.mergeGraphMenu(self.allocator, rows, count, count < source_count);
        try self.emit(options, if (self.queued_speaker != 0) self.queued_speaker else self.speaker, count);
        self.queued = 0;
        return count;
    }
};

test "resident replies keep separate text IDs and validate the selected speaker before emission" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var texts: dialogue.TextList = .empty;
    var names: std.ArrayList(dialogue.EventText) = .empty;
    var prefixes: dialogue.DialogueSpeakers = .empty;
    var images: dialogue.DialogueImages = .empty;
    var pool: dialogue.DialoguePool = .{ .portraits = .empty, .texts = &texts, .prefix_texts = &names, .prefixes = &prefixes, .images = &images };
    var commands: std.ArrayList(Builder) = .empty;
    var anchors: dialogue.DialogueAnchors = .empty;
    var writer: Writer = .{
        .allocator = allocator,
        .room = "room",
        .program = "resident",
        .point = .{ .x = 16, .y = 24 },
        .pool = &pool,
        .commands = &commands,
        .anchors = &anchors,
        .resident_speaker = .required_named_portrait,
    };
    const tokens = [_]Token{.{ .kind = .glyph, .text = "A" }};
    try std.testing.expectError(error.UnsupportedSpeaker, writer.message(&tokens, false));
    writer.speaker = 36;
    try std.testing.expectError(error.PortraitMissing, writer.message(&tokens, false));
    try std.testing.expectEqual(0, texts.rows.items.len);
    try std.testing.expectEqual(0, commands.items.len);

    writer.resident_speaker = .named_portrait;
    try writer.message(&tokens, false);
    writer.program = "neighbour";
    writer.resident_speaker = .unlabelled;
    try writer.message(&tokens, false);
    try writer.message(&.{}, false);
    try std.testing.expectEqualStrings("room_txt_0", texts.rows.items[0].id);
    try std.testing.expectEqualStrings("room_txt_1", texts.rows.items[1].id);
    try std.testing.expectEqualStrings("room_txt_2", texts.rows.items[2].id);
    try std.testing.expectEqual(3, anchors.items.len);
    try std.testing.expectEqual(0, prefixes.items.len);
}
