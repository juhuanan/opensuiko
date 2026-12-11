//! The original US BOOT24 first name board and bounded pad operations.
//! This is not an original window, BOOT dispatcher, or title return.
const std = @import("std");

pub const source_offset: usize = 0x8544;
pub const source_stride: usize = 27;
pub const widths = [7]u8{ 13, 13, 13, 13, 13, 13, 7 };
pub const commands_row: u8 = 8;
pub const max_name: usize = 8;
pub const profile_sha = "043b59b305f1e3d9221a5b799284add78372ca49a92d72889e7d4845978a6677";

pub const Cell = union(enum) {
    glyph: struct {
        native: u8,
        display: ?u8,
        /// False for glyphs the shared name/storage owner cannot round-trip.
        portable: bool,
    },
    delete,
    end,
};

pub const Profile = struct {
    rows: [7][13]u8,
    widths: [7]u8,

    pub fn digest(self: *const Profile) [64]u8 {
        var h = std.crypto.hash.sha2.Sha256.init(.{});
        h.update(&self.widths);
        for (&self.rows) |*row| h.update(row);
        return std.fmt.bytesToHex(h.finalResult(), .lower);
    }

    pub fn validate(self: *const Profile) !void {
        if (!std.mem.eql(u8, &self.digest(), profile_sha)) return error.InvalidS2NameProfile;
    }

    pub fn cell(self: *const Profile, row: u8, col: u8) ?Cell {
        if (row == commands_row) return switch (col) {
            0 => .delete,
            1 => .end,
            else => null,
        };
        if (row >= self.rows.len or col >= self.rows[0].len or col >= self.widths[row]) return null;
        const code = self.rows[row][col];
        const printable = glyphText(code);
        return .{ .glyph = .{ .native = code, .display = printable orelse if (code == 0x78) @as(?u8, '/') else null, .portable = printable != null } };
    }
};

pub const Position = struct {
    row: u8 = 0,
    col: u8 = 0,

    /// The highlight keeps its physical cell column, but the original
    /// source string has spacer glyphs in every even column.
    pub fn sourceColumn(self: Position) ?u8 {
        if (self.row >= widths.len or self.col >= widths[self.row]) return null;
        return 2 * self.col + 1;
    }

    pub fn atEnd(self: Position) bool {
        return self.row == commands_row and self.col == 1;
    }
};

pub const Text = struct {
    bytes: [max_name]u8 = @splat(0),
    len: u4 = 0,

    pub fn slice(self: *const Text) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Draft = struct {
    encoded: [max_name + 1]u8 = @splat(0),
    len: u4 = 0,

    fn check(self: Draft) !void {
        if (self.len > max_name) return error.InvalidS2NameDraft;
        for (self.encoded[0..self.len]) |byte|
            if (glyphText(byte) == null) return error.UnboundS2NameGlyph;
        for (self.encoded[self.len..]) |byte|
            if (byte != 0) return error.InvalidS2NameDraft;
    }

    pub fn toText(self: Draft) !Text {
        try self.check();
        var out: Text = .{ .len = self.len };
        for (self.encoded[0..self.len], 0..) |byte, i| out.bytes[i] = glyphText(byte).?;
        return out;
    }
};

/// Accepted output must survive the existing current/saved portable name
/// mapping byte-for-byte. This does not infer the unknown symbol labels,
/// and specifically does not collapse original glyph 0x78 into 0x6F.
const glyphText = @import("s2_actor_names").portableGlyph;

pub const Key = enum { up, down, left, right, confirm, erase, shortcut_end };
pub const Effect = union(enum) {
    unchanged,
    changed,
    /// END asks the shared UI to show its *separate* confirmation. The
    /// same key must neither accept that prompt nor issue native BOOT98.
    confirm_name: Draft,
};

pub const State = struct {
    position: Position = .{},
    draft: Draft = .{},

    /// Caller supplies one qualified key event; this has no repeat clock,
    /// audio or automatic default/random name. Holds are atomic.
    pub fn apply(self: *State, profile: *const Profile, key: Key) !Effect {
        try profile.validate();
        try self.draft.check();
        const cell = profile.cell(self.position.row, self.position.col) orelse return error.InvalidS2NamePosition;
        var proposed = self.*;
        const result = try proposed.step(cell, key);
        self.* = proposed;
        return result;
    }

    fn end(self: State) !Effect {
        if (self.draft.len == 0) return error.RandomNameHeld;
        return .{ .confirm_name = self.draft };
    }

    fn erase(self: *State) Effect {
        if (self.draft.len == 0) return .unchanged;
        self.draft.len -= 1;
        self.draft.encoded[self.draft.len] = 0;
        return .changed;
    }

    fn step(self: *State, cell: Cell, key: Key) !Effect {
        switch (key) {
            .confirm => switch (cell) {
                .end => return self.end(),
                .delete => return self.erase(),
                .glyph => |g| {
                    if (!g.portable) return error.UnboundS2NameGlyph;
                    if (self.draft.len >= max_name) return error.S2NameFull;
                    self.draft.encoded[self.draft.len] = g.native;
                    self.draft.len += 1;
                    if (self.draft.len == max_name) self.position = .{ .row = commands_row, .col = 1 };
                },
            },
            .erase => return self.erase(),
            .shortcut_end => {
                if (self.position.atEnd()) return self.end();
                self.position = .{ .row = commands_row, .col = 1 };
            },
            .up => switch (self.position.row) {
                0 => self.position = .{ .row = commands_row, .col = (2 * self.position.col + 1) / 13 },
                commands_row => self.position = .{ .row = 6, .col = 3 * self.position.col },
                else => self.position.row -= 1,
            },
            .down => switch (self.position.row) {
                5 => self.position = .{ .row = 6, .col = @min(self.position.col, 6) },
                6 => self.position = .{ .row = commands_row, .col = (2 * self.position.col + 1) / 7 },
                commands_row => self.position = .{ .row = 0, .col = 5 * self.position.col },
                else => self.position.row += 1,
            },
            .left, .right => {
                const count = if (self.position.row == commands_row) @as(u8, 2) else widths[self.position.row];
                self.position.col = if (key == .left)
                    (self.position.col + count - 1) % count
                else
                    (self.position.col + 1) % count;
            },
        }
        return .changed;
    }
};

test "original BOOT board preserves different physical columns and separates DONE from raw name acceptance" {
    const t = std.testing;
    const filename = t.environ.getAlloc(t.allocator, "SUIKODEN_TEST_S2_EFFECT_BOOT") catch |e| switch (e) {
        error.EnvironmentVariableMissing => return error.SkipZigTest,
        else => return e,
    };
    defer t.allocator.free(filename);
    const raw = try std.Io.Dir.cwd().readFileAlloc(t.io, filename, t.allocator, .limited(512 * 1024));
    defer t.allocator.free(raw);
    try t.expectEqual(@as(usize, 296484), raw.len);
    var p: Profile = .{ .rows = @splat(@splat(0)), .widths = widths };
    for (&p.rows, 0..) |*row, y| for (row[0..p.widths[y]], 0..) |*key, x| {
        key.* = raw[source_offset + source_stride * y + 2 * x + 1];
    };
    try p.validate();
    try t.expectEqual(@as(u8, 0x76), p.cell(6, 6).?.glyph.native);
    try t.expect(p.cell(7, 0) == null and p.cell(6, 7) == null);
    try t.expect(p.cell(8, 0).? == .delete and p.cell(8, 1).? == .end);

    var state: State = .{};
    _ = try state.apply(&p, .left);
    try t.expectEqual(@as(?u8, 25), state.position.sourceColumn());
    _ = try state.apply(&p, .up);
    try t.expect(state.position.atEnd());
    const empty = state;
    try t.expectError(error.RandomNameHeld, state.apply(&p, .confirm));
    try t.expectEqual(empty, state);
    _ = try state.apply(&p, .down);
    try t.expectEqual(Position{ .col = 5 }, state.position);
    _ = try state.apply(&p, .confirm);
    try t.expectEqual(@as(u8, 0x40), state.draft.encoded[0]);
    _ = try state.apply(&p, .shortcut_end);
    const named = try state.apply(&p, .shortcut_end);
    const display = try named.confirm_name.toText();
    try t.expectEqualStrings("F", display.slice());
    _ = try state.apply(&p, .left);
    _ = try state.apply(&p, .confirm);
    try t.expectEqual(Draft{}, state.draft);

    state.position = .{ .row = 5 };
    try t.expectEqual(@as(?u8, '/'), p.cell(5, 0).?.glyph.display);
    try t.expectError(error.UnboundS2NameGlyph, state.apply(&p, .confirm));
    state.position = .{ .row = 5, .col = 12 };
    _ = try state.apply(&p, .down);
    try t.expectEqual(Position{ .row = 6, .col = 6 }, state.position);
    _ = try state.apply(&p, .down);
    try t.expect(state.position.atEnd());

    state = .{};
    for (0..max_name) |_| _ = try state.apply(&p, .confirm);
    try t.expectEqual(@as(u4, 8), state.draft.len);
    try t.expect(state.position.atEnd());
    try t.expectEqual(@as(u8, 0), state.draft.encoded[max_name]);
    p.rows[0][0] = p.rows[0][1];
    try t.expectError(error.InvalidS2NameProfile, state.apply(&p, .erase));
}
