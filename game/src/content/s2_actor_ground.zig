//! Plain ground evidence for native scripted A05 half-cell steps.
//! These are retail field anchors, not the portable free-walk collision grid.
const std = @import("std");

pub const Ground = struct {
    width: u16,
    height: u16,
    // One low-first nibble per four row-major half-cell anchors.
    anchors: []const u8,

    fn nibble(byte: u8) ?u4 {
        return switch (byte) {
            '0'...'9' => @intCast(byte - '0'),
            'a'...'f' => @intCast(byte - 'a' + 10),
            else => null,
        };
    }
    fn dimensions(self: Ground) bool {
        return self.width >= 16 and self.height >= 16 and self.width <= 4096 and
            self.height <= 4096 and (self.width | self.height) % 16 == 0;
    }
    pub fn valid(self: Ground) bool {
        if (!self.dimensions()) return false;
        if (self.anchors.len != @as(usize, self.width / 8) * (self.height / 8) / 4) return false;
        for (self.anchors) |byte| if (nibble(byte) == null) return false;
        return true;
    }
    pub fn matches(self: Ground, room: anytype) bool {
        return self.width == room.width and self.height == room.height and self.dimensions();
    }
    fn fits(self: Ground, x: i32, y: i32) bool {
        return x >= 0 and y >= 0 and x < self.width and y < self.height;
    }
    pub fn allowsStep(self: Ground, room: anytype, slot: u8, x: i32, y: i32, next_x: i32, next_y: i32) bool {
        if (!self.matches(room)) return false;
        const dx = @as(i64, next_x) - x;
        const dy = @as(i64, next_y) - y;
        if (@abs(dx) + @abs(dy) != 8 or (dx != 0 and dy != 0)) return false;
        // In this no-control scope the resident shape/tile probe clips to
        // the source dimensions; only slot 0 may get position correction
        // at 8009AED0..AF14. Ordinary nonhero integration still uses the
        // authored signed high halves even outside the graphics rectangle.
        if (slot != 0) return slot >= 8 and slot < 0xff and
            npcCoordinate(x) and npcCoordinate(y) and npcCoordinate(next_x) and npcCoordinate(next_y);
        return self.fits(x, y) and self.fits(next_x, next_y) and self.open(x, y) and self.open(next_x, next_y);
    }
    fn npcCoordinate(v: i32) bool {
        // Admit nonnegative authored integers without approaching the
        // native signed-half boundary (its one-cell shoe probe must fit).
        return v >= 0 and v <= std.math.maxInt(i16) - 8;
    }
    fn open(self: Ground, next_x: i32, next_y: i32) bool {
        const i = @as(usize, @intCast(@divFloor(next_y, 8))) * (self.width / 8) + @as(usize, @intCast(@divFloor(next_x, 8)));
        if (i / 4 >= self.anchors.len) return false;
        const bits = nibble(self.anchors[i / 4]) orelse return false;
        return bits & (@as(u4, 1) << @as(u2, @truncate(i))) != 0;
    }
};

test "ordinary terrain separates hero shoe correction from scene actors and rejects invalid bounds" {
    const t = std.testing;
    const g: Ground = .{ .width = 16, .height = 16, .anchors = "9" };
    const r = .{ .width = 16, .height = 16 };
    try t.expect(g.valid());
    try t.expect(!g.allowsStep(r, 0, 0, 0, 8, 0));
    try t.expect(g.allowsStep(r, 8, 0, 0, 8, 0));
    try t.expect(!g.allowsStep(r, 0, 8, 0, 8, 8));
    const open: Ground = .{ .width = 16, .height = 16, .anchors = "b" };
    try t.expect(open.allowsStep(r, 0, 8, 0, 8, 8));

    try t.expect(!g.allowsStep(r, 1, 8, 0, 8, 8));
    try t.expect(!g.allowsStep(r, 0, 0, 0, 8, 8));
    try t.expect(!g.allowsStep(r, 0, 0, 0, -8, 0));
    try t.expect(!g.allowsStep(.{ .width = 32, .height = 16 }, 0, 0, 0, 8, 0));
    try t.expect(!(Ground{ .width = 16, .height = 16, .anchors = "g" }).valid());
    // A physical NPC can travel from offscreen staging toward the edge;
    // that same pose cannot be used as a playable-hero collision anchor.
    try t.expect(g.allowsStep(r, 8, 8, 24, 8, 16));
    try t.expect(g.allowsStep(r, 8, 8, 16, 8, 8));
    try t.expect(!g.allowsStep(r, 0, 8, 24, 8, 16));
    try t.expect(!g.allowsStep(r, 1, 8, 24, 8, 16));
    try t.expect(!g.allowsStep(r, 8, 8, 32760, 8, 32752));
}
