//! BOOT's immutable short-name table, and the qualified current values
//! established only by a fresh portable start. Not a native save/load decoder.
const std = @import("std");

const count = 180;
const stride = 9;
const aliases = [2]u8{ 1, 153 };
const source_sha = "c88e874c3b4e4c4fa349858203b390e13ab04dfe00c77ad548e7966e3009c6c4";

pub const Claim = struct {
    table_offset: u16,
    row_count: u8,
    row_bytes: u8,
    chosen_rows: [2]u8,
    saved_hero_offset: u16,
    loader_descriptor_offset: u32,
    getter: u32,
    source_lba: u32,
    source_size: u32,

    pub fn validate(self: Claim) !void {
        if (self.table_offset != 0x7918 or self.row_count != count or self.row_bytes != stride or
            !std.mem.eql(u8, &self.chosen_rows, &aliases) or self.saved_hero_offset != 0x9840 or
            self.loader_descriptor_offset != 0x271bc or self.getter != 0x80072fb4 or
            self.source_lba != 122147 or self.source_size != count * stride)
            return error.InvalidS2ActorNameClaim;
    }

    /// Reconstruct the entire fixed-width US table (including NUL and
    /// padding), not merely individually plausible printable labels.
    pub fn bind(self: Claim, roster: anytype) !void {
        try self.validate();
        if (roster.nameRow(count) != null) return error.InvalidS2ActorNameTable;
        var raw: [count * stride]u8 = @splat(0);
        for (0..count) |i| {
            const text = Text.parse(roster.nameRow(@intCast(i)) orelse
                return error.InvalidS2ActorNameTable) orelse return error.InvalidS2ActorNameTable;
            for (text.slice(), 0..) |c, j| raw[i * stride + j] = glyph(c).?;
        }
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(&raw, &digest, .{});
        if (!std.mem.eql(u8, &std.fmt.bytesToHex(digest, .lower), source_sha))
            return error.InvalidS2ActorNameTable;
    }
};

fn glyph(c: u8) ?u8 {
    return switch (c) {
        'a'...'z' => 0x11 + c - 'a',
        'A'...'Z' => 0x3b + c - 'A',
        '0'...'9' => 0x98 + c - '0',
        ' ' => 0x10,
        ',' => 0x65,
        '.' => 0x66,
        '!' => 0x67,
        '?' => 0x68,
        '(' => 0x69,
        ')' => 0x6a,
        '+' => 0x6b,
        '-' => 0x6c,
        // Spell the US canonical form; the complete digest rules out a
        // table that used a different native spelling of an aliased glyph.
        '/' => 0x6f,
        '%' => 0x94,
        '#' => 0x95,
        '"' => 0xa4,
        '\'' => 0xa6,
        else => null,
    };
}

/// Only a native spelling the current name/save encoder maps back to the
/// same byte is portable. Other physical board glyphs must remain unknown.
pub fn portableGlyph(native: u8) ?u8 {
    const inverse = comptime blk: {
        var table: [256]?u8 = @splat(null);
        for (32..127) |i| if (glyph(@intCast(i))) |g| {
            table[g] = @intCast(i);
        };
        break :blk table;
    };
    return inverse[native];
}

pub const Text = struct {
    bytes: [stride - 1]u8 = @splat(0),
    len: u8 = 0,

    pub fn parse(input: []const u8) ?Text {
        if (input.len > stride - 1) return null;
        for (input) |c| if (glyph(c) == null) return null;
        var result: Text = .{ .len = @intCast(input.len) };
        @memcpy(result.bytes[0..input.len], input);
        return result;
    }

    pub fn slice(self: *const Text) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Sample = struct {
    origin: enum { cold_table, port_choice, port_saved },
    text: Text,
};

pub const Current = struct {
    fresh: bool = false,
    chosen: ?Text = null,
    saved_hero: ?Text = null,

    /// The caller has already bound the table to the qualified BOOT claim.
    /// Neither a skipped title choice nor an unrepresentable choice
    /// establishes either of the live aliases.
    pub fn init(chosen: ?[]const u8) Current {
        return .{
            .fresh = true,
            .chosen = if (chosen) |s| if (s.len != 0) Text.parse(s) else null else null,
        };
    }

    /// Native saved-name reapply sets CID1 only; the portable save
    /// contains no evidence for the rest of the mutable name table.
    pub fn restoredHero(value: []const u8) Current {
        return .{ .saved_hero = if (value.len != 0) Text.parse(value) else null };
    }

    pub fn invalidate(self: *Current) void {
        self.* = .{};
    }

    pub fn lookup(self: *const Current, roster: anytype, cid: u16) ?Sample {
        if (!self.fresh) {
            if (cid != aliases[0]) return null;
            return .{ .origin = .port_saved, .text = self.saved_hero orelse return null };
        }
        if (cid >= count) return null;
        if (cid == aliases[0] or cid == aliases[1])
            return .{ .origin = .port_choice, .text = self.chosen orelse return null };
        const row = roster.nameRow(@intCast(cid)) orelse return null;
        return .{ .origin = .cold_table, .text = Text.parse(row) orelse return null };
    }
};

test "known blank and unknown are distinct; a fresh choice owns both title aliases" {
    const Roster = struct {
        pub fn nameRow(_: @This(), cid: u8) ?[]const u8 {
            return switch (cid) {
                1 => "Suikoden",
                18 => "Nanami",
                84 => "",
                153 => "Alt",
                else => null,
            };
        }
    };
    const r: Roster = .{};
    var supplied = [_]u8{ 'H', 'e', 'r', 'o' };
    var state = Current.init(&supplied);
    supplied[0] = 'Z';
    const hero = state.lookup(r, 1).?;
    const alias = state.lookup(r, 153).?;
    try std.testing.expectEqual(.port_choice, hero.origin);
    try std.testing.expectEqualStrings("Hero", hero.text.slice());
    try std.testing.expectEqualStrings("Hero", alias.text.slice());
    const npc = state.lookup(r, 18).?;
    try std.testing.expectEqual(.cold_table, npc.origin);
    try std.testing.expectEqualStrings("Nanami", npc.text.slice());
    const blank = state.lookup(r, 84).?;
    try std.testing.expectEqualStrings("", blank.text.slice());
    try std.testing.expect(state.lookup(r, 180) == null);
    try std.testing.expect(state.lookup(r, 500) == null);
    state.invalidate();
    try std.testing.expect(state.lookup(r, 18) == null);

    const invalid = Current.init("bad\nname");
    try std.testing.expect(invalid.lookup(r, 1) == null);
    try std.testing.expect(invalid.lookup(r, 153) == null);
    try std.testing.expect(invalid.lookup(r, 18) != null);
    const cold = Current.init(null);
    try std.testing.expect(cold.lookup(r, 1) == null);
    try std.testing.expect(cold.lookup(r, 153) == null);
    try std.testing.expect(cold.lookup(r, 18) != null);
    const restored = Current.restoredHero("Saved");
    const saved = restored.lookup(r, 1).?;
    try std.testing.expectEqual(.port_saved, saved.origin);
    try std.testing.expectEqualStrings("Saved", saved.text.slice());
    try std.testing.expect(restored.lookup(r, 153) == null);
    try std.testing.expect(restored.lookup(r, 18) == null);
    const invalid_save = Current.restoredHero("bad\nname");
    try std.testing.expect(invalid_save.lookup(r, 1) == null);
    try std.testing.expect(Text.parse("ninechars") == null);
    try std.testing.expect(Text.parse("x\x00y") == null);
    try std.testing.expect(Text.parse("[orb]") == null);
}

test "plausible fixed name rows cannot impersonate the original NAME table" {
    const claim: Claim = .{
        .table_offset = 0x7918,
        .row_count = count,
        .row_bytes = stride,
        .chosen_rows = aliases,
        .saved_hero_offset = 0x9840,
        .loader_descriptor_offset = 0x271bc,
        .getter = 0x80072fb4,
        .source_lba = 122147,
        .source_size = count * stride,
    };
    try claim.validate();
    var altered = claim;
    altered.chosen_rows[1] = 152;
    try std.testing.expectError(error.InvalidS2ActorNameClaim, altered.validate());
    const Fake = struct {
        pub fn nameRow(_: @This(), cid: u8) ?[]const u8 {
            return if (cid < count) "A" else null;
        }
    };
    try std.testing.expectError(error.InvalidS2ActorNameTable, claim.bind(Fake{}));
}
