//! Structural operand widths of the US SLUS_009.58 field VM. These are not
//! supported-opcode claims. Native opcode fetch 8009DD28..48 advances one byte
//! before the action at table 800ECBB0; predicate table is 8006BAC0.
//! All widths exclude the opcode, and slices start at the opcode.
const std = @import("std");

pub const Alternatives = struct {
    /// Inclusive contiguous interval. The optional count is outside it.
    first: usize,
    last: usize,
    extra: ?usize = null,

    pub fn len(self: Alternatives) usize {
        return self.last - self.first + 1 + @as(usize, @intFromBool(self.extra != null));
    }

    /// Ascending; caller uses 0..len(). It is intentional that an admissible
    /// native alternative can lie beyond the current source owner extent.
    pub fn at(self: Alternatives, index: usize) usize {
        std.debug.assert(index < self.len());
        if (self.extra) |count| {
            if (count < self.first) return if (index == 0) count else self.first + (index - 1);
            if (index == self.last - self.first + 1) return count;
        }
        return self.first + index;
    }
};

pub const Width = union(enum) {
    exact: usize,
    conditional: Alternatives,
    unknown,
    truncated,
    /// Original handler has no successful forward continuation for the
    /// supplied state. No width is manufactured by treating it as a nop.
    no_success,
};

pub const Context = struct {
    /// Preserve mode identity: 80074468 mode2 includes otherwise excluded
    /// first-six members; mode6 excludes saved per-CID status & 0x60 == 0x60.
    /// Both include occupied guest slots 6/7. Null means no live proof.
    party_mode2_count: ?u8 = null,
    party_mode6_count: ?u8 = null,
    /// Field manager +0x12, used only by A41. This is not a save roster count.
    active_count: ?u8 = null,
    /// Proved prefix of compact LIVE actor kinds (record +0, stride 80),
    /// including hero at index 0. Unknown suffix is not presumed kind 1.
    actor_kinds: ?[]const u8 = null,
};

fn exact(bytes: []const u8, count: usize) Width {
    return if (count < bytes.len) .{ .exact = count } else .truncated;
}

fn choices(bytes: []const u8, first: usize, last: usize, extra: ?usize) Width {
    if (first == last and extra == null) return exact(bytes, first);
    const minimum = @min(first, extra orelse first);
    if (minimum >= bytes.len) return .truncated;
    // Do not clip an alternative to source length: the caller must treat a
    // branch beyond the source owner as held when proving reconvergence.
    return .{ .conditional = .{ .first = first, .last = last, .extra = extra } };
}

fn counted(bytes: []const u8, at_index: usize, overhead: usize, stride: usize) Width {
    if (at_index >= bytes.len) return .truncated;
    // Counts are bytes, and native overhead/stride are small constants.
    return exact(bytes, overhead + stride * @as(usize, bytes[at_index]));
}

fn actorPairs(bytes: []const u8) Width {
    // 800A74D8..7530 (A4D), and the A05/A5A actor-command stream:
    // an actor slot, then literal (action,arg) pairs until an *aligned*
    // 1E. An operand 1E is not the delimiter, and FF FE cannot substitute.
    var cursor: usize = 2;
    while (cursor < bytes.len) {
        if (bytes[cursor] == 0x1E) return exact(bytes, cursor);
        if (bytes.len - cursor < 2) return .truncated;
        cursor += 2;
    }
    return .truncated;
}

fn partyProject(bytes: []const u8, count: ?u8) Width {
    if (bytes.len < 2) return .truncated;
    const n: usize = bytes[1];
    // A21 800A15B4 calls 800A1128 with mode selector zero (count mode6).
    // A4B 800A15D8 selects nonzero (count mode2). Worker 800A11B0 then
    // 1218..122C consumes n IDs; 1260..1288 skips another n if c==1.
    // 14CC rewinds the complete instruction for asynchronous completion;
    // 156C..1578 makes the eventual normal resume consume 1+n operands.
    // With c==0, 1524 compares a zero-extended cleanup index to -1.
    if (count) |live| {
        if (live == 0) return .no_success;
        return exact(bytes, if (live == 1) 1 + 2 * n else 1 + n);
    }
    if (n == 0) return exact(bytes, 1);
    return choices(bytes, 1 + n, 1 + n, 1 + 2 * n);
}

fn partyPlacement(bytes: []const u8, context: Context) Width {
    if (bytes.len < 2) return .truncated;
    const n: usize = bytes[1];
    // A41 800A80B0..80E4 caps desired n+1 to manager+0x12.
    // Each selected nonhero reads four positional operands; 81C8..81F0
    // reads its fifth (facing) iff live record +0 equals 1. 8228..823C
    // advances five per excess desired entry. At c==0 this includes the
    // desired leader slot: native advance then is 1+5*(n+1).
    if (context.active_count == 0) return exact(bytes, 1 + 5 * (n + 1));
    const maximum_selected = if (context.active_count) |count| @min(n, @as(usize, count) - 1) else @min(n, 254);
    // An unproved count can select zero nonhero slots, so even a known
    // non-kind1 prefix must not shrink the largest positive-count width.
    var definite_omits: usize = 0;
    var possible_omits: usize = maximum_selected;
    if (context.actor_kinds) |kinds| {
        const known = @min(kinds.len -| 1, maximum_selected);
        for (0..known) |i| {
            if (kinds[i + 1] == 1) {
                possible_omits -= 1;
            } else if (context.active_count != null) {
                definite_omits += 1;
            }
        }
    }
    const full = 1 + 5 * n;
    return choices(bytes, full - possible_omits, full - definite_omits, if (context.active_count == null) full + 5 else null);
}

pub fn action(bytes: []const u8, context: Context) Width {
    if (bytes.len == 0) return .truncated;
    return switch (bytes[0]) {
        0x21 => partyProject(bytes, context.party_mode6_count),
        0x4B => partyProject(bytes, context.party_mode2_count),
        0x41 => partyPlacement(bytes, context),
        0x05, 0x4D, 0x5A => actorPairs(bytes),

        // Relocated transfer owner 8009F19C. Only the explicit-area
        // branches have one certified six-operand extent here.
        0x0D, 0x23 => if (bytes.len < 2) .truncated else switch (bytes[1]) {
            5, 7, 8 => exact(bytes, 6),
            else => .unknown,
        },
        // A20 8009ED78 region: explicit mode9 reads two extra operands
        // unless its scene/default selector is FA (8009EFF8..F030).
        0x20 => if (bytes.len < 2) .truncated else switch (bytes[1]) {
            0...8 => exact(bytes, 4),
            9 => if (bytes.len < 3) .truncated else exact(bytes, if (bytes[2] == 0xFA) 4 else 6),
            else => .unknown,
        },

        0x28 => counted(bytes, 3, 3, 2), // choice records: three header operands, counted pairs
        0x29, 0x3F, 0x70, 0x86 => counted(bytes, 1, 1, 1), // A3F 800A1644..16C4
        0x1E => counted(bytes, 2, 2, 1), // overlay callback argument bytes
        0x60 => counted(bytes, 7, 7, 1), // service setup header, counted tail
        0x43 => counted(bytes, 3, 5, 2), // 800A4778..4910, two fields after counted pairs
        0x55 => counted(bytes, 3, 3, 1), // 800A09C8..0A2C
        0x34 => counted(bytes, 1, 1, 5), // 800A8008..8048, normal counted party form
        0x80 => counted(bytes, 2, 2, 1), // 800A03CC..041C
        0x48 => if (bytes.len < 2) .truncated else exact(bytes, if (bytes[1] == 1) 3 else 2), // 800A92E8..939C
        0x59 => if (bytes.len < 3) .truncated else exact(bytes, if (bytes[2] == 2) 3 else 2),
        0x7B => if (bytes.len < 2) .truncated else exact(bytes, if (bytes[1] == 2 or bytes[1] == 3) 3 else 2),
        0x81 => if (bytes.len < 2) .truncated else exact(bytes, if (bytes[1] == 0) 4 else 3),

        // The scanner owns A31 child/parent boundaries. A32 is a
        // structural delimiter, NOT a valid standalone action-table slot.
        0x08,
        0x12,
        0x15,
        0x22,
        0x26,
        0x27,
        0x2C,
        0x2D,
        0x2E,
        0x2F,
        0x32,
        0x39,
        0x3A,
        0x3B,
        0x40,
        0x42,
        0x52,
        0x58,
        0x5F,
        0x67,
        0x6E,
        0x6F,
        0x71,
        => exact(bytes, 0),
        0x00,
        0x01,
        0x07,
        0x16,
        0x1D,
        0x24,
        0x25,
        0x31,
        0x33,
        0x45,
        0x49,
        0x4A,
        0x4E,
        0x4F,
        0x50,
        0x57,
        0x66,
        0x6C,
        0x79,
        0x7A,
        0x85,
        0xFF,
        => exact(bytes, 1),
        0x03,
        0x09,
        0x0A,
        0x17,
        0x1A,
        0x2B,
        0x36,
        0x3D,
        0x3E,
        0x46,
        0x47,
        0x51,
        0x53,
        0x54,
        0x5B,
        0x61,
        0x62,
        0x63,
        0x64,
        0x65,
        0x6A,
        0x6B,
        0x6D,
        0x73,
        0x75,
        0x7C,
        0x7D,
        0x7E,
        0x82,
        0x83,
        0x84,
        => exact(bytes, 2),
        0x02, 0x0B, 0x0C, 0x14, 0x18, 0x1C, 0x1F, 0x35, 0x5D, 0x68, 0x69, 0x72, 0x7F => exact(bytes, 3),
        0x04, 0x19, 0x37, 0x5E, 0x74, 0x77, 0x78 => exact(bytes, 4),
        0x44, 0x4C, 0x56, 0x5C, 0x76 => exact(bytes, 5),
        0x1B, 0x2A => exact(bytes, 6),
        0x30, 0x38 => exact(bytes, 7),
        else => .unknown,
    };
}

pub fn predicate(bytes: []const u8) Width {
    if (bytes.len == 0) return .truncated;
    return switch (bytes[0]) {
        0x00, 0xFF => exact(bytes, 0),
        0x05...0x0D, 0x13...0x16, 0x19 => exact(bytes, 1),
        0x01...0x04, 0x10, 0x12, 0x17, 0x18, 0x1B...0x1E, 0x21...0x23, 0x26, 0x28 => exact(bytes, 2),
        0x0E, 0x0F, 0x24 => exact(bytes, 3),
        0x1F, 0x20 => exact(bytes, 4),
        0x1A, 0x25 => exact(bytes, 5),
        // 8009DB60 never reaches the successful next-predicate cursor.
        0x11 => .no_success,
        // 8009DA48: range mode reads a fourth operand, comparisons do not.
        0x27 => if (bytes.len < 2) .truncated else exact(bytes, if (bytes[1] == 0) 4 else 3),
        else => .unknown,
    };
}

test "A21/A4B keep mode identity and out of owner alternatives" {
    const expect = std.testing.expect;
    const eq = std.testing.expectEqual;
    const bytes = &.{ 0x21, 0x02, 0x50, 0x01 };
    const got = action(bytes, .{}).conditional;
    try eq(@as(usize, 2), got.len());
    try eq(@as(usize, 3), got.at(0));
    try eq(@as(usize, 5), got.at(1)); // Never prune the impossible-in-this-owner arm.
    try expect(action(bytes, .{ .party_mode2_count = 1 }) == .conditional);
    try eq(@as(usize, 3), action(bytes, .{ .party_mode6_count = 2 }).exact);
    try expect(action(bytes, .{ .party_mode6_count = 1 }) == .truncated);
    try expect(action(bytes, .{ .party_mode6_count = 0 }) == .no_success);
    try eq(@as(usize, 1), action(&.{ 0x21, 0 }, .{}).exact);
    try eq(@as(usize, 5), action(&.{ 0x4B, 2, 0, 0, 0, 0 }, .{ .party_mode2_count = 1, .party_mode6_count = 0 }).exact);
    try expect(action(&.{0x21}, .{}) == .truncated);
    try expect(action(&.{ 0x21, 2, 1 }, .{}) == .truncated);
}

test "A41 clips selected actors, never treats kind 1 as universal" {
    const eq = std.testing.expectEqual;
    const bytes = &.{ 0x41, 2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 };
    const unknown = action(bytes, .{}).conditional;
    try eq(@as(usize, 4), unknown.len());
    try eq(@as(usize, 9), unknown.at(0));
    try eq(@as(usize, 10), unknown.at(1));
    try eq(@as(usize, 11), unknown.at(2));
    try eq(@as(usize, 16), unknown.at(3));
    try eq(@as(usize, 16), action(bytes, .{ .active_count = 0 }).exact);
    try eq(@as(usize, 11), action(bytes, .{ .active_count = 1, .actor_kinds = &.{ 1, 2, 3 } }).exact);
    try eq(@as(usize, 10), action(bytes, .{ .active_count = 2, .actor_kinds = &.{ 1, 2, 3 } }).exact);
    try eq(@as(usize, 9), action(bytes, .{ .active_count = 3, .actor_kinds = &.{ 1, 2, 3 } }).exact);
    try eq(@as(usize, 10), action(bytes, .{ .active_count = 9, .actor_kinds = &.{ 7, 1, 2 } }).exact);
    const short = action(bytes, .{ .active_count = 3, .actor_kinds = &.{ 1, 2 } }).conditional;
    try eq(@as(usize, 9), short.at(0));
    try eq(@as(usize, 10), short.at(1));
    const empty_or_hero = action(&.{ 0x41, 0 }, .{}).conditional;
    try eq(@as(usize, 1), empty_or_hero.at(0));
    try eq(@as(usize, 6), empty_or_hero.at(1));
    try eq(@as(usize, 1), action(&.{ 0x41, 0 }, .{ .active_count = 1, .actor_kinds = &.{} }).exact);
}

test "counted, mode-selected and aligned operands stop at supplied extent" {
    const expect = std.testing.expect;
    const eq = std.testing.expectEqual;
    try eq(@as(usize, 4), action(&.{ 0x20, 9, 0xFA, 0, 0 }, .{}).exact);
    try expect(action(&.{ 0x20, 9, 0, 0, 0 }, .{}) == .truncated);
    try eq(@as(usize, 6), action(&.{ 0x20, 9, 0, 0, 0, 0, 0 }, .{}).exact);
    try expect(action(&.{ 0x0D, 0, 0, 0, 0, 0, 0 }, .{}) == .unknown);
    try eq(@as(usize, 6), action(&.{ 0x23, 7, 0, 0, 0, 0, 0 }, .{}).exact);
    try eq(@as(usize, 4), action(&.{ 0x4D, 3, 6, 0x1E, 0x1E }, .{}).exact);
    try expect(action(&.{ 0x05, 3, 6, 0x1E }, .{}) == .truncated);
    try expect(action(&.{ 0x5A, 3, 0xFF, 0xFE }, .{}) == .truncated);
    try eq(@as(usize, 5), action(&.{ 0x28, 0, 0, 1, 0, 0 }, .{}).exact);
    try expect(action(&.{ 0x28, 0, 0, 255, 0, 0 }, .{}) == .truncated);
    try expect(action(&.{ 0x60, 0, 0, 0, 0, 0 }, .{}) == .truncated);
    try eq(@as(usize, 7), action(&.{ 0x43, 0, 0, 1, 0, 0, 0, 0 }, .{}).exact);
    try expect(action(&.{ 0x43, 0, 0, 1, 0, 0 }, .{}) == .truncated);
    try expect(action(&.{0x06}, .{}) == .unknown); // Null native dispatch slot.
    try expect(action(&.{0x87}, .{}) == .unknown); // Beyond native table.
}

test "action and predicate markers and P27 operands stay distinct" {
    const expect = std.testing.expect;
    const eq = std.testing.expectEqual;
    try eq(@as(usize, 0), action(&.{0x27}, .{}).exact);
    try eq(@as(usize, 3), predicate(&.{ 0x27, 2, 9, 4 }).exact);
    try eq(@as(usize, 4), predicate(&.{ 0x27, 0, 10, 0xFF, 30 }).exact);
    try expect(predicate(&.{ 0x27, 0, 10, 0xFF }) == .truncated);
    try expect(predicate(&.{0x11}) == .no_success);
    try expect(predicate(&.{0x29}) == .unknown);
    try expect(predicate(&.{}) == .truncated);
    try eq(@as(usize, 0), predicate(&.{0xFF}).exact);
    try expect(action(&.{0xFF}, .{}) == .truncated);
    try eq(@as(usize, 1), action(&.{ 0xFF, 0xFE }, .{}).exact);
}
