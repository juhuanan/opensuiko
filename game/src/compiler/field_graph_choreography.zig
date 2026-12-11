//! Recognize actor movement and scene staging in qualified field programs.
const std = @import("std");
const region = @import("region.zig");

fn castStaging(row: region.EventRow) bool {
    return switch (row.op) {
        7 => row.operands[0] < 0x80 and (row.operands[1] == 1 or row.operands[1] == 2),
        8 => row.operands[0] < 0x80,
        0x11, 0x30...0x34, 0x36...0x3B => true,
        0x4D => (row.operands[0] == 0 or row.operands[0] == 2) and row.operands[1] < 0x80,
        else => false,
    };
}

/// A linear conversation between staged actors. Any other effect needs
/// its own lowering before the room can use this projection.
pub fn castDialogue(graph: region.FieldGraph) bool {
    var dialogue = false;
    var track = false;
    for (graph.instructions) |inst| switch (inst.row.op) {
        4, 0x1C => dialogue = true,
        0x32, 0x3B => track = true,
        0...3, 9...0x0C, 0x10, 0x12, 0x17, 0x18, 0x24, 0x25, 0x41, 0x45, 0x46, 0x4B, 0xFD => {},
        else => if (!castStaging(inst.row)) return false,
    };
    return dialogue and track;
}

pub const StagedChest = enum { golem, reserve, neclord, fire_spear, juppo };

pub const FlaggedScene = enum { scripted_battle, chest_with_battle, vault_reward, moravia_chest, moravia_recruit };

pub const MotionLimits = struct {
    temporary_slots: usize = 0,
    allow_reverse: bool = false,
    max_track_bytes: usize = 18,
};

pub fn reviewedMotion(row: region.EventRow, limits: MotionLimits) bool {
    const args = row.operands;
    const ordinary_actor = args.len > 0 and args[0] < 0x40;
    const temporary_actor = args.len > 0 and args[0] >= 0x40 and args[0] < 0x80 and args[0] - 0x40 < limits.temporary_slots;
    return switch (row.op) {
        0x00 => std.mem.eql(u8, args, &.{ 0, 0x0A, 0x0A, 0x0C, 2 }),
        0x11 => (ordinary_actor or temporary_actor or args[0] == 0x80) and args[1] <= 3,
        0x32 => blk: {
            if (args.len < 4 or args.len > limits.max_track_bytes or args.len % 2 != 0 or (!ordinary_actor and !temporary_actor) or args[args.len - 1] != 5) break :blk false;
            var p: usize = 1;
            var direction_seen = false;
            while (p + 1 < args.len) : (p += 2) {
                if (args[p + 1] > 127) break :blk false;
                switch (args[p]) {
                    0...3 => direction_seen = true,
                    4, 6 => {},
                    7 => if (!limits.allow_reverse or !temporary_actor or !direction_seen or args[p + 1] == 0) break :blk false,
                    else => break :blk false,
                }
            }
            break :blk true;
        },
        0x33 => true,
        0x3A => args[0] < 0x40,
        else => false,
    };
}

pub fn reviewedHeroTrack(row: region.EventRow) bool {
    if (row.op != 0x32 or row.operands.len > 18 or row.operands.len == 0 or row.operands[0] != 0x80) return false;
    var args: [18]u8 = undefined;
    @memcpy(args[0..row.operands.len], row.operands);
    args[0] = 0;
    var projected = row;
    projected.operands = args[0..row.operands.len];
    return reviewedMotion(projected, .{});
}

pub fn hydraTrack(row: region.EventRow) bool {
    const args = row.operands;
    if (row.op != 0x32 or args.len < 4 or args.len > 40 or args.len % 2 != 0 or
        !(args[0] < 16 or args[0] == 0x40 or args[0] == 0x41) or args[args.len - 1] != 5) return false;
    var i: usize = 1;
    while (i + 1 < args.len) : (i += 2) {
        if (!(args[i] <= 4 or args[i] == 6 or args[i] == 8 or args[i] == 10) or args[i + 1] > 127) return false;
    }
    return true;
}

pub fn flaggedMovement(family: FlaggedScene, row: region.EventRow) bool {
    const args = row.operands;
    if ((family == .scripted_battle or family == .chest_with_battle) and row.op == 0x11 and args[0] == 0x80 and args[1] <= 3) return true;
    if (family == .vault_reward and row.op == 0 and (std.mem.eql(u8, args, &.{ 0, 5, 10, 19, 2 }) or std.mem.eql(u8, args, &.{ 0, 12, 10, 10, 1 }))) return true;
    if (family == .moravia_recruit and (reviewedMotion(row, .{}) or
        (row.op == 0 and std.mem.eql(u8, args, &.{ 0, 6, 11, 15, 2 })) or
        (row.op == 0x32 and args.len >= 4 and args[0] == 0x80 and args[args.len - 1] == 5 and
            (std.mem.eql(u8, args[1..], &.{ 1, 0, 7, 1, 5 }) or std.mem.eql(u8, args[1..], &.{ 2, 0, 7, 2, 5 }) or reviewedHeroTrack(row))))) return true;
    return false;
}

pub fn laterCastleMovement(row: region.EventRow) bool {
    const args = row.operands;
    return reviewedMotion(row, .{ .temporary_slots = 8, .max_track_bytes = 40 }) or
        reviewedHeroTrack(row) or (row.op == 0x32 and (std.mem.eql(u8, args, &.{ 15, 6, 1, 4, 2, 3, 0, 7, 2, 5 }) or
        std.mem.eql(u8, args, &.{ 14, 6, 1, 4, 2, 0, 0, 7, 2, 5 }) or
        std.mem.eql(u8, args, &.{ 0x80, 6, 1, 4, 2, 1, 0, 7, 2, 5 }) or
        std.mem.eql(u8, args, &.{ 0x80, 6, 1, 4, 2, 2, 0, 7, 2, 5 }) or
        std.mem.eql(u8, args, &.{ 11, 6, 70, 4, 2, 2, 0, 7, 3, 5 }) or
        std.mem.eql(u8, args, &.{ 10, 6, 10, 0, 0, 6, 10, 2, 0, 3, 0, 5 }) or
        (args.len == 12 and args[0] < 16 and args[args.len - 1] == 5))) or
        (row.op == 0 and args.len == 5 and args[0] == 0 and
            (args[1] == 6 or args[1] == 7) and args[2] == 11 and args[3] >= 14 and args[3] <= 16 and args[4] <= 2);
}

pub fn manorRecruitMovement(row: region.EventRow) bool {
    const args = row.operands;
    return (row.op == 0x32 and (reviewedMotion(row, .{ .temporary_slots = 5, .allow_reverse = true, .max_track_bytes = 32 }) or reviewedHeroTrack(row) or
        std.mem.eql(u8, args, &.{ 0x80, 3, 0, 7, 3, 5 }) or
        std.mem.eql(u8, args, &.{ 2, 3, 0, 7, 2, 5 }) or
        std.mem.eql(u8, args, &.{ 3, 4, 4, 1, 0, 7, 5, 5 }) or
        std.mem.eql(u8, args, &.{ 3, 4, 1, 1, 0, 7, 3, 5 }))) or
        (row.op == 0x11 and reviewedMotion(row, .{ .temporary_slots = 5 }));
}

pub const Room = struct {
    village_choreography: bool,
    founding_council: bool,
    gregminster_inn: bool,
    forest_map_room: bool,
    teo_duel: bool,
    rematch: bool,
    toran_muster: bool,

    pub fn omits(self: Room, index: usize, instruction: region.FieldInstruction) bool {
        const row = instruction.row;
        const args = row.operands;
        // The reviewed ordinary village streams retain dialogue, delays
        // and story effects, not their cast/scenery choreography.
        if (self.village_choreography and switch (row.op) {
            7, 0x11, 0x26, 0x30...0x33, 0x36...0x3B, 0x41, 0x4D => true,
            else => false,
        }) return true;
        if (self.founding_council and switch (row.op) {
            0, 8, 0x11, 0x30...0x34, 0x39...0x3B, 0x41 => true,
            7 => index == 13 or index == 31,
            0x40 => index == 47 and std.mem.eql(u8, args, &.{ 0xFD, 32 }),
            0x42 => index == 19 and args[0] == 5,
            0x1F => (index == 19 or index == 20) and std.mem.eql(u8, args, &.{ 0xFF, 4 }),
            0x4A => index == 6 or index == 7 or index == 19 or index == 20 or index == 32,
            else => false,
        }) return true;
        // Only the complete, admitted inn scripts use these source-only
        // placement, cast, request and patron-latch projections.
        if (self.gregminster_inn and switch (index) {
            5 => row.op == 0x11 or row.op == 0x32 or row.op == 0x33 or row.op == 0x41,
            8, 10, 11, 14 => row.op == 0x16,
            16 => switch (row.op) {
                7, 8, 0x11, 0x32, 0x33, 0x34, 0x39 => true,
                else => false,
            },
            else => false,
        }) return true;
        // These cast edits and requests are source-only in the pinned
        // forest composition; delays, dialogue and the item grant remain.
        if (self.forest_map_room and switch (index) {
            5 => switch (row.op) {
                7, 8, 0x11, 0x32, 0x33, 0x36, 0x39, 0x3A, 0x3B, 0x41, 0x4D => true,
                else => false,
            },
            7 => row.op == 0 or row.op == 0x3A or row.op == 0x41,
            else => false,
        }) return true;
        // The source qualification pins these streams. Their actor/scene
        // choreography and area requests have no commands in the reference.
        if (self.teo_duel and switch (row.op) {
            7, 0x11, 0x26, 0x30...0x33, 0x41, 0x4D => true,
            0, 0x2A, 0x2B => self.rematch,
            0x3D => self.rematch and instruction.callback == .cursor_only,
            0x50 => std.mem.eql(u8, args, &.{ 2, 6 }),
            else => false,
        }) return true;
        if (self.toran_muster and switch (index) {
            2 => switch (row.op) {
                0x11, 0x33, 0x36...0x38, 0x3B => true,
                else => false,
            },
            18, 20 => switch (row.op) {
                0x11, 0x32, 0x33, 0x41, 0x42, 0x4D => true,
                else => false,
            },
            22 => row.op == 0x3A,
            26 => switch (row.op) {
                8, 0x32, 0x33, 0x3A => true,
                else => false,
            },
            else => false,
        }) return true;
        return false;
    }
};

pub const Cast = struct {
    ordinary: bool = false,
    keyaki: bool = false,
    rikon: bool = false,
    chest: ?StagedChest = null,
    challenge: bool = false,
    kirinji_reward: bool = false,

    pub fn omits(self: Cast, index: usize, row: region.EventRow) bool {
        const args = row.operands;
        if (self.ordinary and castStaging(row)) return true;
        if (self.keyaki and switch (index) {
            1, 2 => row.op == 0x41 or row.op == 0x40 or row.op == 0x10,
            5, 8 => switch (row.op) {
                0x11, 0x32, 0x33, 0x34, 0x39, 0x3B, 0x41 => true,
                else => false,
            },
            9 => switch (row.op) {
                0x10 => std.mem.eql(u8, args, &.{ 56, 8 }),
                0x11, 0x32, 0x33, 0x3A, 0x40, 0x41 => true,
                else => false,
            },
            11 => switch (row.op) {
                7 => args[0] != 0x80 or args[1] == 2,
                8, 0x11, 0x26, 0x30, 0x31, 0x32, 0x33, 0x41 => true,
                else => false,
            },
            15 => row.op == 0x11 or row.op == 0x33,
            else => false,
        }) return true;

        if (self.rikon and (index == 1 or index == 2 or index == 5 or index == 16) and switch (row.op) {
            7, 0x11, 0x1F, 0x30, 0x31, 0x32, 0x33, 0x36, 0x37, 0x38, 0x3B, 0x40, 0x41 => true,
            else => false,
        }) return true;
        if (self.challenge and switch (row.op) {
            0x11, 0x33, 0x36, 0x37, 0x38, 0x3B => true,
            else => false,
        }) return true;
        if (self.kirinji_reward and switch (row.op) {
            0x00, 0x0F, 0x11, 0x33, 0x36...0x38, 0x3B => true,
            else => false,
        }) return true;
        return chestStaging(self.chest orelse return false, index, row);
    }
};

fn chestStaging(family: StagedChest, index: usize, row: region.EventRow) bool {
    return switch (family) {
        .juppo => switch (index) {
            1 => row.op == 0,
            8 => switch (row.op) {
                0x11, 0x32, 0x33, 0x36...0x38, 0x3A, 0x3B => true,
                else => false,
            },
            else => false,
        },
        .golem => switch (index) {
            4 => row.op == 6 or row.op == 7 or row.op == 0x11 or row.op == 0x3A,
            3 => row.op == 0x2A or (row.op == 0x41 and row.operands[0] == 0x8F),
            else => false,
        },
        .reserve => switch (index) {
            2 => switch (row.op) {
                0x0F, 0x11, 0x32...0x34, 0x39, 0x3A, 0x3B => true,
                else => false,
            },
            5 => row.op == 0x41 and (row.operands[0] == 7 or row.operands[0] == 0x34),
            else => false,
        },
        .neclord => switch (index) {
            2 => switch (row.op) {
                7, 0x11, 0x26, 0x32...0x34, 0x39, 0x3A => true,
                else => false,
            },
            9 => row.op == 0x32 or row.op == 0x33,
            else => false,
        },
        .fire_spear => index == 4 and (row.op == 0 or row.op == 0x3A),
    };
}

test "Neclord room seven actor two omits the source release at 0x4c5fe" {
    const cast = Cast{ .chest = .neclord };
    var row = region.EventRow{ .pc = 0x4c5fe, .op = 0x3a, .operands = &.{0x80}, .unknown_layout = false, .null_table = false };
    try std.testing.expect(cast.omits(2, row));
    try std.testing.expect(!cast.omits(9, row));
    row.op = 0x3b;
    try std.testing.expect(!cast.omits(2, row));
}

test "cast dialogue permits actor staging and leaves hero placement to motion lowering" {
    var script = [_]u8{ 7, 0, 1, 24, 0x32, 0, 0, 3, 5, 0x33, 0x17, 0, 4, 1, 0, 2, 0x18, 0xFD };
    for ([_]u8{ 0, 0x80 }) |actor| {
        script[1] = actor;
        const graph = try region.fieldGraph(std.testing.allocator, &script, 0, 32);
        defer graph.deinit(std.testing.allocator);
        try std.testing.expectEqual(actor != 0x80, castDialogue(graph));
    }
}
