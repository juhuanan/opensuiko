//! Identify qualified callback scenes and decide which source staging instructions they omit.
const std = @import("std");
const region = @import("region.zig");

pub const Scene = enum {
    mina_dance,
    kimberly_letter,
    kouan_guard_scene,
    kouan_rescue,
    final_court_departure,
    warriors_house,
    village_departure,
    village_return,
    castle_staging,
    castle_battle,
    late_village_arrival,
    late_village_choice,
    late_village_reply,
    tigerwolf_terrace,
    tigerwolf_entry,
    tigerwolf_meeting,
    tigerwolf_flight,
    tigerwolf_door,
    seek_rescue,
    seek_farewell,
    castle_rescue_battle,
    castle_rescue_reply,
    castle_rescue_exit_warning,
    hermitage_abduction,
    hermitage_boat,
    moravia_gate,
    siege_arrival,
    siege_greeting,
    siege_actor_move,
    siege_choice,
    siege_departure,
    soniere_escape,
    scouting_battle,
    scouting_party,
    dragon_grass,
    fortress_search,
    fortress_search_reply,
    fortress_flight,
    fortress_leave,
    fortress_recruit,
    qlon_release,
    qlon_orders,
    lorimar_gate,
    lorimar_reply,
    lorimar_recruit,
    warriors_hix,
    warriors_tengaar,
    warriors_return,
    kirov_arrival,
    kirov_battle,
    kirov_departure,
    manor_rune,
    manor_ted_choice,
    manor_reposition,
    manor_departure,
    gallery_rehearsal,
    entrance_party,
    entrance_warning,
    castle_founding,
    dock_transfer,
    dock_transfer_mode,
    toran_ceremony_transfer,
    inn_early_reply,
    party_departure,
    bandit_door,
    forest_gate,
    astral_reward,
    manor_escort,
    shasarazade_entry,
    seika_entrance,
    kouan_exterior,
    palace_war,
    palace_war_prelude,
    gregminster_muster,
    milich_town_choice,
    capital_patrol_warning,
};

fn hasScriptSpan(raw: []const u8, len: usize) bool {
    return raw.len >= len and len > 0;
}

fn matchesSpan(raw: []const u8, prefix: []const u8, len: usize) bool {
    return std.mem.startsWith(u8, raw, prefix) and hasScriptSpan(raw, len);
}

const SpanRule = struct {
    prefix: []const u8,
    len: usize,
    scene: Scene,
};

const span_rules = [_]SpanRule{
    .{ .prefix = &.{ 9, 42, 64, 0x32, 0x80, 0, 20, 5, 0x32, 0, 0, 20, 5 }, .len = 0x5D, .scene = .gregminster_muster },
    .{ .prefix = &.{ 0x41, 0xF2, 0x2A, 0x3A, 9, 0x3A, 10 }, .len = 0x7D, .scene = .palace_war },
    .{ .prefix = &.{ 0x0A, 10, 0x48, 0x40, 0x41, 0xF2, 0x2A, 0x2B }, .len = 0x58, .scene = .palace_war_prelude },
    .{ .prefix = &.{ 0x10, 31, 45, 0x11, 0x80, 0, 0x11, 3, 2, 0x0B, 3, 0x12, 0, 15 }, .len = 0x7B, .scene = .kouan_exterior },
    .{ .prefix = &.{ 8, 0, 20, 0x41, 0x59, 0x0B, 4, 0x12, 0, 30, 0x1C, 0, 0, 79 }, .len = 0x67, .scene = .kouan_exterior },
    .{ .prefix = &.{ 0x41, 0x69, 9, 0xCD, 4 }, .len = 0x95, .scene = .village_departure },
    .{ .prefix = &.{ 9, 0xCD, 0x10, 0x42, 0x11 }, .len = 0x129, .scene = .village_return },
    .{ .prefix = &.{ 9, 0xD6, 4, 0x10, 19, 45 }, .len = 0x13E, .scene = .castle_staging },
    .{ .prefix = &.{ 0x41, 0x56, 9, 0xD6, 8 }, .len = 0x1CE, .scene = .castle_battle },
    .{ .prefix = &.{ 0x41, 0x59, 9, 0xD5, 1 }, .len = 0x233, .scene = .late_village_arrival },
    .{ .prefix = &.{ 9, 0xD5, 2, 0x10, 23, 45 }, .len = 0x142, .scene = .late_village_choice },
    .{ .prefix = &.{ 0x41, 0x96, 0, 0, 10, 11, 12, 1 }, .len = 0x17, .scene = .late_village_reply },
    .{ .prefix = &.{ 0x41, 0x96, 0, 0, 11, 11, 8, 1 }, .len = 0x17, .scene = .late_village_reply },
    .{ .prefix = &.{ 9, 0xD2, 1, 9, 0xD2, 2, 0x3D }, .len = 0x51, .scene = .tigerwolf_terrace },
    .{ .prefix = &.{ 9, 0xD2, 4, 0x10, 32, 23 }, .len = 0xD4, .scene = .tigerwolf_meeting },
    .{ .prefix = &.{ 9, 0xD2, 8, 0x42, 0x13 }, .len = 0xED, .scene = .tigerwolf_flight },
    .{ .prefix = &.{ 0x30, 7, 0x80, 1, 0xFF, 7, 0x80, 2, 0xFF, 0x31, 0x3B, 3, 8, 21 }, .len = 0x1A3, .scene = .seek_rescue },
    .{ .prefix = &.{ 0x41, 0x68, 9, 0xCF, 0x10 }, .len = 0x15B, .scene = .seek_farewell },
    .{ .prefix = &.{ 9, 0xCE, 2, 0x10, 39, 45 }, .len = 0x12F, .scene = .castle_rescue_battle },
    .{ .prefix = &.{ 9, 0xCE, 0x10, 0x3B, 4 }, .len = 0x1D2, .scene = .castle_rescue_reply },
    .{ .prefix = &.{ 0x41, 0x28, 0x10, 38, 38, 0x11, 0x80, 2 }, .len = 0x24, .scene = .castle_rescue_exit_warning },
    .{ .prefix = &.{ 9, 0xC2, 1, 0x10, 27, 18 }, .len = 0x23C, .scene = .hermitage_abduction },
    .{ .prefix = &.{ 0x17, 0x80, 0x12, 1, 8, 0x1C, 1, 1, 3 }, .len = 0x1E, .scene = .hermitage_boat },
    .{ .prefix = &.{ 9, 0xC7, 2, 0x10, 32, 36 }, .len = 0x156, .scene = .moravia_gate },
    .{ .prefix = &.{ 9, 0xD3, 1, 7, 0x80, 1, 0xFE }, .len = 0x88, .scene = .siege_arrival },
    .{ .prefix = &.{ 9, 0xD3, 2, 0x11, 0x80, 0 }, .len = 0x33, .scene = .siege_greeting },
    .{ .prefix = &.{ 9, 0xD3, 4, 0x32, 3, 4 }, .len = 0x1A, .scene = .siege_actor_move },
    .{ .prefix = &.{ 9, 0xD3, 8, 0x10, 22, 55 }, .len = 0xBA, .scene = .siege_choice },
    .{ .prefix = &.{ 9, 0xD3, 0x40, 0x32, 5, 3 }, .len = 0x1C2, .scene = .siege_departure },
    .{ .prefix = &.{ 9, 0xC4, 4, 0x10, 9, 61 }, .len = 0x48E, .scene = .soniere_escape },
    .{ .prefix = &.{ 9, 0xC6, 4, 0x11, 0, 1 }, .len = 0x63, .scene = .scouting_battle },
    .{ .prefix = &.{ 9, 0xC6, 8, 0x0B, 0, 0x12, 0, 35 }, .len = 0x2B6, .scene = .scouting_party },
    .{ .prefix = &.{ 9, 0xD1, 2, 0x10, 30, 43, 0x10, 26, 43 }, .len = 0x3E6, .scene = .dragon_grass },
    .{ .prefix = &.{ 9, 0xD0, 2, 0x10 }, .len = 0x1AB, .scene = .fortress_search },
    .{ .prefix = &.{ 9, 0xD0, 0x10, 0x50, 1, 0x59 }, .len = 0x7D, .scene = .fortress_flight },
    .{ .prefix = &.{ 0x41, 0x53, 9, 0xD0, 0x20, 0x20, 29 }, .len = 0xDF, .scene = .fortress_leave },
    .{ .prefix = &.{ 0x41, 0x4A, 9, 0xD0, 0x80, 9, 22, 8 }, .len = 0x1EB, .scene = .fortress_recruit },
    .{ .prefix = &.{ 9, 0xC5, 1, 0x10 }, .len = 0x388, .scene = .qlon_release },
    .{ .prefix = &.{ 9, 0xC5, 1, 0x10 }, .len = 0x387, .scene = .qlon_release },
    .{ .prefix = &.{ 9, 0xC5, 4, 0x45, 0xFF, 75 }, .len = 0x9E, .scene = .qlon_orders },
    .{ .prefix = &.{ 9, 0xCA, 1, 0x10 }, .len = 0x224, .scene = .lorimar_gate },
    .{ .prefix = &.{ 9, 0xCA, 2, 0x10 }, .len = 0xF7, .scene = .lorimar_reply },
    .{ .prefix = &.{ 0x10, 35, 55, 0x11, 0x80, 3 }, .len = 0x8A, .scene = .lorimar_recruit },
    .{ .prefix = &.{ 9, 0xCE, 1, 0x42, 22 }, .len = 0x4B2, .scene = .warriors_hix },
    .{ .prefix = &.{ 0x41, 0x53, 9, 0xCE, 4 }, .len = 0x218, .scene = .warriors_tengaar },
    .{ .prefix = &.{ 9, 0xCB, 1, 0x10, 42, 64 }, .len = 0x1BD, .scene = .kirov_arrival },
    .{ .prefix = &.{ 0x41, 0x4E, 9, 0xCB, 0x40 }, .len = 0x194, .scene = .kirov_battle },
    .{ .prefix = &.{ 9, 0xCC, 4, 8, 0, 10 }, .len = 0x115, .scene = .kirov_departure },
    .{ .prefix = &.{ 0x32, 1, 2, 2, 0, 0, 5, 0x33 }, .len = 0x325, .scene = .manor_rune },
    .{ .prefix = &.{ 0x41, 0x50, 0x10, 23, 36, 0x11, 0x80, 2 }, .len = 0x180, .scene = .manor_ted_choice },
    .{ .prefix = &.{ 0x0A, 10, 0x17, 4, 0x12, 1, 108 }, .len = 0xC5, .scene = .manor_reposition },
    .{ .prefix = &.{ 0x10, 23, 36, 0x0A, 10, 0x17, 5 }, .len = 0x1F4, .scene = .manor_departure },
    .{ .prefix = &.{ 0x10, 42, 44, 0x11, 0x80, 3, 0x3B, 3, 8, 15, 23 }, .len = 0x6F, .scene = .gallery_rehearsal },
    .{ .prefix = &.{ 0x10, 22, 21, 0x11, 0x80, 2, 0x3B, 5, 8, 2, 1, 35, 109 }, .len = 0x8A, .scene = .entrance_party },
    .{ .prefix = &.{ 0x0A, 10, 0x32, 0, 4, 1, 0, 7, 1, 3, 5, 0x33 }, .len = 0x127, .scene = .castle_founding },
    .{ .prefix = &.{ 0x17, 0, 0x12, 1, 46, 0x1C, 1, 4, 0 }, .len = 0x28, .scene = .inn_early_reply },
    .{ .prefix = &.{ 0x3B, 3, 8, 2, 4, 0x36, 0x33, 0x11, 0x41, 0, 0x17, 0x41 }, .len = 0x1C, .scene = .forest_gate },
    .{ .prefix = &.{ 0x0A, 10, 0x0A, 8, 8, 2, 102, 0x0B, 0, 0x12, 0, 118 }, .len = 0x69, .scene = .astral_reward },
    .{ .prefix = &.{ 0x0B, 2, 0x12, 0, 108, 0x1C, 0, 2, 34, 2, 0x0C, 0x17, 3 }, .len = 0x104, .scene = .manor_escort },
    .{ .prefix = &.{ 0x10, 31, 20, 0x0B, 0, 0x1C, 0, 0, 1, 2, 0x0C, 7, 13, 1 }, .len = 0xC6, .scene = .shasarazade_entry },
    .{ .prefix = &.{ 0x10, 48, 38, 0x11, 0x80, 2, 0x3B, 4, 8, 2, 1, 35 }, .len = 0xE0, .scene = .seika_entrance },
    .{ .prefix = &.{ 0x34, 1, 17, 0xFF, 0, 0, 0x32, 0x40 }, .len = 0x21, .scene = .capital_patrol_warning },
};

// These complete script spans include source-only staging. Only the
// listed operations are omitted; dialogue, flags, waits and exits still go
// through the normal graph projection. The graph checks callback bodies.
pub fn identify(raw: []const u8) ?Scene {
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 25, 0x0A, 25 })) {
        var pc: usize = 4;
        while (pc < raw.len) {
            const inst = region.readFieldInstruction(raw, pc, .compile) catch break;
            const args = inst.row.operands;
            switch (inst.row.op) {
                9 => {
                    const tail = raw[inst.end..];
                    if (std.mem.eql(u8, args, &.{ 31, 4 }) and std.mem.startsWith(u8, tail, &.{ 0x42, 20, 0x0A, 15, 0x41, 8, 3, 0xFC })) return .toran_ceremony_transfer;
                    if (std.mem.eql(u8, args, &.{ 31, 1 }) and std.mem.startsWith(u8, tail, &.{ 0x42, 20, 0x24, 0x0A, 15, 0x41, 8, 3, 0xFC, 43 })) return .toran_ceremony_transfer;
                    break;
                },
                2, 0x0A...0x0C, 0x12, 0x17, 0x18, 0x1C, 0x24, 0x32, 0x33, 0x46, 0x4D => {},
                else => break,
            }
            pc = inst.end;
        }
    }
    for (span_rules) |rule| {
        if (matchesSpan(raw, rule.prefix, rule.len)) return rule.scene;
    }
    for ([_]u8{ 0, 1 }, [_]u8{ 31, 23 }, [_]u8{ 6, 46 }) |facing, x, y| {
        if (std.mem.startsWith(u8, raw, &.{ 9, 0xD2, 1, 0x3D, 0x0B, 1, 0x80, facing, 0x30, 7, 0x80, 1, x, 7, 0x80, 2, y, 7, facing, 1, 0xFE, 7, facing, 2, 0xFE, 0x31, 0xFD })) return .tigerwolf_entry;
    }
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 0, 0x3D, 0x0B, 0, 0x80, 0, 3, 0, 23, 52, 0xFD }) or
        std.mem.startsWith(u8, raw, &.{ 0x29, 0xD2, 1, 0x3D, 0x0C, 0x80, 2, 0x3D, 0x0B, 0, 0x80, 0, 3, 1, 0xFE, 0xFE, 0xFD })) return .tigerwolf_door;
    if (raw.len >= 0x5E and raw[0] == 0x11 and raw[3] == 0x10 and raw[9] == 0x3D and hasScriptSpan(raw, 0x5E)) return .fortress_search_reply;
    if (std.mem.startsWith(u8, raw, &.{ 0x29, 0xCE, 0x20, 9, 0xDD, 0x80, 0x41, 0x18, 0x42, 0x14, 3, 0xFC, 2, 1, 31, 58, 0xFD })) return .warriors_return;
    if (std.mem.startsWith(u8, raw, &.{ 0, 0, 10, 10, 10, 1, 4, 0, 9, 2, 1, 0, 0xFD })) return .entrance_warning;
    if (std.mem.startsWith(u8, raw, &.{ 0x41, 25, 0x0A, 25, 0x0B, 0, 0x12, 0, 12 }) and hasScriptSpan(raw, 0x31)) {
        if (raw[11] == 0 and raw[28] == 0) return .dock_transfer;
        if (raw[11] == 1 and raw[28] == 1) return .dock_transfer_mode;
    }
    if (raw.len >= 13 and std.mem.startsWith(u8, raw, &.{ 0x11, 0x80, 0, 0x0E, 0x0A, 2, 0x41 }) and
        (raw[7] == 6 or raw[7] == 0x59) and std.mem.startsWith(u8, raw[8..], &.{ 3, 2, 31, 40, 0xFD })) return .bandit_door;
    // A linear departure aligns the party, plays dialogue, removes a member
    // and writes a story flag. Each gameplay instruction is lowered normally.
    if (raw.len == 0 or raw[0] != 0x10) return null;
    var pc: usize = 0;
    var dialogue = false;
    var leave = false;
    var flag = false;
    while (pc < raw.len) {
        const inst = region.readFieldInstruction(raw, pc, .compile) catch return null;
        switch (inst.row.op) {
            4, 0x1C => dialogue = true,
            9 => flag = true,
            0x20 => if (inst.row.operands.len == 1 and inst.row.operands[0] < 108) {
                leave = true;
            } else return null,
            2, 0x0A...0x0C, 0x10...0x12, 0x17, 0x18, 0x32...0x34, 0x39, 0x3B, 0x46 => {},
            0xFD => return if (dialogue and leave and flag) .party_departure else null,
            else => return null,
        }
        pc = inst.end;
    }
    return null;
}

pub fn warriorsProjection(scene: ?Scene) bool {
    return scene == .warriors_hix or scene == .warriors_tengaar or scene == .warriors_return;
}

pub fn lorimarProjection(scene: ?Scene) bool {
    return scene == .lorimar_gate or scene == .lorimar_reply;
}

pub fn fortressProjection(scene: ?Scene) bool {
    return switch (scene orelse return false) {
        .fortress_search, .fortress_search_reply, .fortress_flight, .fortress_leave, .fortress_recruit => true,
        else => false,
    };
}

pub fn siegeProjection(scene: ?Scene) bool {
    return switch (scene orelse return false) {
        .siege_arrival, .siege_greeting, .siege_actor_move, .siege_choice, .siege_departure => true,
        else => false,
    };
}

pub fn manorRuneResidentPlacement(scene: ?Scene, operands: []const u8) bool {
    // The rune scene repositions the same three mansion residents as the ambush.
    return scene == .manor_rune and operands.len == 3 and operands[0] < 3 and
        (operands[1] == 1 or operands[1] == 2);
}

pub fn sourceOnly(scene: Scene, instruction: region.FieldInstruction) bool {
    const args = instruction.row.operands;
    return switch (instruction.row.op) {
        // The runtime renders its own boxes and transient cast. Persistent
        // actor placements and tracks are lowered before reaching these rows.
        0, 6, 8, 0x0E, 0x11, 0x26, 0x30...0x34, 0x36...0x3B, 0x4D => true,
        7 => scene != .mina_dance and scene != .kimberly_letter and scene != .manor_reposition and
            !manorRuneResidentPlacement(scene, args) and
            !(args[0] == 0x80 and (scene == .manor_rune or scene == .manor_ted_choice)),
        0x0D => scene == .kouan_exterior,
        0x0F => switch (scene) {
            .castle_battle, .castle_staging, .dragon_grass, .kirov_departure, .tigerwolf_meeting, .village_departure, .village_return => true,
            else => false,
        },
        0x40 => switch (scene) {
            .castle_battle, .castle_staging, .gallery_rehearsal, .late_village_arrival, .siege_departure, .village_departure, .village_return => true,
            else => false,
        },
        0x1A => scene == .tigerwolf_flight,
        0x1B => scene == .tigerwolf_terrace,
        0x2A, 0x2B, 0x48 => scene == .palace_war or scene == .palace_war_prelude or
            scene == .kouan_exterior or scene == .kouan_guard_scene or scene == .manor_escort,
        0x3D => switch (instruction.callback orelse return false) {
            .cursor_only => switch (scene) {
                .manor_rune => std.mem.eql(u8, args, &.{ 0, 16, 10, 11 }),
                .castle_battle, .castle_rescue_reply, .castle_staging, .dragon_grass, .kirov_battle, .late_village_arrival, .lorimar_gate, .seek_rescue, .siege_arrival, .siege_departure, .siege_greeting, .tigerwolf_door, .tigerwolf_entry, .tigerwolf_flight, .tigerwolf_meeting, .tigerwolf_terrace, .village_departure, .warriors_hix => true,
                else => false,
            },
            .party_count => scene == .warriors_hix,
            .castle_tier => scene == .qlon_release,
            .story_mask => lorimarProjection(scene),
            else => false,
        },
        0x42 => switch (scene) {
            .final_court_departure => args[0] == 26,
            .kouan_rescue, .toran_ceremony_transfer, .manor_departure, .dragon_grass, .village_departure, .village_return, .late_village_choice, .tigerwolf_terrace, .tigerwolf_flight, .castle_battle => true,
            .warriors_hix => args[0] != 5 and args[0] != 6,
            else => warriorsProjection(scene) or fortressProjection(scene),
        },
        0x43 => scene == .qlon_orders and std.mem.eql(u8, args, &.{ 0xFF, 3 }),
        0x47 => scene == .fortress_flight and std.mem.eql(u8, args, &.{ 0xFF, 9 }),
        0x4C => scene == .late_village_reply and args[0] == 2,
        0x1F, 0x4A => scene == .seek_farewell or scene == .kouan_rescue or
            (scene != .warriors_hix and warriorsProjection(scene)) or (instruction.row.op == 0x4A and scene == .fortress_recruit),
        0x45 => scene == .seek_farewell or
            (scene == .kimberly_letter and std.mem.eql(u8, args, &.{ 0xFF, 45 })) or
            (scene == .warriors_tengaar and std.mem.eql(u8, args, &.{ 0xFF, 35 })) or
            (scene == .qlon_orders and std.mem.eql(u8, args, &.{ 0xFF, 75 })),
        0x4B => scene == .seek_farewell or scene == .lorimar_recruit,
        0x4F => scene == .manor_escort or scene == .castle_founding,
        else => false,
    };
}
