//! War text table/layout admission over the shared game text codec. The
//! script inventory is a parity-only corpus filter, not event execution.
const std = @import("std");
const japanese_text = @import("japanese_text.zig");
const source = @import("war_source.zig");
const text = @import("text.zig");
const zon = @import("zon_fmt.zig");
const read = source.read;
const Allocator = std.mem.Allocator;

const roster_anchor = "\x2d\x1f\x1d\x1d\x11\x1e\x14\x15\x22\x53\x23\x10\x3e\x15\x11\x1d"; // Commander's Team
const ui_anchors = [_][]const u8{
    "\x3c\x15\x23\x25\x1c\x24", // Result (v2 matches this prefix even in Results)
    "\x2e\x11\x1d\x11\x17\x15", // Damage
    "\x36\x19\x12\x15\x22\x11\x24\x19\x1f\x1e\x10\x2b\x22\x1d\x29", // Liberation Army
    "\x33\x1d\x20\x15\x22\x19\x11\x1c\x10\x10\x10\x2b\x22\x1d\x29", // Imperial   Army
    "\x32\x15\x22\x15\x53\x23\x10\x24\x18\x15\x10\x22\x15\x20\x1f\x22\x24\x56", // Here's the report.
    "\x14\x19\x15\x14\x10\x19\x1e\x10\x12\x11\x24\x24\x1c\x15\x56", // died in battle.
    "\x27\x11\x23\x10\x27\x1f\x25\x1e\x14\x15\x14\x56", // was wounded.
};
const jp_roster_anchor = "\xf8\x00\x87\x02\x83\x02\xbf\x00\xdc\x00\xcd\x00\xdc\x00\x00\x00"; // 解放軍リーダー
const jp_ui_anchors = [_][]const u8{
    "\x7a\x01\xdb\x01", // 結果
    "\x54\x00\x6d\x00\x73\x00\x47\x00", // そんがい
    "\xf8\x00\x87\x02\x83\x02", // 解放軍
    "\x85\x02\xf9\x00\x83\x02", // 帝国軍
    "\x77\x00\x98\x01\x0c\x02\x51\x00\x64\x00\x52\x00\xe5\x00", // ご報告します。
    "\x73\x00\x01\x01\x1d\x01\x51\x00\x64\x00\x51\x00\x55\x00\xe5\x00", // が戦死しました。
    "\x73\x00\x75\x01\x48\x02\x51\x00\x64\x00\x51\x00\x55\x00\xe5\x00", // が負傷しました。
};
const jp_roster_stride = 16;
const jp_quote_stride = 44;
const roster_stride = 25;
const quote_stride = 50;
const window_len = 0x400;
const minimum_run = 8;
pub const attack_stride = 16;

pub const Attack = struct { offset: usize, flags: u32, name: []const u8, parameter0: u32, parameter1: u32 };
pub const TeamName = struct { offset: usize, name: []const u8 };
pub const Line = struct { offset: usize, text: []const u8 };
pub const Fields = struct {
    roster: [36]TeamName,
    quotes: [108]Line,
    attacks: []const Attack,
    ui: [ui_anchors.len]Line,
    script: []const Line,
};

pub fn attackRows(allocator: Allocator, overlay: source.Overlay) ![]const Attack {
    const raw = overlay.raw;
    const rows = try allocator.alloc(Attack, overlay.contract.attack_count);
    for (rows, 0..) |*row, i| {
        const offset = overlay.contract.attack_offset + i * attack_stride;
        const name_at_raw = try source.offset(raw, try read(u32, raw, offset + 4));
        const name_at = if (text.active_pal_translation == .french and raw[name_at_raw] == 0 and name_at_raw + 1 < raw.len) name_at_raw + 1 else name_at_raw;
        const name = if (overlay.release.isJapanese())
            try japanese_text.decode(allocator, raw[name_at..@min(name_at + 64, raw.len)], .little_endian_u16)
        else
            try text.decodeText(allocator, raw[0..@min(name_at + 64, raw.len)], name_at);
        if (name.len == 0 or std.mem.indexOf(u8, name, "\\x") != null) return error.InvalidWarAttackName;
        row.* = .{
            .offset = offset,
            .flags = try read(u32, raw, offset),
            .name = name,
            .parameter0 = try read(u32, raw, offset + 8),
            .parameter1 = try read(u32, raw, offset + 12),
        };
    }
    return rows;
}

fn tableText(allocator: Allocator, raw: []const u8, offset: usize, stride: usize) ![]const u8 {
    const record = try source.bytes(raw, offset, stride);
    if (record[0] == 0) return error.EmptyWarTextRecord;
    const value = try text.decodeText(allocator, record, 0);
    if (std.mem.indexOf(u8, value, "\\x") != null) return error.InvalidWarTextRecord;
    return value;
}

const Span = struct { from: usize, to: usize };

fn scriptGlyph(byte: u8) bool {
    return text.isTextByte(byte) or byte == 1 or byte == 2 or byte == 5 or byte == 6;
}

fn findRuns(allocator: Allocator, raw: []const u8) ![]const Span {
    var runs: std.ArrayList(Span) = .empty;
    var at: usize = 0;
    while (at < raw.len) {
        if (!scriptGlyph(raw[at])) {
            at += 1;
            continue;
        }
        const from = at;
        while (at < raw.len and scriptGlyph(raw[at])) at += 1;
        if (at - from >= minimum_run) try runs.append(allocator, .{ .from = from, .to = at });
    }
    return runs.toOwnedSlice(allocator);
}

fn wordByte(byte: u8) bool {
    return std.ascii.isAlphabetic(byte) or byte == '\'';
}

fn ordinaryCase(word: []const u8) bool {
    var upper: usize = 0;
    var lower: usize = 0;
    for (word) |byte| {
        if (std.ascii.isUpper(byte)) upper += 1;
        if (std.ascii.isLower(byte)) lower += 1;
    }
    if (upper == 0 or lower == 0) return upper + lower > 0;
    if (upper == 1 and std.ascii.isUpper(word[0])) return true;
    if (word.len >= 4 and std.mem.startsWith(u8, word, "Mc") and std.ascii.isUpper(word[2])) {
        for (word[3..]) |byte| if (!std.ascii.isLower(byte)) return false;
        return true;
    }
    return false;
}

fn wordFilter(allocator: Allocator, line: []const u8) !bool {
    // Strip decoder <...> labels before grouping [A-Za-z']+ words.
    var content: std.ArrayList(u8) = .empty;
    defer content.deinit(allocator);
    var at: usize = 0;
    while (at < line.len) {
        if (line[at] == '<') {
            if (std.mem.indexOfScalar(u8, line[at + 1 ..], '>')) |end| {
                at += end + 2;
                continue;
            }
        }
        try content.append(allocator, line[at]);
        at += 1;
    }
    var num_words: usize = 0;
    var total_chars: usize = 0;
    var ordinary_words: usize = 0;
    at = 0;
    while (at < content.items.len) {
        if (!wordByte(content.items[at])) {
            at += 1;
            continue;
        }
        const from = at;
        while (at < content.items.len and wordByte(content.items[at])) at += 1;
        const word = content.items[from..at];
        num_words += 1;
        total_chars += word.len;
        if (word.len >= 2 and std.mem.indexOfAny(u8, word, "aeiouAEIOU") != null and ordinaryCase(word))
            ordinary_words += 1;
    }
    return num_words >= 2 and total_chars >= 6 and ordinary_words * 5 >= num_words * 3;
}

fn scriptLines(allocator: Allocator, raw: []const u8) ![]const Line {
    // Qualification from war_text.py: admit only maximal glyph runs
    // starting in windows where such runs cover at least 30% of the bytes.
    const runs = try findRuns(allocator, raw);
    defer allocator.free(runs);
    const windows = try allocator.alloc(usize, (raw.len + window_len - 1) / window_len);
    defer allocator.free(windows);
    @memset(windows, 0);
    for (runs) |run| {
        var from = run.from;
        while (from < run.to) {
            const window = from / window_len;
            const to = @min(run.to, (window + 1) * window_len);
            windows[window] += to - from;
            from = to;
        }
    }
    var lines: std.ArrayList(Line) = .empty;
    for (runs) |run| {
        const window = run.from / window_len;
        const bytes_in_window: usize = @min(window_len, raw.len - window * window_len);
        if (windows[window] * 10 < bytes_in_window * 3) continue;
        const line = try text.decodeText(allocator, raw[run.from..run.to], 0);
        if (try wordFilter(allocator, line)) {
            try lines.append(allocator, .{ .offset = run.from, .text = line });
        } else allocator.free(line);
    }
    return lines.toOwnedSlice(allocator);
}

fn jpTableText(allocator: Allocator, raw: []const u8, offset: usize, comptime stride: usize) ![]const u8 {
    const record = try source.bytes(raw, offset, stride);
    if (record[0] == 0 and record[1] == 0) return error.EmptyWarTextRecord;
    var terminated: [stride + 2]u8 = @splat(0);
    @memcpy(terminated[0..stride], record);
    return japanese_text.decode(allocator, &terminated, .little_endian_u16);
}

pub fn decode(allocator: Allocator, overlay: source.Overlay) !Fields {
    const raw = overlay.raw;
    if (overlay.release.isJapanese()) {
        const first = std.mem.indexOf(u8, raw, jp_roster_anchor) orelse return error.WarRosterAnchorMissing;
        var fields: Fields = undefined;
        for (&fields.roster, 0..) |*row, i| {
            const offset = first + i * jp_roster_stride;
            row.* = .{ .offset = offset, .name = try jpTableText(allocator, raw, offset, jp_roster_stride) };
        }
        for (&fields.quotes, 0..) |*row, i| {
            const offset = first + fields.roster.len * jp_roster_stride + i * jp_quote_stride;
            row.* = .{ .offset = offset, .text = try jpTableText(allocator, raw, offset, jp_quote_stride) };
        }
        for (&fields.ui, jp_ui_anchors) |*row, anchor| {
            const offset = std.mem.indexOf(u8, raw, anchor) orelse return error.WarUiAnchorMissing;
            var terminated: [64]u8 = @splat(0);
            @memcpy(terminated[0..anchor.len], raw[offset..][0..anchor.len]);
            row.* = .{ .offset = offset, .text = try japanese_text.decode(allocator, terminated[0 .. anchor.len + 2], .little_endian_u16) };
        }
        fields.attacks = try attackRows(allocator, overlay);
        fields.script = &.{};
        return fields;
    }
    const active_roster_anchor: []const u8 = if (text.active_pal_translation) |tr| switch (tr) {
        .german => "\x35\x1f\x1d\x1d\xd7\x14\xd7\xba\xdb\xc7\xe2\xbd",
        .spanish => "\x3e\x94\x91\x92\x83\x95\x10\x86\x87\x8e\x10\x31\x87\x90\x87\x94\x83\x8e",
        .french => "\x31\x22\x1f\x25\x20\x15\x10\x2d\x1f\x1d\x1d\x11\x1e\x14\x11\x1e\x24",
        .italian => "\x3d\x21\x25\x11\x14\x22\x11\x10\x14\x15\x1c\x10\x2d\x1f\x1d\x11\x1e\x14\x11\x1e\x24\x15",
        .indonesian => "\x3e\x19\x1d\x10\x35\x1f\x1d\x11\x1e\x14\x11\x1e",
    } else roster_anchor;
    const first = std.mem.indexOf(u8, raw, active_roster_anchor) orelse return error.WarRosterAnchorMissing;
    var fields: Fields = undefined;
    for (&fields.roster, 0..) |*row, i| {
        const offset = first + i * roster_stride;
        row.* = .{ .offset = offset, .name = try tableText(allocator, raw, offset, roster_stride) };
    }
    for (&fields.quotes, 0..) |*row, i| {
        const offset = first + fields.roster.len * roster_stride + i * quote_stride;
        row.* = .{ .offset = offset, .text = try tableText(allocator, raw, offset, quote_stride) };
    }
    if (text.active_pal_translation) |tr| {
        const ui0_anchor: []const u8 = switch (tr) {
            .german => "\x3d\x13\x18\x11\xce\x1e\xda\x22",
            .spanish => "\x2e\x83\x96\x91\x95",
            .french => "\x3c\x11\x20\x20\x1f\x22\x24",
            .italian => "\x3c\x19\x23\x25\x1c\xa7\xb0",
            .indonesian => "\x32\x11\x23\x19\x1c",
        };
        const ui0_off = std.mem.indexOf(u8, raw, ui0_anchor) orelse return error.WarUiAnchorMissing;
        const deltas = [_]usize{ 0x00, 0x08, 0x10, 0x20, 0x30, 0x44, 0x54 };
        const caps = [_]usize{ 8, 8, 16, 16, 20, 16, 16 };
        for (&fields.ui, deltas, caps) |*row, delta, cap| {
            const offset = ui0_off + delta;
            row.* = .{ .offset = offset, .text = try tableText(allocator, raw, offset, cap) };
        }
    } else {
        for (&fields.ui, ui_anchors) |*row, anchor| {
            const offset = std.mem.indexOf(u8, raw, anchor) orelse return error.WarUiAnchorMissing;
            row.* = .{ .offset = offset, .text = try text.decodeText(allocator, raw[offset..][0..anchor.len], 0) };
        }
    }
    fields.attacks = try attackRows(allocator, overlay);
    fields.script = if (text.active_pal_translation != null) &.{} else try scriptLines(allocator, raw);
    return fields;
}

pub fn compileWitness(io: std.Io, allocator: Allocator, image: anytype) ![]const u8 {
    const overlays = try source.load(io, allocator, image);
    var fields: [source.selector_count]Fields = undefined;
    for (overlays, &fields) |overlay, *row| row.* = try decode(allocator, overlay);
    return zon.stringifyAlloc(allocator, fields);
}

test "war text admits ordinary words but not compressed-data lookalikes" {
    const allocator = std.testing.allocator;
    try std.testing.expect(try wordFilter(allocator, "I hate trouble.<end>"));
    try std.testing.expect(try wordFilter(allocator, "McDonald stays!"));
    try std.testing.expect(!try wordFilter(allocator, "Jv\nYdqpV wqxp<end>"));
    try std.testing.expect(!try wordFilter(allocator, "<pause:34> !!!"));
}
