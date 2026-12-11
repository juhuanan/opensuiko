//! Field dialogue page state and reveal timing. The page bytes belong to the
//! room package; this module owns only the runtime reading state.
const std = @import("std");

pub const Speed = enum { fast, normal, slow };

pub const Dialogue = struct {
    source: union(enum) { npc: usize, event: usize, boat_rapids },
    page: usize = 0,
    reveal_started: u32 = 0,
    reveal_complete: bool = false,
    speed: Speed = .normal,
    page_wait: bool = false,
    countdown: u16 = 0,
    phase: enum { pages, choices, insufficient_funds, unavailable, shop, service, recruitment_choices, recruitment_accepted, recruitment_declined, recruitment_joined } = .pages,
    choice: u1 = 0,

    pub fn name(self: Dialogue, room: anytype) []const u8 {
        return switch (self.source) {
            .npc => |i| room.npcs[i].name,
            .event => |i| room.events[i].name,
            .boat_rapids => "Rapids",
        };
    }

    pub fn pages(self: Dialogue, room: anytype) []const []const u8 {
        return switch (self.source) {
            .npc => |i| room.npcs[i].pages,
            .event => |i| room.events[i].pages,
            .boat_rapids => room.boat_rapids.?.pages,
        };
    }

    pub fn pace(self: Dialogue) u8 {
        return switch (self.speed) {
            .fast => 1,
            .normal => 3,
            .slow => 5,
        };
    }

    pub fn revealedLength(self: Dialogue, page_len: usize, ticks: u32) usize {
        if (self.reveal_complete) return page_len;
        return revealedCount(page_len, ticks -| self.reveal_started, self.pace());
    }

    pub fn waitPage(self: *Dialogue, ticks: u16) void {
        self.page_wait = true;
        self.countdown = ticks;
    }
};

/// Source pacing is a per-character tick count. The first character appears on
/// the opening frame, then one more per `pace` scene ticks.
pub fn revealedCount(page_len: usize, elapsed: u32, pace: u8) usize {
    if (pace == 0) return page_len;
    return @min(page_len, elapsed / pace + 1);
}

/// Token playback for scripted room events and field minigames.
pub const Token = struct { kind: enum { glyph, newline, page, pace, countdown, player_name, castle_name, recruits_needed, levels_needed, timing }, text: ?[]const u8 = null, value: ?u8 = null };
pub const Text = struct { id: []const u8, tokens: []const Token };

pub const Domain = enum { menu, item, rune, character, duel, war };
pub const Label = struct {
    domain: Domain,
    key: []const u8,
    text: []const u8,

    pub fn order(_: void, a: Label, b: Label) bool {
        if (a.domain != b.domain) return @backingInt(a.domain) < @backingInt(b.domain);
        return std.mem.lessThan(u8, a.key, b.key);
    }
};

/// Optional field font used by dialogue presentation.
pub const LanguageAtlas = struct {
    font: []const Localization.Glyph,
    authored: bool,

    pub const width = 32 * 12;
    pub fn pixels(self: LanguageAtlas, a: std.mem.Allocator) ![][4]u8 {
        const height = ((self.font.len + 31) / 32) * 12;
        const out = try a.alloc([4]u8, width * height);
        @memset(out, .{ 0, 0, 0, 0 });
        for (self.font, 0..) |cell, i| for (0..12) |y| for (0..12) |x| {
            const bit = @as(u16, 1) << @intCast(x);
            if (cell.ink[y] & bit == 0 and cell.shadow[y] & bit == 0) continue;
            const shade: u8 = if (cell.ink[y] & bit != 0) 255 else 0;
            out[(i / 32 * 12 + y) * width + (i % 32 * 12 + x)] = .{ shade, shade, shade, 255 };
        };
        return out;
    }
};

pub const Translation = struct {
    pub const Entry = struct { id: []const u8, runs: []const []const u8 };
    pub const Room = struct { id: []const u8, texts: []const Entry };
    pub const path = "field/localization.zon";
    schema: []const u8,
    field_sha256: []const u8,
    font: []const Localization.Glyph = &.{},
    source: ?struct { release: []const u8, main_sha256: []const u8, boot_sha256: []const u8, charmap_sha256: ?[]const u8 = null } = null,
    labels: []const Label = &.{},
    rooms: []const Room = &.{},
};

/// Disc-derived language pack bound to the exact field program packet.
pub const Localization = struct {
    pub const width = LanguageAtlas.width;
    pub fn pixels(self: Localization, a: std.mem.Allocator) ![][4]u8 {
        return (LanguageAtlas{ .font = self.font, .authored = false }).pixels(a);
    }

    pub const path = "field/japanese-dialogue.zon";
    pub const Glyph = struct { character: []const u8, ink: [12]u16, shadow: [12]u16 };
    pub const Origin = struct { file: enum { overlay, main }, offset: usize };
    pub const Entry = struct { id: []const u8, tokens: []const Token, origins: []const Origin };
    pub const Room = struct { id: []const u8, file: []const u8, lba: u64, sha256: []const u8, texts: []const Entry };
    labels: []const Label = &.{},
    schema: []const u8,
    field_sha256: []const u8,
    boot_sha256: []const u8,
    main_sha256: []const u8,
    main_lba: u64,
    boot_lba: u64,
    font_file_offset: usize,
    font: []const Glyph,
    rooms: []const Room,
    timing: [3]Timing,
};
pub const Timing = struct { pressed_pace: u8 = 1, normal_pace: u8 = 3, wait_multiplier: u8, pace_multiplier: u8 };
pub const Substitutions = struct {
    player: []const u8,
    castle: []const u8 = "",
    recruits: u8 = 0,
    level: u8 = 0,
    timing: Timing = .{ .wait_multiplier = 1, .pace_multiplier = 1 },
};

pub const TextState = struct {
    id: ?[]const u8 = null,
    cursor: u16 = 0,
    pace: u8,
    countdown: u8 = 0,
    page_wait: bool = false,
    page: u8 = 0,
    done: bool = true,
    fast: bool = false,
    buffer: [4096]u8 = @splat(0),
    length: u16 = 0,

    pub fn start(text_data: Text, pace: u8) TextState {
        return .{ .id = text_data.id, .pace = pace, .done = false };
    }
    pub fn visible(self: *const TextState) []const u8 {
        return self.buffer[0..self.length];
    }
    fn append(self: *TextState, value: []const u8) !void {
        if (value.len > self.buffer.len - self.length) return error.AudienceTextOverflow;
        @memcpy(self.buffer[self.length..][0..value.len], value);
        self.length += @intCast(value.len);
    }
    pub fn acknowledge(self: *TextState) void {
        if (self.done) return;
        if (self.page_wait) {
            self.page_wait = false;
            self.page += 1;
            self.length = 0;
        } else self.fast = true;
    }
    pub fn tick(self: *TextState, text_data: Text, player_name: []const u8) !void {
        return self.tickField(text_data, .{ .player = player_name });
    }
    pub fn tickField(self: *TextState, text_data: Text, values: Substitutions) !void {
        if (self.done or self.page_wait) return;
        if (!self.fast) {
            self.countdown -%= 1;
            if (self.countdown != 255) return;
        }
        const unlimited = self.fast;
        self.fast = false;
        while (self.cursor < text_data.tokens.len) {
            const token = text_data.tokens[self.cursor];
            self.cursor += 1;
            switch (token.kind) {
                .glyph => try self.append(token.text.?),
                .newline => try self.append("\n"),
                .player_name => try self.append(values.player),
                .castle_name => try self.append(values.castle),
                .recruits_needed, .levels_needed => {
                    var digits: [3]u8 = undefined;
                    const n = if (token.kind == .recruits_needed) @as(u8, 80) -| values.recruits else @as(u8, 40) -| values.level;
                    try self.append(try std.fmt.bufPrint(&digits, "{d}", .{n}));
                },
                .timing => {
                    const selector = token.value.?;
                    if (selector < 8) {
                        self.pace = selector * values.timing.pace_multiplier;
                        self.countdown = self.pace;
                    } else self.countdown = selector * values.timing.wait_multiplier;
                    if (!unlimited or self.countdown != 0) break;
                    continue;
                },
                .pace => self.pace = token.value.?,
                .countdown => self.countdown = token.value.?,
                .page => self.page_wait = true,
            }
            if (!unlimited) self.countdown = self.pace;
            if (!unlimited or self.page_wait or token.kind == .countdown) break;
        }
        self.done = self.cursor == text_data.tokens.len and !self.page_wait;
    }
};

pub const Box = struct {
    phase: enum { closed, opening, open, closing } = .closed,
    transition: u8 = 0,
    origin: @import("field_motion").Point = .{ .x = 0, .y = 0 },
    actor: ?[]const u8 = null,
    image: ?u8 = null,
    name: []const u8 = "",
    prefix_visible: u16 = 0,
    prefix_started: bool = false,
    prefix_done: bool = false,
    text: TextState = .{ .pace = 0 },
    pending_text: ?[]const u8 = null,

    pub fn changing(self: Box) bool {
        return self.phase == .opening or self.phase == .closing;
    }
    pub fn tickTransition(self: *Box) void {
        if (!self.changing()) return;
        if (self.transition == 0) {
            self.phase = if (self.phase == .opening) .open else .closed;
        } else self.transition -= 1;
    }
    pub fn outline(self: Box) ?struct { x: i32, y: i32, w: i32, h: i32 } {
        if (!self.changing()) return null;
        const opening = self.phase == .opening;
        const from = [4]i32{ self.origin.x - 160, self.origin.y - 120, 3, 3 };
        const to = [4]i32{ -124, 38, 240, 60 };
        var values: [4]i32 = undefined;
        for (from, to, 0..) |start, end, i| {
            values[i] = @divTrunc((if (opening) start else end) * @as(i32, self.transition) + (if (opening) end else start) * (20 - @as(i32, self.transition)), 20);
        }
        return .{ .x = values[0] + 160, .y = values[1] + 120, .w = values[2], .h = values[3] };
    }
};
